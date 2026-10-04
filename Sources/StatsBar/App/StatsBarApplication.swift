import AppKit
import Combine
import HotKey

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
    private var radialPanelController: RadialLauncherPanelController?
    private var radialHotKey: HotKey?
    private var settingsCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        settingsWindowController = SettingsWindowController(store: settingsStore)
        statusItemController = StatusItemController(
            monitor: monitor,
            settingsStore: settingsStore,
            openSettings: { [weak self] in
                self?.settingsWindowController?.present()
            }
        )
        radialPanelController = RadialLauncherPanelController(settingsStore: settingsStore)
        settingsCancellable = settingsStore.$settings
            .map(\.radialLauncher.enabled)
            .removeDuplicates()
            .sink { [weak self] enabled in
                MainActor.assumeIsolated {
                    self?.setRadialLauncherEnabled(enabled)
                }
            }
        monitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.setProcessSamplingEnabled(false)
        monitor.stop()
    }

    /// v1 uses a fixed Option-Tab hot key; pressed shows the ring, released launches.
    private func setRadialLauncherEnabled(_ enabled: Bool) {
        guard enabled else {
            radialHotKey = nil
            radialPanelController?.hide()
            return
        }
        guard radialHotKey == nil else { return }

        let hotKey = HotKey(key: .tab, modifiers: [.option])
        hotKey.keyDownHandler = { [weak self] in
            MainActor.assumeIsolated {
                self?.radialPanelController?.show()
            }
        }
        hotKey.keyUpHandler = { [weak self] in
            MainActor.assumeIsolated {
                self?.radialPanelController?.dismissAndLaunch()
            }
        }
        radialHotKey = hotKey
    }
}
