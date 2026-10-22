import AppKit

/// Only a 15×15 sRGB tile is materialized. The full frozen frame stays shared
/// by the selection/canvas and is never copied for color sampling.
struct FrozenPixelSample {
    let tile: CGImage
    let red: UInt8
    let green: UInt8
    let blue: UInt8
    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    var rgb: String { "\(red), \(green), \(blue)" }

    init?(image: CGImage, pixel: CGPoint) {
        let requested = CGRect(x: Int(pixel.x) - 7, y: Int(pixel.y) - 7, width: 15, height: 15)
        let clipped = requested.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let crop = image.cropping(to: clipped),
              let context = CGContext(data: nil, width: 15, height: 15, bitsPerComponent: 8, bytesPerRow: 60,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 15, height: 15))
        context.interpolationQuality = .none
        context.draw(crop, in: CGRect(x: clipped.minX - requested.minX, y: requested.maxY - clipped.maxY,
                                     width: clipped.width, height: clipped.height))
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self), let tile = context.makeImage() else { return nil }
        let center = (7 * 15 + 7) * 4
        red = data[center]; green = data[center + 1]; blue = data[center + 2]
        self.tile = tile
    }
}

@MainActor
final class ScreenshotMagnifier: NSView {
    private(set) var sample: FrozenPixelSample?
    private(set) var showsRGB = false
    private var coordinates = CGPoint.zero
    private var sampledPixel: CGPoint?
    private var copied = false
    private var feedback: DispatchWorkItem?
    var colorString: String? { showsRGB ? sample?.rgb : sample?.hex }
    let preferredSize = CGSize(width: 236, height: 190)

    init() {
        super.init(frame: .zero)
        isHidden = true
        setAccessibilityLabel("冻结帧放大镜与像素色值")
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(image: CGImage, pixel: CGPoint, coordinates: CGPoint) {
        if sampledPixel != pixel {
            sample = FrozenPixelSample(image: image, pixel: pixel)
            sampledPixel = pixel
        }
        self.coordinates = coordinates
        needsDisplay = true
    }

    func toggleFormat() { showsRGB.toggle(); copied = false; needsDisplay = true }

    @discardableResult
    func copyColor() -> Bool {
        guard let value = colorString else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copied = true; needsDisplay = true
        feedback?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.copied = false; self?.needsDisplay = true }
        feedback = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.88).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        guard let sample, let context = NSGraphicsContext.current?.cgContext else { return }
        let grid = CGRect(x: (bounds.width - 120) / 2, y: 8, width: 120, height: 120)
        context.saveGState(); context.interpolationQuality = .none
        AnnotationRenderer.drawUpright(sample.tile, in: grid, context: context)
        context.restoreGState()
        let lines = NSBezierPath()
        for i in 0...15 {
            let offset = CGFloat(i) * 8
            lines.move(to: CGPoint(x: grid.minX + offset, y: grid.minY)); lines.line(to: CGPoint(x: grid.minX + offset, y: grid.maxY))
            lines.move(to: CGPoint(x: grid.minX, y: grid.minY + offset)); lines.line(to: CGPoint(x: grid.maxX, y: grid.minY + offset))
        }
        NSColor.white.withAlphaComponent(0.3).setStroke(); lines.lineWidth = 0.5; lines.stroke()
        let center = CGRect(x: grid.minX + 56, y: grid.minY + 56, width: 8, height: 8)
        NSColor.black.setStroke(); let outer = NSBezierPath(rect: center.insetBy(dx: -1, dy: -1)); outer.lineWidth = 3; outer.stroke()
        NSColor.white.setStroke(); NSBezierPath(rect: center).stroke()
        let main: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white]
        let coordinateText = "(\(Int(coordinates.x)), \(Int(coordinates.y)))"
        (coordinateText as NSString).draw(at: CGPoint(x: 10, y: 132), withAttributes: main)
        let value = copied ? "已复制" : "\(showsRGB ? "RGB" : "HEX")  \(colorString ?? "")"
        NSColor(srgbRed: CGFloat(sample.red) / 255, green: CGFloat(sample.green) / 255, blue: CGFloat(sample.blue) / 255, alpha: 1).setFill()
        CGRect(x: 10, y: 150, width: 12, height: 12).fill()
        (value as NSString).draw(at: CGPoint(x: 29, y: 148), withAttributes: main)
        ("⇧ 切换颜色格式 · C 复制" as NSString).draw(at: CGPoint(x: 10, y: 170), withAttributes: [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.lightGray])
    }

    func releaseResources() { feedback?.cancel(); feedback = nil; sample = nil; sampledPixel = nil }
}

@MainActor
final class ScreenshotShortcutCard: NSView {
    var pinHotkey = "⌥⌘P" { didSet { needsDisplay = true } }
    private(set) var avoided = false
    let preferredSize = CGSize(width: 344, height: 222)
    private var rows: [(String, String)] { [
        ("Tab / ⇧Tab", "切换检测层级"), ("滚轮", "调整粗细 / 切换层级"),
        ("⇧", "切换色值格式"), ("C", "复制当前色值"),
        ("方向键 / ⇧方向键", "微调选区 1pt / 10pt"), ("双击（无工具）", "完成并复制"),
        ("⌘Z / ⌘⇧Z", "撤销 / 重做"), (pinHotkey, "钉图"), ("Esc / 右键", "取消")
    ] }
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityLabel("截图快捷键提示")
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func avoid(pointer: CGPoint?, selection: CGRect?) {
        let hide = pointer.map { frame.contains($0) } == true || selection.map { frame.intersects($0) } == true
        guard hide != avoided else { return }
        avoided = hide
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            animator().alphaValue = hide ? 0 : 1
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.8).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        for (index, row) in rows.enumerated() {
            let y = CGFloat(index) * 22 + 12
            (row.0 as NSString).draw(at: CGPoint(x: 12, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white])
            (row.1 as NSString).draw(at: CGPoint(x: 150, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.white.withAlphaComponent(0.85)])
        }
    }
}
