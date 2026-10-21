import AppKit

/// Short, non-activating feedback. Its one-shot dismissal exists only while visible.
@MainActor
final class ScreenshotHUD: NSPanel {
    private var dismissal: DispatchWorkItem?

    init(message: String, on screen: NSScreen) {
        let label = NSTextField(wrappingLabelWithString: message)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.alignment = .center
        let width = min(screen.visibleFrame.width - 40, max(220, min(600, label.intrinsicContentSize.width + 36)))
        let frame = CGRect(x: screen.visibleFrame.midX - width / 2, y: screen.visibleFrame.minY + 70, width: width, height: 64)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let root = NSVisualEffectView()
        root.material = .hudWindow; root.state = .active
        root.wantsLayer = true; root.layer?.cornerRadius = 10; root.layer?.masksToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            label.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])
        contentView = root
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        ignoresMouseEvents = true; isReleasedWhenClosed = false; animationBehavior = .none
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
        dismissal?.cancel(); dismissal = nil
        orderOut(nil); super.close()
    }
}
