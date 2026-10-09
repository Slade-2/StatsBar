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
    private var appliedHotkey: HotkeyConfig?
    private var settingsCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()
        settingsWindowController = SettingsWindowController(
            store: settingsStore,
            monitor: monitor
        )
        statusItemController = StatusItemController(
            monitor: monitor,
            settingsStore: settingsStore,
            openSettings: { [weak self] in
                self?.settingsWindowController?.present()
            }
        )
        radialPanelController = RadialLauncherPanelController(settingsStore: settingsStore)
        settingsCancellable = settingsStore.$settings
            .map(\.radialLauncher)
            .removeDuplicates()
            .sink { [weak self] radialLauncher in
                MainActor.assumeIsolated {
                    self?.applyRadialLauncher(radialLauncher)
                }
            }
        monitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.setProcessSamplingEnabled(false)
        monitor.setNetworkProcessSamplingEnabled(false)
        monitor.stop()
    }

    /// Pressed shows the ring, released launches the hovered entry.
    private func applyRadialLauncher(_ settings: RadialLauncherSettings) {
        guard settings.enabled else {
            radialHotKey = nil
            appliedHotkey = nil
            radialPanelController?.hide()
            return
        }
        guard appliedHotkey != settings.hotkey else { return }
        applyHotkey(settings.hotkey)
    }

    /// Swaps in a new HotKey instance; the old one unregisters itself on deinit.
    private func applyHotkey(_ config: HotkeyConfig) {
        let hotKey = HotKey(
            carbonKeyCode: config.keyCode,
            carbonModifiers: config.carbonModifiers
        )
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
        appliedHotkey = config
    }
}
