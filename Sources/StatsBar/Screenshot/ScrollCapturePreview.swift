import AppKit

/// Canvas coordinates run downwards from the first frame; screen coordinates run upwards.
struct ScrollPreviewLayout {
    let window: CGRect
    let image: CGRect
    let viewport: CGRect

    init(selection: CGRect, visible: CGRect, canvas: CGSize, minY: Int, frameTop: Int, frameHeight: Int) {
        let available = visible.insetBy(dx: 8, dy: 8)
        let width = min(160, available.width)
        let scale = min(width / max(1, canvas.width), available.height / max(1, canvas.height))
        let imageSize = CGSize(width: canvas.width * scale, height: canvas.height * scale)
        let x: CGFloat
        if selection.maxX + 8 + width <= available.maxX { x = selection.maxX + 8 }
        else if selection.minX - 8 - width >= available.minX { x = selection.minX - 8 - width }
        else { x = selection.maxX - width }
        let top = selection.maxY - CGFloat(minY) * scale
        window = ScreenshotWindowLayout.clamped(CGRect(x: x, y: top - imageSize.height,
            width: width, height: imageSize.height), to: available)
        // Flipped view: the whole image and the current frame share one transform.
        image = CGRect(x: (width - imageSize.width) / 2, y: 0, width: imageSize.width, height: imageSize.height)
        viewport = CGRect(x: image.minX, y: CGFloat(frameTop) * scale,
            width: image.width, height: CGFloat(frameHeight) * scale).intersection(image)
    }
}

@MainActor
final class ScrollCapturePreview: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }
    var layout: ScrollPreviewLayout? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let layout, let context = NSGraphicsContext.current?.cgContext else { return }
        let radius: CGFloat = min(10, min(bounds.width, bounds.height) / 4)
        let framePath = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)

        context.saveGState()
        framePath.addClip()
        NSColor.black.withAlphaComponent(0.18).setFill()
        framePath.fill()
        if let image {
            AnnotationRenderer.drawUpright(image, in: layout.image, context: context)
        }
        context.restoreGState()

        NSColor.white.withAlphaComponent(0.32).setStroke()
        framePath.lineWidth = 1.5
        framePath.stroke()

        NSColor.controlAccentColor.withAlphaComponent(0.85).setStroke()
        let outerOutline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        outerOutline.lineWidth = 1
        outerOutline.stroke()

        if !layout.viewport.isEmpty, !layout.viewport.isNull {
            let vpRect = layout.viewport.insetBy(dx: 1.5, dy: 1.5)
            let vpRadius = min(4, min(vpRect.width, vpRect.height) / 4)
            NSColor(srgbRed: 48 / 255, green: 209 / 255, blue: 88 / 255, alpha: 1).setStroke()
            let viewport = NSBezierPath(roundedRect: vpRect, xRadius: vpRadius, yRadius: vpRadius)
            viewport.lineWidth = 2
            viewport.stroke()
        }
    }
}
