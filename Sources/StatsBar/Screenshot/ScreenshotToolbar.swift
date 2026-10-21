import AppKit

enum ScreenshotAction { case copy, save, pin }

@MainActor
final class ScreenshotToolbar: NSVisualEffectView {
    var onAction: ((ScreenshotAction) -> Void)?
    var onCancel: (() -> Void)?
    private let row = NSStackView()
    private weak var canvas: AnnotationCanvas?
    private let colors = NSSegmentedControl()
    private let weights = NSSegmentedControl()
    private var toolButtons: [NSButton] = []
    private var undoButton: NSButton!
    private var redoButton: NSButton!
    private var busy = false

    init() {
        super.init(frame: .zero)
        material = .popover
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        row.orientation = .horizontal
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        for tool in AnnotationTool.allCases {
            let button = addButton(tool.symbol, help: tool.title + "（再点取消工具）", action: #selector(toolChanged(_:)))
            button.tag = tool.rawValue
            toolButtons.append(button)
        }
        addSeparator()
        colors.segmentCount = AnnotationColor.allCases.count
        for color in AnnotationColor.allCases {
            let swatch = NSImage(size: CGSize(width: 14, height: 14), flipped: false) { rect in
                let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
                color.nsColor.setFill(); circle.fill()
                NSColor.secondaryLabelColor.setStroke(); circle.lineWidth = 0.5; circle.stroke()
                return true
            }
            colors.setImage(swatch, forSegment: color.rawValue)
            colors.setWidth(22, forSegment: color.rawValue)
            colors.setToolTip(color.title, forSegment: color.rawValue)
        }
        weights.segmentCount = AnnotationWeight.allCases.count
        for weight in AnnotationWeight.allCases {
            weights.setLabel(weight.title, forSegment: weight.rawValue)
            weights.setWidth(24, forSegment: weight.rawValue)
        }
        for (control, help, action) in [(colors, "颜色：红 / 黄 / 蓝 / 绿 / 黑 / 白", #selector(colorChanged)),
                                        (weights, "线宽 / 字号 / 马赛克块", #selector(weightChanged))] {
            control.trackingMode = .selectOne
            control.target = self; control.action = action
            control.toolTip = help
            control.setAccessibilityLabel(help)
            row.addArrangedSubview(control)
        }
        addSeparator()
        undoButton = addButton("arrow.uturn.backward", help: "撤销 ⌘Z", action: #selector(undoAction))
        redoButton = addButton("arrow.uturn.forward", help: "重做 ⌘⇧Z", action: #selector(redoAction))
        addSeparator()
        addButton("pin", help: "钉图", action: #selector(pin))
        addButton("square.and.arrow.down", help: "保存到 ~/Pictures", action: #selector(save))
        addButton("xmark", help: "取消（Esc / 右键）", action: #selector(cancel))
        addButton("checkmark", help: "完成并复制", action: #selector(copyImage))
    }

    required init?(coder: NSCoder) { nil }
    var preferredSize: CGSize { CGSize(width: ceil(row.fittingSize.width) + 20, height: 44) }

    @discardableResult
    private func addButton(_ symbol: String, help: String, action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: help)!, target: self, action: action)
        button.isBordered = false
        button.toolTip = help
        button.setAccessibilityLabel(help)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 30).isActive = true
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        row.addArrangedSubview(button)
        return button
    }

    private func addSeparator() {
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.widthAnchor.constraint(equalToConstant: 1).isActive = true
        separator.heightAnchor.constraint(equalToConstant: 22).isActive = true
        row.addArrangedSubview(separator)
    }

    func bind(to canvas: AnnotationCanvas) { self.canvas = canvas; refresh() }

    func refresh() {
        guard let canvas else { return }
        for button in toolButtons {
            button.contentTintColor = canvas.tool?.rawValue == button.tag ? .controlAccentColor : .labelColor
            button.state = canvas.tool?.rawValue == button.tag ? .on : .off
        }
        colors.selectedSegment = canvas.color.rawValue
        weights.selectedSegment = canvas.weight.rawValue
        undoButton.isEnabled = !busy && (canvas.document.canUndo || canvas.textEditor != nil)
        redoButton.isEnabled = !busy && canvas.document.canRedo
    }

    func setBusy(_ busy: Bool) {
        self.busy = busy
        for case let control as NSControl in row.arrangedSubviews {
            control.isEnabled = !busy || control.action == #selector(cancel)
        }
        refresh()
    }

    @objc private func toolChanged(_ sender: NSButton) {
        guard let canvas, let tool = AnnotationTool(rawValue: sender.tag) else { return }
        canvas.chooseTool(canvas.tool == tool ? nil : tool)
    }
    @objc private func colorChanged() {
        if let color = AnnotationColor(rawValue: colors.selectedSegment) { canvas?.chooseColor(color) }
    }
    @objc private func weightChanged() {
        if let weight = AnnotationWeight(rawValue: weights.selectedSegment) { canvas?.chooseWeight(weight) }
    }
    @objc private func undoAction() { canvas?.undoAnnotation() }
    @objc private func redoAction() { canvas?.redoAnnotation() }

    @objc private func pin() { onAction?(.pin) }
    @objc private func save() { onAction?(.save) }
    @objc private func cancel() { onCancel?() }
    @objc private func copyImage() { onAction?(.copy) }
}
