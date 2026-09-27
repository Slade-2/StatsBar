import Foundation

struct CPUCoreUsage: Identifiable {
    let id: Int
    let usage: Double
}

struct CPUUsage {
    let total: Double
    let cores: [CPUCoreUsage]
}

struct MemoryUsage {
    let totalBytes: UInt64
    let usedBytes: UInt64
    let activeBytes: UInt64
    let wiredBytes: UInt64
    let compressedBytes: UInt64
    let freeBytes: UInt64

    var usage: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }
}

struct DiskUsage {
    let totalBytes: UInt64
    let availableBytes: UInt64
    let readBytesPerSecond: Double
    let writtenBytesPerSecond: Double

    var usage: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(1 - Double(availableBytes) / Double(totalBytes), 0), 1)
    }
}

struct NetworkUsage {
    let downloadBytesPerSecond: Double
    let uploadBytesPerSecond: Double
}

struct BatteryUsage {
    let isPresent: Bool
    let percentage: Double
    let isCharging: Bool
    let isPluggedIn: Bool
    let health: String?
    let timeRemainingMinutes: Int?
    let powerWatts: Double?

    static let unavailable = BatteryUsage(
        isPresent: false,
        percentage: 0,
        isCharging: false,
        isPluggedIn: false,
        health: nil,
        timeRemainingMinutes: nil,
        powerWatts: nil
    )
}

struct SystemMetrics {
    var cpu: CPUUsage?
    var memory: MemoryUsage?
    var disk: DiskUsage?
    var network: NetworkUsage?
    var battery: BatteryUsage = .unavailable
    var sampledAt = Date()
}
