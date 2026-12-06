import Combine
import Foundation

/// Main-thread facade over the log scanner: owns the 60 second cadence, the
/// enable/disable gate, the published snapshot and the persistent ChatGPT
/// rate-limit snapshot. All parsing happens on the scanner's utility queue;
/// results are applied on the main thread.
@MainActor
final class TokenUsageStore: ObservableObject {
    @Published private(set) var snapshot = TokenUsageSnapshot.empty
    @Published private(set) var rateLimit: RateLimitSnapshot?
    @Published private(set) var recentSessions: [TokenSessionRow] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isEnabled = false

    static let scanInterval: TimeInterval = 60
    private static let rateLimitKey = "StatsBar.TokenRateLimitSnapshot"
    private static let snapshotDays = 32

    private let historyStore: HistoryStore
    private let scanner: TokenUsageScanner
    private let defaults: UserDefaults
    private var timer: DispatchSourceTimer?
    private var scanPending = false
    private var alertsEnabled = false
    private var quotaAlertThreshold = AppSettings.defaultTokenUsageQuotaAlertThreshold
    private var isQuotaAlerting = false

    init(
        historyStore: HistoryStore,
        scanner: TokenUsageScanner? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.historyStore = historyStore
        self.scanner = scanner ?? TokenUsageScanner(historyStore: historyStore)
        self.defaults = defaults
        self.rateLimit = Self.loadRateLimit(from: defaults)
    }

    func applySettings(_ settings: AppSettings) {
        let alertSettingsChanged = alertsEnabled != settings.tokenUsageAlertsEnabled
            || quotaAlertThreshold != settings.tokenUsageQuotaAlertThreshold
        alertsEnabled = settings.tokenUsageAlertsEnabled
        quotaAlertThreshold = settings.tokenUsageQuotaAlertThreshold

        if isEnabled != settings.tokenUsageEnabled {
            isEnabled = settings.tokenUsageEnabled
            if isEnabled {
                refresh()
                scanNow()
                startTimer()
                return
            }
            stopTimer()
        }

        if alertSettingsChanged {
            let alertState = evaluateAlert(for: snapshot)
            if snapshot.alertState != alertState || snapshot.isAlerting != alertState.isAlerting {
                snapshot.alertState = alertState
                snapshot.isAlerting = alertState.isAlerting
            }
        }
    }

    func stop() {
        stopTimer()
    }

    func scanNow() {
        guard isEnabled else { return }
        guard !isScanning else {
            scanPending = true
            return
        }
        performScan(reset: false)
    }

    /// "重新扫描": drops scan state and daily aggregates, then rebuilds them
    /// from every log file.
    func rescanAll() {
        guard isEnabled else { return }
        guard !isScanning else {
            scanPending = true
            return
        }
        performScan(reset: true)
    }

    private func performScan(reset: Bool) {
        isScanning = true
        scanner.scan(reset: reset) { [weak self] outcome in
            guard let self else { return }
            self.finishScan(outcome, reset: reset)
        }
    }

    private func finishScan(_ outcome: TokenUsageScanner.Outcome, reset: Bool) {
        isScanning = false

        if reset {
            rateLimit = nil
            defaults.removeObject(forKey: Self.rateLimitKey)
        }
        if let candidate = outcome.newestRateLimit,
           rateLimit == nil || candidate.capturedAt > rateLimit!.capturedAt {
            rateLimit = candidate
            persistRateLimit(candidate)
        }

        refresh()

        if scanPending {
            scanPending = false
            scanNow()
        }
    }

    /// Reloads the published snapshot from the database without scanning.
    func refresh() {
        let now = Date()
        let calendar = Calendar.current
        let cutoff = TokenUsageDay.string(
            from: calendar.date(byAdding: .day, value: -(Self.snapshotDays - 1), to: now) ?? now,
            calendar: calendar
        )
        var next = TokenUsageSnapshot.build(
            dailyRows: historyStore.tokenUsageDailyRows(sinceDay: cutoff),
            activityDailyTotals: historyStore.tokenUsageDailyTotals(),
            stats: historyStore.tokenScanStats(),
            rateLimit: rateLimit,
            now: now,
            calendar: calendar
        )
        let alertState = evaluateAlert(for: next)
        next.alertState = alertState
        next.isAlerting = alertState.isAlerting
        snapshot = next
        recentSessions = historyStore.tokenSessions(limit: 300)
    }

    private func evaluateAlert(for snapshot: TokenUsageSnapshot) -> UsageAlertEvaluator.State {
        var dailyTotals: [Int: Int64] = [:]
        for (offset, day) in snapshot.days14.suffix(8).reversed().enumerated()
            where !day.totalsByGroup.isEmpty {
            dailyTotals[-offset] = Int64(day.total)
        }

        let state = UsageAlertEvaluator.evaluate(
            remainingQuotaPercent: snapshot.rateLimit?.primaryRemainingPercent,
            dailyTotals: dailyTotals,
            quotaThreshold: quotaAlertThreshold,
            isEnabled: alertsEnabled,
            wasQuotaAlerting: isQuotaAlerting
        )
        isQuotaAlerting = state.isQuotaAlerting
        return state
    }

    private func startTimer() {
        stopTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + Self.scanInterval,
            repeating: Self.scanInterval,
            leeway: .seconds(3)
        )
        timer.setEventHandler { [weak self] in
            self?.scanNow()
        }
        self.timer = timer
        timer.resume()
    }

    private func stopTimer() {
        timer?.cancel()
        timer = nil
    }

    private func persistRateLimit(_ snapshot: RateLimitSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        defaults.set(data, forKey: Self.rateLimitKey)
    }

    private static func loadRateLimit(from defaults: UserDefaults) -> RateLimitSnapshot? {
        guard let data = defaults.data(forKey: rateLimitKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RateLimitSnapshot.self, from: data)
    }
}
