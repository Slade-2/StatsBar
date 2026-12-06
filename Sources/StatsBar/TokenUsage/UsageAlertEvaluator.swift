import Foundation

enum UsageAlertEvaluator {
    struct State: Equatable {
        let isAlerting: Bool
        let isQuotaAlerting: Bool
        let isUsageAlerting: Bool
        let sevenDayAverage: Int64?

        static let inactive = State(
            isAlerting: false,
            isQuotaAlerting: false,
            isUsageAlerting: false,
            sevenDayAverage: nil
        )
    }

    /// Daily totals are keyed by local calendar-day offset: 0 is today,
    /// -1 is yesterday. A missing key means no rows; a present zero counts.
    static func evaluate(
        remainingQuotaPercent: Double?,
        dailyTotals: [Int: Int64],
        quotaThreshold: Int,
        isEnabled: Bool,
        wasQuotaAlerting: Bool
    ) -> State {
        let previousTotals = (-7 ... -1).compactMap { dailyTotals[$0] }
        let previousTotal = previousTotals.reduce(Decimal.zero) { $0 + Decimal($1) }
        let sevenDayAverage: Int64?
        if previousTotals.count >= 3 {
            let avg = previousTotal / Decimal(previousTotals.count)
            sevenDayAverage = NSDecimalNumber(decimal: avg).int64Value
        } else {
            sevenDayAverage = nil
        }

        guard isEnabled else {
            return State(
                isAlerting: false,
                isQuotaAlerting: false,
                isUsageAlerting: false,
                sevenDayAverage: sevenDayAverage
            )
        }

        let quotaLimit = Double(quotaThreshold) + (wasQuotaAlerting ? 2 : 0)
        let isQuotaAlerting = remainingQuotaPercent.map { $0 < quotaLimit } ?? false
        let isUsageAlerting: Bool
        if previousTotals.count >= 3 {
            // Cross-multiply to compare the mean without rounding or Int64 overflow.
            let todayTotal = Decimal(dailyTotals[0, default: 0])
            isUsageAlerting = todayTotal * Decimal(previousTotals.count) > previousTotal * 2
        } else {
            isUsageAlerting = false
        }

        return State(
            isAlerting: isQuotaAlerting || isUsageAlerting,
            isQuotaAlerting: isQuotaAlerting,
            isUsageAlerting: isUsageAlerting,
            sevenDayAverage: sevenDayAverage
        )
    }
}
