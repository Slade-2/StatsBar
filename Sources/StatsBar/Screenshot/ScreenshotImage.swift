import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A single immutable backing image shared with the displaying view, never resized into a bitmap.
final class ScreenshotImage: @unchecked Sendable {
    let cgImage: CGImage
    let pointSize: CGSize

    init(cgImage: CGImage, pointSize: CGSize) {
        self.cgImage = cgImage
        self.pointSize = pointSize
    }

    func pngData() throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw ScreenshotOutputError.encodingFailed
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { throw ScreenshotOutputError.encodingFailed }
        return data as Data
    }
}

enum ScreenshotOutput {
    @MainActor
    static func copy(_ image: ScreenshotImage) async throws {
        let data = try await Task.detached(priority: .userInitiated) { try image.pngData() }.value
        try Task.checkCancellation()
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setData(data, forType: .png) else {
            throw ScreenshotOutputError.clipboardFailed
        }
    }

    static func save(_ image: ScreenshotImage) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            try savePNG(image.pngData(), date: Date())
        }.value
    }

    static func savePNG(_ data: Data, date: Date) throws -> URL {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let stem = "StatsBar_\(formatter.string(from: date))"
        var sequence = 0
        while true {
            let suffix = sequence == 0 ? "" : "_\(sequence)"
            let url = directory.appendingPathComponent("\(stem)\(suffix).png")
            do {
                // Exclusive creation also protects against concurrent pin saves in the same second.
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                sequence += 1
            }
        }
    }
}

private enum ScreenshotOutputError: LocalizedError {
    case encodingFailed
    case clipboardFailed

    var errorDescription: String? {
        switch self {
        case .encodingFailed: return "无法生成 PNG 图像，请重试。"
        case .clipboardFailed: return "无法写入剪贴板，请重试。"
        }
    }
}

enum ScreenshotWindowLayout {
    static func clamped(_ rect: CGRect, to visibleFrame: CGRect) -> CGRect {
        CGRect(
            x: min(max(rect.minX, visibleFrame.minX), max(visibleFrame.minX, visibleFrame.maxX - rect.width)),
            y: min(max(rect.minY, visibleFrame.minY), max(visibleFrame.minY, visibleFrame.maxY - rect.height)),
            width: rect.width,
            height: rect.height
        )
    }
}
