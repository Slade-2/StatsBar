import AppKit

/// Short, non-activating Liquid Glass capsule feedback. Its one-shot dismissal
/// exists only while visible.
@MainActor
final class ScreenshotHUD: NSPanel {
    private var dismissal: DispatchWorkItem?

    init(message: String, on screen: NSScreen) {
        let iconSpec = Self.symbolSpec(for: message)
        let iconView = NSImageView()
        if let symbol = NSImage(systemSymbolName: iconSpec.name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)) {
            iconView.image = symbol
        }
        iconView.contentTintColor = iconSpec.color
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false

        let textWidth = ceil(label.intrinsicContentSize.width)
        let maxWidth = min(screen.visibleFrame.width - 40, 560)
        let width = min(maxWidth, max(168, textWidth + 56))
        let height: CGFloat = 44
        let frame = CGRect(
            x: screen.visibleFrame.midX - width / 2,
            y: screen.visibleFrame.minY + 72,
            width: width,
            height: height
        )

        super.init(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        let surface = AppKitGlass.makeSurface(
            frame: CGRect(origin: .zero, size: frame.size),
            cornerRadius: height / 2,
            style: .regular,
            fallbackMaterial: .hudWindow
        )
        let content = NSView()
        let stack = NSStackView(views: [iconView, label])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -16),
            stack.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        AppKitGlass.setContent(content, in: surface)

        contentView = surface
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        level = .statusBar
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func show() {
        orderFrontRegardless()
        let work = DispatchWorkItem { [weak self] in self?.close() }
        dismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    override func close() {
        dismissal?.cancel()
        dismissal = nil
        orderOut(nil)
        super.close()
    }

    private static func symbolSpec(for message: String) -> (name: String, color: NSColor) {
        if message.contains("已保存") || message.contains("已复制") {
            return (
                "checkmark.circle.fill",
                NSColor(srgbRed: 48 / 255, green: 209 / 255, blue: 88 / 255, alpha: 1)
            )
        }
        if message.contains("上限") || message.contains("没有") || message.contains("停")
            || message.contains("失败") || message.contains("请先") {
            return (
                "exclamationmark.circle.fill",
                NSColor(srgbRed: 255 / 255, green: 159 / 255, blue: 10 / 255, alpha: 1)
            )
        }
        return ("info.circle.fill", .controlAccentColor)
    }
}
