/*
MIT License

Copyright (c) 2025 Shotnix Contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

// Adapted from OMARVII/Shotnix at 1658678; four-tool subset.
import AppKit
import CoreImage

/// Reduced from Shotnix's shared editor/export renderer. Contexts use top-left
/// pixel coordinates. The view's fit transform never enters the export path.
@MainActor
final class AnnotationRenderer {
    private var image: ScreenshotImage?
    private(set) var sourceRect: CGRect
    private var mosaicCache: [UUID: (object: AnnotationObject, rect: CGRect, tile: CGImage)] = [:]

    private var blurContext: CIContext?
    private var blurCache: (object: AnnotationObject, rect: CGRect, tile: CGImage)?

    init(image: ScreenshotImage) {
        self.image = image
        sourceRect = CGRect(x: 0, y: 0, width: image.cgImage.width, height: image.cgImage.height)
    }

    func setSourceRect(_ rect: CGRect) {
        guard let image else { return }
        let bounds = CGRect(x: 0, y: 0, width: image.cgImage.width, height: image.cgImage.height)
        let next = rect.integral.intersection(bounds)
        guard !next.isNull, !next.isEmpty, next != sourceRect else { return }
        sourceRect = next
        mosaicCache.removeAll()
        blurCache = nil
    }

    func releaseSource() {
        image = nil
        mosaicCache.removeAll()
        blurCache = nil
        blurContext?.clearCaches()
        blurContext = nil
    }

    func draw(_ objects: [AnnotationObject], in context: CGContext) {
        guard let image, let visible = image.cgImage.cropping(to: sourceRect) else { return }
        let bounds = CGRect(origin: .zero, size: sourceRect.size)
        context.saveGState()
        context.clip(to: bounds)
        Self.drawUpright(visible, in: bounds, context: context)
        let ids = Set(objects.filter { $0.tool == .mosaic && $0.redactionMode == .mosaic }.map(\.id))
        mosaicCache = mosaicCache.filter { ids.contains($0.key) }
        if !objects.contains(where: { $0.id == blurCache?.object.id && $0.redactionMode == .blur }) { blurCache = nil }
        for object in objects {
            switch object.tool {
            case .arrow: drawArrow(object, in: context)
            case .rectangle:
                context.setStrokeColor(object.color.nsColor.cgColor)
                context.setLineWidth(object.size)
                let offset: CGFloat = Int(object.size) % 2 == 0 ? 0 : 0.5
                context.stroke(object.rect.offsetBy(dx: offset, dy: offset))
            case .text:
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                (object.text as NSString).draw(with: object.bounds,
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: NSFont.systemFont(ofSize: object.size, weight: .semibold),
                                 .foregroundColor: object.color.nsColor])
                NSGraphicsContext.restoreGraphicsState()
            case .mosaic: drawRedaction(object, bounds: bounds, in: context)
            }
        }
        context.restoreGState()
    }

    func export(_ objects: [AnnotationObject]) -> ScreenshotImage? {
        guard let image else { return nil }
        let source = image.cgImage
        let space = source.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let width = Int(sourceRect.width), height = Int(sourceRect.height)
        guard let context = CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .none
        draw(objects, in: context)
        guard let result = context.makeImage() else { return nil }
        let size = CGSize(width: sourceRect.width * image.pointSize.width / CGFloat(source.width),
                          height: sourceRect.height * image.pointSize.height / CGFloat(source.height))
        return ScreenshotImage(cgImage: result, pointSize: size)
    }

    static func drawUpright(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private func drawArrow(_ object: AnnotationObject, in context: CGContext) {
        let dx = object.end.x - object.start.x, dy = object.end.y - object.start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }
        let arrowLength = min(object.size * 5, length * 0.7)
        let angle = atan2(dy, dx)
        let arrowAngle: CGFloat = .pi / 6
        let inset = arrowLength * cos(arrowAngle)
        context.saveGState()
        context.setStrokeColor(object.color.nsColor.cgColor)
        context.setLineWidth(object.size)
        context.setLineCap(.round)
        context.move(to: object.start)
        context.addLine(to: CGPoint(x: object.end.x - dx / length * inset, y: object.end.y - dy / length * inset))
        context.strokePath()
        context.setFillColor(object.color.nsColor.cgColor)
        context.move(to: object.end)
        context.addLine(to: CGPoint(x: object.end.x - arrowLength * cos(angle - arrowAngle),
                                   y: object.end.y - arrowLength * sin(angle - arrowAngle)))
        context.addLine(to: CGPoint(x: object.end.x - arrowLength * cos(angle + arrowAngle),
                                   y: object.end.y - arrowLength * sin(angle + arrowAngle)))
        context.closePath()
        context.fillPath()
        context.restoreGState()
    }

    private func drawRedaction(_ object: AnnotationObject, bounds: CGRect, in context: CGContext) {
        let rect = object.rect.integral.intersection(bounds)
        guard !rect.isNull, !rect.isEmpty else { return }
        let tile: CGImage?
        if object.redactionMode == .blur {
            if let cached = blurCache, cached.object == object, cached.rect == rect { tile = cached.tile }
            else {
                tile = makeBlur(rect: rect, radius: object.size)
                blurCache = tile.map { (object, rect, $0) }
            }
        } else if let cached = mosaicCache[object.id], cached.object == object, cached.rect == rect {
            tile = cached.tile
        } else {
            tile = makeMosaic(rect: rect, block: object.size)
            if let tile { mosaicCache[object.id] = (object, rect, tile) }
        }
        context.saveGState()
        // Opaque underpaint and replacement prevent source pixels leaking through,
        // including transparent input and tile allocation failure (Shotnix behavior).
        context.setBlendMode(.copy)
        context.setFillColor(NSColor.gray.cgColor)
        context.fill(rect)
        if let tile {
            context.interpolationQuality = .none
            Self.drawUpright(tile, in: rect, context: context)
        }
        context.restoreGState()
    }

    private func makeBlur(rect: CGRect, radius: CGFloat) -> CGImage? {
        guard let image, let crop = image.cgImage.cropping(to: rect.offsetBy(dx: sourceRect.minX, dy: sourceRect.minY)) else { return nil }
        // Crop FIRST, then clamp this region's edges. No filter sample can pull
        // pixels from outside the selected redaction, including its border.
        let source = CIImage(cgImage: crop)
        let blurred = source.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: source.extent)
        if blurContext == nil { blurContext = CIContext(options: [.cacheIntermediates: false]) }
        // Cache at most one processed blur region, never another original frame.
        return blurContext?.createCGImage(blurred, from: source.extent)
    }

    private func makeMosaic(rect: CGRect, block: CGFloat) -> CGImage? {
        guard let image,
              let cropped = image.cgImage.cropping(to: rect.offsetBy(dx: sourceRect.minX, dy: sourceRect.minY)) else { return nil }
        // A real low-resolution image, then nearest-neighbor enlargement. Keep
        // only this tiny tile, not a second full-resolution redaction bitmap.
        let width = max(1, Int(floor(rect.width / block)))
        let height = max(1, Int(floor(rect.height / block)))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let small = CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        small.setFillColor(NSColor.gray.cgColor)
        small.fill(CGRect(x: 0, y: 0, width: width, height: height))
        small.interpolationQuality = .high
        small.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        return small.makeImage()
    }
}
