import AppKit

enum ScreenshotAction { case copy, save, pin, scroll }

@MainActor
final class ScreenshotToolbar: ScreenshotMenuView {
    var onAction: ((ScreenshotAction) -> Void)?
    var onCancel: (() -> Void)?
    private let row = NSStackView()
    private weak var canvas: AnnotationCanvas?
    private var toolButtons: [NSButton] = []
    private var undoButton: NSButton!
    private var redoButton: NSButton!
    private var busy = false
    private var scrollButton: NSButton!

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
            if tool == .text {
                let icon = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { _ in
                    ("T" as NSString).draw(at: CGPoint(x: 3, y: 0), withAttributes: [
                        .font: NSFont.systemFont(ofSize: 17, weight: .medium), .foregroundColor: NSColor.black])
                    return true
                }
                icon.isTemplate = true
                button.image = icon
                button.toolTip = "文字"
                button.setAccessibilityLabel("文字")
            }
            button.tag = tool.rawValue
            toolButtons.append(button)
        }
        addSeparator()
        undoButton = addButton("arrow.uturn.backward", help: "撤销 ⌘Z", action: #selector(undoAction))
        redoButton = addButton("arrow.uturn.forward", help: "重做 ⌘⇧Z", action: #selector(redoAction))
        addSeparator()
        scrollButton = addButton("arrow.down.to.line.compact", help: "长截图", action: #selector(startScroll))
        addButton("pin", help: "钉图", action: #selector(pin))
        addButton("square.and.arrow.down", help: "保存到设置目录", action: #selector(save))
        addButton("xmark", help: "取消（Esc / 右键）", action: #selector(cancel))
        addButton("checkmark", help: "完成并复制", action: #selector(copyImage))
    }

    required init?(coder: NSCoder) { nil }
    var preferredSize: CGSize { CGSize(width: ceil(row.fittingSize.width) + 20, height: 44) }

    @discardableResult
    private func addButton(_ symbol: String, help: String, action: Selector) -> NSButton {
        let button = ScreenshotToolbarButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: help)!, target: self, action: action)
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
        scrollButton.isEnabled = !busy && canvas.document.objects.isEmpty && canvas.textEditor == nil
        scrollButton.toolTip = canvas.document.objects.isEmpty && canvas.textEditor == nil ? "长截图" : "长截图需清除全部标注后使用"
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
    @objc private func undoAction() { canvas?.undoAnnotation() }
    @objc private func redoAction() { canvas?.redoAnnotation() }

    @objc private func startScroll() { onAction?(.scroll) }
    @objc private func pin() { onAction?(.pin) }
    @objc private func save() { onAction?(.save) }
    @objc private func cancel() { onCancel?() }
    @objc private func copyImage() { onAction?(.copy) }
}
