import Foundation

struct CPUCoreUsage: Identifiable {
    let id: Int
    let usage: Double
}

struct CPUUsage {
    let total: Double
    let user: Double
    let system: Double
    let cores: [CPUCoreUsage]
}

enum KernelMemoryPressureLevel {
    case normal
    case warning
    case critical
}

struct MemoryUsage {
    let totalBytes: UInt64
    let usedBytes: UInt64
    let activeBytes: UInt64
    let wiredBytes: UInt64
    let compressedBytes: UInt64
    let freeBytes: UInt64
    let inactiveBytes: UInt64
    let pressure: Double
    let kernelPressureLevel: KernelMemoryPressureLevel?

    var usage: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(usedBytes) / Double(totalBytes), 0), 1)
    }

    var availableBytes: UInt64 {
        freeBytes + inactiveBytes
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

struct GPUUsage {
    let usage: Double?
    let temperatureCelsius: Double?
    let frequencyMHz: Double?
}

struct ProcessUsage: Identifiable, Equatable {
    let pid: pid_t
    let name: String
    let cpuUsage: Double
    let memoryBytes: UInt64
    let diskReadBytesPerSecond: Double
    let diskWriteBytesPerSecond: Double

    var id: pid_t { pid }
}

struct SystemMetrics {
    var cpu: CPUUsage?
    var memory: MemoryUsage?
    var disk: DiskUsage?
    var network: NetworkUsage?
    var sensors: SensorUsage?
    var gpu: GPUUsage?
    var cpuPClusterFrequencyMHz: Double?
    var processes: [ProcessUsage] = []
    var sampledAt = Date()
}
