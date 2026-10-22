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
        if let image { AnnotationRenderer.drawUpright(image, in: layout.image, context: context) }
        NSColor.controlAccentColor.setStroke()
        let outline = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        outline.lineWidth = 1; outline.stroke()
        if !layout.viewport.isEmpty, !layout.viewport.isNull {
            NSColor(srgbRed: 48 / 255, green: 209 / 255, blue: 88 / 255, alpha: 1).setStroke()
            let viewport = NSBezierPath(rect: layout.viewport.insetBy(dx: 1, dy: 1))
            viewport.lineWidth = 2; viewport.stroke()
        }
    }
}
