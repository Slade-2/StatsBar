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

struct AppSettings: Codable, Equatable {
    var enabledMetrics = Set(MonitorMetric.allCases)
    var iconSpacing = 0.0
    var historyTimeRange = HistoryTimeRange.tenMinutes
    var cpu = CPUDetailSettings()
    var memory = MemoryDetailSettings()
    var disk = DiskDetailSettings()
    var network = NetworkDetailSettings()
    var radialLauncher = RadialLauncherSettings()
    var tokenUsageEnabled = true
    var showTokensStatusItem = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabledMetrics
        case iconSpacing
        case historyTimeRange
        case cpu
        case memory
        case disk
        case network
        case radialLauncher
        case tokenUsageEnabled
        case showTokensStatusItem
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
        historyTimeRange = try container.decodeIfPresent(
            HistoryTimeRange.self,
            forKey: .historyTimeRange
        ) ?? .tenMinutes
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
        tokenUsageEnabled = try container.decodeIfPresent(
            Bool.self,
            forKey: .tokenUsageEnabled
        ) ?? true
        showTokensStatusItem = try container.decodeIfPresent(
            Bool.self,
            forKey: .showTokensStatusItem
        ) ?? true
    }

    var orderedEnabledMetrics: [MonitorMetric] {
        MonitorMetric.allCases.filter(enabledMetrics.contains)
    }

    func normalized() -> AppSettings {
        var result = self
        result.iconSpacing = min(max(result.iconSpacing, 0), 24)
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

    private static let storageKey = "StatsBar.Settings"
    private static let schemaVersion = 6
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

    func updateCards<Card: DetailCard>(
        _ keyPath: WritableKeyPath<AppSettings, CardPreferences<Card>>,
        _ mutation: (inout CardPreferences<Card>) -> Void
    ) {
        update { settings in
            mutation(&settings[keyPath: keyPath])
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
