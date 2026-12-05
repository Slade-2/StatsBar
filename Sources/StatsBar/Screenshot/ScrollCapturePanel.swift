import AppKit

@MainActor
final class ScrollCapturePanel {
    var onAction: ((ScrollCaptureSession.Action) -> Void)?
    var onCancel: (() -> Void)?
    private let border: NSPanel
    private let previewWindow: NSPanel
    private let menu: NSPanel
    private let preview = ScrollCapturePreview()
    private let selection: CGRect
    private let visible: CGRect
    private let statusDot = NSView()
    private let resolution = NSTextField(labelWithString: "正在捕获首帧…")
    private var notifiedAutomaticStop = false
    private var notifiedLimit = false
    private var outputButtons: [ScreenshotToolbarButton] = []
    private var localMonitor: Any?
    private var globalMonitor: Any?

    init(rect: CGRect, screen: NSScreen) {
        selection = rect
        visible = screen.visibleFrame
        border = NSPanel(
            contentRect: rect.insetBy(dx: -2, dy: -2),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        border.title = "长截图选区"
        let outline = NSView(frame: CGRect(origin: .zero, size: border.frame.size))
        outline.wantsLayer = true
        outline.layer?.borderWidth = 2
        outline.layer?.borderColor = NSColor.controlAccentColor.cgColor
        outline.layer?.cornerRadius = 3
        outline.layer?.cornerCurve = .continuous
        border.contentView = outline
        border.ignoresMouseEvents = true

        previewWindow = NSPanel(
            contentRect: Self.previewFrame(rect: rect, visible: visible),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        previewWindow.title = "长截图预览"
        previewWindow.ignoresMouseEvents = true
        preview.setAccessibilityLabel("长截图整张画布预览与当前区域")
        previewWindow.contentView = preview

        menu = NSPanel(
            contentRect: Self.menuFrame(rect: rect, visible: visible),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        menu.title = "长截图菜单"
        let content = ScreenshotMenuView(
            frame: CGRect(origin: .zero, size: menu.frame.size),
            cornerRadius: nil,
            interactive: true
        )
        menu.contentView = content

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        content.contentContainer.addSubview(row)

        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.layer?.backgroundColor = NSColor(srgbRed: 48 / 255, green: 209 / 255, blue: 88 / 255, alpha: 1).cgColor
        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.widthAnchor.constraint(equalToConstant: 7).isActive = true
        statusDot.heightAnchor.constraint(equalToConstant: 7).isActive = true
        row.addArrangedSubview(statusDot)

        resolution.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        resolution.textColor = .labelColor
        resolution.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(resolution)

        let separator = NSView()
        separator.wantsLayer = true
        separator.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.widthAnchor.constraint(equalToConstant: 1).isActive = true
        separator.heightAnchor.constraint(equalToConstant: 20).isActive = true
        row.addArrangedSubview(separator)

        for (symbol, label, action, isPrimary) in [
            ("square.and.arrow.down", "保存到本地", #selector(save), false),
            ("pin", "钉图", #selector(pin), false),
            ("xmark", "取消（Esc）", #selector(cancel), false),
            ("checkmark", "完成并复制", #selector(copyImage), true)
        ] {
            let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: label)!
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium))
                ?? NSImage(systemSymbolName: symbol, accessibilityDescription: label)!
            let button = ScreenshotToolbarButton(image: icon, target: self, action: action)
            button.isBordered = false
            button.contentTintColor = .labelColor
            button.isPrimaryAction = isPrimary
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 32).isActive = true
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            row.addArrangedSubview(button)
            if action != #selector(cancel) {
                button.isEnabled = false
                outputButtons.append(button)
            }
        }

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: content.contentContainer.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: content.contentContainer.trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: content.contentContainer.centerYAnchor)
        ])

        for window in [border, previewWindow, menu] {
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = window === menu || window === previewWindow
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
    }

    static func previewFrame(rect: CGRect, visible: CGRect) -> CGRect {
        ScrollPreviewLayout(
            selection: rect,
            visible: visible,
            canvas: rect.size,
            minY: 0,
            frameTop: 0,
            frameHeight: Int(rect.height)
        ).window
    }

    static func menuFrame(rect: CGRect, visible: CGRect) -> CGRect {
        let size = CGSize(width: min(370, visible.width - 16), height: 44)
        let y: CGFloat
        let x: CGFloat
        if rect.minY - size.height - 8 >= visible.minY {
            y = rect.minY - size.height - 8; x = rect.maxX - size.width
        } else if rect.maxY + size.height + 8 <= visible.maxY {
            y = rect.maxY + 8; x = rect.maxX - size.width
        } else {
            y = visible.minY + 12; x = visible.maxX - size.width - 12
        }
        return ScreenshotWindowLayout.clamped(CGRect(x: x, y: y, width: size.width, height: size.height), to: visible)
    }

    func show() {
        border.orderFrontRegardless()
        previewWindow.orderFrontRegardless()
        menu.orderFrontRegardless()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.onCancel?(); return nil
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.onCancel?() }
        }
    }

    @discardableResult
    func update(_ update: ScrollCaptureSession.Update) -> String? {
        if let image = update.preview { preview.image = image }
        if update.width > 0, update.height > 0 {
            let layout = ScrollPreviewLayout(
                selection: selection,
                visible: visible,
                canvas: CGSize(width: update.width, height: update.height),
                minY: update.canvasMinY,
                frameTop: update.frameTop,
                frameHeight: update.frameHeight
            )
            previewWindow.setFrame(layout.window, display: false)
            preview.layout = layout
        }
        resolution.stringValue = update.height > 0 ? "\(update.width) × \(update.height) px" : "正在捕获首帧…"
        for button in outputButtons { button.isEnabled = update.height > 0 }
        switch update.status {
        case .limit where !notifiedLimit:
            notifiedLimit = true
            statusDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            return "已达 30000px 上限，可在菜单中结束长截图"
        case .automaticStopped where !notifiedAutomaticStop:
            notifiedAutomaticStop = true
            statusDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            return "自动滚动已停，可手动滚动继续，或在菜单中结束"
        default: return nil
        }
    }

    func close() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil; globalMonitor = nil
        preview.image = nil
        border.close(); previewWindow.close(); menu.close()
        onAction = nil; onCancel = nil
    }

    @objc private func save() { onAction?(.save) }
    @objc private func pin() { onAction?(.pin) }
    @objc private func copyImage() { onAction?(.copy) }
    @objc private func cancel() { onCancel?() }
}
