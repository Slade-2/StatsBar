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
    var showOverview = true
    var showCores = true
    var showTopProcesses = true
}

struct MemoryDetailSettings: Codable, Equatable {
    var showOverview = true
    var showBreakdown = true
    var showTopProcesses = true
}

struct DiskDetailSettings: Codable, Equatable {
    var showCapacity = true
    var showReadRate = true
    var showWriteRate = true
}

struct NetworkDetailSettings: Codable, Equatable {
    var showDownloadRate = true
    var showUploadRate = true
}

struct AppSettings: Codable, Equatable {
    var enabledMetrics = Set(MonitorMetric.allCases)
    var iconSpacing = 0.0
    var cpu = CPUDetailSettings()
    var memory = MemoryDetailSettings()
    var disk = DiskDetailSettings()
    var network = NetworkDetailSettings()

    var orderedEnabledMetrics: [MonitorMetric] {
        MonitorMetric.allCases.filter(enabledMetrics.contains)
    }

    func normalized() -> AppSettings {
        var result = self
        result.iconSpacing = min(max(result.iconSpacing, 0), 24)
        if result.enabledMetrics.isEmpty {
            result.enabledMetrics = [.cpu]
        }
        return result
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    @Published private(set) var settings: AppSettings

    private static let storageKey = "StatsBar.Settings"
    private static let schemaVersion = 1

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        guard let data = defaults.data(forKey: Self.storageKey),
              let snapshot = try? JSONDecoder().decode(PersistedSettings.self, from: data),
              snapshot.version == Self.schemaVersion else {
            settings = AppSettings()
            return
        }

        settings = snapshot.settings.normalized()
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
