import Darwin
import Foundation

struct NetworkProcessUsage: Identifiable, Equatable {
    let pid: pid_t
    let name: String
    let downloadBytesPerSecond: Double
    let uploadBytesPerSecond: Double

    var id: pid_t { pid }
}

/// Per-process network throughput from `nettop`'s parseable logging mode.
///
/// `nettop -P -x -n -l 0 -J bytes_in,bytes_out` prints a `name.pid` row per
/// process with cumulative byte counters every second. Counters are diffed
/// between blocks to get per-second rates; processes that disappear from a
/// block are dropped. The child process is only alive while sampling is
/// enabled. `onUpdate` fires on the main queue.
final class NetworkProcessSampler {
    var onUpdate: (([NetworkProcessUsage]) -> Void)?

    private struct Counters {
        let bytesIn: Double
        let bytesOut: Double
    }

    private let queue = DispatchQueue(
        label: "com.example.StatsBar.nettop",
        qos: .utility
    )
    private var process: Process?
    private var outputHandle: FileHandle?
    private var lineBuffer = ""
    private var currentCounters: [pid_t: Counters] = [:]
    private var currentNames: [pid_t: String] = [:]
    private var previousCounters: [pid_t: Counters] = [:]
    private var hasBaseline = false

    deinit {
        outputHandle?.readabilityHandler = nil
        process?.terminate()
    }

    func start() {
        queue.async { [weak self] in
            self?.startLocked()
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.stopLocked()
        }
    }

    private func startLocked() {
        guard process == nil else { return }

        lineBuffer.removeAll(keepingCapacity: true)
        resetBlockState()
        previousCounters.removeAll()
        hasBaseline = false

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        process.arguments = [
            "-P",
            "-x",
            "-n",
            "-l", "0",
            "-s", "1",
            "-J", "bytes_in,bytes_out"
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self, weak process] _ in
            guard let self else { return }
            self.queue.async {
                guard let current = self.process, current === process else { return }
                self.stopLocked()
            }
        }

        do {
            try process.run()
        } catch {
            return
        }

        self.process = process
        let handle = pipe.fileHandleForReading
        outputHandle = handle
        handle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self.queue.async {
                self.ingest(data)
            }
        }
    }

    private func stopLocked() {
        outputHandle?.readabilityHandler = nil
        outputHandle = nil
        lineBuffer.removeAll(keepingCapacity: true)
        resetBlockState()
        previousCounters.removeAll()
        hasBaseline = false

        guard let process else { return }
        self.process = nil
        if process.isRunning {
            process.terminate()
        }
        let pid = process.processIdentifier
        queue.asyncAfter(deadline: .now() + 0.5) {
            if process.isRunning {
                kill(pid, SIGKILL)
            }
        }

        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?([])
        }
    }

    private func resetBlockState() {
        currentCounters.removeAll(keepingCapacity: true)
        currentNames.removeAll(keepingCapacity: true)
    }

    private func ingest(_ data: Data) {
        lineBuffer += String(decoding: data, as: UTF8.self)

        while let newlineIndex = lineBuffer.firstIndex(of: "\n") {
            let line = String(lineBuffer[lineBuffer.startIndex..<newlineIndex])
            lineBuffer = String(lineBuffer[lineBuffer.index(after: newlineIndex)...])
            handle(line: line)
        }
    }

    private func handle(line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }

        let fields = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard fields.count >= 3,
              let bytesIn = Double(fields[fields.count - 2]),
              let bytesOut = Double(fields[fields.count - 1]) else {
            // The per-block header (`bytes_in  bytes_out`) marks the end of
            // the previous block; anything else unparsable is skipped.
            if trimmed.contains("bytes_in") {
                finalizeBlock()
            }
            return
        }

        let label = fields[0..<(fields.count - 2)].joined(separator: " ")
        guard let pidSeparator = label.lastIndex(of: "."),
              let pid = pid_t(label[label.index(after: pidSeparator)...]),
              pid > 0 else {
            return
        }

        let fallbackName = String(label[label.startIndex..<pidSeparator])
        currentCounters[pid] = Counters(bytesIn: bytesIn, bytesOut: bytesOut)
        currentNames[pid] = displayName(for: pid, fallback: fallbackName)
    }

    private func finalizeBlock() {
        guard !currentCounters.isEmpty else { return }

        let counters = currentCounters
        let names = currentNames
        let baseline = previousCounters
        let isFirstBlock = !hasBaseline
        previousCounters = counters
        hasBaseline = true
        resetBlockState()

        // The first block only primes the baseline counters.
        guard !isFirstBlock else { return }

        var usages: [NetworkProcessUsage] = []
        usages.reserveCapacity(counters.count)
        for (pid, counter) in counters {
            let previous = baseline[pid]
            let downloadRate = previous.map {
                max(counter.bytesIn - $0.bytesIn, 0) / Self.sampleInterval
            } ?? 0
            let uploadRate = previous.map {
                max(counter.bytesOut - $0.bytesOut, 0) / Self.sampleInterval
            } ?? 0

            usages.append(
                NetworkProcessUsage(
                    pid: pid,
                    name: names[pid] ?? "PID \(pid)",
                    downloadBytesPerSecond: downloadRate,
                    uploadBytesPerSecond: uploadRate
                )
            )
        }

        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?(usages)
        }
    }

    private func displayName(for pid: pid_t, fallback: String) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = buffer.withUnsafeMutableBytes { rawBuffer in
            proc_name(pid, rawBuffer.baseAddress, UInt32(rawBuffer.count))
        }
        guard length > 0 else {
            return fallback.isEmpty ? "PID \(pid)" : fallback
        }

        let name = String(cString: buffer)
        return name.isEmpty ? fallback : name
    }

    /// `-s 1` makes each block cover exactly one second of counters, so the
    /// diff is divided by the configured interval rather than by arrival time
    /// (nettop's stdio buffering can deliver several blocks at once).
    private static let sampleInterval: TimeInterval = 1
}
