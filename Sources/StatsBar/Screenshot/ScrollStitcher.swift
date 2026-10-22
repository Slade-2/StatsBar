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

    /// Compare both directions in one candidate pool. A downward scroll uses
    /// the old bottom band; an upward scroll uses the old top band. Zero is
    /// accepted only for an identical frame, never from stationary chrome.
    func signedOffset(to next: Self) -> Int? {
        guard width == next.width, height == next.height, height >= 32 else { return nil }
        if isIdentical(to: next) { return 0 }
        let length = max(8, height / 12)
        let gap = max(2, height / 40)
        let bottom = height - length - gap
        let rowStep = max(1, length / 24)
        let margin = width / 12
        var best = Double.infinity, second = Double.infinity
        var offset = 0
        for direction in [-1, 1] {
            let start = direction > 0 ? bottom : gap
            for distance in 1...bottom {
                let shift = direction * distance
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
        }
        guard best < 8, best < 0.7 * second else { return nil }
        return offset
    }
}

/// Queue-confined, immutable strips. Crops are copied into compact bitmaps:
/// CGImage.cropping alone may retain the entire captured frame's backing store.
final class ScrollStitcher {
    static let heightLimit = 30_000
    struct Strip {
        let y: Int
        let image: CGImage
    }
    struct AppendResult: Equatable {
        let offset: Int?
        let addedRows: Int
        let atLimit: Bool
        static let ambiguous = Self(offset: nil, addedRows: 0, atLimit: false)
    }
    private(set) var strips: [Strip] = []
    private(set) var minY = 0
    private(set) var maxY = 0
    private(set) var anchorY = 0
    private(set) var width = 0
    var height: Int { maxY - minY }
    var isAtLimit: Bool { height == Self.heightLimit }
    private var previous: ScrollGrayFrame?
    // Sparse grayscale keyframes let a far jump recover anywhere in covered
    // content. Spacing bounds storage to about 3 × 96 × canvas height bytes;
    // no full-resolution frame or repeatedly composed canvas is retained.
    private var anchors: [(y: Int, gray: ScrollGrayFrame)] = []

    func append(_ frame: CGImage) -> AppendResult {
        guard let gray = ScrollGrayFrame(frame) else { return .ambiguous }
        let nextY: Int
        if let previous {
            guard frame.width == width, frame.height == previous.height else { return .ambiguous }
            if let offset = previous.signedOffset(to: gray) { nextY = anchorY + offset }
            else {
                var positions = Set<Int>()
                for anchor in anchors where anchor.y != anchorY {
                    if let offset = anchor.gray.signedOffset(to: gray) { positions.insert(anchor.y + offset) }
                }
                guard positions.count == 1, let recovered = positions.first else { return .ambiguous }
                nextY = recovered
            }
        } else { nextY = 0 }
        let offset = previous == nil ? 0 : nextY - anchorY
        let available = Self.heightLimit - height
        let stripY: Int
        let count: Int
        if previous == nil {
            stripY = 0; count = min(frame.height, available)
        } else if nextY < minY {
            count = min(minY - nextY, available)
            stripY = minY - count
        } else {
            stripY = maxY
            count = min(max(0, nextY + frame.height - maxY), available)
        }
        if count > 0 {
            guard let crop = frame.cropping(to: CGRect(x: 0, y: stripY - nextY, width: frame.width, height: count)),
                  let strip = Self.bitmap(width: frame.width, height: count, draw: { context in
                      context.draw(crop, in: CGRect(x: 0, y: 0, width: frame.width, height: count))
                  }) else { return .ambiguous }
            strips.append(Strip(y: stripY, image: strip))
            strips.sort { $0.y < $1.y }
            minY = min(minY, stripY)
            maxY = max(maxY, stripY + count)
        }
        width = frame.width
        anchorY = nextY
        previous = gray
        if nextY >= minY, nextY + frame.height <= maxY,
           anchors.allSatisfy({ abs($0.y - nextY) >= max(1, frame.height / 3) }) {
            anchors.append((nextY, gray))
        }
        return AppendResult(offset: offset, addedRows: count, atLimit: isAtLimit)
    }

    func preview() -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let scale = min(320 / CGFloat(width), 2048 / CGFloat(height), 1)
        return render(width: max(1, Int(CGFloat(width) * scale)), height: max(1, Int(CGFloat(height) * scale)))
    }

    func finish() -> CGImage? {
        defer { clear() }
        return render(width: width, height: height)
    }

    func clear() {
        strips.removeAll(); previous = nil; anchors.removeAll()
        width = 0; minY = 0; maxY = 0; anchorY = 0
    }

    private func render(width outputWidth: Int, height outputHeight: Int) -> CGImage? {
        guard height > 0 else { return nil }
        return Self.bitmap(width: outputWidth, height: outputHeight) { context in
            let scaleX = CGFloat(outputWidth) / CGFloat(width)
            let scaleY = CGFloat(outputHeight) / CGFloat(height)
            for strip in strips {
                context.draw(strip.image, in: CGRect(x: 0, y: CGFloat(maxY - strip.y - strip.image.height) * scaleY,
                    width: CGFloat(strip.image.width) * scaleX, height: CGFloat(strip.image.height) * scaleY))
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
