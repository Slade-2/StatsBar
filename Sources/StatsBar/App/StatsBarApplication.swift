import AppKit

@main
enum StatsBarApplication {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        application.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let monitor = SystemMonitor()
    private let settingsStore = SettingsStore()
    private var statusItemController: StatusItemController?
    private var settingsWindowController: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        settingsWindowController = SettingsWindowController(store: settingsStore)
        statusItemController = StatusItemController(
            monitor: monitor,
            settingsStore: settingsStore,
            openSettings: { [weak self] in
                self?.settingsWindowController?.present()
            }
        )
        monitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.setProcessSamplingEnabled(false)
        monitor.stop()
    }
}
