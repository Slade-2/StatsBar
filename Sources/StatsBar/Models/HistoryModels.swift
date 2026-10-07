import Foundation

enum HistoryMetric: String, CaseIterable {
    case cpu
    case gpu
    case memoryPressure
    case diskRead
    case diskWrite
    case networkDown
    case networkUp

    var columnName: String {
        switch self {
        case .cpu:
            return "cpu"
        case .gpu:
            return "gpu"
        case .memoryPressure:
            return "mem_pressure"
        case .diskRead:
            return "disk_read"
        case .diskWrite:
            return "disk_write"
        case .networkDown:
            return "net_down"
        case .networkUp:
            return "net_up"
        }
    }
}

enum HistoryTimeRange: String, CaseIterable, Codable, Identifiable {
    case tenMinutes
    case oneHour
    case sixHours
    case twentyFourHours

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tenMinutes:
            return "10分钟"
        case .oneHour:
            return "1小时"
        case .sixHours:
            return "6小时"
        case .twentyFourHours:
            return "24小时"
        }
    }

    var seconds: TimeInterval {
        switch self {
        case .tenMinutes:
            return 10 * 60
        case .oneHour:
            return 60 * 60
        case .sixHours:
            return 6 * 60 * 60
        case .twentyFourHours:
            return 24 * 60 * 60
        }
    }

    func startDate(from date: Date) -> Date {
        date.addingTimeInterval(-seconds)
    }
}
