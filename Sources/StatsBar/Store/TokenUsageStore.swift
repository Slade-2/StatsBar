import Combine
import Foundation

/// Main-thread facade over the log scanner and Antigravity quota fetcher: owns
/// the 60 second log-scan cadence, the 15 minute `agy usage` quota cadence,
/// the enable/disable gates, the published snapshot and persistent quota
/// snapshots. All parsing and subprocess execution happen off the main thread;
/// results are applied on the main thread.
@MainActor
final class TokenUsageStore: ObservableObject {
    @Published private(set) var snapshot = TokenUsageSnapshot.empty
    @Published private(set) var rateLimit: RateLimitSnapshot?
    @Published private(set) var antigravityQuota: AntigravityQuotaSnapshot?
    @Published private(set) var recentSessions: [TokenSessionRow] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isFetchingAntigravityQuota = false
    @Published private(set) var antigravityQuotaError: String?
    @Published private(set) var isEnabled = false
    @Published private(set) var isAntigravityEnabled = false

    nonisolated static let scanInterval: TimeInterval = 60
    nonisolated static let antigravityQuotaInterval: TimeInterval = 15 * 60
    nonisolated static let antigravityReactivationStaleAge: TimeInterval = 5 * 60
    private static let rateLimitKey = "StatsBar.TokenRateLimitSnapshot"
    private static let antigravityQuotaKey = "StatsBar.AntigravityQuotaSnapshot"
    private static let snapshotDays = 32

    private let historyStore: HistoryStore
    private let scanner: TokenUsageScanner
    private let antigravityQuotaFetcher: AntigravityQuotaFetcher
    private let defaults: UserDefaults
    private var timer: DispatchSourceTimer?
    private var antigravityQuotaTimer: DispatchSourceTimer?
    private var scanPending = false
    private var alertsEnabled = false
    private var quotaAlertThreshold = AppSettings.defaultTokenUsageQuotaAlertThreshold
    private var isQuotaAlerting = false

    init(
        historyStore: HistoryStore,
        scanner: TokenUsageScanner? = nil,
        antigravityQuotaFetcher: AntigravityQuotaFetcher? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.historyStore = historyStore
        self.scanner = scanner ?? TokenUsageScanner(historyStore: historyStore)
        self.antigravityQuotaFetcher = antigravityQuotaFetcher ?? AntigravityQuotaFetcher()
        self.defaults = defaults
        self.rateLimit = Self.loadRateLimit(from: defaults)
        self.antigravityQuota = Self.loadAntigravityQuota(from: defaults)
        self.antigravityQuotaError = self.antigravityQuota?.isStale == true
            ? self.antigravityQuota?.lastError
            : nil
    }

    func applySettings(_ settings: AppSettings) {
        let alertSettingsChanged = alertsEnabled != settings.tokenUsageAlertsEnabled
            || quotaAlertThreshold != settings.tokenUsageQuotaAlertThreshold
        alertsEnabled = settings.tokenUsageAlertsEnabled
        quotaAlertThreshold = settings.tokenUsageQuotaAlertThreshold

        let enabledChanged = isEnabled != settings.tokenUsageEnabled
        let antigravityChanged = isAntigravityEnabled != settings.antigravityUsageEnabled
        let wasAntigravityActive = isEnabled && isAntigravityEnabled

        isEnabled = settings.tokenUsageEnabled
        isAntigravityEnabled = settings.antigravityUsageEnabled
        let isAntigravityActive = isEnabled && isAntigravityEnabled

        if enabledChanged {
            if isEnabled {
                refresh()
                scanNow()
                startTimer()
                if isAntigravityActive {
                    refreshAntigravityQuota()
                    startAntigravityQuotaTimer()
                } else {
                    stopAntigravityQuotaTimer()
                }
                return
            }
            stopTimer()
            stopAntigravityQuotaTimer()
        } else if antigravityChanged {
            if isAntigravityActive && !wasAntigravityActive {
                scanNow()
                refreshAntigravityQuota()
                startAntigravityQuotaTimer()
            } else if !isAntigravityActive {
                stopAntigravityQuotaTimer()
            }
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
        stopAntigravityQuotaTimer()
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

    /// Immediately refreshes Antigravity quota via `agy usage --output-format json`.
    func refreshAntigravityQuota() {
        guard isEnabled && isAntigravityEnabled else { return }
        guard !isFetchingAntigravityQuota else { return }
        isFetchingAntigravityQuota = true
        antigravityQuotaFetcher.fetch { [weak self] result in
            guard let self else { return }
            self.finishAntigravityQuotaFetch(result)
        }
    }

    /// Triggers an Antigravity quota refresh when reactivating the window if
    /// there is no fresh reading or the last successful reading is older than
    /// `maxAge` (default 5 minutes).
    func refreshAntigravityQuotaIfStale(
        maxAge: TimeInterval = TokenUsageStore.antigravityReactivationStaleAge
    ) {
        guard isEnabled && isAntigravityEnabled, !isFetchingAntigravityQuota else { return }
        if let quota = antigravityQuota, !quota.isStale,
           Date().timeIntervalSince(quota.fetchedAt) <= maxAge {
            return
        }
        refreshAntigravityQuota()
    }

    private func performScan(reset: Bool) {
        isScanning = true
        let includeAntigravity = isAntigravityEnabled
        scanner.scan(reset: reset, includeAntigravity: includeAntigravity) { [weak self] outcome in
            guard let self else { return }
            self.finishScan(outcome, reset: reset)
        }
    }

    private func finishAntigravityQuotaFetch(
        _ result: Result<AntigravityQuotaSnapshot, AntigravityQuotaError>
    ) {
        isFetchingAntigravityQuota = false
        switch result {
        case .success(let fresh):
            antigravityQuota = fresh
            antigravityQuotaError = nil
            persistAntigravityQuota(fresh)
            snapshot.antigravityQuota = fresh

        case .failure(let error):
            let message = error.localizedDescription
            antigravityQuotaError = message
            if var existing = antigravityQuota {
                existing.isStale = true
                existing.lastError = message
                antigravityQuota = existing
                persistAntigravityQuota(existing)
                snapshot.antigravityQuota = existing
            }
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
            antigravityQuota: antigravityQuota,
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

    private func startAntigravityQuotaTimer() {
        stopAntigravityQuotaTimer()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(
            deadline: .now() + Self.antigravityQuotaInterval,
            repeating: Self.antigravityQuotaInterval,
            leeway: .seconds(15)
        )
        timer.setEventHandler { [weak self] in
            self?.refreshAntigravityQuota()
        }
        antigravityQuotaTimer = timer
        timer.resume()
    }

    private func stopAntigravityQuotaTimer() {
        antigravityQuotaTimer?.cancel()
        antigravityQuotaTimer = nil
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

    private func persistAntigravityQuota(_ snapshot: AntigravityQuotaSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        defaults.set(data, forKey: Self.antigravityQuotaKey)
    }

    private static func loadAntigravityQuota(from defaults: UserDefaults) -> AntigravityQuotaSnapshot? {
        guard let data = defaults.data(forKey: antigravityQuotaKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(AntigravityQuotaSnapshot.self, from: data)
    }
}
