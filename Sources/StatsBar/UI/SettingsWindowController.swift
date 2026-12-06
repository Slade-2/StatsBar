import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let store: SettingsStore
    private let monitor: SystemMonitor
    private let tokenUsage: TokenUsageStore
    private let mouse: MouseController
    private let navigation = SettingsNavigationState()
    private var savedFrame: NSRect?

    private static let defaultContentSize = NSSize(width: 1160, height: 760)
    private static let minimumContentSize = NSSize(width: 920, height: 520)

    init(store: SettingsStore, monitor: SystemMonitor, tokenUsage: TokenUsageStore, mouse: MouseController) {
        self.store = store
        self.monitor = monitor
        self.tokenUsage = tokenUsage
        self.mouse = mouse
        super.init(window: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(section: SettingsSection? = nil) {
        if let section {
            navigation.selection = section
        }
        // The app itself is a menu bar accessory; while the settings window is
        // open it becomes a regular app so the Dock icon and ⌘Tab can bring the
        // window back when it is covered by other windows.
        _ = NSApp.setActivationPolicy(.regular)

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
        tokenUsage.refreshAntigravityQuotaIfStale()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        tokenUsage.refreshAntigravityQuotaIfStale()
    }

    /// Drops the SwiftUI tree when the window closes so the dashboard's
    /// Charts views are released while the window is not in use. The app drops
    /// the Dock icon again once the window is really gone.
    func windowWillClose(_ notification: Notification) {
        guard let window else { return }
        savedFrame = window.frame
        window.contentViewController = nil

        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.isVisible != true else { return }
            _ = NSApp.setActivationPolicy(.accessory)
        }
    }

    private func makeHostingController() -> NSHostingController<SettingsView> {
        NSHostingController(
            rootView: SettingsView(
                store: store,
                monitor: monitor,
                tokenUsage: tokenUsage,
                mouse: mouse,
                navigation: navigation
            )
        )
    }

    /// The window is created on first use so the dashboard's Charts views do
    /// not exist while the settings window has never been opened.
    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: makeHostingController())
        window.title = "StatsBar 设置"
        window.setContentSize(Self.defaultContentSize)
        window.styleMask = [
            .titled,
            .closable,
            .miniaturizable,
            .resizable,
            .fullSizeContentView
        ]
        // Unified, edge-to-edge chrome: no separate title bar band.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.minSize = Self.minimumContentSize
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        return window
    }
}
