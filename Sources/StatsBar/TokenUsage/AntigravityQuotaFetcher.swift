import Darwin
import Foundation

enum AntigravityQuotaError: Error, LocalizedError, Equatable {
    case binaryNotFound
    case timeout
    case launchFailed(String)
    case commandFailed(String)
    case invalidJSON

    var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "未找到 agy 命令"
        case .timeout:
            return "agy usage 超时（20 秒）"
        case .launchFailed(let message):
            return "启动 agy 失败：\(message)"
        case .commandFailed(let message):
            return message.isEmpty ? "agy usage 执行失败" : message
        case .invalidJSON:
            return "无法解析 agy usage 输出"
        }
    }
}

/// Parses `agy usage --output-format json` stdout into an `AntigravityQuotaSnapshot`.
enum AntigravityQuotaParser {
    static func parse(
        _ data: Data,
        fetchedAt: Date = Date()
    ) -> Result<AntigravityQuotaSnapshot, AntigravityQuotaError> {
        guard !data.isEmpty,
              let response = try? JSONDecoder().decode(Response.self, from: data) else {
            return .failure(.invalidJSON)
        }

        if let status = response.status, status.uppercased() != "SUCCESS" {
            let reason = response.error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .failure(.commandFailed(reason.isEmpty ? "状态异常：\(status)" : reason))
        }

        guard let groups = response.command?.data?.groups else {
            return .failure(.invalidJSON)
        }

        var buckets: [AntigravityQuotaBucket] = []
        for group in groups {
            for raw in group.buckets ?? [] {
                guard let id = raw.id, !id.isEmpty,
                      let fraction = raw.remainingFraction else {
                    continue
                }
                let remaining = min(max(fraction * 100.0, 0), 100)
                let resetsAt = parseResetTime(raw.resetTime)
                buckets.append(
                    AntigravityQuotaBucket(
                        id: id,
                        window: raw.window ?? "",
                        remainingPercent: remaining,
                        resetsAt: resetsAt
                    )
                )
            }
        }

        guard !buckets.isEmpty else {
            return .failure(.invalidJSON)
        }

        return .success(
            AntigravityQuotaSnapshot(
                buckets: buckets,
                fetchedAt: fetchedAt,
                isStale: false,
                lastError: nil
            )
        )
    }

    /// Parses UTC ISO8601 reset timestamps. Treats Unix epoch (`1970-01-01T00:00:00Z`)
    /// and earlier timestamps as missing (`nil`).
    static func parseResetTime(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let date = fractionalFormatter.date(from: text) ?? plainFormatter.date(from: text)
        guard let date, date.timeIntervalSince1970 > 0 else {
            return nil
        }
        return date
    }

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private struct Response: Decodable {
        let status: String?
        let error: String?
        let command: Command?

        struct Command: Decodable {
            let name: String?
            let data: DataPayload?

            struct DataPayload: Decodable {
                let groups: [Group]?
            }

            struct Group: Decodable {
                let name: String?
                let buckets: [Bucket]?
            }

            struct Bucket: Decodable {
                let id: String?
                let window: String?
                let remainingFraction: Double?
                let resetTime: String?

                enum CodingKeys: String, CodingKey {
                    case id
                    case window
                    case remainingFraction = "remaining_fraction"
                    case resetTime = "reset_time"
                }
            }
        }
    }
}

/// Runs `agy usage --output-format json` off the main thread with a 20-second
/// timeout. Resolves `~/.local/bin/agy` first, then falls back to `PATH`.
final class AntigravityQuotaFetcher {
    static let defaultTimeout: TimeInterval = 20

    private let timeout: TimeInterval
    private let binaryResolver: () -> URL?
    private let queue = DispatchQueue(
        label: "com.example.StatsBar.antigravity.quota",
        qos: .utility
    )

    init(
        timeout: TimeInterval = AntigravityQuotaFetcher.defaultTimeout,
        binaryResolver: @escaping () -> URL? = AntigravityQuotaFetcher.resolveBinaryURL
    ) {
        self.timeout = timeout
        self.binaryResolver = binaryResolver
    }

    func fetch(completion: @escaping (Result<AntigravityQuotaSnapshot, AntigravityQuotaError>) -> Void) {
        queue.async {
            let result = self.fetchSync()
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    func fetchSync() -> Result<AntigravityQuotaSnapshot, AntigravityQuotaError> {
        guard let binaryURL = binaryResolver() else {
            return .failure(.binaryNotFound)
        }

        let process = Process()
        process.executableURL = binaryURL
        process.arguments = ["usage", "--output-format", "json"]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return .failure(.launchFailed(error.localizedDescription))
        }

        let stateLock = NSLock()
        var timedOut = false
        var stdoutData = Data()
        var stderrData = Data()

        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            stateLock.lock()
            stdoutData = data
            stateLock.unlock()
            readGroup.leave()
        }

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            stateLock.lock()
            stderrData = data
            stateLock.unlock()
            readGroup.leave()
        }

        let timeoutWork = DispatchWorkItem {
            stateLock.lock()
            timedOut = true
            stateLock.unlock()
            if process.isRunning {
                let pid = process.processIdentifier
                process.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                    if process.isRunning, pid > 0 {
                        kill(pid, SIGKILL)
                    }
                }
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + timeout,
            execute: timeoutWork
        )

        process.waitUntilExit()
        timeoutWork.cancel()
        readGroup.wait()

        stateLock.lock()
        let didTimeout = timedOut
        let output = stdoutData
        let errorOutput = stderrData
        stateLock.unlock()

        if didTimeout {
            return .failure(.timeout)
        }

        guard process.terminationStatus == 0 else {
            let stderrText = String(data: errorOutput, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let stdoutText = String(data: output, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let detail = !stderrText.isEmpty ? stderrText : stdoutText
            let summary = detail
                .split(whereSeparator: \.isNewline)
                .first
                .map { String($0.prefix(120)) } ?? ""
            return .failure(.commandFailed(summary.isEmpty ? "退出码 \(process.terminationStatus)" : summary))
        }

        return AntigravityQuotaParser.parse(output, fetchedAt: Date())
    }

    static func resolveBinaryURL() -> URL? {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let preferred = home.appendingPathComponent(".local/bin/agy")
        if fileManager.isExecutableFile(atPath: preferred.path) {
            return preferred
        }

        var searchDirs: [String] = []
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            searchDirs.append(contentsOf: pathEnv.split(separator: ":").map(String.init))
        }
        for fallback in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] where !searchDirs.contains(fallback) {
            searchDirs.append(fallback)
        }

        for dir in searchDirs where !dir.isEmpty {
            let candidate = URL(fileURLWithPath: dir, isDirectory: true)
                .appendingPathComponent("agy")
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }
}
