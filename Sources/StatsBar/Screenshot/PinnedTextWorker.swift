import Foundation
import CoreGraphics
import ImageIO
import Vision
import OSLog
import Darwin

struct PinnedTextWorkerResult: Codable {
    let lines: [PinnedTextLine]
}

/// A fresh process owns one Vision pass. E5RT state must not outlive a pin job:
/// on macOS 27 even a new VNRequest can inherit a failed compute operation.
enum PinnedTextWorker {
    static let argument = "--statsbar-pin-ocr-worker"
    private static let log = Logger(subsystem: "com.example.StatsBar", category: "PinOCR")

    static func runIfRequested() -> Bool {
        guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == argument else { return false }
        let job = CommandLine.arguments[2]
        // A wedged framework cannot occupy a worker slot forever. This alarm
        // belongs only to this short-lived process, never the UI application.
        signal(SIGALRM, SIG_DFL)
        alarm(20)
        autoreleasepool {
            let started = ProcessInfo.processInfo.systemUptime
            do {
                let data = FileHandle.standardInput.readDataToEndOfFile()
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let request = VNRecognizeTextRequest()
                // Use one supported configuration throughout this process.
                // Revision 3 also stalls during cold E5RT setup on macOS 27;
                // revision 2 retains accurate multilingual/character-box APIs.
                if ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27,
                   VNRecognizeTextRequest.supportedRevisions.contains(2) {
                    request.revision = 2
                }
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                request.usesLanguageCorrection = false
                request.preferBackgroundProcessing = true
                try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
                let lines = readingOrder((request.results ?? []).compactMap(line))
                log.notice("job=\(job, privacy: .public) perform ended revision=\(request.revision) seconds=\(ProcessInfo.processInfo.systemUptime - started) observations=\(lines.count)")
                try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(PinnedTextWorkerResult(lines: lines)))
            } catch {
                let failure = error as NSError
                log.error("job=\(job, privacy: .public) perform failed seconds=\(ProcessInfo.processInfo.systemUptime - started) domain=\(failure.domain, privacy: .public) code=\(failure.code) description=\(failure.localizedDescription, privacy: .public) error=\(String(describing: error), privacy: .public)")
            }
        }
        alarm(0)
        return true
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
