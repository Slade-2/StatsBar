import Foundation

enum ByteFormatting {
    static func bytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory)
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        let value = max(bytesPerSecond, 0)
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var scaledValue = value
        var unitIndex = 0

        while scaledValue >= 1_000, unitIndex < units.count - 1 {
            scaledValue /= 1_000
            unitIndex += 1
        }

        let precision = scaledValue >= 100 ? 0 : (scaledValue >= 10 ? 1 : 2)
        return String(format: "%.\(precision)f %@", scaledValue, units[unitIndex])
    }

    static func statusRate(_ bytesPerSecond: Double) -> String {
        let units = ["K", "M", "G", "T", "P"]
        var value = max(bytesPerSecond, 0) / 1_000
        var unitIndex = 0

        while value >= 1_000, unitIndex < units.count - 1 {
            value /= 1_000
            unitIndex += 1
        }

        return String(
            format: "%.1f %@/s",
            locale: Locale(identifier: "en_US_POSIX"),
            value,
            units[unitIndex]
        )
    }

    static func compactStatusRate(_ bytesPerSecond: Double) -> String {
        let units = ["K", "M", "G", "T", "P"]
        var value = max(bytesPerSecond, 0) / 1_000
        var unitIndex = 0

        while value >= 1_000, unitIndex < units.count - 1 {
            value /= 1_000
            unitIndex += 1
        }

        return String(
            format: "%.1f%@",
            locale: Locale(identifier: "en_US_POSIX"),
            value,
            units[unitIndex]
        )
    }

    static func percentage(_ value: Double) -> String {
        String(
            format: "%.0f%%",
            locale: Locale(identifier: "en_US_POSIX"),
            min(max(value, 0), 1) * 100
        )
    }

    static func percentageDecimal(_ value: Double) -> String {
        String(
            format: "%.1f%%",
            locale: Locale(identifier: "en_US_POSIX"),
            min(max(value, 0), 1) * 100
        )
    }

    static func gigabytes(_ bytes: UInt64) -> String {
        String(
            format: "%.2f GB",
            locale: Locale(identifier: "en_US_POSIX"),
            Double(bytes) / 1_073_741_824
        )
    }

    static func processPercentage(_ value: Double) -> String {
        String(
            format: "%.1f%%",
            locale: Locale(identifier: "en_US_POSIX"),
            max(value, 0) * 100
        )
    }

    static func temperature(_ celsius: Double?) -> String {
        guard let celsius, celsius.isFinite else { return "--" }
        return "\(Int(celsius.rounded()))°"
    }

    static func frequency(_ megahertz: Double?) -> String {
        guard let megahertz, megahertz.isFinite, megahertz > 0 else {
            return "--"
        }
        return String(
            format: "%.2fGHz",
            locale: Locale(identifier: "en_US_POSIX"),
            megahertz / 1_000
        )
    }
}
