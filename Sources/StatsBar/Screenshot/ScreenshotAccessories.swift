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
    private let glassSurface: NSView
    private let contentView = MagnifierCanvasView()

    private(set) var sample: FrozenPixelSample?
    private(set) var showsRGB = false
    private var coordinates = CGPoint.zero
    private var sampledPixel: CGPoint?
    private var copied = false
    private var feedback: DispatchWorkItem?
    var colorString: String? { showsRGB ? sample?.rgb : sample?.hex }
    let preferredSize = CGSize(width: 214, height: 196)

    init() {
        self.glassSurface = AppKitGlass.makeSurface(
            cornerRadius: GlassRadius.section,
            style: .regular,
            fallbackMaterial: .hudWindow
        )
        super.init(frame: .zero)
        isHidden = true
        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)
        NSLayoutConstraint.activate([
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        contentView.owner = self
        AppKitGlass.setContent(contentView, in: glassSurface)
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
        contentView.needsDisplay = true
    }

    func toggleFormat() {
        showsRGB.toggle()
        copied = false
        contentView.needsDisplay = true
    }

    @discardableResult
    func copyColor() -> Bool {
        guard let value = colorString else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copied = true
        contentView.needsDisplay = true
        feedback?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.copied = false
            self?.contentView.needsDisplay = true
        }
        feedback = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
        return true
    }

    fileprivate func drawContent(in bounds: NSRect) {
        guard let sample, let context = NSGraphicsContext.current?.cgContext else { return }

        // Rounded pixel loupe
        let gridSide: CGFloat = 120
        let grid = CGRect(x: (bounds.width - gridSide) / 2, y: 10, width: gridSide, height: gridSide)
        let loupeClip = NSBezierPath(roundedRect: grid, xRadius: 10, yRadius: 10)

        context.saveGState()
        loupeClip.addClip()
        context.interpolationQuality = .none
        AnnotationRenderer.drawUpright(sample.tile, in: grid, context: context)

        let lines = NSBezierPath()
        for i in 1..<15 {
            let offset = CGFloat(i) * 8
            lines.move(to: CGPoint(x: grid.minX + offset, y: grid.minY))
            lines.line(to: CGPoint(x: grid.minX + offset, y: grid.maxY))
            lines.move(to: CGPoint(x: grid.minX, y: grid.minY + offset))
            lines.line(to: CGPoint(x: grid.maxX, y: grid.minY + offset))
        }
        NSColor.white.withAlphaComponent(0.24).setStroke()
        lines.lineWidth = 0.5
        lines.stroke()
        context.restoreGState()

        // Loupe outer hairline bezel
        NSColor.labelColor.withAlphaComponent(0.20).setStroke()
        loupeClip.lineWidth = 1
        loupeClip.stroke()

        // Dual-contrast center pixel reticle
        let center = CGRect(x: grid.minX + 56, y: grid.minY + 56, width: 8, height: 8)
        NSColor.black.withAlphaComponent(0.85).setStroke()
        let outerReticle = NSBezierPath(roundedRect: center.insetBy(dx: -1, dy: -1), xRadius: 2, yRadius: 2)
        outerReticle.lineWidth = 2.2
        outerReticle.stroke()
        NSColor.white.setStroke()
        let innerReticle = NSBezierPath(roundedRect: center, xRadius: 1.5, yRadius: 1.5)
        innerReticle.lineWidth = 1.2
        innerReticle.stroke()

        // Color pill row
        let pillRect = CGRect(x: 10, y: 138, width: bounds.width - 20, height: 24)
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 7, yRadius: 7)
        NSColor.labelColor.withAlphaComponent(0.08).setFill()
        pillPath.fill()

        let swatchRect = CGRect(x: pillRect.minX + 6, y: pillRect.minY + 5, width: 14, height: 14)
        let swatchPath = NSBezierPath(roundedRect: swatchRect, xRadius: 4, yRadius: 4)
        NSColor(
            srgbRed: CGFloat(sample.red) / 255,
            green: CGFloat(sample.green) / 255,
            blue: CGFloat(sample.blue) / 255,
            alpha: 1
        ).setFill()
        swatchPath.fill()
        NSColor.labelColor.withAlphaComponent(0.25).setStroke()
        swatchPath.lineWidth = 0.6
        swatchPath.stroke()

        let valueColor: NSColor = copied
            ? NSColor(srgbRed: 48 / 255, green: 209 / 255, blue: 88 / 255, alpha: 1)
            : .labelColor
        let valueText = copied ? "✓ 已复制色值" : "\(showsRGB ? "RGB" : "HEX")  \(colorString ?? "")"
        (valueText as NSString).draw(
            at: CGPoint(x: swatchRect.maxX + 7, y: pillRect.minY + 5),
            withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: valueColor
            ]
        )

        // Coordinates & hint row
        let coordText = "(\(Int(coordinates.x)), \(Int(coordinates.y)))"
        (coordText as NSString).draw(
            at: CGPoint(x: 12, y: 170),
            withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )

        let hint = "⇧ 格式 · C 复制" as NSString
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let hintWidth = hint.size(withAttributes: hintAttrs).width
        hint.draw(at: CGPoint(x: bounds.width - hintWidth - 12, y: 170), withAttributes: hintAttrs)
    }

    func releaseResources() {
        feedback?.cancel()
        feedback = nil
        sample = nil
        sampledPixel = nil
    }
}

@MainActor
private final class MagnifierCanvasView: NSView {
    weak var owner: ScreenshotMagnifier?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { owner?.drawContent(in: bounds) }
}

@MainActor
final class ScreenshotShortcutCard: NSView {
    private let glassSurface: NSView
    private let contentView = ShortcutCardCanvasView()

    var pinHotkey = "⌥⌘P" {
        didSet { contentView.needsDisplay = true }
    }
    private(set) var avoided = false
    let preferredSize = CGSize(width: 316, height: 222)

    fileprivate var rows: [(String, String)] {
        [
            ("Tab / ⇧Tab", "切换检测层级"),
            ("滚轮", "调整粗细 / 切换层级"),
            ("⇧", "切换色值格式"),
            ("C", "复制当前色值"),
            ("方向键 / ⇧方向键", "微调选区 1pt / 10pt"),
            ("双击（无工具）", "完成并复制"),
            ("⌘Z / ⌘⇧Z", "撤销 / 重做"),
            (pinHotkey, "钉图"),
            ("Esc / 右键", "取消")
        ]
    }

    init() {
        self.glassSurface = AppKitGlass.makeSurface(
            cornerRadius: GlassRadius.section,
            style: .regular,
            fallbackMaterial: .hudWindow
        )
        super.init(frame: .zero)
        wantsLayer = true
        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)
        NSLayoutConstraint.activate([
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        contentView.owner = self
        AppKitGlass.setContent(contentView, in: glassSurface)
        setAccessibilityLabel("截图快捷键提示")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func avoid(pointer: CGPoint?, selection: CGRect?) {
        let hide = pointer.map { frame.contains($0) } == true
            || selection.map { frame.intersects($0) } == true
        guard hide != avoided else { return }
        avoided = hide
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            animator().alphaValue = hide ? 0 : 1
        }
    }

    fileprivate func drawContent(in bounds: NSRect) {
        let keyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]
        let descAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]

        for (index, row) in rows.enumerated() {
            let rowY = CGFloat(index) * 22 + 12
            let keyText = row.0 as NSString
            let keySize = keyText.size(withAttributes: keyAttrs)
            let capRect = CGRect(
                x: 12,
                y: rowY - 1,
                width: ceil(keySize.width) + 12,
                height: 18
            )
            let capPath = NSBezierPath(roundedRect: capRect, xRadius: 5, yRadius: 5)
            NSColor.labelColor.withAlphaComponent(0.09).setFill()
            capPath.fill()
            NSColor.labelColor.withAlphaComponent(0.14).setStroke()
            capPath.lineWidth = 0.5
            capPath.stroke()

            keyText.draw(
                at: CGPoint(x: capRect.minX + 6, y: capRect.minY + (capRect.height - keySize.height) / 2),
                withAttributes: keyAttrs
            )

            let descText = row.1 as NSString
            let descSize = descText.size(withAttributes: descAttrs)
            descText.draw(
                at: CGPoint(x: 150, y: capRect.minY + (capRect.height - descSize.height) / 2),
                withAttributes: descAttrs
            )
        }
    }
}

@MainActor
private final class ShortcutCardCanvasView: NSView {
    weak var owner: ScreenshotShortcutCard?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { owner?.drawContent(in: bounds) }
}
