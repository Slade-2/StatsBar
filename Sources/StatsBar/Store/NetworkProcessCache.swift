import Foundation

/// Persists the last per-process network snapshot (top entries only) so the
/// network popover can render a list immediately on reopen or after a cold
/// start, before the first live `nettop` diff arrives.
///
/// `save(_:)` and `flush()` are called from the main queue.
final class NetworkProcessCache {
    private static let storageKey = "StatsBar.NetworkProcessCache"
    private static let maximumEntries = 20
    private static let minimumInterval: TimeInterval = 2

    private struct Entry: Codable {
        let pid: pid_t
        let name: String
        let download: Double
        let upload: Double
    }

    private let defaults: UserDefaults
    private var lastSaveAt: TimeInterval = 0
    private var pendingData: Data?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [NetworkProcessUsage] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            return []
        }
        return entries.map {
            NetworkProcessUsage(
                pid: $0.pid,
                name: $0.name,
                downloadBytesPerSecond: max($0.download, 0),
                uploadBytesPerSecond: max($0.upload, 0)
            )
        }
    }

    func save(_ usages: [NetworkProcessUsage]) {
        let entries = usages
            .sorted {
                $0.downloadBytesPerSecond + $0.uploadBytesPerSecond
                    > $1.downloadBytesPerSecond + $1.uploadBytesPerSecond
            }
            .prefix(Self.maximumEntries)
            .map {
                Entry(
                    pid: $0.pid,
                    name: $0.name,
                    download: $0.downloadBytesPerSecond,
                    upload: $0.uploadBytesPerSecond
                )
            }

        guard let data = try? JSONEncoder().encode(entries) else { return }
        pendingData = data

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSaveAt >= Self.minimumInterval else { return }
        write(data, at: now)
    }

    /// Writes the newest buffered snapshot, e.g. when sampling stops.
    func flush() {
        guard let pendingData else { return }
        write(pendingData, at: ProcessInfo.processInfo.systemUptime)
    }

    private func write(_ data: Data, at timestamp: TimeInterval) {
        defaults.set(data, forKey: Self.storageKey)
        pendingData = nil
        lastSaveAt = timestamp
    }
}
