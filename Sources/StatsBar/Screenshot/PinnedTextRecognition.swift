import AppKit
import Vision

struct PinnedTextCharacter: Sendable {
    let text: String
    /// Vision coordinates: normalized, origin at the image's bottom left.
    let box: CGRect
}

struct PinnedTextLine: Sendable {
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

/// One utility-queue pass per pin. Serial execution limits Vision's peak memory
/// across ten pins; queued cancellation releases the source before work starts.
final class PinnedTextRecognition: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "StatsBar.pin-text", qos: .utility)
    private let lock = NSLock()
    private var source: CGImage?
    private var request: VNRecognizeTextRequest?
    private var completion: (@MainActor (PinnedTextContent) -> Void)?
    private var cancelled = false

    init(image: CGImage, completion: @escaping @MainActor (PinnedTextContent) -> Void) {
        source = image
        self.completion = completion
        Self.queue.async { [weak self] in self?.run() }
    }

    func cancel() {
        lock.lock()
        cancelled = true; source = nil; completion = nil
        let active = request
        lock.unlock()
        active?.cancel()
    }

    private var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    private func run() {
        autoreleasepool {
            lock.lock()
            let image = source
            source = nil
            let stopped = cancelled
            lock.unlock()
            guard !stopped, let image else { return }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            request.usesLanguageCorrection = false
            request.preferBackgroundProcessing = true
            lock.lock()
            if cancelled { lock.unlock(); return }
            self.request = request
            lock.unlock()
            defer { lock.lock(); self.request = nil; lock.unlock() }
            // The optional downsample lives only on this worker's stack. No
            // second full-size display bitmap or persistent OCR bitmap exists.
            guard let input = Self.recognitionImage(image), !isCancelled else { return }
            do {
                try VNImageRequestHandler(cgImage: input, orientation: .up).perform([request])
                guard !isCancelled else { return }
                var lines: [PinnedTextLine] = []
                for observation in request.results ?? [] {
                    guard !isCancelled else { return }
                    if let line = Self.line(observation) { lines.append(line) }
                }
                deliver(PinnedTextContent(lines: Self.readingOrder(lines)))
            } catch {
                // Failure has the same silent, fully functional image-only
                // result as an empty picture; it never adds progress/error UI.
                deliver(PinnedTextContent(lines: []))
            }
        }
    }

    private func deliver(_ content: PinnedTextContent) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let callback = self.cancelled ? nil : self.completion
            self.completion = nil
            self.lock.unlock()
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

    private static func line(_ observation: VNRecognizedTextObservation) -> PinnedTextLine? {
        guard let best = observation.topCandidates(1).first, !best.string.isEmpty else { return nil }
        let text = best.string
        let count = text.count
        let lineBox = observation.boundingBox
        var index = text.startIndex
        var characters: [PinnedTextCharacter] = []
        while index < text.endIndex {
            let end = text.index(after: index)
            let fallback = CGRect(x: lineBox.minX + lineBox.width * CGFloat(characters.count) / CGFloat(count),
                                  y: lineBox.minY, width: lineBox.width / CGFloat(count), height: lineBox.height)
            let detected = (try? best.boundingBox(for: index..<end))?.boundingBox
            let clipped = (detected ?? fallback).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
            characters.append(PinnedTextCharacter(text: String(text[index..<end]), box: clipped.isNull || clipped.isEmpty ? fallback : clipped))
            index = end
        }
        return PinnedTextLine(text: text, box: lineBox, characters: characters)
    }

    private static func readingOrder(_ lines: [PinnedTextLine]) -> [PinnedTextLine] {
        // Group coincident rows first, then sort within each row. A pairwise
        // fuzzy-Y comparator would be non-transitive for differing font sizes.
        let topDown = lines.sorted { $0.box.midY > $1.box.midY }
        var rows: [[PinnedTextLine]] = []
        for line in topDown {
            if let row = rows.indices.first(where: { index in
                rows[index].contains { other in
                    let overlap = min(line.box.maxY, other.box.maxY) - max(line.box.minY, other.box.minY)
                    return overlap > min(line.box.height, other.box.height) * 0.5
                }
            }) { rows[row].append(line) }
            else { rows.append([line]) }
        }
        return rows.flatMap { $0.sorted { $0.box.minX < $1.box.minX } }
    }
}
