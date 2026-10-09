import SwiftUI

/// Memory pressure color band shared by the popover history card and the
/// dashboard cards. The 3pt hysteresis keeps the color from flickering while
/// the value hovers around a threshold.
enum MemoryPressureBand {
    case normal
    case warning
    case critical

    var color: Color {
        switch self {
        case .normal:
            return .green
        case .warning:
            return .orange
        case .critical:
            return .red
        }
    }

    mutating func update(
        pressure: Double,
        kernelLevel: KernelMemoryPressureLevel?
    ) {
        if let kernelLevel {
            switch kernelLevel {
            case .critical:
                self = .critical
                return
            case .warning:
                self = .warning
                return
            case .normal:
                break
            }
        }

        let percentage = pressure * 100
        switch self {
        case .critical:
            if percentage < 77 {
                self = percentage >= 60 ? .warning : .normal
            }
        case .warning:
            if percentage >= 80 {
                self = .critical
            } else if percentage < 57 {
                self = .normal
            }
        case .normal:
            if percentage >= 80 {
                self = .critical
            } else if percentage >= 60 {
                self = .warning
            }
        }
    }
}
