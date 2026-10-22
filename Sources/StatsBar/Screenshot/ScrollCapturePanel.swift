import AppKit

@MainActor
final class ScrollCapturePanel {
    var onFinish: (() -> Void)?
    var onCancel: (() -> Void)?
    private let border: NSPanel
    private let panel: NSPanel
    private let preview = NSImageView()
    private let heightLabel = NSTextField(labelWithString: "正在捕获首帧…")
    private let status = NSTextField(wrappingLabelWithString: "正在向下滚动")
    private let finishButton = NSButton(title: "完成", target: nil, action: nil)
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private let scale: CGFloat

    init(rect: CGRect, screen: NSScreen) {
        scale = screen.backingScaleFactor
        border = NSPanel(contentRect: rect.insetBy(dx: -2, dy: -2), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let outline = NSView(frame: CGRect(origin: .zero, size: border.frame.size))
        outline.wantsLayer = true
        outline.layer?.borderWidth = 2
        outline.layer?.borderColor = NSColor.controlAccentColor.cgColor
        border.contentView = outline
        border.ignoresMouseEvents = true

        let size = CGSize(width: 218, height: 344)
        let visible = screen.visibleFrame
        let y: CGFloat
        if rect.minY - size.height - 8 >= visible.minY { y = rect.minY - size.height - 8 }
        else if rect.maxY + size.height + 8 <= visible.maxY { y = rect.maxY + 8 }
        else { y = visible.minY + 12 }
        let x = rect.height + size.height + 16 > visible.height ? visible.maxX - size.width - 12 : rect.maxX - size.width
        panel = NSPanel(contentRect: ScreenshotWindowLayout.clamped(CGRect(x: x, y: y, width: size.width, height: size.height), to: visible),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let content = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        content.material = .popover; content.state = .active
        content.wantsLayer = true; content.layer?.cornerRadius = 10; content.layer?.masksToBounds = true
        panel.contentView = content
        preview.frame = CGRect(x: 49, y: 94, width: 120, height: 240)
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.setAccessibilityLabel("长截图实时预览")
        content.addSubview(preview)
        heightLabel.frame = CGRect(x: 12, y: 72, width: 194, height: 18)
        heightLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        heightLabel.alignment = .center
        content.addSubview(heightLabel)
        status.frame = CGRect(x: 12, y: 38, width: 194, height: 32)
        status.font = .systemFont(ofSize: 11); status.alignment = .center
        content.addSubview(status)
        finishButton.target = self; finishButton.action = #selector(finish)
        finishButton.frame = CGRect(x: 112, y: 6, width: 94, height: 28)
        finishButton.bezelStyle = .rounded; finishButton.isEnabled = false
        content.addSubview(finishButton)
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancel))
        cancel.bezelStyle = .rounded; cancel.frame = CGRect(x: 12, y: 6, width: 94, height: 28)
        content.addSubview(cancel)
        for window in [border, panel] {
            window.level = .screenSaver
            window.isOpaque = false; window.backgroundColor = .clear
            window.hasShadow = window === panel
            window.hidesOnDeactivate = false; window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
    }

    func show() {
        border.orderFrontRegardless(); panel.orderFrontRegardless()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.onCancel?(); return nil
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.onCancel?() }
        }
    }

    func update(preview image: CGImage?, height: Int, paused: Bool) {
        if let image { preview.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height)) }
        heightLabel.stringValue = String(format: "%.0f pt · %d px", CGFloat(height) / scale, height)
        status.stringValue = paused ? "无法自动继续滚动，可完成或取消" : "正在向下滚动"
        finishButton.isEnabled = height > 0
    }

    func close() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil; globalMonitor = nil
        preview.image = nil
        border.close(); panel.close()
        onFinish = nil; onCancel = nil
    }

    @objc private func finish() { onFinish?() }
    @objc private func cancel() { onCancel?() }
}
