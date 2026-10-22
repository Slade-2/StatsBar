import CoreGraphics
import Foundation
import Darwin

/// Horizontal downsampling retains every native row so the accepted offset is
/// an integer *source pixel*, never a rounded low-resolution displacement.
struct ScrollGrayFrame {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init?(_ image: CGImage) {
        let width = min(96, image.width)
        let height = image.height
        self.width = width
        self.height = height
        var bytes = [UInt8](repeating: 0, count: width * height)
        let rendered = bytes.withUnsafeMutableBytes { storage -> Bool in
            guard let context = CGContext(data: storage.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return nil }
        pixels = bytes
    }

    func isIdentical(to other: Self) -> Bool {
        width == other.width && height == other.height && pixels == other.pixels
    }

    /// A band near the bottom avoids stationary top chrome. Its corresponding
    /// location in the next frame moves upward; only the new bottom rows append.
    func downwardOffset(to next: Self) -> Int? {
        guard width == next.width, height == next.height, height >= 32 else { return nil }
        if isIdentical(to: next) { return 0 }
        let length = max(8, height / 12)
        let start = height - length - max(2, height / 40)
        let rowStep = max(1, length / 24)
        let margin = width / 12
        var best = Double.infinity, second = Double.infinity
        var offset = 0
        for shift in 0...start {
            var sum = 0, count = 0
            for row in stride(from: 0, to: length, by: rowStep) {
                for x in margin..<(width - margin) {
                    sum += abs(Int(pixels[(start + row) * width + x]) - Int(next.pixels[(start + row - shift) * width + x]))
                    count += 1
                }
            }
            let error = Double(sum) / Double(count)
            if error < best { second = best; best = error; offset = shift }
            else if error < second { second = error }
        }
        // A stationary band alone is not evidence that the whole page stopped.
        guard offset > 0, best < 8, best < 0.7 * second else { return nil }
        return offset
    }
}

/// Queue-confined, immutable strips. Crops are copied into compact bitmaps:
/// CGImage.cropping alone may retain the entire captured frame's backing store.
final class ScrollStitcher {
    static let heightLimit = 30_000
    private(set) var strips: [CGImage] = []
    private(set) var height = 0
    private(set) var width = 0
    private var previous: ScrollGrayFrame?

    enum AppendResult: Equatable { case appended, bottom, ambiguous, limit }

    func append(_ frame: CGImage) -> AppendResult {
        guard let gray = ScrollGrayFrame(frame) else { return .ambiguous }
        let rows: Int
        if let previous {
            guard frame.width == width, let offset = previous.downwardOffset(to: gray) else { return .ambiguous }
            if offset == 0 { return .bottom }
            rows = offset
        } else { width = frame.width; rows = frame.height }
        let count = min(rows, Self.heightLimit - height)
        // At the cap keep the earliest new rows, not the last rows of the frame.
        let cropY = previous == nil ? 0 : frame.height - rows
        guard count > 0,
              let crop = frame.cropping(to: CGRect(x: 0, y: cropY, width: width, height: count)),
              let strip = Self.bitmap(width: width, height: count, draw: { context in
                  context.draw(crop, in: CGRect(x: 0, y: 0, width: width, height: count))
              }) else { return .ambiguous }
        strips.append(strip)
        height += count
        previous = gray
        return height == Self.heightLimit ? .limit : .appended
    }

    func preview() -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let scale = min(240 / CGFloat(width), 480 / CGFloat(height), 1)
        return render(width: max(1, Int(CGFloat(width) * scale)), height: max(1, Int(CGFloat(height) * scale)))
    }

    func finish() -> CGImage? {
        defer { clear() }
        return render(width: width, height: height)
    }

    func clear() { strips.removeAll(); previous = nil; width = 0; height = 0 }

    private func render(width outputWidth: Int, height outputHeight: Int) -> CGImage? {
        guard height > 0 else { return nil }
        return Self.bitmap(width: outputWidth, height: outputHeight) { context in
            let scaleX = CGFloat(outputWidth) / CGFloat(width)
            let scaleY = CGFloat(outputHeight) / CGFloat(height)
            var top = 0
            for strip in strips {
                top += strip.height
                context.draw(strip, in: CGRect(x: 0, y: CGFloat(height - top) * scaleY,
                    width: CGFloat(strip.width) * scaleX, height: CGFloat(strip.height) * scaleY))
            }
        }
    }

    private static func bitmap(width: Int, height: Int, draw: (CGContext) -> Void) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let byteCount = width * height * 4
        // Large malloc blocks can remain in the allocator cache after free.
        // Mapping each strip/output makes cancellation release its pages now.
        guard let storage = mmap(nil, byteCount, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
              storage != MAP_FAILED else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let rendered = autoreleasepool { () -> Bool in
            guard let context = CGContext(data: storage, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace, bitmapInfo: bitmapInfo) else { return false }
            context.setBlendMode(.copy)
            draw(context)
            context.flush()
            return true
        }
        guard rendered else { munmap(storage, byteCount); return nil }
        // Transfer the single allocation to the image, after releasing the
        // context. makeImage() may copy/retain a full bitmap plus draw caches.
        guard let provider = CGDataProvider(dataInfo: nil, data: storage, size: width * height * 4,
            releaseData: { _, data, count in munmap(UnsafeMutableRawPointer(mutating: data), count) }) else {
            munmap(storage, byteCount); return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
