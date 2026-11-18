import Foundation

enum UsageAlertEvaluator {
    struct State: Equatable {
        let isAlerting: Bool
        let isQuotaAlerting: Bool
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
        guard isEnabled else {
            return State(isAlerting: false, isQuotaAlerting: false)
        }

        let quotaLimit = Double(quotaThreshold) + (wasQuotaAlerting ? 2 : 0)
        let isQuotaAlerting = remainingQuotaPercent.map { $0 < quotaLimit } ?? false
        let previousTotals = (-7 ... -1).compactMap { dailyTotals[$0] }
        let isUsageAlerting: Bool
        if previousTotals.count >= 3 {
            // Cross-multiply to compare the mean without rounding or Int64 overflow.
            let previousTotal = previousTotals.reduce(Decimal.zero) { $0 + Decimal($1) }
            let todayTotal = Decimal(dailyTotals[0, default: 0])
            isUsageAlerting = todayTotal * Decimal(previousTotals.count) > previousTotal * 2
        } else {
            isUsageAlerting = false
        }

        return State(isAlerting: isQuotaAlerting || isUsageAlerting, isQuotaAlerting: isQuotaAlerting)
    }
}
