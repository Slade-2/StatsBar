import AppKit
import ImageIO
import Darwin
import OSLog

struct PinnedTextCharacter: Codable, Sendable {
    let text: String
    /// Vision coordinates: normalized, origin at the image's bottom left.
    let box: CGRect
}

struct PinnedTextLine: Codable, Sendable {
    let text: String
    let box: CGRect
    let characters: [PinnedTextCharacter]
}

/// Contains strings and normalized geometry only, never Vision observations or
/// an image. Releasing a pin therefore also releases all its recognized text.
final class PinnedTextContent: Sendable {
    let lines: [PinnedTextLine]
    var allText: String { lines.map(\.text).joined(separator: "\n") }

    init(lines: [PinnedTextLine]) { self.lines = lines }
}

/// At most two isolated Vision processes run concurrently. Queued cancellation
/// releases the source; closing a running pin terminates its worker immediately.
final class PinnedTextRecognition: @unchecked Sendable {
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "StatsBar.pin-text"
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private static let log = Logger(subsystem: "com.example.StatsBar", category: "PinOCR")
    private let job = UUID().uuidString
    private let queued = ProcessInfo.processInfo.systemUptime
    private let lock = NSLock()
    private var source: CGImage?
    private var process: Process?
    private var completion: (@MainActor (PinnedTextContent) -> Void)?
    private var cancelled = false

    init(image: CGImage, sourceName: String = "unspecified", completion: @escaping @MainActor (PinnedTextContent) -> Void) {
        source = image
        self.completion = completion
        Self.log.notice("job=\(self.job, privacy: .public) queued source=\(sourceName, privacy: .public) pixels=\(image.width)x\(image.height) bpc=\(image.bitsPerComponent) bpp=\(image.bitsPerPixel) row=\(image.bytesPerRow)")
        Self.queue.addOperation { [weak self] in self?.run() }
    }

    func cancel() {
        lock.lock()
        cancelled = true; source = nil; completion = nil
        let active = process
        lock.unlock()
        Self.log.notice("job=\(self.job, privacy: .public) cancel active=\(active != nil)")
        if let active, active.isRunning { active.terminate() }
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    private func inputData() -> Data? {
        lock.lock()
        let image = source
        source = nil
        let stopped = cancelled
        lock.unlock()
        guard !stopped, let image, let input = Self.recognitionImage(image) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, input, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private func run() {
        Self.log.notice("job=\(self.job, privacy: .public) start queuedSeconds=\(ProcessInfo.processInfo.systemUptime - self.queued)")
        // Release the optional downsample before waiting for the child. No image
        // or OCR input is written to disk or kept in the recognition result.
        guard let data = autoreleasepool(invoking: { inputData() }), !isCancelled else {
            Self.log.notice("job=\(self.job, privacy: .public) input unavailable or cancelled=\(self.isCancelled)")
            if !isCancelled { deliver(PinnedTextContent(lines: [])) }
            return
        }
        let worker = Process()
        worker.executableURL = Bundle.main.executableURL
        worker.arguments = [PinnedTextWorker.argument, job]
        worker.qualityOfService = .utility
        let input = Pipe(), output = Pipe()
        worker.standardInput = input
        worker.standardOutput = output
        worker.standardError = FileHandle.nullDevice
        // Cancelling a child during input transfer must not deliver SIGPIPE to
        // the application. This flag applies only to this pipe descriptor.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            lock.lock(); process = nil; lock.unlock()
        }
        do {
            lock.lock()
            if cancelled { lock.unlock(); return }
            process = worker
            do { try worker.run() } catch { lock.unlock(); throw error }
            lock.unlock()
            try? input.fileHandleForReading.close()
            try? output.fileHandleForWriting.close()
            try input.fileHandleForWriting.write(contentsOf: data)
            try input.fileHandleForWriting.close()
            let result = output.fileHandleForReading.readDataToEndOfFile()
            worker.waitUntilExit()
            guard !isCancelled else {
                Self.log.notice("job=\(self.job, privacy: .public) deliver suppressed cancelled after worker")
                return
            }
            guard worker.terminationReason == .exit, worker.terminationStatus == 0 else {
                Self.log.error("job=\(self.job, privacy: .public) worker failed status=\(worker.terminationStatus) timeout=\(worker.terminationReason == .uncaughtSignal && worker.terminationStatus == SIGALRM)")
                deliver(PinnedTextContent(lines: []))
                return
            }
            let decoded = try JSONDecoder().decode(PinnedTextWorkerResult.self, from: result)
            deliver(PinnedTextContent(lines: decoded.lines))
        } catch {
            if worker.isRunning { worker.terminate(); worker.waitUntilExit() }
            let failure = error as NSError
            Self.log.error("job=\(self.job, privacy: .public) worker failed domain=\(failure.domain, privacy: .public) code=\(failure.code) description=\(failure.localizedDescription, privacy: .public) error=\(String(describing: error), privacy: .public)")
            deliver(PinnedTextContent(lines: []))
        }
    }

    private func deliver(_ content: PinnedTextContent) {
        let job = job
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                Self.log.notice("job=\(job, privacy: .public) deliver suppressed released")
                return
            }
            self.lock.lock()
            let callback = self.cancelled ? nil : self.completion
            self.completion = nil
            self.lock.unlock()
            Self.log.notice("job=\(job, privacy: .public) deliver executed=\(callback != nil) lines=\(content.lines.count)")
            callback?(content)
        }
    }


    private static func recognitionImage(_ image: CGImage) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > 4096 else { return image }
        let scale = 4096 / CGFloat(longest)
        let width = max(1, Int((CGFloat(image.width) * scale).rounded(.down)))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded(.down)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

}
