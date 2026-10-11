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

    /// Mirrors `AppSettings.tokenUsageEnabled`: enabling triggers a scan and
    /// the 60 s cadence, disabling stops them.
    func applyEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            refresh()
            scanNow()
            startTimer()
        } else {
            stopTimer()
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
        snapshot = TokenUsageSnapshot.build(
            dailyRows: historyStore.tokenUsageDailyRows(sinceDay: cutoff),
            activityDailyTotals: historyStore.tokenUsageDailyTotals(),
            stats: historyStore.tokenScanStats(),
            rateLimit: rateLimit,
            now: now,
            calendar: calendar
        )
        recentSessions = historyStore.tokenSessions(limit: 300)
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
