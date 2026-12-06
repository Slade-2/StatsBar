import Combine
import Foundation

enum MonitorMetric: String, CaseIterable, Codable, Identifiable {
    case cpu
    case memory
    case disk
    case network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu:
            return "CPU"
        case .memory:
            return "内存"
        case .disk:
            return "硬盘"
        case .network:
            return "网络"
        }
    }

    var symbolName: String {
        switch self {
        case .cpu:
            return "cpu"
        case .memory:
            return "memorychip"
        case .disk:
            return "internaldrive"
        case .network:
            return "network"
        }
    }
}

struct CPUDetailSettings: Codable, Equatable {
    var cards = CardPreferences<CPUDetailCard>()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case cards
        case showOverview
        case showCores
        case showTopProcesses
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let cards = try? container.decode(CardPreferences<CPUDetailCard>.self, forKey: .cards) {
            self.cards = cards
        } else {
            var cards = CardPreferences<CPUDetailCard>()
            let showOverview = try container.decodeIfPresent(
                Bool.self,
                forKey: .showOverview
            ) ?? true
            let showCores = try container.decodeIfPresent(
                Bool.self,
                forKey: .showCores
            ) ?? true
            let showTopProcesses = try container.decodeIfPresent(
                Bool.self,
                forKey: .showTopProcesses
            ) ?? true
            cards.setVisible(showOverview, for: .cpuHistory)
            cards.setVisible(showOverview, for: .gpuHistory)
            cards.setVisible(showCores, for: .cores)
            cards.setVisible(showTopProcesses, for: .topProcesses)
            self.cards = cards
        }
        self.cards.normalize()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cards, forKey: .cards)
    }
}

struct MemoryDetailSettings: Codable, Equatable {
    var cards = CardPreferences<MemoryDetailCard>()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case cards
        case showOverview
        case showBreakdown
        case showTopProcesses
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let cards = try? container.decode(
            CardPreferences<MemoryDetailCard>.self,
            forKey: .cards
        ) {
            self.cards = cards
        } else {
            var cards = CardPreferences<MemoryDetailCard>()
            let showOverview = try container.decodeIfPresent(
                Bool.self,
                forKey: .showOverview
            ) ?? true
            let showBreakdown = try container.decodeIfPresent(
                Bool.self,
                forKey: .showBreakdown
            ) ?? true
            let showTopProcesses = try container.decodeIfPresent(
                Bool.self,
                forKey: .showTopProcesses
            ) ?? true
            cards.setVisible(showOverview, for: .history)
            cards.setVisible(showBreakdown, for: .breakdown)
            cards.setVisible(showTopProcesses, for: .topProcesses)
            self.cards = cards
        }
        self.cards.normalize()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cards, forKey: .cards)
    }
}

struct DiskDetailSettings: Codable, Equatable {
    var cards = CardPreferences<DiskDetailCard>()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case cards
        case showOverview
        case showCapacity
        case showReadRate
        case showWriteRate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let cards = try? container.decode(CardPreferences<DiskDetailCard>.self, forKey: .cards) {
            self.cards = cards
        } else {
            var cards = CardPreferences<DiskDetailCard>()
            let historyVisible: Bool
            if let showOverview = try container.decodeIfPresent(
                Bool.self,
                forKey: .showOverview
            ) {
                historyVisible = showOverview
            } else {
                let showCapacity = try container.decodeIfPresent(
                    Bool.self,
                    forKey: .showCapacity
                ) ?? true
                let showReadRate = try container.decodeIfPresent(
                    Bool.self,
                    forKey: .showReadRate
                ) ?? true
                let showWriteRate = try container.decodeIfPresent(
                    Bool.self,
                    forKey: .showWriteRate
                ) ?? true
                historyVisible = showCapacity || showReadRate || showWriteRate
            }
            cards.setVisible(historyVisible, for: .history)
            self.cards = cards
        }
        self.cards.normalize()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cards, forKey: .cards)
    }
}

struct NetworkDetailSettings: Codable, Equatable {
    var cards = CardPreferences<NetworkDetailCard>()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case cards
        case showOverview
        case showDownloadRate
        case showUploadRate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let cards = try? container.decode(
            CardPreferences<NetworkDetailCard>.self,
            forKey: .cards
        ) {
            self.cards = cards
        } else {
            var cards = CardPreferences<NetworkDetailCard>()
            let historyVisible: Bool
            if let showOverview = try container.decodeIfPresent(
                Bool.self,
                forKey: .showOverview
            ) {
                historyVisible = showOverview
            } else {
                let showDownloadRate = try container.decodeIfPresent(
                    Bool.self,
                    forKey: .showDownloadRate
                ) ?? true
                let showUploadRate = try container.decodeIfPresent(
                    Bool.self,
                    forKey: .showUploadRate
                ) ?? true
                historyVisible = showDownloadRate || showUploadRate
            }
            cards.setVisible(historyVisible, for: .history)
            self.cards = cards
        }
        self.cards.normalize()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cards, forKey: .cards)
    }
}

struct ScreenshotSettings: Codable, Equatable {
    var enabled = true
    var hotkey = HotkeyConfig.screenshotDefault
    var pinHotkey = HotkeyConfig.pinDefault
    var saveDirectory = "~/Pictures"

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled
        case hotkey
        case pinHotkey
        case saveDirectory
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        hotkey = try container.decodeIfPresent(HotkeyConfig.self, forKey: .hotkey) ?? .screenshotDefault
        pinHotkey = try container.decodeIfPresent(HotkeyConfig.self, forKey: .pinHotkey) ?? .pinDefault
        saveDirectory = try container.decodeIfPresent(String.self, forKey: .saveDirectory) ?? "~/Pictures"
    }
}

struct AppSettings: Codable, Equatable {
    static let tokenUsageQuotaAlertThresholdRange = 5...50
    static let defaultTokenUsageQuotaAlertThreshold = 20

    var enabledMetrics = Set(MonitorMetric.allCases)
    var iconSpacing = 0.0
    var cpu = CPUDetailSettings()
    var memory = MemoryDetailSettings()
    var disk = DiskDetailSettings()
    var network = NetworkDetailSettings()
    var radialLauncher = RadialLauncherSettings()
    var screenshot = ScreenshotSettings()
    var mouse = MouseSettings()
    var tokenUsageEnabled = true
    var antigravityUsageEnabled = true
    var showTokensStatusItem = true
    var tokenUsageAlertsEnabled = true
    var tokenUsageQuotaAlertThreshold = Self.defaultTokenUsageQuotaAlertThreshold

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabledMetrics
        case iconSpacing
        case cpu
        case memory
        case disk
        case network
        case radialLauncher
        case screenshot
        case mouse
        case tokenUsageEnabled
        case antigravityUsageEnabled
        case showTokensStatusItem
        case tokenUsageAlertsEnabled
        case tokenUsageQuotaAlertThreshold
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabledMetrics = try container.decodeIfPresent(
            Set<MonitorMetric>.self,
            forKey: .enabledMetrics
        ) ?? Set(MonitorMetric.allCases)
        iconSpacing = try container.decodeIfPresent(
            Double.self,
            forKey: .iconSpacing
        ) ?? 0
        cpu = try container.decodeIfPresent(
            CPUDetailSettings.self,
            forKey: .cpu
        ) ?? CPUDetailSettings()
        memory = try container.decodeIfPresent(
            MemoryDetailSettings.self,
            forKey: .memory
        ) ?? MemoryDetailSettings()
        disk = try container.decodeIfPresent(
            DiskDetailSettings.self,
            forKey: .disk
        ) ?? DiskDetailSettings()
        network = try container.decodeIfPresent(
            NetworkDetailSettings.self,
            forKey: .network
        ) ?? NetworkDetailSettings()
        radialLauncher = try container.decodeIfPresent(
            RadialLauncherSettings.self,
            forKey: .radialLauncher
        ) ?? RadialLauncherSettings()
        screenshot = try container.decodeIfPresent(
            ScreenshotSettings.self,
            forKey: .screenshot
        ) ?? ScreenshotSettings()
        mouse = try container.decodeIfPresent(MouseSettings.self, forKey: .mouse) ?? MouseSettings()
        tokenUsageEnabled = try container.decodeIfPresent(
            Bool.self,
            forKey: .tokenUsageEnabled
        ) ?? true
        antigravityUsageEnabled = try container.decodeIfPresent(
            Bool.self,
            forKey: .antigravityUsageEnabled
        ) ?? true
        showTokensStatusItem = try container.decodeIfPresent(
            Bool.self,
            forKey: .showTokensStatusItem
        ) ?? true
        tokenUsageAlertsEnabled = try container.decodeIfPresent(
            Bool.self,
            forKey: .tokenUsageAlertsEnabled
        ) ?? true
        tokenUsageQuotaAlertThreshold = try container.decodeIfPresent(
            Int.self,
            forKey: .tokenUsageQuotaAlertThreshold
        ) ?? Self.defaultTokenUsageQuotaAlertThreshold
    }

    var orderedEnabledMetrics: [MonitorMetric] {
        MonitorMetric.allCases.filter(enabledMetrics.contains)
    }

    func normalized() -> AppSettings {
        var result = self
        result.iconSpacing = min(max(result.iconSpacing, 0), 24)
        let thresholdRange = Self.tokenUsageQuotaAlertThresholdRange
        result.tokenUsageQuotaAlertThreshold = min(
            max(result.tokenUsageQuotaAlertThreshold, thresholdRange.lowerBound),
            thresholdRange.upperBound
        )
        if result.enabledMetrics.isEmpty {
            result.enabledMetrics = [.cpu]
        }
        result.cpu.cards.normalize()
        result.memory.cards.normalize()
        result.disk.cards.normalize()
        result.network.cards.normalize()
        result.radialLauncher.pinnedItems = Array(
            result.radialLauncher.pinnedItems.prefix(RadialLauncherSettings.maxItemCount)
        )
        return result
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    @Published private(set) var settings: AppSettings
    // Transient recorder state: pause Carbon shortcuts so recording them produces key events.
    @Published var isRecordingHotkey = false

    private static let storageKey = "StatsBar.Settings"
    private static let schemaVersion = 11
    private static let legacyHistoryRangeKeys = [
        "history.range.cpu",
        "history.range.mem",
        "history.range.disk",
        "history.range.net"
    ]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for key in Self.legacyHistoryRangeKeys {
            defaults.removeObject(forKey: key)
        }

        guard let data = defaults.data(forKey: Self.storageKey),
              let snapshot = try? JSONDecoder().decode(PersistedSettings.self, from: data),
              snapshot.version <= Self.schemaVersion else {
            settings = AppSettings()
            return
        }

        settings = snapshot.settings.normalized()
        if snapshot.version < Self.schemaVersion {
            persist()
        }
    }

    func update(_ mutation: (inout AppSettings) -> Void) {
        var next = settings
        mutation(&next)
        next = next.normalized()

        guard next != settings else { return }
        settings = next
        persist()
    }

    func setMetric(_ metric: MonitorMetric, enabled: Bool) {
        update { settings in
            if enabled {
                settings.enabledMetrics.insert(metric)
            } else if settings.enabledMetrics.count > 1 {
                settings.enabledMetrics.remove(metric)
            }
        }
    }

    var screenshotHotkeyIssue: String? {
        if let message = settings.screenshot.hotkey.rejectionMessage { return message }
        if settings.radialLauncher.enabled,
           settings.screenshot.hotkey.matches(settings.radialLauncher.hotkey) {
            return "与径向菜单快捷键冲突，截图快捷键未生效，请重新录制。"
        }
        return nil
    }

    var pinHotkeyIssue: String? {
        let key = settings.screenshot.pinHotkey
        if let error = key.rejectionMessage { return error }
        if key.matches(settings.screenshot.hotkey) || key.matches(settings.radialLauncher.hotkey) {
            return "钉图快捷键与截图或径向菜单重复，未生效，请重新录制。"
        }
        return nil
    }

    func setPinHotkey(_ config: HotkeyConfig) -> String? {
        if let error = config.rejectionMessage { return error }
        guard !config.matches(settings.screenshot.hotkey), !config.matches(settings.radialLauncher.hotkey) else {
            return "与截图或径向菜单快捷键冲突，未保存，请换一个组合。"
        }
        update { $0.screenshot.pinHotkey = config }
        return nil
    }

    func setScreenshotHotkey(_ config: HotkeyConfig) -> String? {
        if let message = config.rejectionMessage { return message }
        guard !config.matches(settings.radialLauncher.hotkey) else {
            return "与径向菜单快捷键冲突，未保存，请换一个组合。"
        }
        guard !config.matches(settings.screenshot.pinHotkey) else { return "与钉图快捷键冲突，未保存，请换一个组合。" }
        update { $0.screenshot.hotkey = config }
        return nil
    }

    func setRadialHotkey(_ config: HotkeyConfig) -> String? {
        if let message = config.rejectionMessage { return message }
        guard !config.matches(settings.screenshot.hotkey) else {
            return "与截图快捷键冲突，未保存，请换一个组合。"
        }
        guard !config.matches(settings.screenshot.pinHotkey) else { return "与钉图快捷键冲突，未保存，请换一个组合。" }
        update { $0.radialLauncher.hotkey = config }
        return nil
    }

    func updateCards<Card: DetailCard>(
        _ keyPath: WritableKeyPath<AppSettings, CardPreferences<Card>>,
        _ mutation: (inout CardPreferences<Card>) -> Void
    ) {
        update { settings in
            mutation(&settings[keyPath: keyPath])
        }
    }

    func resetCards<Card: DetailCard>(
        _ keyPath: WritableKeyPath<AppSettings, CardPreferences<Card>>
    ) {
        update { settings in
            settings[keyPath: keyPath] = CardPreferences<Card>()
        }
    }

    /// Resets only status-bar monitoring metrics, spacing, and hardware popover
    /// card layouts without touching launcher, screenshot, tokens, or mouse settings.
    func resetHardwareMonitor() {
        update { settings in
            let defaults = AppSettings()
            settings.enabledMetrics = defaults.enabledMetrics
            settings.iconSpacing = defaults.iconSpacing
            settings.cpu = defaults.cpu
            settings.memory = defaults.memory
            settings.disk = defaults.disk
            settings.network = defaults.network
        }
    }

    func reset() {
        settings = AppSettings()
        persist()
    }

    private func persist() {
        let snapshot = PersistedSettings(
            version: Self.schemaVersion,
            settings: settings
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

private struct PersistedSettings: Codable {
    let version: Int
    let settings: AppSettings
}
