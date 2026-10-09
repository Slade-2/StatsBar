import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let store: SettingsStore
    private let monitor: SystemMonitor
    private var savedFrame: NSRect?

    private static let defaultContentSize = NSSize(width: 1160, height: 760)
    private static let minimumContentSize = NSSize(width: 760, height: 520)

    init(store: SettingsStore, monitor: SystemMonitor) {
        self.store = store
        self.monitor = monitor
        super.init(window: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present() {
        let window = self.window ?? makeWindow()
        let needsContent = window.contentViewController == nil
        if needsContent {
            window.contentViewController = makeHostingController()
        }
        showWindow(nil)
        if needsContent, let savedFrame {
            window.setFrame(savedFrame, display: true)
        }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// Drops the SwiftUI tree when the window closes so the dashboard's
    /// Charts views are released while the window is not in use.
    func windowWillClose(_ notification: Notification) {
        guard let window else { return }
        savedFrame = window.frame
        window.contentViewController = nil
    }

    private func makeHostingController() -> NSHostingController<SettingsView> {
        NSHostingController(rootView: SettingsView(store: store, monitor: monitor))
    }

    /// The window is created on first use so the dashboard's Charts views do
    /// not exist while the settings window has never been opened.
    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: makeHostingController())
        window.title = "StatsBar 设置"
        window.setContentSize(Self.defaultContentSize)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.minSize = Self.minimumContentSize
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        return window
    }
}
