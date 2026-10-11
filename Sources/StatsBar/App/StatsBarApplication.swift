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
    private lazy var tokenUsageStore = TokenUsageStore(historyStore: monitor.historyStore)
    private var statusItemController: StatusItemController?
    private var settingsWindowController: SettingsWindowController?
    private var radialPanelController: RadialLauncherPanelController?
    private var radialHotKey: HotKey?
    private var appliedHotkey: HotkeyConfig?
    private var settingsCancellable: AnyCancellable?
    private var tokenSettingsCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()
        settingsWindowController = SettingsWindowController(
            store: settingsStore,
            monitor: monitor,
            tokenUsage: tokenUsageStore
        )
        statusItemController = StatusItemController(
            monitor: monitor,
            settingsStore: settingsStore,
            tokenUsage: tokenUsageStore,
            openSettings: { [weak self] in
                self?.settingsWindowController?.present()
            },
            openTokenUsageSettings: { [weak self] in
                self?.settingsWindowController?.present(tokenUsagePage: true)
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
        tokenUsageStore.applyEnabled(settingsStore.settings.tokenUsageEnabled)
        tokenSettingsCancellable = settingsStore.$settings
            .map(\.tokenUsageEnabled)
            .removeDuplicates()
            .sink { [weak self] enabled in
                MainActor.assumeIsolated {
                    self?.tokenUsageStore.applyEnabled(enabled)
                }
            }
        monitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.setProcessSamplingEnabled(false)
        monitor.setNetworkProcessSamplingEnabled(false)
        tokenUsageStore.stop()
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
