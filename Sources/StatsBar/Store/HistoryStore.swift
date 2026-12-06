import CSQLite
import Combine
import Foundation

final class HistoryStore: ObservableObject {
    @Published private(set) var revision: UInt64 = 0

    private static let batchSize = 30
    private static let rawRetention: TimeInterval = 24 * 60 * 60
    private static let minuteRetention: TimeInterval = 30 * 24 * 60 * 60
    private static let recentRetention: TimeInterval = 120

    private struct SampleRecord {
        let ts: Int64
        let cpu: Double?
        let gpu: Double?
        let memory: Double?
        let memoryPressure: Double?
        let diskRead: Double?
        let diskWrite: Double?
        let networkUp: Double?
        let networkDown: Double?

        var hasValue: Bool {
            cpu != nil
                || gpu != nil
                || memory != nil
                || memoryPressure != nil
                || diskRead != nil
                || diskWrite != nil
                || networkUp != nil
                || networkDown != nil
        }
    }

    private let databaseURL: URL
    private let databaseQueue = DispatchQueue(
        label: "com.example.StatsBar.history",
        qos: .utility
    )
    private let databaseQueueKey = DispatchSpecificKey<UInt8>()

    private var connectionPath: String
    private var database: OpaquePointer?
    private var pendingSamples: [SampleRecord] = []
    private var recentSamples: [SampleRecord] = []
    private var maintenanceTimer: DispatchSourceTimer?

    init(databaseURL: URL = HistoryStore.defaultDatabaseURL()) {
        self.databaseURL = databaseURL
        self.connectionPath = databaseURL.path
        databaseQueue.setSpecific(key: databaseQueueKey, value: 1)

        try? FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        if !configureDatabase() {
            removeDatabaseFiles()
            if !configureDatabase() {
                connectionPath = ":memory:"
                _ = configureDatabase()
            }
        }
    }

    deinit {
        closeDatabase()
    }

    func start() {
        guard maintenanceTimer == nil else { return }

        // Let applicationDidFinishLaunching return before queuing startup work.
        DispatchQueue.main.async { [weak self] in
            self?.databaseQueue.async { [weak self] in
                self?.performMaintenance(now: Date())
            }
        }

        let timer = DispatchSource.makeTimerSource(queue: databaseQueue)
        timer.schedule(
            deadline: .now() + 60 * 60,
            repeating: 60 * 60,
            leeway: .seconds(30)
        )
        timer.setEventHandler { [weak self] in
            self?.performMaintenance(now: Date())
        }
        maintenanceTimer = timer
        timer.resume()
    }

    func stop() {
        maintenanceTimer?.cancel()
        maintenanceTimer = nil

        syncDatabaseQueue {
            flushPendingSamples()
            performMaintenance(now: Date())
            checkpoint()
        }
    }

    func record(_ metrics: SystemMetrics) {
        let sample = SampleRecord(
            ts: Int64(metrics.sampledAt.timeIntervalSince1970),
            cpu: metrics.cpu.map { min(max($0.total * 100, 0), 100) },
            gpu: metrics.gpu?.usage.map { min(max($0 * 100, 0), 100) },
            memory: metrics.memory.map { min(max($0.usage * 100, 0), 100) },
            memoryPressure: metrics.memory.map {
                min(max($0.pressure * 100, 0), 100)
            },
            diskRead: metrics.disk.map { max($0.readBytesPerSecond, 0) },
            diskWrite: metrics.disk.map { max($0.writtenBytesPerSecond, 0) },
            networkUp: metrics.network.map { max($0.uploadBytesPerSecond, 0) },
            networkDown: metrics.network.map { max($0.downloadBytesPerSecond, 0) }
        )

        guard sample.hasValue else { return }

        databaseQueue.async { [weak self] in
            guard let self else { return }

            self.pendingSamples.append(sample)
            self.recentSamples.append(sample)
            self.trimRecentSamples(referenceTimestamp: sample.ts)

            if self.pendingSamples.count >= Self.batchSize {
                self.flushPendingSamples()
            }

            DispatchQueue.main.async { [weak self] in
                self?.revision &+= 1
            }
        }
    }

    func fetch(
        metric: HistoryMetric,
        timeRange: HistoryTimeRange
    ) -> [(ts: Int64, value: Double)] {
        syncDatabaseQueue {
            let startTimestamp = Int64(
                timeRange.startDate(from: Date()).timeIntervalSince1970
            )
            var values: [Int64: Double] = [:]

            for point in query(metric: metric, timeRange: timeRange, from: startTimestamp) {
                values[point.ts] = point.value
            }

            for sample in recentSamples where sample.ts >= startTimestamp {
                if let value = value(for: metric, in: sample) {
                    values[sample.ts] = value
                }
            }

            return values.keys.sorted().compactMap { timestamp in
                values[timestamp].map { (timestamp, $0) }
            }
        }
    }

    private func query(
        metric: HistoryMetric,
        timeRange: HistoryTimeRange,
        from startTimestamp: Int64
    ) -> [(ts: Int64, value: Double)] {
        guard let database else { return [] }

        let table = timeRange == .sixHours || timeRange == .twentyFourHours
            ? "samples_minute"
            : "samples"
        let sql = """
        SELECT ts, \(metric.columnName)
        FROM \(table)
        WHERE ts >= ?1 AND \(metric.columnName) IS NOT NULL
        ORDER BY ts;
        """

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            return []
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, startTimestamp)

        var result: [(ts: Int64, value: Double)] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append(
                (
                    ts: sqlite3_column_int64(statement, 0),
                    value: sqlite3_column_double(statement, 1)
                )
            )
        }
        return result
    }

    private func value(for metric: HistoryMetric, in sample: SampleRecord) -> Double? {
        switch metric {
        case .cpu:
            return sample.cpu
        case .gpu:
            return sample.gpu
        case .memoryPressure:
            return sample.memoryPressure
        case .diskRead:
            return sample.diskRead
        case .diskWrite:
            return sample.diskWrite
        case .networkDown:
            return sample.networkDown
        case .networkUp:
            return sample.networkUp
        }
    }

    private func trimRecentSamples(referenceTimestamp: Int64) {
        let threshold = referenceTimestamp - Int64(Self.recentRetention)
        recentSamples.removeAll { $0.ts < threshold }

        let maximumCount = Int(Self.recentRetention) * 2
        if recentSamples.count > maximumCount {
            recentSamples.removeFirst(recentSamples.count - maximumCount)
        }
    }

    private func flushPendingSamples() {
        guard !pendingSamples.isEmpty else { return }

        let samples = pendingSamples
        do {
            try performTransaction {
                try insert(samples)
                try aggregateSamples(covering: samples)
            }
            pendingSamples.removeAll(keepingCapacity: true)
        } catch {
            pendingSamples.removeAll(keepingCapacity: true)
            recoverDatabase()
        }
    }

    private func insert(_ samples: [SampleRecord]) throws {
        guard let database else { throw HistoryStoreError.noDatabase }

        let sql = """
        INSERT OR REPLACE INTO samples
            (ts, cpu, gpu, mem, mem_pressure, disk_read, disk_write, net_up, net_down)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9);
        """

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw currentError()
        }
        defer { sqlite3_finalize(statement) }

        for sample in samples {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            sqlite3_bind_int64(statement, 1, sample.ts)
            bind(sample.cpu, at: 2, in: statement)
            bind(sample.gpu, at: 3, in: statement)
            bind(sample.memory, at: 4, in: statement)
            bind(sample.memoryPressure, at: 5, in: statement)
            bind(sample.diskRead, at: 6, in: statement)
            bind(sample.diskWrite, at: 7, in: statement)
            bind(sample.networkUp, at: 8, in: statement)
            bind(sample.networkDown, at: 9, in: statement)

            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw currentError()
            }
        }
    }

    private func bind(
        _ value: Double?,
        at index: Int32,
        in statement: OpaquePointer
    ) {
        if let value {
            sqlite3_bind_double(statement, index, value)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func aggregateSamples(covering samples: [SampleRecord]) throws {
        guard let first = samples.map(\.ts).min() else {
            return
        }

        let fromMinute = (first / 60) * 60
        let currentMinute = (Int64(Date().timeIntervalSince1970) / 60) * 60
        guard fromMinute < currentMinute else { return }

        try aggregateSamples(from: fromMinute, before: currentMinute)
    }

    private func aggregateSamples(
        from startTimestamp: Int64? = nil,
        before endTimestamp: Int64
    ) throws {
        guard let database else { throw HistoryStoreError.noDatabase }

        var sql = """
        INSERT INTO samples_minute
            (ts, cpu, gpu, mem, mem_pressure, disk_read, disk_write, net_up, net_down)
        SELECT
            (ts / 60) * 60,
            AVG(cpu),
            AVG(gpu),
            AVG(mem),
            AVG(mem_pressure),
            AVG(disk_read),
            AVG(disk_write),
            AVG(net_up),
            AVG(net_down)
        FROM samples
        WHERE ts < ?1
        """
        if startTimestamp != nil {
            sql += " AND ts >= ?2"
        }
        sql += """

        GROUP BY ts / 60
        ON CONFLICT(ts) DO UPDATE SET
            cpu = excluded.cpu,
            gpu = excluded.gpu,
            mem = excluded.mem,
            mem_pressure = excluded.mem_pressure,
            disk_read = excluded.disk_read,
            disk_write = excluded.disk_write,
            net_up = excluded.net_up,
            net_down = excluded.net_down;
        """

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw currentError()
        }
        defer { sqlite3_finalize(statement) }

        sqlite3_bind_int64(statement, 1, endTimestamp)
        if let startTimestamp {
            sqlite3_bind_int64(statement, 2, startTimestamp)
        }

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw currentError()
        }
    }

    private func performMaintenance(now: Date) {
        guard database != nil else { return }

        let nowTimestamp = Int64(now.timeIntervalSince1970)
        let currentMinute = (nowTimestamp / 60) * 60
        let rawCutoff = (
            Int64(now.addingTimeInterval(-Self.rawRetention).timeIntervalSince1970)
                / 60
        ) * 60
        let minuteCutoff = (
            Int64(now.addingTimeInterval(-Self.minuteRetention).timeIntervalSince1970)
                / 60
        ) * 60

        do {
            try performTransaction {
                try aggregateSamples(before: currentMinute)
                try execute("DELETE FROM samples WHERE ts < \(rawCutoff);")
                try execute("DELETE FROM samples_minute WHERE ts < \(minuteCutoff);")
            }
            try? execute("PRAGMA incremental_vacuum(128);")
            checkpoint()
        } catch {
            recoverDatabase()
        }
    }

    private func checkpoint() {
        guard let database else { return }
        sqlite3_wal_checkpoint_v2(
            database,
            nil,
            SQLITE_CHECKPOINT_TRUNCATE,
            nil,
            nil
        )
    }

    private func configureDatabase() -> Bool {
        do {
            try openDatabase()
            try execute("PRAGMA journal_mode = WAL;")
            try execute("PRAGMA synchronous = NORMAL;")
            try execute("PRAGMA busy_timeout = 2000;")
            try execute("PRAGMA wal_autocheckpoint = 256;")
            try execute("PRAGMA journal_size_limit = 1048576;")
            try execute("PRAGMA auto_vacuum = INCREMENTAL;")
            try createSchema()

            guard try scalarText("PRAGMA quick_check;") == "ok" else {
                throw HistoryStoreError.invalidDatabase
            }
            return true
        } catch {
            closeDatabase()
            return false
        }
    }

    private func recoverDatabase() {
        closeDatabase()
        removeDatabaseFiles()
        connectionPath = databaseURL.path

        if !configureDatabase() {
            connectionPath = ":memory:"
            _ = configureDatabase()
        }
    }

    private func openDatabase() throws {
        var handle: OpaquePointer?
        let result = connectionPath.withCString { path in
            sqlite3_open_v2(
                path,
                &handle,
                SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX,
                nil
            )
        }

        guard result == SQLITE_OK, let handle else {
            if let handle {
                sqlite3_close(handle)
            }
            throw HistoryStoreError.openFailed
        }

        database = handle
        sqlite3_extended_result_codes(handle, 1)
    }

    private func closeDatabase() {
        if let database {
            sqlite3_close(database)
        }
        database = nil
    }

    private func removeDatabaseFiles() {
        for suffix in ["", "-wal", "-shm"] {
            try? FileManager.default.removeItem(
                at: URL(fileURLWithPath: databaseURL.path + suffix)
            )
        }
    }

    private func createSchema() throws {
        try execute(
            """
            CREATE TABLE IF NOT EXISTS samples (
                ts INTEGER PRIMARY KEY,
                cpu REAL,
                gpu REAL,
                mem REAL,
                mem_pressure REAL,
                disk_read REAL,
                disk_write REAL,
                net_up REAL,
                net_down REAL
            );
            """
        )
        try execute(
            """
            CREATE TABLE IF NOT EXISTS samples_minute (
                ts INTEGER PRIMARY KEY,
                cpu REAL,
                gpu REAL,
                mem REAL,
                mem_pressure REAL,
                disk_read REAL,
                disk_write REAL,
                net_up REAL,
                net_down REAL
            );
            """
        )
        try ensureColumn(
            "gpu REAL",
            in: "samples"
        )
        try ensureColumn(
            "gpu REAL",
            in: "samples_minute"
        )
        try ensureColumn(
            "mem_pressure REAL",
            in: "samples"
        )
        try ensureColumn(
            "mem_pressure REAL",
            in: "samples_minute"
        )
        try createTokenSchema()
        try migrateTokenPricingV2()
        migrateTokenPricingV3()
    }

    private func createTokenSchema() throws {
        try execute(
            """
            CREATE TABLE IF NOT EXISTS token_usage_daily (
                day TEXT NOT NULL,
                provider TEXT NOT NULL,
                model TEXT NOT NULL,
                input INTEGER NOT NULL DEFAULT 0,
                cached INTEGER NOT NULL DEFAULT 0,
                output INTEGER NOT NULL DEFAULT 0,
                reasoning INTEGER NOT NULL DEFAULT 0,
                total INTEGER NOT NULL DEFAULT 0,
                cost_usd REAL NOT NULL DEFAULT 0,
                PRIMARY KEY (day, provider, model)
            );
            """
        )
        try execute(
            """
            CREATE TABLE IF NOT EXISTS token_scan_state (
                path TEXT PRIMARY KEY,
                offset INTEGER NOT NULL DEFAULT 0,
                size INTEGER NOT NULL DEFAULT 0,
                mtime REAL NOT NULL DEFAULT 0,
                provider TEXT NOT NULL DEFAULT '',
                model TEXT NOT NULL DEFAULT '',
                input INTEGER NOT NULL DEFAULT 0,
                cached INTEGER NOT NULL DEFAULT 0,
                output INTEGER NOT NULL DEFAULT 0,
                reasoning INTEGER NOT NULL DEFAULT 0,
                total INTEGER NOT NULL DEFAULT 0,
                events INTEGER NOT NULL DEFAULT 0,
                has_usage INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL DEFAULT 0
            );
            """
        )
        try execute(
            """
            CREATE TABLE IF NOT EXISTS token_meta (
                key TEXT PRIMARY KEY,
                value TEXT
            );
            """
        )
        try execute(
            """
            CREATE TABLE IF NOT EXISTS token_sessions (
                session_id TEXT PRIMARY KEY,
                provider TEXT NOT NULL DEFAULT '',
                model TEXT NOT NULL DEFAULT '',
                title TEXT NOT NULL DEFAULT '',
                total_tokens INTEGER NOT NULL DEFAULT 0,
                first_event_at REAL NOT NULL,
                last_event_at REAL NOT NULL
            );
            """
        )
        try execute(
            """
            CREATE TABLE IF NOT EXISTS token_antigravity_steps (
                session_id TEXT NOT NULL,
                step_index INTEGER NOT NULL,
                PRIMARY KEY (session_id, step_index)
            );
            """
        )

        // Aggregates written before scan-time cost accumulation lack the
        // cost_usd column and hold no per-event costs: clear them once so
        // the next scan rebuilds counts and costs from the session logs.
        let tokenColumns = try tableColumns("token_usage_daily")
        if !tokenColumns.contains("cost_usd") {
            try execute("DELETE FROM token_usage_daily;")
            try execute("DELETE FROM token_scan_state;")
        }
        try ensureColumn(
            "cost_usd REAL NOT NULL DEFAULT 0",
            in: "token_usage_daily"
        )
    }

    /// Rebuild scan-time costs once; preserve other metadata and source logs.
    private func migrateTokenPricingV2() throws {
        try performTransaction {
            if tokenMetaValueLocked("pricing_v2") != "1" {
                try execute("DELETE FROM token_usage_daily;")
                try execute("DELETE FROM token_scan_state;")
                try execute("DELETE FROM token_sessions;")
                try setTokenMeta("pricing_v2", value: "1")
            }
        }
    }

    /// Reprice stored GPT-5.6 usage without replaying session logs.
    private func migrateTokenPricingV3() {
        do {
            try performTransaction {
                guard tokenMetaValueLocked("pricing_v3") != "1" else { return }

                let prefixes = ["gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna", "gpt-5.6"]
                guard let models = try prepare("SELECT DISTINCT model FROM token_usage_daily;") else {
                    throw currentError()
                }
                defer { sqlite3_finalize(models) }

                var prices: [(model: String, entry: TokenPricingEntry)] = []
                var result = sqlite3_step(models)
                while result == SQLITE_ROW {
                    if let model = textColumn(models, 0),
                       let entry = TokenPricing.entry(for: model),
                       prefixes.contains(entry.prefix) {
                        prices.append((model, entry))
                    }
                    result = sqlite3_step(models)
                }
                guard result == SQLITE_DONE else { throw currentError() }

                // GPT-5.6 rates are flat, so daily totals can be priced directly.
                let sql = """
                UPDATE token_usage_daily
                SET cost_usd = input / 1000000.0 * ?1 + cached / 1000000.0 * ?2 + output / 1000000.0 * ?3
                WHERE model = ?4;
                """
                guard let update = try prepare(sql) else { throw currentError() }
                defer { sqlite3_finalize(update) }
                for (model, entry) in prices {
                    sqlite3_reset(update)
                    sqlite3_bind_double(update, 1, entry.input)
                    sqlite3_bind_double(update, 2, entry.cachedInput)
                    sqlite3_bind_double(update, 3, entry.output)
                    bindText(model, at: 4, in: update)
                    guard sqlite3_step(update) == SQLITE_DONE else { throw currentError() }
                }
                try setTokenMeta("pricing_v3", value: "1")
            }
        } catch {
            // Keep the rolled-back history available and retry on the next open.
            NSLog("StatsBar: GPT-5.6 pricing migration failed: %@", String(describing: error))
        }
    }

    private func ensureColumn(
        _ definition: String,
        in table: String
    ) throws {
        let columnName = definition.split(separator: " ").first.map(String.init) ?? definition
        let columns = try tableColumns(table)
        guard !columns.contains(columnName) else { return }
        try execute("ALTER TABLE \(table) ADD COLUMN \(definition);")
    }

    private func tableColumns(_ table: String) throws -> Set<String> {
        guard let database else { throw HistoryStoreError.noDatabase }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database,
            "PRAGMA table_info(\(table));",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else {
            throw currentError()
        }
        defer { sqlite3_finalize(statement) }

        var columns: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let text = sqlite3_column_text(statement, 1) else { continue }
            columns.insert(String(cString: text))
        }
        return columns
    }

    private func execute(_ sql: String) throws {
        guard let database else { throw HistoryStoreError.noDatabase }

        var errorMessage: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(database, sql, nil, nil, &errorMessage)
        if let errorMessage {
            sqlite3_free(errorMessage)
        }

        guard result == SQLITE_OK else {
            throw currentError()
        }
    }

    private func scalarText(_ sql: String) throws -> String? {
        guard let database else { throw HistoryStoreError.noDatabase }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw currentError()
        }
        defer { sqlite3_finalize(statement) }

        guard sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 0) else {
            throw currentError()
        }
        return String(cString: text)
    }

    private func performTransaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE;")
        do {
            try body()
            try execute("COMMIT;")
        } catch {
            try? execute("ROLLBACK;")
            throw error
        }
    }

    private func currentError() -> HistoryStoreError {
        guard let database else { return .noDatabase }
        return .sqlite(message: String(cString: sqlite3_errmsg(database)))
    }

    private func syncDatabaseQueue<Result>(_ body: () -> Result) -> Result {
        if DispatchQueue.getSpecific(key: databaseQueueKey) != nil {
            return body()
        }
        return databaseQueue.sync(execute: body)
    }

    private static func defaultDatabaseURL() -> URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser

        return applicationSupport
            .appendingPathComponent("StatsBar", isDirectory: true)
            .appendingPathComponent("history.db")
    }
}

private enum HistoryStoreError: Error {
    case noDatabase
    case openFailed
    case invalidDatabase
    case sqlite(message: String)
}

// MARK: - Token usage storage

/// Token tables share the hardware database connection (and therefore its
/// queue, WAL settings and corruption recovery). Daily aggregates are kept
/// forever; `token_scan_state` is pruned when a session file disappears.
extension HistoryStore {
    func tokenSessionTitlesNeedMigration() -> Bool {
        syncDatabaseQueue {
            guard database != nil else { return false }
            return tokenMetaValueLocked("session_titles_v1_done") != "1"
        }
    }

    func tokenSessionsNeedingTitleRepair() -> [TokenSessionRow] {
        syncDatabaseQueue {
            guard let database else { return [] }
            let sql = """
            SELECT session_id, provider, model, title, total_tokens, first_event_at, last_event_at
            FROM token_sessions
            WHERE TRIM(title) LIKE '#%'
               OR INSTR(LOWER(title), '<instructions') > 0
               OR INSTR(LOWER(title), '<environment_context') > 0
            ORDER BY last_event_at DESC;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                  let statement else { return [] }
            defer { sqlite3_finalize(statement) }
            var rows: [TokenSessionRow] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let sessionID = textColumn(statement, 0) else { continue }
                rows.append(TokenSessionRow(
                    sessionID: sessionID,
                    provider: textColumn(statement, 1) ?? "",
                    model: textColumn(statement, 2) ?? "",
                    title: textColumn(statement, 3) ?? "",
                    totalTokens: sqlite3_column_int64(statement, 4),
                    firstEventAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5)),
                    lastEventAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 6))
                ))
            }
            return rows
        }
    }

    func updateTokenSessionTitles(_ titles: [String: String]) {
        guard !titles.isEmpty else { return }
        syncDatabaseQueue {
            guard let database else { return }
            do {
                try performTransaction {
                    var statement: OpaquePointer?
                    guard sqlite3_prepare_v2(
                        database,
                        "UPDATE token_sessions SET title = ?1 WHERE session_id = ?2;",
                        -1,
                        &statement,
                        nil
                    ) == SQLITE_OK, let statement else { throw currentError() }
                    defer { sqlite3_finalize(statement) }
                    for (sessionID, title) in titles {
                        sqlite3_reset(statement)
                        sqlite3_clear_bindings(statement)
                        bindText(title, at: 1, in: statement)
                        bindText(sessionID, at: 2, in: statement)
                        guard sqlite3_step(statement) == SQLITE_DONE else { throw currentError() }
                    }
                }
            } catch {
                recoverDatabase()
            }
        }
    }

    func renameTokenSessionIDs(_ changes: [String: String]) {
        guard !changes.isEmpty else { return }
        syncDatabaseQueue {
            guard let database else { return }
            do {
                try performTransaction {
                    let upsertSQL = """
                    INSERT INTO token_sessions
                        (session_id, provider, model, title, total_tokens, first_event_at, last_event_at)
                    SELECT ?1, provider, model, title, total_tokens, first_event_at, last_event_at
                    FROM token_sessions WHERE session_id = ?2
                    ON CONFLICT(session_id) DO UPDATE SET
                        provider = CASE WHEN excluded.last_event_at > token_sessions.last_event_at THEN excluded.provider ELSE token_sessions.provider END,
                        model = CASE WHEN excluded.last_event_at > token_sessions.last_event_at THEN excluded.model ELSE token_sessions.model END,
                        title = CASE WHEN token_sessions.title LIKE '会话 %' OR token_sessions.title LIKE '#%' THEN excluded.title ELSE token_sessions.title END,
                        total_tokens = token_sessions.total_tokens + excluded.total_tokens,
                        first_event_at = MIN(token_sessions.first_event_at, excluded.first_event_at),
                        last_event_at = MAX(token_sessions.last_event_at, excluded.last_event_at);
                    """
                    var upsert: OpaquePointer?
                    guard sqlite3_prepare_v2(database, upsertSQL, -1, &upsert, nil) == SQLITE_OK,
                          let upsert else { throw currentError() }
                    defer { sqlite3_finalize(upsert) }

                    var delete: OpaquePointer?
                    guard sqlite3_prepare_v2(
                        database,
                        "DELETE FROM token_sessions WHERE session_id = ?1;",
                        -1,
                        &delete,
                        nil
                    ) == SQLITE_OK, let delete else { throw currentError() }
                    defer { sqlite3_finalize(delete) }

                    for (oldID, newID) in changes where oldID != newID {
                        sqlite3_reset(upsert)
                        sqlite3_clear_bindings(upsert)
                        bindText(newID, at: 1, in: upsert)
                        bindText(oldID, at: 2, in: upsert)
                        guard sqlite3_step(upsert) == SQLITE_DONE else { throw currentError() }
                        sqlite3_reset(delete)
                        sqlite3_clear_bindings(delete)
                        bindText(oldID, at: 1, in: delete)
                        guard sqlite3_step(delete) == SQLITE_DONE else { throw currentError() }
                    }
                }
            } catch {
                recoverDatabase()
            }
        }
    }

    func completeTokenSessionTitleMigration() {
        syncDatabaseQueue {
            try? setTokenMeta("session_titles_v1_done", value: "1")
        }
    }

    func tokenSessionsNeedBackfill() -> Bool {
        syncDatabaseQueue {
            guard database != nil else { return false }
            let done = tokenMetaValueLocked("sessions_backfill_done") == "1"
            guard !done else { return false }
            return (try? scalarInt("SELECT COUNT(*) FROM token_scan_state;")) ?? 0 > 0
        }
    }

    func tokenSessionsAreEmpty() -> Bool {
        syncDatabaseQueue {
            (try? scalarInt("SELECT COUNT(*) FROM token_sessions;")) == 0
        }
    }

    func completeTokenSessionBackfill() {
        syncDatabaseQueue {
            try? setTokenMeta("sessions_backfill_done", value: "1")
        }
    }

    func replaceTokenSessions(_ records: [TokenSessionRecord]) {
        syncDatabaseQueue {
            guard database != nil else { return }
            do {
                try performTransaction {
                    try execute("DELETE FROM token_sessions;")
                    try upsertTokenSessions(records)
                    try pruneTokenSessions(now: Date())
                    try setTokenMeta("sessions_backfill_done", value: "1")
                }
            } catch {
                recoverDatabase()
            }
        }
    }

    func tokenSessions(limit: Int = 5) -> [TokenSessionRow] {
        syncDatabaseQueue {
            guard let database else { return [] }
            let sql = """
            SELECT session_id, provider, model, title, total_tokens, first_event_at, last_event_at
            FROM token_sessions
            ORDER BY last_event_at DESC
            LIMIT ?1;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                  let statement else { return [] }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_int64(statement, 1, Int64(max(0, limit)))
            var rows: [TokenSessionRow] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let sessionID = textColumn(statement, 0) else { continue }
                rows.append(TokenSessionRow(
                    sessionID: sessionID,
                    provider: textColumn(statement, 1) ?? "",
                    model: textColumn(statement, 2) ?? "",
                    title: textColumn(statement, 3) ?? "",
                    totalTokens: sqlite3_column_int64(statement, 4),
                    firstEventAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 5)),
                    lastEventAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 6))
                ))
            }
            return rows
        }
    }

    func loadAntigravitySeenSteps(for sessionID: String) -> Set<Int> {
        syncDatabaseQueue {
            guard let database else { return [] }
            let sql = "SELECT step_index FROM token_antigravity_steps WHERE session_id = ?1;"
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                  let statement else {
                return []
            }
            defer { sqlite3_finalize(statement) }
            bindText(sessionID, at: 1, in: statement)

            var steps = Set<Int>()
            while sqlite3_step(statement) == SQLITE_ROW {
                steps.insert(Int(sqlite3_column_int64(statement, 0)))
            }
            return steps
        }
    }

    func applyTokenScan(
        deltas: [TokenUsageKey: TokenUsageCounts],
        costs: [TokenUsageKey: Double],
        sessionRecords: [TokenSessionRecord],
        updatedStates: [TokenScanStateRecord],
        removedPaths: [String],
        antigravitySteps: [(sessionID: String, stepIndex: Int)] = []
    ) {
        guard !deltas.isEmpty || !sessionRecords.isEmpty || !updatedStates.isEmpty || !removedPaths.isEmpty || !antigravitySteps.isEmpty else {
            return
        }
        syncDatabaseQueue {
            guard database != nil else { return }
            do {
                try performTransaction {
                    try upsertTokenUsageDeltas(deltas, costs: costs)
                    try upsertTokenSessions(sessionRecords)
                    try pruneTokenSessions(now: Date())
                    try upsertTokenScanStates(updatedStates)
                    try deleteTokenScanStates(removedPaths)
                    try insertAntigravitySeenSteps(antigravitySteps)
                }
            } catch {
                recoverDatabase()
            }
        }
    }

    func loadTokenScanStates() -> [String: TokenScanStateRecord] {
        syncDatabaseQueue {
            guard let database else { return [:] }

            let sql = """
            SELECT path, offset, size, mtime, provider, model,
                   input, cached, output, reasoning, total, events, has_usage
            FROM token_scan_state;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                  let statement else {
                return [:]
            }
            defer { sqlite3_finalize(statement) }

            var states: [String: TokenScanStateRecord] = [:]
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let path = textColumn(statement, 0) else { continue }
                states[path] = TokenScanStateRecord(
                    path: path,
                    offset: sqlite3_column_int64(statement, 1),
                    size: sqlite3_column_int64(statement, 2),
                    mtime: sqlite3_column_double(statement, 3),
                    provider: textColumn(statement, 4) ?? "",
                    model: textColumn(statement, 5) ?? "",
                    snapshot: TokenUsageVector(
                        input: Int(sqlite3_column_int64(statement, 6)),
                        cached: Int(sqlite3_column_int64(statement, 7)),
                        output: Int(sqlite3_column_int64(statement, 8)),
                        reasoning: Int(sqlite3_column_int64(statement, 9)),
                        total: Int(sqlite3_column_int64(statement, 10))
                    ),
                    events: Int(sqlite3_column_int64(statement, 11)),
                    hasUsage: sqlite3_column_int64(statement, 12) != 0
                )
            }
            return states
        }
    }

    private func upsertTokenUsageDeltas(
        _ deltas: [TokenUsageKey: TokenUsageCounts],
        costs: [TokenUsageKey: Double]
    ) throws {
        guard !deltas.isEmpty else { return }
        guard let database else { throw HistoryStoreError.noDatabase }

        let sql = """
        INSERT INTO token_usage_daily
            (day, provider, model, input, cached, output, reasoning, total, cost_usd)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
        ON CONFLICT(day, provider, model) DO UPDATE SET
            input = input + excluded.input,
            cached = cached + excluded.cached,
            output = output + excluded.output,
            reasoning = reasoning + excluded.reasoning,
            total = total + excluded.total,
            cost_usd = cost_usd + excluded.cost_usd;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw currentError()
        }
        defer { sqlite3_finalize(statement) }

        for (key, counts) in deltas where !counts.isEmpty {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            bindText(key.day, at: 1, in: statement)
            bindText(key.provider.rawValue, at: 2, in: statement)
            bindText(key.model, at: 3, in: statement)
            sqlite3_bind_int64(statement, 4, Int64(counts.input))
            sqlite3_bind_int64(statement, 5, Int64(counts.cached))
            sqlite3_bind_int64(statement, 6, Int64(counts.output))
            sqlite3_bind_int64(statement, 7, Int64(counts.reasoning))
            sqlite3_bind_int64(statement, 8, Int64(counts.total))
            sqlite3_bind_double(statement, 9, costs[key] ?? 0)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw currentError()
            }
        }
    }

    /// Clears scan data; preserve the pricing migration markers across rescans.
    func resetTokenUsage() {
        syncDatabaseQueue {
            guard database != nil else { return }
            do {
                try performTransaction {
                    try execute("DELETE FROM token_usage_daily;")
                    try execute("DELETE FROM token_scan_state;")
                    try execute("DELETE FROM token_meta WHERE key NOT IN ('pricing_v2', 'pricing_v3');")
                    try execute("DELETE FROM token_sessions;")
                    try execute("DELETE FROM token_antigravity_steps;")
                }
            } catch {
                recoverDatabase()
            }
        }
    }

    func tokenUsageDailyRows(sinceDay: String) -> [TokenUsageDailyRow] {
        syncDatabaseQueue {
            guard let database else { return [] }

            let sql = """
            SELECT day, provider, model, input, cached, output, reasoning, total, cost_usd
            FROM token_usage_daily
            WHERE day >= ?1
            ORDER BY day;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                  let statement else {
                return []
            }
            defer { sqlite3_finalize(statement) }
            bindText(sinceDay, at: 1, in: statement)

            var rows: [TokenUsageDailyRow] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let day = textColumn(statement, 0),
                      let model = textColumn(statement, 2) else {
                    continue
                }
                let provider = textColumn(statement, 1)
                    .flatMap(TokenProviderGroup.init(rawValue:)) ?? .other
                rows.append(
                    TokenUsageDailyRow(
                        day: day,
                        provider: provider,
                        model: model,
                        counts: TokenUsageCounts(
                            input: Int(sqlite3_column_int64(statement, 3)),
                            cached: Int(sqlite3_column_int64(statement, 4)),
                            output: Int(sqlite3_column_int64(statement, 5)),
                            reasoning: Int(sqlite3_column_int64(statement, 6)),
                            total: Int(sqlite3_column_int64(statement, 7))
                        ),
                        costUSD: sqlite3_column_double(statement, 8)
                    )
                )
            }
            return rows
        }
    }

    func tokenUsageDailyTotals() -> [TokenUsageDailyTotal] {
        syncDatabaseQueue {
            guard let database else { return [] }

            let sql = """
            SELECT day, SUM(total)
            FROM token_usage_daily
            GROUP BY day
            ORDER BY day;
            """
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                  let statement else {
                return []
            }
            defer { sqlite3_finalize(statement) }

            var totals: [TokenUsageDailyTotal] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let day = textColumn(statement, 0) else { continue }
                totals.append(TokenUsageDailyTotal(
                    day: day,
                    total: sqlite3_column_int64(statement, 1)
                ))
            }
            return totals
        }
    }

    func tokenScanStats() -> TokenUsageScanStats {
        syncDatabaseQueue {
            guard database != nil else { return .empty }

            var stats = TokenUsageScanStats()
            if let statement = try? prepare(
                "SELECT COUNT(*), COALESCE(SUM(has_usage), 0), COALESCE(SUM(events), 0) FROM token_scan_state;"
            ) {
                defer { sqlite3_finalize(statement) }
                if sqlite3_step(statement) == SQLITE_ROW {
                    stats.fileCount = Int(sqlite3_column_int64(statement, 0))
                    stats.filesWithUsage = Int(sqlite3_column_int64(statement, 1))
                    stats.parsedEvents = Int(sqlite3_column_int64(statement, 2))
                }
            }
            if let text = tokenMetaValueLocked("last_scan_at") {
                stats.lastScanAt = ISO8601DateFormatter().date(from: text)
            }
            return stats
        }
    }

    func setTokenLastScanAt(_ date: Date) {
        syncDatabaseQueue {
            guard database != nil else { return }
            let text = ISO8601DateFormatter().string(from: date)
            do {
                try performTransaction {
                    try setTokenMeta("last_scan_at", value: text)
                    try pruneTokenSessions(now: date)
                }
            } catch {
                recoverDatabase()
            }
        }
    }

    private func upsertTokenSessions(_ records: [TokenSessionRecord]) throws {
        guard !records.isEmpty else { return }
        guard let database else { throw HistoryStoreError.noDatabase }
        let sql = """
        INSERT INTO token_sessions
            (session_id, provider, model, title, total_tokens, first_event_at, last_event_at)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
        ON CONFLICT(session_id) DO UPDATE SET
            provider = excluded.provider,
            model = CASE
                WHEN excluded.model != '' AND excluded.model != '未知模型'
                THEN excluded.model ELSE token_sessions.model END,
            title = CASE
                WHEN (token_sessions.title = '' OR token_sessions.title = token_sessions.session_id OR token_sessions.title LIKE '会话 %')
                     AND excluded.title != '' AND excluded.title != excluded.session_id AND excluded.title NOT LIKE '会话 %'
                THEN excluded.title ELSE token_sessions.title END,
            total_tokens = token_sessions.total_tokens + excluded.total_tokens,
            first_event_at = MIN(token_sessions.first_event_at, excluded.first_event_at),
            last_event_at = MAX(token_sessions.last_event_at, excluded.last_event_at);
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw currentError() }
        defer { sqlite3_finalize(statement) }

        for record in records {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            bindText(record.sessionID, at: 1, in: statement)
            bindText(record.provider, at: 2, in: statement)
            bindText(record.model, at: 3, in: statement)
            bindText(record.title, at: 4, in: statement)
            sqlite3_bind_int64(statement, 5, record.totalTokens)
            sqlite3_bind_double(statement, 6, record.firstEventAt.timeIntervalSince1970)
            sqlite3_bind_double(statement, 7, record.lastEventAt.timeIntervalSince1970)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw currentError() }
        }
    }

    private func pruneTokenSessions(now: Date) throws {
        let cutoff = now.timeIntervalSince1970 - 90 * 24 * 60 * 60
        try execute("DELETE FROM token_sessions WHERE last_event_at < \(cutoff);")
        try execute(
            "DELETE FROM token_sessions WHERE session_id NOT IN "
                + "(SELECT session_id FROM token_sessions ORDER BY last_event_at DESC LIMIT 300);"
        )
    }

    private func scalarInt(_ sql: String) throws -> Int64 {
        guard let statement = try prepare(sql) else { throw currentError() }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw currentError() }
        return sqlite3_column_int64(statement, 0)
    }

    private func setTokenMeta(_ key: String, value: String) throws {
        guard let database else { throw HistoryStoreError.noDatabase }
        let sql = """
        INSERT INTO token_meta (key, value) VALUES (?1, ?2)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value;
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else { throw currentError() }
        defer { sqlite3_finalize(statement) }
        bindText(key, at: 1, in: statement)
        bindText(value, at: 2, in: statement)
        guard sqlite3_step(statement) == SQLITE_DONE else { throw currentError() }
    }

    private func upsertTokenScanStates(_ states: [TokenScanStateRecord]) throws {
        guard let database else { throw HistoryStoreError.noDatabase }

        let sql = """
        INSERT INTO token_scan_state
            (path, offset, size, mtime, provider, model,
             input, cached, output, reasoning, total, events, has_usage, updated_at)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)
        ON CONFLICT(path) DO UPDATE SET
            offset = excluded.offset,
            size = excluded.size,
            mtime = excluded.mtime,
            provider = excluded.provider,
            model = excluded.model,
            input = excluded.input,
            cached = excluded.cached,
            output = excluded.output,
            reasoning = excluded.reasoning,
            total = excluded.total,
            events = excluded.events,
            has_usage = excluded.has_usage,
            updated_at = excluded.updated_at;
        """

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw currentError()
        }
        defer { sqlite3_finalize(statement) }

        for state in states {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            bindText(state.path, at: 1, in: statement)
            sqlite3_bind_int64(statement, 2, state.offset)
            sqlite3_bind_int64(statement, 3, state.size)
            sqlite3_bind_double(statement, 4, state.mtime)
            bindText(state.provider, at: 5, in: statement)
            bindText(state.model, at: 6, in: statement)
            sqlite3_bind_int64(statement, 7, Int64(state.snapshot.input))
            sqlite3_bind_int64(statement, 8, Int64(state.snapshot.cached))
            sqlite3_bind_int64(statement, 9, Int64(state.snapshot.output))
            sqlite3_bind_int64(statement, 10, Int64(state.snapshot.reasoning))
            sqlite3_bind_int64(statement, 11, Int64(state.snapshot.total))
            sqlite3_bind_int64(statement, 12, Int64(state.events))
            sqlite3_bind_int64(statement, 13, state.hasUsage ? 1 : 0)
            sqlite3_bind_double(statement, 14, Date().timeIntervalSince1970)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw currentError()
            }
        }
    }

    private func deleteTokenScanStates(_ paths: [String]) throws {
        guard !paths.isEmpty else { return }
        guard let database else { throw HistoryStoreError.noDatabase }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database,
            "DELETE FROM token_scan_state WHERE path = ?1;",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else {
            throw currentError()
        }
        defer { sqlite3_finalize(statement) }

        for path in paths {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            bindText(path, at: 1, in: statement)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw currentError()
            }
        }
    }

    private func insertAntigravitySeenSteps(_ steps: [(sessionID: String, stepIndex: Int)]) throws {
        guard !steps.isEmpty else { return }
        guard let database else { throw HistoryStoreError.noDatabase }

        let sql = "INSERT OR IGNORE INTO token_antigravity_steps (session_id, step_index) VALUES (?1, ?2);"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let statement else {
            throw currentError()
        }
        defer { sqlite3_finalize(statement) }

        for step in steps {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            bindText(step.sessionID, at: 1, in: statement)
            sqlite3_bind_int64(statement, 2, Int64(step.stepIndex))
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw currentError()
            }
        }
    }

    private func tokenMetaValueLocked(_ key: String) -> String? {
        guard let database else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(
            database,
            "SELECT value FROM token_meta WHERE key = ?1;",
            -1,
            &statement,
            nil
        ) == SQLITE_OK, let statement else {
            return nil
        }
        defer { sqlite3_finalize(statement) }
        bindText(key, at: 1, in: statement)

        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        return textColumn(statement, 0)
    }

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        guard let database else { throw HistoryStoreError.noDatabase }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw currentError()
        }
        return statement
    }

    private func textColumn(_ statement: OpaquePointer?, _ index: Int32) -> String? {
        guard let text = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: text)
    }

    private func bindText(_ value: String, at index: Int32, in statement: OpaquePointer?) {
        value.withCString { pointer in
            _ = sqlite3_bind_text(statement, index, pointer, -1, Self.sqliteTransient)
        }
    }

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}
