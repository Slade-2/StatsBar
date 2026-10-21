import AppKit

enum ScreenshotAction { case copy, save, pin }

@MainActor
final class ScreenshotToolbar: NSVisualEffectView {
    var onAction: ((ScreenshotAction) -> Void)?
    var onCancel: (() -> Void)?
    private let row = NSStackView()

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
        addButton("pin", help: "钉图", action: #selector(pin))
        addButton("square.and.arrow.down", help: "保存到 ~/Pictures", action: #selector(save))
        addButton("xmark", help: "取消（Esc / 右键）", action: #selector(cancel))
        addButton("checkmark", help: "完成并复制", action: #selector(copyImage))
    }

    required init?(coder: NSCoder) { nil }
    var preferredSize: CGSize { CGSize(width: ceil(row.fittingSize.width) + 20, height: 44) }

    private func addButton(_ symbol: String, help: String, action: Selector) {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: help)!, target: self, action: action)
        button.isBordered = false
        button.toolTip = help
        button.setAccessibilityLabel(help)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 30).isActive = true
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
        row.addArrangedSubview(button)
    }

    func setBusy(_ busy: Bool) {
        for case let button as NSButton in row.arrangedSubviews {
            button.isEnabled = !busy || button.action == #selector(cancel)
        }
    }

    @objc private func pin() { onAction?(.pin) }
    @objc private func save() { onAction?(.save) }
    @objc private func cancel() { onCancel?() }
    @objc private func copyImage() { onAction?(.copy) }
}
