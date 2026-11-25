import AppKit
import Combine
import HotKey

@main
enum StatsBarApplication {
    static func main() {
        if PinnedTextWorker.runIfRequested() { return }
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let monitor = SystemMonitor()
    private let settingsStore = SettingsStore()
    private let mouseController = MouseController()
    private lazy var tokenUsageStore = TokenUsageStore(historyStore: monitor.historyStore)
    private var statusItemController: StatusItemController?
    private var settingsWindowController: SettingsWindowController?
    private var radialPanelController: RadialLauncherPanelController?
    private var radialHotKey: HotKey?
    private var appliedHotkey: HotkeyConfig?
    private let screenshotController = ScreenshotController()
    private var screenshotHotKey: HotKey?
    private var pinHotKey: HotKey?
    private var appliedPinHotkey: HotkeyConfig?
    private var appliedScreenshotHotkey: HotkeyConfig?
    private var recordingCancellable: AnyCancellable?
    private var settingsCancellable: AnyCancellable?
    private var tokenSettingsCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()
        settingsWindowController = SettingsWindowController(
            store: settingsStore,
            monitor: monitor,
            tokenUsage: tokenUsageStore,
            mouse: mouseController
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
            .removeDuplicates()
            .sink { [weak self] settings in
                MainActor.assumeIsolated {
                    self?.applyScreenshot(settings)
                    self?.applyRadialLauncher(settings.radialLauncher)
                    self?.mouseController.apply(settings.mouse)
                }
            }
        recordingCancellable = settingsStore.$isRecordingHotkey
            .removeDuplicates()
            .sink { [weak self] recording in
                MainActor.assumeIsolated {
                    self?.radialHotKey?.isPaused = recording
                    self?.screenshotHotKey?.isPaused = recording
                    self?.pinHotKey?.isPaused = recording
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

    func applicationDidBecomeActive(_ notification: Notification) {
        mouseController.refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        mouseController.stop()
        screenshotHotKey = nil
        pinHotKey = nil
        screenshotController.closeAll()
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
        radialHotKey = nil
        let hotKey = HotKey(
            carbonKeyCode: config.keyCode,
            carbonModifiers: config.carbonModifiers
        )
        hotKey.keyDownHandler = { [weak self] in
            MainActor.assumeIsolated {
                guard self?.settingsStore.isRecordingHotkey == false else { return }
                self?.radialPanelController?.show()
            }
        }
        hotKey.keyUpHandler = { [weak self] in
            MainActor.assumeIsolated {
                self?.radialPanelController?.dismissAndLaunch()
            }
        }
        radialHotKey = hotKey
        hotKey.isPaused = settingsStore.isRecordingHotkey
        appliedHotkey = config
    }

    private func applyScreenshot(_ settings: AppSettings) {
        screenshotController.configure(saveDirectory: settings.screenshot.saveDirectory, pinHotkey: settings.screenshot.pinHotkey.displayString)
        applyPinHotkey(settings)
        // Old v6 configs may already use ⌥⌘A for the launcher. Preserve that
        // binding and suppress the new one until the user chooses a distinct key.
        let conflicts = settings.radialLauncher.enabled
            && settings.screenshot.hotkey.matches(settings.radialLauncher.hotkey)
        guard settings.screenshot.enabled,
              settings.screenshot.hotkey.rejectionMessage == nil,
              !conflicts else {
            screenshotHotKey = nil
            appliedScreenshotHotkey = nil
            screenshotController.cancelCapture()
            return
        }
        let config = settings.screenshot.hotkey
        guard appliedScreenshotHotkey != config else { return }
        screenshotHotKey = nil
        let hotKey = HotKey(carbonKeyCode: config.keyCode, carbonModifiers: config.carbonModifiers)
        hotKey.keyDownHandler = { [weak self] in
            MainActor.assumeIsolated {
                guard self?.settingsStore.isRecordingHotkey == false else { return }
                self?.radialPanelController?.hide()
                self?.screenshotController.trigger()
            }
        }
        hotKey.isPaused = settingsStore.isRecordingHotkey
        screenshotHotKey = hotKey
        appliedScreenshotHotkey = config
    }

    private func applyPinHotkey(_ settings: AppSettings) {
        let config = settings.screenshot.pinHotkey
        guard settings.screenshot.enabled, config.rejectionMessage == nil,
              !config.matches(settings.screenshot.hotkey), !config.matches(settings.radialLauncher.hotkey) else {
            pinHotKey = nil; appliedPinHotkey = nil; return
        }
        guard appliedPinHotkey != config else { return }
        pinHotKey = nil
        let hotKey = HotKey(carbonKeyCode: config.keyCode, carbonModifiers: config.carbonModifiers)
        hotKey.keyDownHandler = { [weak self] in
            MainActor.assumeIsolated {
                guard self?.settingsStore.isRecordingHotkey == false else { return }
                self?.radialPanelController?.hide()
                self?.screenshotController.pin()
            }
        }
        hotKey.isPaused = settingsStore.isRecordingHotkey
        pinHotKey = hotKey; appliedPinHotkey = config
    }

}
