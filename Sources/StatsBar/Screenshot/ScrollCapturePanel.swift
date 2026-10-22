import AppKit

@MainActor
final class ScrollCapturePanel {
    var onAction: ((ScrollCaptureSession.Action) -> Void)?
    var onCancel: (() -> Void)?
    private let border: NSPanel
    private let previewWindow: NSPanel
    private let menu: NSPanel
    private let preview = NSImageView()
    private let resolution = NSTextField(labelWithString: "正在捕获首帧…")
    private let status = NSTextField(labelWithString: "自动滚动中")
    private var outputButtons: [NSButton] = []
    private var localMonitor: Any?
    private var globalMonitor: Any?

    init(rect: CGRect, screen: NSScreen) {
        let visible = screen.visibleFrame
        border = NSPanel(contentRect: rect.insetBy(dx: -2, dy: -2), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        border.title = "长截图选区"
        let outline = NSView(frame: CGRect(origin: .zero, size: border.frame.size))
        outline.wantsLayer = true
        outline.layer?.borderWidth = 2
        outline.layer?.borderColor = NSColor.controlAccentColor.cgColor
        border.contentView = outline
        border.ignoresMouseEvents = true

        previewWindow = NSPanel(contentRect: Self.previewFrame(rect: rect, visible: visible),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        previewWindow.title = "长截图预览"
        previewWindow.ignoresMouseEvents = true
        let previewContent = NSView(frame: CGRect(origin: .zero, size: previewWindow.frame.size))
        previewContent.wantsLayer = true
        previewContent.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        previewContent.layer?.borderWidth = 1
        previewContent.layer?.borderColor = NSColor.controlAccentColor.cgColor
        preview.frame = previewContent.bounds.insetBy(dx: 4, dy: 4)
        preview.autoresizingMask = [.width, .height]
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.imageAlignment = .alignTop
        preview.setAccessibilityLabel("长截图整张画布预览")
        previewContent.addSubview(preview)
        previewWindow.contentView = previewContent

        menu = NSPanel(contentRect: Self.menuFrame(rect: rect, visible: visible),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        menu.title = "长截图菜单"
        let content = NSVisualEffectView(frame: CGRect(origin: .zero, size: menu.frame.size))
        content.material = .popover; content.state = .active
        content.wantsLayer = true; content.layer?.cornerRadius = 10; content.layer?.masksToBounds = true
        menu.contentView = content
        let row = NSStackView()
        row.orientation = .horizontal; row.spacing = 6
        row.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(row)
        resolution.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        resolution.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(resolution)
        for (symbol, label, action) in [
            ("square.and.arrow.down", "保存到本地", #selector(save)),
            ("pin", "钉图", #selector(pin)),
            ("checkmark", "完成并复制", #selector(copyImage)),
            ("xmark", "取消（Esc）", #selector(cancel))
        ] {
            let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: self, action: action)
            button.isBordered = false; button.toolTip = label; button.setAccessibilityLabel(label)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: 30).isActive = true
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
            row.addArrangedSubview(button)
            if action != #selector(cancel) { button.isEnabled = false; outputButtons.append(button) }
        }
        status.font = .systemFont(ofSize: 11)
        status.lineBreakMode = .byTruncatingTail
        status.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(status)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: content.topAnchor, constant: 7),
            row.heightAnchor.constraint(equalToConstant: 30),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            status.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8)
        ])
        for window in [border, previewWindow, menu] {
            window.level = .screenSaver
            window.isOpaque = false; window.backgroundColor = .clear
            window.hasShadow = window === menu
            window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
    }

    static func previewFrame(rect: CGRect, visible: CGRect) -> CGRect {
        let width: CGFloat = min(160, visible.width)
        let height = min(rect.height, visible.height)
        let x: CGFloat
        if rect.maxX + 8 + width <= visible.maxX { x = rect.maxX + 8 }
        else if rect.minX - 8 - width >= visible.minX { x = rect.minX - 8 - width }
        else { x = rect.maxX - width }
        return ScreenshotWindowLayout.clamped(CGRect(x: x, y: rect.maxY - height, width: width, height: height), to: visible)
    }

    static func menuFrame(rect: CGRect, visible: CGRect) -> CGRect {
        let size = CGSize(width: min(440, visible.width - 16), height: 68)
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
        border.orderFrontRegardless(); previewWindow.orderFrontRegardless(); menu.orderFrontRegardless()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.onCancel?(); return nil
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.onCancel?() }
        }
    }

    func update(_ update: ScrollCaptureSession.Update) {
        if let image = update.preview { preview.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height)) }
        resolution.stringValue = update.height > 0 ? "\(update.width) × \(update.height) px" : "正在捕获首帧…"
        status.stringValue = update.status.message
        status.toolTip = update.status.message
        for button in outputButtons { button.isEnabled = update.height > 0 }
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
