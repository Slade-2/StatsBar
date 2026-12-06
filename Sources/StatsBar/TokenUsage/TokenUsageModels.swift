import Foundation

/// Provider bucket used across the Tokens feature. Grouping follows the spec:
/// `model_provider` wins ("antigravity" / "deepseek" / "openai"), then the
/// model-name prefix fallback (deepseek* / gpt* / o* / codex*), everything
/// else lands in "other" and stays visible as its own row (counted into every
/// total).
enum TokenProviderGroup: String, CaseIterable, Codable, Identifiable {
    case deepseek
    case gpt
    case antigravity
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepseek:
            return "DeepSeek"
        case .gpt:
            return "ChatGPT"
        case .antigravity:
            return "Antigravity"
        case .other:
            return "其他"
        }
    }

    init(provider: String?, model: String?) {
        let providerText = (provider ?? "").lowercased()
        if providerText.contains("antigravity") {
            self = .antigravity
            return
        }
        if providerText.contains("deepseek") {
            self = .deepseek
            return
        }
        if providerText.contains("openai") {
            self = .gpt
            return
        }

        let modelText = (model ?? "").lowercased()
        if modelText.hasPrefix("deepseek") {
            self = .deepseek
        } else if modelText.hasPrefix("gpt")
            || modelText.hasPrefix("o")
            || modelText.hasPrefix("codex") {
            self = .gpt
        } else {
            self = .other
        }
    }
}

/// Cumulative usage exactly as written to a `token_count` line. Writers differ
/// in whether `input` includes `cached` — both conventions exist in real logs
/// and are told apart from the `total` identity when a delta is computed.
struct TokenUsageVector: Equatable {
    var input = 0
    var cached = 0
    var output = 0
    var reasoning = 0
    var total = 0

    static let zero = TokenUsageVector()

    var hasAnyValue: Bool {
        input != 0 || cached != 0 || output != 0 || reasoning != 0 || total != 0
    }
}

/// Stored form (daily table, UI, pricing): `input` is disjoint from `cached`
/// and `output` contains `reasoning`, mirroring the tokscale accounting so
/// that `input + cached + output == total` and nothing is double counted.
struct TokenUsageCounts: Equatable {
    var input = 0
    var cached = 0
    var output = 0
    var reasoning = 0
    var total = 0

    static let zero = TokenUsageCounts()

    var isEmpty: Bool {
        input == 0 && cached == 0 && output == 0 && reasoning == 0 && total == 0
    }

    /// Fraction of total input tokens served from prompt cache (`cached / (input + cached)`).
    var cacheHitRate: Double? {
        let totalInput = input + cached
        guard totalInput > 0 else { return nil }
        return Double(cached) / Double(totalInput)
    }

    static func + (lhs: TokenUsageCounts, rhs: TokenUsageCounts) -> TokenUsageCounts {
        TokenUsageCounts(
            input: lhs.input + rhs.input,
            cached: lhs.cached + rhs.cached,
            output: lhs.output + rhs.output,
            reasoning: lhs.reasoning + rhs.reasoning,
            total: lhs.total + rhs.total
        )
    }

    static func += (lhs: inout TokenUsageCounts, rhs: TokenUsageCounts) {
        lhs = lhs + rhs
    }

    /// Increment between two cumulative snapshots. A negative total delta means
    /// the file was reset (or replaced) — the whole current snapshot counts as
    /// new usage, per spec.
    static func delta(
        from current: TokenUsageVector,
        minus previous: TokenUsageVector?
    ) -> TokenUsageCounts {
        guard let previous else {
            return normalized(
                input: current.input,
                cached: current.cached,
                output: current.output,
                reasoning: current.reasoning,
                total: current.total
            )
        }

        if current.total < previous.total {
            return normalized(
                input: current.input,
                cached: current.cached,
                output: current.output,
                reasoning: current.reasoning,
                total: current.total
            )
        }

        return normalized(
            input: max(0, current.input - previous.input),
            cached: max(0, current.cached - previous.cached),
            output: max(0, current.output - previous.output),
            reasoning: max(0, current.reasoning - previous.reasoning),
            total: current.total - previous.total
        )
    }

    /// Tells the two field conventions apart with the delta identity:
    /// OpenAI-style: total == input + output (input includes cache);
    /// custom providers: total == input + cache + output (input excludes it).
    private static func normalized(
        input: Int,
        cached: Int,
        output: Int,
        reasoning: Int,
        total: Int
    ) -> TokenUsageCounts {
        let inputPart: Int
        if cached > 0 && total == input + output {
            inputPart = max(0, input - cached)
        } else if total == input + cached + output {
            inputPart = input
        } else {
            inputPart = cached <= input ? input - cached : input
        }

        return TokenUsageCounts(
            input: inputPart,
            cached: cached,
            output: output,
            reasoning: reasoning,
            total: total > 0 ? total : inputPart + cached + output
        )
    }
}

/// One rate-limit window from `payload.rate_limits` (ChatGPT sessions only).
struct RateLimitWindow: Codable, Equatable {
    var usedPercent: Double
    var windowMinutes: Int?
    var resetsAt: Date?
}

/// Latest ChatGPT rate-limit reading, persisted verbatim as a small JSON blob.
struct RateLimitSnapshot: Codable, Equatable {
    var primary: RateLimitWindow?
    var secondary: RateLimitWindow?
    var capturedAt: Date

    var hasWindow: Bool {
        primary != nil || secondary != nil
    }

    var primaryRemainingPercent: Double? {
        primary.map { 100 - min(max($0.usedPercent, 0), 100) }
    }
}

/// One quota bucket from `agy usage --output-format json`.
struct AntigravityQuotaBucket: Codable, Equatable, Identifiable {
    var id: String
    var window: String
    var remainingPercent: Double
    var resetsAt: Date?
}

/// Latest Antigravity quota reading, persisted as JSON in UserDefaults.
/// Failed refreshes keep the previous reading and set `isStale = true`.
struct AntigravityQuotaSnapshot: Codable, Equatable {
    var buckets: [AntigravityQuotaBucket]
    var fetchedAt: Date
    var isStale: Bool = false
    var lastError: String? = nil

    var hasBuckets: Bool {
        !buckets.isEmpty
    }

    func bucket(id: String) -> AntigravityQuotaBucket? {
        buckets.first { $0.id == id }
    }
}

/// Per-file incremental parse state stored in `token_scan_state`. The snapshot
/// components keep the raw cumulative values (`TokenUsageVector`).
struct TokenScanStateRecord: Equatable {
    var path: String
    var offset: Int64 = 0
    var size: Int64 = 0
    var mtime: TimeInterval = 0
    var provider = ""
    var model = ""
    var snapshot = TokenUsageVector.zero
    var events = 0
    var hasUsage = false
}

struct TokenUsageKey: Hashable {
    var day: String
    var provider: TokenProviderGroup
    var model: String
}

struct TokenUsageDailyRow {
    var day: String
    var provider: TokenProviderGroup
    var model: String
    var counts: TokenUsageCounts
    /// Cost accumulated per event at scan time (USD); 0 for unpriced models.
    var costUSD: Double = 0
}

struct TokenSessionRecord {
    var sessionID: String
    var provider: String
    var model: String
    var title: String
    var totalTokens: Int64
    var firstEventAt: Date
    var lastEventAt: Date
}

struct TokenSessionRow: Identifiable {
    var sessionID: String
    var provider: String
    var model: String
    var title: String
    var totalTokens: Int64
    var firstEventAt: Date
    var lastEventAt: Date

    var id: String { sessionID }
}

struct TokenUsageScanStats: Equatable {
    var fileCount = 0
    var filesWithUsage = 0
    var parsedEvents = 0
    var lastScanAt: Date?

    static let empty = TokenUsageScanStats()
}

struct TokenUsageTotals {
    var counts = TokenUsageCounts.zero
    var estimatedCost: Double?
}

/// Aggregated totals for one range (today / last 7 / last 30 days).
struct TokenRangeSummary {
    var byGroup: [TokenProviderGroup: TokenUsageTotals] = [:]
    var total = TokenUsageTotals()

    func totals(for group: TokenProviderGroup) -> TokenUsageTotals {
        byGroup[group] ?? TokenUsageTotals()
    }
}

struct TokenModelUsage: Identifiable {
    var provider: TokenProviderGroup
    var model: String
    var counts: TokenUsageCounts
    var estimatedCost: Double?

    var id: String { "\(provider.rawValue)|\(model)" }
}

/// One chart bucket: a local day with its per-group totals.
struct TokenDayUsage: Identifiable {
    var day: String
    var date: Date
    var totalsByGroup: [TokenProviderGroup: Int]

    var id: String { day }

    func total(for group: TokenProviderGroup) -> Int {
        totalsByGroup[group] ?? 0
    }

    var total: Int {
        totalsByGroup.values.reduce(0, +)
    }
}

struct TokenUsageDailyTotal {
    var day: String
    var total: Int64
}

struct TokenUsageActivityDay: Identifiable {
    var day: String
    var date: Date
    var total: Int64
    var level: Int

    var id: String { day }
}

struct TokenUsageActivity {
    var days: [TokenUsageActivityDay] = []
    var yearTotal: Int64 = 0
    var activeDays = 0
    var peakDay: TokenUsageActivityDay?
    var streakDays = 0
}

struct TokenUsageSnapshot {
    var today = TokenRangeSummary()
    var last7Days = TokenRangeSummary()
    var last30Days = TokenRangeSummary()
    var monthToDate = TokenRangeSummary()
    var days7: [TokenDayUsage] = []
    var days14: [TokenDayUsage] = []
    var days30: [TokenDayUsage] = []
    var daysMonth: [TokenDayUsage] = []
    var activity = TokenUsageActivity()
    var modelsToday: [TokenModelUsage] = []
    var models7: [TokenModelUsage] = []
    var models30: [TokenModelUsage] = []
    var modelsMonth: [TokenModelUsage] = []
    var stats = TokenUsageScanStats.empty
    var rateLimit: RateLimitSnapshot?
    var antigravityQuota: AntigravityQuotaSnapshot?
    var alertState = UsageAlertEvaluator.State.inactive
    var isAlerting = false

    static let empty = TokenUsageSnapshot()

    static func build(
        dailyRows: [TokenUsageDailyRow],
        activityDailyTotals: [TokenUsageDailyTotal],
        stats: TokenUsageScanStats,
        rateLimit: RateLimitSnapshot?,
        antigravityQuota: AntigravityQuotaSnapshot? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TokenUsageSnapshot {
        let todayDay = TokenUsageDay.string(from: now, calendar: calendar)
        let start7 = TokenUsageDay.string(
            from: calendar.date(byAdding: .day, value: -6, to: now) ?? now,
            calendar: calendar
        )
        let start30 = TokenUsageDay.string(
            from: calendar.date(byAdding: .day, value: -29, to: now) ?? now,
            calendar: calendar
        )

        var snapshot = TokenUsageSnapshot()
        snapshot.stats = stats
        snapshot.rateLimit = rateLimit
        snapshot.antigravityQuota = antigravityQuota
        let todayRows = dailyRows.filter { $0.day == todayDay }
        let last7Rows = dailyRows.filter { $0.day >= start7 }
        let last30Rows = dailyRows.filter { $0.day >= start30 }
        snapshot.today = summary(rows: todayRows)
        snapshot.last7Days = summary(rows: last7Rows)
        snapshot.last30Days = summary(rows: last30Rows)
        let monthStartDate = calendar.startOfDay(
            for: calendar.dateInterval(of: .month, for: now)?.start ?? now
        )
        let todayStartDate = calendar.startOfDay(for: now)
        let monthStart = TokenUsageDay.string(from: monthStartDate, calendar: calendar)
        let monthRows = dailyRows.filter { $0.day >= monthStart }
        let monthDayCount = max(
            1,
            (calendar.dateComponents([.day], from: monthStartDate, to: todayStartDate).day ?? 0) + 1
        )
        snapshot.monthToDate = summary(rows: monthRows)
        snapshot.days14 = daySeries(dailyRows: dailyRows, days: 14, now: now, calendar: calendar)
        snapshot.days7 = Array(snapshot.days14.suffix(7))
        snapshot.days30 = daySeries(dailyRows: dailyRows, days: 30, now: now, calendar: calendar)
        snapshot.daysMonth = daySeries(
            dailyRows: dailyRows,
            days: monthDayCount,
            now: now,
            calendar: calendar
        )
        snapshot.activity = activitySummary(
            dailyTotals: activityDailyTotals,
            now: now,
            calendar: calendar
        )
        snapshot.modelsToday = modelRows(rows: todayRows)
        snapshot.models7 = modelRows(rows: last7Rows)
        snapshot.models30 = modelRows(rows: last30Rows)
        snapshot.modelsMonth = modelRowsByModel(rows: monthRows)
        return snapshot
    }

    private static func summary(rows: [TokenUsageDailyRow]) -> TokenRangeSummary {
        var result = TokenRangeSummary()
        for row in rows {
            var totals = result.byGroup[row.provider] ?? TokenUsageTotals()
            totals.counts += row.counts
            if TokenPricing.entry(for: row.model) != nil {
                totals.estimatedCost = (totals.estimatedCost ?? 0) + row.costUSD
                result.total.estimatedCost = (result.total.estimatedCost ?? 0) + row.costUSD
            }
            result.byGroup[row.provider] = totals
            result.total.counts += row.counts
        }
        return result
    }

    private static func modelRows(rows: [TokenUsageDailyRow]) -> [TokenModelUsage] {
        var byKey: [String: TokenModelUsage] = [:]
        for row in rows {
            let key = "\(row.provider.rawValue)|\(row.model)"
            var usage = byKey[key] ?? TokenModelUsage(
                provider: row.provider,
                model: row.model,
                counts: .zero,
                estimatedCost: nil
            )
            usage.counts += row.counts
            if TokenPricing.entry(for: row.model) != nil {
                usage.estimatedCost = (usage.estimatedCost ?? 0) + row.costUSD
            }
            byKey[key] = usage
        }
        return byKey.values.sorted {
            if $0.counts.total != $1.counts.total {
                return $0.counts.total > $1.counts.total
            }
            return $0.model < $1.model
        }
    }

    private static func modelRowsByModel(rows: [TokenUsageDailyRow]) -> [TokenModelUsage] {
        var byModel: [String: TokenModelUsage] = [:]
        for row in rows {
            var usage = byModel[row.model] ?? TokenModelUsage(
                provider: row.provider,
                model: row.model,
                counts: .zero,
                estimatedCost: nil
            )
            usage.counts += row.counts
            if TokenPricing.entry(for: row.model) != nil {
                usage.estimatedCost = (usage.estimatedCost ?? 0) + row.costUSD
            }
            byModel[row.model] = usage
        }
        return byModel.values.sorted {
            if $0.counts.total != $1.counts.total {
                return $0.counts.total > $1.counts.total
            }
            return $0.model < $1.model
        }
    }

    private static func daySeries(
        dailyRows: [TokenUsageDailyRow],
        days: Int,
        now: Date,
        calendar: Calendar
    ) -> [TokenDayUsage] {
        var totalsByDay: [String: [TokenProviderGroup: Int]] = [:]
        for row in dailyRows {
            totalsByDay[row.day, default: [:]][row.provider, default: 0] += row.counts.total
        }

        return (0..<days).reversed().map { offset in
            let date = calendar.startOfDay(
                for: calendar.date(byAdding: .day, value: -offset, to: now) ?? now
            )
            let day = TokenUsageDay.string(from: date, calendar: calendar)
            return TokenDayUsage(
                day: day,
                date: date,
                totalsByGroup: totalsByDay[day] ?? [:]
            )
        }
    }

    private static func activitySummary(
        dailyTotals: [TokenUsageDailyTotal],
        now: Date,
        calendar: Calendar
    ) -> TokenUsageActivity {
        let today = calendar.startOfDay(for: now)
        let todayKey = TokenUsageDay.string(from: today, calendar: calendar)
        let totalsByDay = Dictionary(
            dailyTotals.lazy.filter { $0.day <= todayKey }.map { ($0.day, max(0, $0.total)) },
            uniquingKeysWith: +
        )
        let weekday = calendar.component(.weekday, from: today)
        let currentWeekStart = calendar.date(
            byAdding: .day,
            value: -(weekday - 1),
            to: today
        ) ?? today
        let firstDay = calendar.date(byAdding: .day, value: -364, to: currentWeekStart)
            ?? currentWeekStart
        let days = (0..<371).compactMap { offset -> (String, Date, Int64)? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: firstDay) else {
                return nil
            }
            let day = TokenUsageDay.string(from: date, calendar: calendar)
            return (day, date, totalsByDay[day] ?? 0)
        }

        let sortedYearTotals = days
            .filter { $0.1 <= today }
            .map(\.2)
            .sorted()
        let percentile99: Int64
        if sortedYearTotals.isEmpty {
            percentile99 = 0
        } else {
            let index = min(sortedYearTotals.count - 1, Int(ceil(Double(sortedYearTotals.count) * 0.99)) - 1)
            percentile99 = sortedYearTotals[index]
        }

        var activity = TokenUsageActivity()
        activity.days = days.map { day, date, total in
            let level: Int
            if total == 0 {
                level = 0
            } else if Double(total) <= Double(percentile99) * 0.25 {
                level = 1
            } else if Double(total) <= Double(percentile99) * 0.50 {
                level = 2
            } else if Double(total) <= Double(percentile99) * 0.75 {
                level = 3
            } else {
                level = 4
            }
            return TokenUsageActivityDay(day: day, date: date, total: total, level: level)
        }
        activity.yearTotal = days.reduce(Int64(0)) { $0 + $1.2 }
        activity.activeDays = days.reduce(into: 0) { count, day in
            if day.2 > 0 { count += 1 }
        }
        activity.peakDay = activity.days
            .filter { $0.total > 0 }
            .max {
                if $0.total != $1.total { return $0.total < $1.total }
                return $0.date < $1.date
            }

        var streakDay = today
        if (totalsByDay[todayKey] ?? 0) == 0 {
            streakDay = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        }
        while true {
            let key = TokenUsageDay.string(from: streakDay, calendar: calendar)
            guard (totalsByDay[key] ?? 0) > 0 else { break }
            activity.streakDays += 1
            guard let previousDay = calendar.date(byAdding: .day, value: -1, to: streakDay) else {
                break
            }
            streakDay = previousDay
        }
        return activity
    }
}

/// Local-day keys ("yyyy-MM-dd", lexicographically ordered). Calendar
/// components avoid DateFormatter and stay callable from the scan queue.
enum TokenUsageDay {
    static func string(from date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            parts.year ?? 0,
            parts.month ?? 0,
            parts.day ?? 0
        )
    }

    static func date(from day: String, calendar: Calendar = .current) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        return calendar.date(from: components)
    }
}

/// Token/cost/date formatting shared by the dashboard card and the settings
/// page. Called from the main thread only.
enum TokenFormatting {
    static func compactStatusTokens(_ value: Int64) -> String {
        guard value >= 1_000 else { return "\(max(0, value))" }
        let divisor: Double
        let suffix: String
        if value >= 999_950_000 {
            divisor = 1_000_000_000
            suffix = "B"
        } else if value >= 999_950 {
            divisor = 1_000_000
            suffix = "M"
        } else {
            divisor = 1_000
            suffix = "K"
        }
        let amount = Double(value) / divisor
        let formatted = String(format: "%.1f", amount)
        return (formatted.hasSuffix(".0") ? String(formatted.dropLast(2)) : formatted) + suffix
    }

    static func tokens(_ value: Int) -> String {
        let parts = tokensParts(value)
        return parts.value + parts.unit
    }

    static func tokens(_ value: Int64) -> String {
        tokens(Int(value))
    }

    static func tokens(_ value: Double) -> String {
        tokens(Int(value.rounded()))
    }

    static func tokensParts(_ value: Int) -> (value: String, unit: String) {
        if value >= 1_000_000_000 {
            return (String(format: "%.2f", Double(value) / 1_000_000_000), "B")
        }
        if value >= 1_000_000 {
            return (String(format: "%.2f", Double(value) / 1_000_000), "M")
        }
        if value >= 1_000 {
            return (String(format: "%.2f", Double(value) / 1_000), "K")
        }
        return ("\(value)", "")
    }

    /// Estimated API cost in USD; "—" when no priced model contributed.
    static func cost(_ value: Double?) -> String {
        guard let value, value > 0 else {
            return value == 0 ? "$0.00" : "—"
        }
        if value < 0.01 {
            return String(format: "$%.5f", value)
        }
        if value < 1 {
            return String(format: "$%.3f", value)
        }
        return String(format: "$%.2f", value)
    }

    static func usedPercent(_ value: Double) -> String {
        let clamped = min(max(value, 0), 100)
        if abs(clamped.rounded() - clamped) < 0.05 {
            return String(format: "%.0f%%", clamped)
        }
        return String(format: "%.1f%%", clamped)
    }

    static func cacheHitPercent(_ rate: Double?) -> String {
        guard let rate else { return "—" }
        let clamped = min(max(rate * 100, 0), 100)
        return "\(Int(clamped.rounded()))%"
    }

    static func relativeReset(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "重置时间未知" }
        let totalMinutes = max(0, Int(ceil(date.timeIntervalSince(now) / 60)))
        if totalMinutes < 60 { return "\(totalMinutes) 分钟后重置" }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours < 24 {
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分后重置" : "\(hours) 小时后重置"
        }
        let days = hours / 24
        let remHours = hours % 24
        return remHours > 0 ? "\(days) 天 \(remHours) 小时后重置" : "\(days) 天后重置"
    }

    static func sessionDuration(from start: Date, to end: Date) -> String? {
        let seconds = end.timeIntervalSince(start)
        guard seconds >= 1 else { return nil }
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "< 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        if hours < 24 {
            return remMinutes > 0 ? "\(hours) 小时 \(remMinutes) 分" : "\(hours) 小时"
        }
        let days = hours / 24
        let remHours = hours % 24
        return remHours > 0 ? "\(days) 天 \(remHours) 小时" : "\(days) 天"
    }

    static func relativeTime(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "尚未扫描" }
        return relativeDateFormatter.localizedString(for: date, relativeTo: now)
    }

    /// "5 小时" / "7 天" / "30 分钟"
    static func windowLabel(minutes: Int?) -> String? {
        guard let minutes, minutes > 0 else { return nil }
        if minutes % 1_440 == 0 {
            return "\(minutes / 1_440) 天"
        }
        if minutes % 60 == 0 {
            return "\(minutes / 60) 小时"
        }
        return "\(minutes) 分钟"
    }

    static func dateTime(_ date: Date) -> String {
        dateTimeFormatter.string(from: date)
    }

    static func dayLabel(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .full
        return formatter
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "M/d"
        return formatter
    }()
}
