import AppKit

/// Secondary annotation options bar styled as a companion Liquid Glass capsule.
@MainActor
final class AnnotationOptionsBar: ScreenshotMenuView {
    private weak var canvas: AnnotationCanvas?
    private let row = NSStackView()
    private var colors: [AnnotationColorSwatchButton] = []
    private let colorWell = ScreenshotColorWell()
    private let modes = NSSegmentedControl()
    let thickness = AnnotationThicknessControl()

    init() {
        super.init(frame: .zero, cornerRadius: nil, interactive: true)
        row.orientation = .horizontal
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: contentContainer.centerYAnchor)
        ])

        modes.segmentCount = AnnotationRedactionMode.allCases.count
        modes.trackingMode = .selectOne
        for mode in AnnotationRedactionMode.allCases {
            modes.setLabel(mode.title, forSegment: mode.rawValue)
        }
        modes.target = self
        modes.action = #selector(modeChanged)
        modes.setAccessibilityLabel("打码模式")
        row.addArrangedSubview(modes)

        for (index, preset) in AnnotationColor.presets.enumerated() {
            let button = AnnotationColorSwatchButton(color: preset.1.nsColor)
            button.tag = index
            button.target = self
            button.action = #selector(colorChanged(_:))
            button.toolTip = preset.0
            button.setAccessibilityLabel(preset.0)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 24).isActive = true
            button.heightAnchor.constraint(equalToConstant: 24).isActive = true
            row.addArrangedSubview(button)
            colors.append(button)
        }

        colorWell.target = self
        colorWell.action = #selector(customColorChanged)
        colorWell.toolTip = "自定义颜色"
        colorWell.setAccessibilityLabel("自定义颜色")
        colorWell.translatesAutoresizingMaskIntoConstraints = false
        colorWell.widthAnchor.constraint(equalToConstant: 28).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 24).isActive = true
        row.addArrangedSubview(colorWell)

        row.addArrangedSubview(thickness)
        thickness.onBegin = { [weak self] in self?.canvas?.beginStyleChange() }
        thickness.onChange = { [weak self] in self?.canvas?.chooseSize($0) }
        thickness.onEnd = { [weak self] in self?.canvas?.finishStyleChange() }
    }

    required init?(coder: NSCoder) { nil }
    var preferredSize: CGSize { CGSize(width: ceil(row.fittingSize.width) + 20, height: 44) }
    func bind(to canvas: AnnotationCanvas) { self.canvas = canvas; refresh() }

    func refresh() {
        guard let canvas, let tool = canvas.tool else { colorWell.closePicker(); return }
        if tool == .mosaic { colorWell.closePicker() }
        modes.isHidden = tool != .mosaic
        let style = canvas.style
        modes.selectedSegment = style.redactionMode.rawValue
        for (index, button) in colors.enumerated() {
            let selected = style.color == AnnotationColor.presets[index].1
            button.isSelectedSwatch = selected
            button.state = selected ? .on : .off
            button.isHidden = tool == .mosaic
        }
        colorWell.isHidden = tool == .mosaic
        if colorWell.color != style.color.nsColor { colorWell.color = style.color.nsColor }
        thickness.configure(
            tool: tool,
            value: style.points,
            range: canvas.pointRange,
            redactionMode: style.redactionMode,
            selectionID: canvas.selectedID
        )
    }

    func setBusy(_ busy: Bool) {
        for case let control as NSControl in row.arrangedSubviews { control.isEnabled = !busy }
    }

    func releaseResources() {
        thickness.releaseResources()
        colorWell.closePicker()
        canvas = nil
    }

    @objc private func modeChanged() {
        thickness.finishInteraction()
        if let mode = AnnotationRedactionMode(rawValue: modes.selectedSegment) {
            canvas?.chooseRedactionMode(mode)
        }
    }

    @objc private func colorChanged(_ sender: NSButton) {
        thickness.finishInteraction()
        canvas?.chooseColor(AnnotationColor.presets[sender.tag].1)
    }

    @objc private func customColorChanged() {
        thickness.finishInteraction()
        canvas?.chooseColor(AnnotationColor(colorWell.color))
    }
}

/// Custom preset color swatch with crisp concentric selection ring and hover feedback.
@MainActor
private final class AnnotationColorSwatchButton: NSButton {
    let swatchColor: NSColor
    var isSelectedSwatch = false {
        didSet {
            if oldValue != isSelectedSwatch { needsDisplay = true }
        }
    }
    private var hoverArea: NSTrackingArea?
    private var hovered = false

    init(color: NSColor) {
        self.swatchColor = color
        super.init(frame: .zero)
        isBordered = false
        title = ""
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let dotDiameter: CGFloat = hovered ? 15.5 : 14
        let dotRect = CGRect(
            x: center.x - dotDiameter / 2,
            y: center.y - dotDiameter / 2,
            width: dotDiameter,
            height: dotDiameter
        )

        if isSelectedSwatch {
            let outerRect = CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20)
            let ring = NSBezierPath(ovalIn: outerRect)
            NSColor.controlAccentColor.setStroke()
            ring.lineWidth = 1.8
            ring.stroke()

            let innerRing = NSBezierPath(ovalIn: outerRect.insetBy(dx: 1.4, dy: 1.4))
            NSColor.white.withAlphaComponent(0.9).setStroke()
            innerRing.lineWidth = 1
            innerRing.stroke()
        }

        let circle = NSBezierPath(ovalIn: dotRect)
        swatchColor.setFill()
        circle.fill()
        NSColor.labelColor.withAlphaComponent(0.24).setStroke()
        circle.lineWidth = 0.6
        circle.stroke()
    }
}

/// The standard picker must stay above the full-screen capture panel. Restore
/// the shared panel's level when this session relinquishes it.
@MainActor
private final class ScreenshotColorWell: NSColorWell {
    private var previousLevel: NSWindow.Level?
    override func activate(_ exclusive: Bool) {
        let panel = NSColorPanel.shared
        if previousLevel == nil { previousLevel = panel.level }
        super.activate(exclusive)
        // NSColorWell resets its shared panel level during activation.
        panel.level = NSWindow.Level(rawValue: (window?.level.rawValue ?? NSWindow.Level.screenSaver.rawValue) + 1)
        panel.orderFrontRegardless()
    }
    func closePicker() {
        guard let previousLevel else { return }
        deactivate()
        NSColorPanel.shared.orderOut(nil)
        NSColorPanel.shared.level = previousLevel
        self.previousLevel = nil
    }
}
