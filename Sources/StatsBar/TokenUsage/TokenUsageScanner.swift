import Foundation

/// Incremental scanner for Codex session logs (`~/.codex/sessions/**/*.jsonl`,
/// `~/.codex/archived_sessions/**/*.jsonl`) and Antigravity CLI transcripts
/// (`~/.gemini/antigravity-cli/brain/<id>/.system_generated/logs/transcript.jsonl`
/// and `~/Library/Application Support/orca/agy-sessions/<hash>/brain/<id>/.system_generated/logs/transcript.jsonl`).
///
/// Steady-state scans only `stat` every file; a changed file is read from its
/// stored offset, deltas are upserted into `token_usage_daily` keyed by local
/// day + provider + model, and Antigravity steps are deduplicated by
/// `(session_id, step_index)`. Runs on a private serial utility queue;
/// database access goes through HistoryStore, which serializes on its own
/// connection queue.
final class TokenUsageScanner {
    struct Outcome {
        var newestRateLimit: RateLimitSnapshot?
    }

    private struct SessionAccumulator {
        var provider: String
        var model: String
        var title: String
        var totalTokens: Int64
        var firstEventAt: Date
        var lastEventAt: Date

        func record(id: String, preferredTitle: String? = nil) -> TokenSessionRecord {
            TokenSessionRecord(
                sessionID: id,
                provider: provider,
                model: model,
                title: preferredTitle ?? title,
                totalTokens: totalTokens,
                firstEventAt: firstEventAt,
                lastEventAt: lastEventAt
            )
        }
    }

    private struct AntigravityTranscriptEntry {
        let sessionID: String
        let url: URL
        /// `nil` uses the primary `antigravityTitles` lookup (`~/.gemini/antigravity-cli/conversation_summaries.db`);
        /// non-nil points to an Orca isolated `<hash>/conversation_summaries.db`.
        let summaryDatabaseURL: URL?
    }

    private static let readChunkSize = 262_144
    private static let maximumReloadAttempts = 4

    private let historyStore: HistoryStore
    private let roots: [URL]
    private let antigravityRoot: URL
    private let antigravityOrcaSessionsRoot: URL
    private let threadTitles = CodexThreadTitleLookup()
    private let antigravityTitles: AntigravityTitleLookup
    private var antigravityOrcaTitleLookups: [URL: AntigravityTitleLookup] = [:]
    private let queue = DispatchQueue(
        label: "com.example.StatsBar.tokenscan",
        qos: .utility
    )
    private let fileManager = FileManager.default

    init(
        historyStore: HistoryStore,
        roots: [URL]? = nil,
        antigravityRoot: URL? = nil,
        antigravityOrcaSessionsRoot: URL? = nil,
        antigravityTitles: AntigravityTitleLookup? = nil
    ) {
        self.historyStore = historyStore
        self.roots = roots ?? Self.defaultRoots()
        let resolvedAntigravityRoot = antigravityRoot ?? Self.defaultAntigravityRoot()
        self.antigravityRoot = resolvedAntigravityRoot
        self.antigravityOrcaSessionsRoot = antigravityOrcaSessionsRoot
            ?? Self.defaultAntigravityOrcaSessionsRoot()
        self.antigravityTitles = antigravityTitles
            ?? AntigravityTitleLookup(
                databaseURL: resolvedAntigravityRoot
                    .deletingLastPathComponent()
                    .appendingPathComponent("conversation_summaries.db")
            )
    }

    static func defaultRoots() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent(".codex/sessions", isDirectory: true),
            home.appendingPathComponent(".codex/archived_sessions", isDirectory: true)
        ]
    }

    static func defaultAntigravityRoot() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity-cli/brain", isDirectory: true)
    }

    static func defaultAntigravityOrcaSessionsRoot() -> URL {
        let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return applicationSupport
            .appendingPathComponent("orca/agy-sessions", isDirectory: true)
    }

    /// `reset` clears scan state and aggregates first (the settings page's
    /// "rescan" button); completion runs on the main queue.
    func scan(reset: Bool, includeAntigravity: Bool = true, completion: @escaping (Outcome) -> Void) {
        queue.async {
            let outcome = self.performScan(reset: reset, includeAntigravity: includeAntigravity)
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    private func performScan(reset: Bool, includeAntigravity: Bool) -> Outcome {
        if reset {
            historyStore.resetTokenUsage()
        }

        let files = discoverFiles()
        migrateSessionTitlesIfNeeded(files: files)
        if historyStore.tokenSessionsNeedBackfill(), historyStore.tokenSessionsAreEmpty() {
            backfillTokenSessions(files: files)
        }

        let storedStates = historyStore.loadTokenScanStates()
        let antigravityPrefixes = [
            antigravityRoot.standardizedFileURL.path + "/",
            antigravityOrcaSessionsRoot.standardizedFileURL.path + "/"
        ]
        var codexStoredStates: [String: TokenScanStateRecord] = [:]
        var antigravityStoredStates: [String: TokenScanStateRecord] = [:]
        for (path, state) in storedStates {
            if state.provider == TokenProviderGroup.antigravity.rawValue
                || antigravityPrefixes.contains(where: { path.hasPrefix($0) }) {
                antigravityStoredStates[path] = state
            } else {
                codexStoredStates[path] = state
            }
        }

        let presentPaths = Set(files.map(\.path))
        let (states, codexRemovedPaths) = reconcileStates(
            codexStoredStates,
            files: files,
            presentPaths: presentPaths
        )

        var deltas: [TokenUsageKey: TokenUsageCounts] = [:]
        var costs: [TokenUsageKey: Double] = [:]
        var sessions: [String: SessionAccumulator] = [:]
        var updatedStates: [TokenScanStateRecord] = []
        var removedPaths = codexRemovedPaths
        var antigravitySteps: [(sessionID: String, stepIndex: Int)] = []
        var outcome = Outcome()

        for url in files {
            guard let state = processFile(
                at: url,
                previous: states[url.path],
                deltas: &deltas,
                costs: &costs,
                sessions: &sessions,
                newestRateLimit: &outcome.newestRateLimit
            ) else {
                continue
            }
            updatedStates.append(state)
        }

        var antigravitySessions: [String: SessionAccumulator] = [:]
        var antigravitySessionSummaryDBs: [String: [URL?]] = [:]
        if includeAntigravity {
            let agFiles = discoverAntigravityFiles()
            let agPresentPaths = Set(agFiles.map { $0.url.path })
            let activeOrcaSummaryDBs = Set(agFiles.compactMap(\.summaryDatabaseURL))
            antigravityOrcaTitleLookups = antigravityOrcaTitleLookups.filter {
                activeOrcaSummaryDBs.contains($0.key)
            }
            for path in antigravityStoredStates.keys where !agPresentPaths.contains(path) {
                removedPaths.append(path)
            }
            var seenStepsBySession: [String: Set<Int>] = [:]
            for entry in agFiles {
                guard let state = processAntigravityFile(
                    at: entry.url,
                    sessionID: entry.sessionID,
                    previous: antigravityStoredStates[entry.url.path],
                    seenStepsBySession: &seenStepsBySession,
                    deltas: &deltas,
                    costs: &costs,
                    sessions: &antigravitySessions,
                    newSteps: &antigravitySteps
                ) else {
                    continue
                }
                updatedStates.append(state)
                if antigravitySessions[entry.sessionID] != nil {
                    var databases = antigravitySessionSummaryDBs[entry.sessionID] ?? []
                    if !databases.contains(entry.summaryDatabaseURL) {
                        databases.append(entry.summaryDatabaseURL)
                    }
                    antigravitySessionSummaryDBs[entry.sessionID] = databases
                }
            }
        }

        let authoritativeTitles = threadTitles.titles(for: Set(sessions.keys))
        var sessionRecords = sessions.map { id, session in
            session.record(id: id, preferredTitle: authoritativeTitles[id])
        }
        if !antigravitySessions.isEmpty {
            let agSummaryTitles = resolveAntigravityTitles(
                for: Set(antigravitySessions.keys),
                summaryDBsBySession: antigravitySessionSummaryDBs
            )
            sessionRecords.append(contentsOf: antigravitySessions.map { id, session in
                session.record(id: id, preferredTitle: agSummaryTitles[id])
            })
        }

        historyStore.applyTokenScan(
            deltas: deltas,
            costs: costs,
            sessionRecords: sessionRecords,
            updatedStates: updatedStates,
            removedPaths: removedPaths,
            antigravitySteps: antigravitySteps
        )
        if storedStates.isEmpty {
            historyStore.completeTokenSessionBackfill()
        }
        historyStore.setTokenLastScanAt(Date())
        return outcome
    }

    /// Carries per-file state across a move (same file name, different
    /// directory) — Codex archives sessions by moving them from
    /// `sessions/` to `archived_sessions/`, and a path-keyed state would
    /// otherwise re-count the whole file. The carried state forces one
    /// stat-mismatch pass so the new path is persisted; since the offset is
    /// unchanged that pass reads nothing.
    private func reconcileStates(
        _ storedStates: [String: TokenScanStateRecord],
        files: [URL],
        presentPaths: Set<String>
    ) -> ([String: TokenScanStateRecord], [String]) {
        var states: [String: TokenScanStateRecord] = [:]
        var removedPaths: [String] = []

        var candidatesByName: [String: [URL]] = [:]
        for url in files {
            candidatesByName[url.lastPathComponent, default: []].append(url)
        }

        for (path, state) in storedStates {
            if presentPaths.contains(path) {
                states[path] = state
                continue
            }
            removedPaths.append(path)

            let name = (path as NSString).lastPathComponent
            guard let candidates = candidatesByName[name],
                  candidates.count == 1,
                  let newURL = candidates.first else {
                continue
            }
            var moved = state
            moved.path = newURL.path
            moved.size = -1
            states[newURL.path] = moved
        }
        return (states, removedPaths)
    }

    private func discoverFiles() -> [URL] {
        var files: [URL] = []
        for root in roots {
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else {
                continue
            }
            for case let url as URL in enumerator where url.pathExtension == "jsonl" {
                files.append(url)
            }
        }
        return files.sorted { $0.path < $1.path }
    }

    /// Discovers only `.system_generated/logs/transcript.jsonl` under:
    /// 1. `~/.gemini/antigravity-cli/brain/<conversation-id>/`
    /// 2. `~/Library/Application Support/orca/agy-sessions/<hash>/brain/<conversation-id>/`
    /// Never reads `transcript_full.jsonl`, `chunks/`, `media/`, other
    /// `~/.gemini/antigravity*` trees, or any credential files in session roots.
    private func discoverAntigravityFiles() -> [AntigravityTranscriptEntry] {
        var results = discoverAntigravityFiles(
            inBrainRoot: antigravityRoot,
            summaryDatabaseURL: nil
        )

        let orcaRoot = antigravityOrcaSessionsRoot.standardizedFileURL
        if let sessionContainers = try? fileManager.contentsOfDirectory(
            at: orcaRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for container in sessionContainers {
                guard (try? container.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                    continue
                }
                let brainRoot = container.appendingPathComponent("brain", isDirectory: true)
                let summaryDatabaseURL = container
                    .appendingPathComponent("conversation_summaries.db", isDirectory: false)
                    .standardizedFileURL
                results.append(contentsOf: discoverAntigravityFiles(
                    inBrainRoot: brainRoot,
                    summaryDatabaseURL: summaryDatabaseURL
                ))
            }
        }

        return results.sorted { $0.url.path < $1.url.path }
    }

    private func discoverAntigravityFiles(
        inBrainRoot brainRoot: URL,
        summaryDatabaseURL: URL?
    ) -> [AntigravityTranscriptEntry] {
        let root = brainRoot.standardizedFileURL
        guard let children = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var results: [AntigravityTranscriptEntry] = []
        for directory in children {
            guard (try? directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
                continue
            }
            let sessionID = directory.lastPathComponent
            let transcriptURL = directory
                .appendingPathComponent(".system_generated", isDirectory: true)
                .appendingPathComponent("logs", isDirectory: true)
                .appendingPathComponent("transcript.jsonl", isDirectory: false)
                .standardizedFileURL
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: transcriptURL.path, isDirectory: &isDirectory),
               !isDirectory.boolValue {
                results.append(AntigravityTranscriptEntry(
                    sessionID: sessionID,
                    url: transcriptURL,
                    summaryDatabaseURL: summaryDatabaseURL
                ))
            }
        }
        return results
    }

    private func resolveAntigravityTitles(
        for sessionIDs: Set<String>,
        summaryDBsBySession: [String: [URL?]]
    ) -> [String: String] {
        var primaryIDs = Set<String>()
        var orcaIDsByDB: [URL: Set<String>] = [:]
        for id in sessionIDs {
            let candidates = summaryDBsBySession[id] ?? [nil]
            for dbURL in candidates {
                if let dbURL {
                    orcaIDsByDB[dbURL, default: []].insert(id)
                } else {
                    primaryIDs.insert(id)
                }
            }
        }

        let primaryTitles = primaryIDs.isEmpty ? [:] : antigravityTitles.titles(for: primaryIDs)
        var orcaTitlesByDB: [URL: [String: String]] = [:]
        for (dbURL, ids) in orcaIDsByDB {
            let lookup = antigravityOrcaTitleLookups[dbURL] ?? {
                let created = AntigravityTitleLookup(databaseURL: dbURL)
                antigravityOrcaTitleLookups[dbURL] = created
                return created
            }()
            orcaTitlesByDB[dbURL] = lookup.titles(for: ids)
        }

        var resolved: [String: String] = [:]
        for id in sessionIDs {
            for dbURL in summaryDBsBySession[id] ?? [nil] {
                let candidate = dbURL.map { orcaTitlesByDB[$0]?[id] } ?? primaryTitles[id]
                if let title = candidate, !title.isEmpty {
                    resolved[id] = title
                    break
                }
            }
        }
        return resolved
    }

    private func processAntigravityFile(
        at url: URL,
        sessionID: String,
        previous: TokenScanStateRecord?,
        seenStepsBySession: inout [String: Set<Int>],
        deltas: inout [TokenUsageKey: TokenUsageCounts],
        costs: inout [TokenUsageKey: Double],
        sessions: inout [String: SessionAccumulator],
        newSteps: inout [(sessionID: String, stepIndex: Int)]
    ) -> TokenScanStateRecord? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let modified = attributes[.modificationDate] as? Date else {
            return nil
        }
        let mtime = modified.timeIntervalSince1970

        var state = previous ?? TokenScanStateRecord(path: url.path)
        if let previous, previous.size == size, previous.mtime == mtime {
            return nil
        }

        var startOffset = state.offset
        if size < startOffset {
            startOffset = 0
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        if startOffset > 0 {
            try? handle.seek(toOffset: UInt64(startOffset))
        }

        var seenSteps = seenStepsBySession[sessionID]
            ?? historyStore.loadAntigravitySeenSteps(for: sessionID)
        defer { seenStepsBySession[sessionID] = seenSteps }
        var framer = JSONLLineFramer()
        var finalSize = size
        var finalMtime = mtime
        var fallbackTitle: String?

        for _ in 0..<Self.maximumReloadAttempts {
            while let chunk = try? handle.read(upToCount: Self.readChunkSize),
                  !chunk.isEmpty {
                framer.consume(chunk) { line in
                    self.applyAntigravity(
                        line,
                        sessionID: sessionID,
                        state: &state,
                        seenSteps: &seenSteps,
                        newSteps: &newSteps,
                        deltas: &deltas,
                        costs: &costs,
                        sessions: &sessions,
                        fallbackTitle: &fallbackTitle
                    )
                }
            }

            guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
                  let currentSize = (attributes[.size] as? NSNumber)?.int64Value else {
                break
            }
            finalSize = currentSize
            if let modified = attributes[.modificationDate] as? Date {
                finalMtime = modified.timeIntervalSince1970
            }
            if currentSize <= startOffset + Int64(framer.consumedBytes) {
                break
            }
        }

        state.provider = TokenProviderGroup.antigravity.rawValue
        state.offset = startOffset + Int64(framer.consumedBytes)
        state.size = finalSize
        state.mtime = finalMtime
        return state
    }

    private func applyAntigravity(
        _ line: Data,
        sessionID: String,
        state: inout TokenScanStateRecord,
        seenSteps: inout Set<Int>,
        newSteps: inout [(sessionID: String, stepIndex: Int)],
        deltas: inout [TokenUsageKey: TokenUsageCounts],
        costs: inout [TokenUsageKey: Double],
        sessions: inout [String: SessionAccumulator],
        fallbackTitle: inout String?
    ) {
        switch AntigravityLogParser.parse(line: line) {
        case .userInput(let title):
            if fallbackTitle == nil {
                fallbackTitle = title
                if var session = sessions[sessionID], session.title == sessionID {
                    session.title = title
                    sessions[sessionID] = session
                }
            }

        case .usage(let stepIndex, let model, let counts, let timestamp):
            guard seenSteps.insert(stepIndex).inserted else {
                return
            }
            newSteps.append((sessionID: sessionID, stepIndex: stepIndex))
            state.events += 1
            state.hasUsage = true
            state.provider = TokenProviderGroup.antigravity.rawValue
            if model != AntigravityModelNormalizer.unknownModel {
                state.model = model
            }

            let eventAt = timestamp ?? Date()
            let day = TokenUsageDay.string(from: eventAt)
            let key = TokenUsageKey(
                day: day,
                provider: .antigravity,
                model: model
            )
            deltas[key, default: .zero] += counts
            if let cost = TokenPricing.estimatedCost(counts, model: model, at: eventAt) {
                costs[key, default: 0] += cost
            }

            let preferredModel = model != AntigravityModelNormalizer.unknownModel
                ? model
                : (state.model.isEmpty ? AntigravityModelNormalizer.unknownModel : state.model)
            var session = sessions[sessionID] ?? SessionAccumulator(
                provider: TokenProviderGroup.antigravity.rawValue,
                model: preferredModel,
                title: fallbackTitle ?? sessionID,
                totalTokens: 0,
                firstEventAt: eventAt,
                lastEventAt: eventAt
            )
            session.provider = TokenProviderGroup.antigravity.rawValue
            if preferredModel != AntigravityModelNormalizer.unknownModel {
                session.model = preferredModel
            }
            if let fallbackTitle, session.title == sessionID {
                session.title = fallbackTitle
            }
            session.totalTokens += Int64(counts.total)
            session.firstEventAt = min(session.firstEventAt, eventAt)
            session.lastEventAt = max(session.lastEventAt, eventAt)
            sessions[sessionID] = session

        case nil:
            break
        }
    }

    /// Returns the updated state when the file was touched, or nil when the
    /// stat check says it is unchanged. Read or stat failures leave the
    /// previous state untouched.
    private func processFile(
        at url: URL,
        previous: TokenScanStateRecord?,
        deltas: inout [TokenUsageKey: TokenUsageCounts],
        costs: inout [TokenUsageKey: Double],
        sessions: inout [String: SessionAccumulator],
        newestRateLimit: inout RateLimitSnapshot?
    ) -> TokenScanStateRecord? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let size = (attributes[.size] as? NSNumber)?.int64Value,
              let modified = attributes[.modificationDate] as? Date else {
            return nil
        }
        let mtime = modified.timeIntervalSince1970

        var state = previous ?? TokenScanStateRecord(path: url.path)
        if let previous, previous.size == size, previous.mtime == mtime {
            return nil
        }

        var startOffset = state.offset
        if size < startOffset {
            // File was truncated or replaced: read it from the beginning and
            // let the negative cumulative delta count the current snapshot.
            startOffset = 0
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        if startOffset > 0 {
            try? handle.seek(toOffset: UInt64(startOffset))
        }

        var framer = JSONLLineFramer()
        var finalSize = size
        var finalMtime = mtime
        var title: String?
        var sessionID = Self.sessionID(from: url)

        for _ in 0..<Self.maximumReloadAttempts {
            while let chunk = try? handle.read(upToCount: Self.readChunkSize),
                  !chunk.isEmpty {
                framer.consume(chunk) { line in
                    self.apply(
                        line,
                        state: &state,
                        deltas: &deltas,
                        costs: &costs,
                        sessions: &sessions,
                        sessionID: &sessionID,
                        title: &title,
                        newestRateLimit: &newestRateLimit
                    )
                }
            }

            guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
                  let currentSize = (attributes[.size] as? NSNumber)?.int64Value else {
                break
            }
            finalSize = currentSize
            if let modified = attributes[.modificationDate] as? Date {
                finalMtime = modified.timeIntervalSince1970
            }
            if currentSize <= startOffset + Int64(framer.consumedBytes) {
                break
            }
        }

        state.offset = startOffset + Int64(framer.consumedBytes)
        state.size = finalSize
        state.mtime = finalMtime
        return state
    }

    private func apply(
        _ line: Data,
        state: inout TokenScanStateRecord,
        deltas: inout [TokenUsageKey: TokenUsageCounts],
        costs: inout [TokenUsageKey: Double],
        sessions: inout [String: SessionAccumulator],
        sessionID: inout String,
        title: inout String?,
        newestRateLimit: inout RateLimitSnapshot?
    ) {
        switch CodexLogParser.parse(line: line) {
        case .sessionMeta(let id, let provider):
            if let id, !id.isEmpty { sessionID = id }
            if let provider, !provider.isEmpty {
                state.provider = provider
            }

        case .turnContext(let model):
            if let model, !model.isEmpty {
                state.model = model
            }

        case .userMessage(let text):
            if title == nil, let realTitle = CodexSessionTitle.fromUserMessage(text) {
                title = realTitle
                if var session = sessions[sessionID], session.title.hasPrefix("会话 ") {
                    session.title = realTitle
                    sessions[sessionID] = session
                }
            }

        case .tokenCount(let usage, let rateLimits, let timestamp):
            let delta = TokenUsageCounts.delta(from: usage, minus: state.snapshot)
            state.snapshot = usage
            state.events += 1
            if usage.hasAnyValue {
                state.hasUsage = true
            }

            let group = TokenProviderGroup(provider: state.provider, model: state.model)
            if !delta.isEmpty {
                let day = TokenUsageDay.string(from: timestamp ?? Date())
                let key = TokenUsageKey(
                    day: day,
                    provider: group,
                    model: state.model.isEmpty ? "未知" : state.model
                )
                deltas[key, default: .zero] += delta
                // Priced per event so peak/valley models bill by the
                // window each delta actually happened in.
                if let cost = TokenPricing.estimatedCost(
                    delta, model: key.model, at: timestamp ?? Date()
                ) {
                    costs[key, default: 0] += cost
                }
            }

            let eventAt = timestamp ?? Date()
            var session = sessions[sessionID] ?? SessionAccumulator(
                provider: state.provider,
                model: state.model,
                title: title ?? CodexSessionTitle.fallback(startedAt: eventAt),
                totalTokens: 0,
                firstEventAt: eventAt,
                lastEventAt: eventAt
            )
            session.provider = state.provider
            session.model = state.model
            if let title, session.title.hasPrefix("会话 ") { session.title = title }
            session.totalTokens += Int64(delta.total)
            session.firstEventAt = min(session.firstEventAt, eventAt)
            session.lastEventAt = max(session.lastEventAt, eventAt)
            sessions[sessionID] = session

            if group == .gpt, let rateLimits, let timestamp {
                let snapshot = RateLimitSnapshot(
                    primary: rateLimits.primary,
                    secondary: rateLimits.secondary,
                    capturedAt: timestamp
                )
                if newestRateLimit == nil
                    || snapshot.capturedAt > newestRateLimit!.capturedAt {
                    newestRateLimit = snapshot
                }
            }

        case nil:
            break
        }
    }

    private func backfillTokenSessions(files: [URL]) {
        var sessions: [String: SessionAccumulator] = [:]
        for url in files {
            guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            var provider = ""
            var model = ""
            var snapshot = TokenUsageVector.zero
            var title: String?
            var sessionID = Self.sessionID(from: url)
            var framer = JSONLLineFramer()
            let consumeLine: (Data) -> Void = { line in
                switch CodexLogParser.parse(line: line) {
                case .sessionMeta(let id, let value):
                    if let id, !id.isEmpty { sessionID = id }
                    if let value, !value.isEmpty { provider = value }
                case .turnContext(let value):
                    if let value, !value.isEmpty { model = value }
                case .userMessage(let value):
                    if title == nil, let realTitle = CodexSessionTitle.fromUserMessage(value) {
                        title = realTitle
                        if var session = sessions[sessionID], session.title.hasPrefix("会话 ") {
                            session.title = realTitle
                            sessions[sessionID] = session
                        }
                    }
                case .tokenCount(let usage, _, let timestamp):
                    let delta = TokenUsageCounts.delta(from: usage, minus: snapshot)
                    snapshot = usage
                    let eventAt = timestamp ?? Date()
                    var session = sessions[sessionID] ?? SessionAccumulator(
                        provider: provider,
                        model: model,
                        title: title ?? CodexSessionTitle.fallback(startedAt: eventAt),
                        totalTokens: 0,
                        firstEventAt: eventAt,
                        lastEventAt: eventAt
                    )
                    session.provider = provider
                    session.model = model
                    if let title, session.title.hasPrefix("会话 ") { session.title = title }
                    session.totalTokens += Int64(delta.total)
                    session.firstEventAt = min(session.firstEventAt, eventAt)
                    session.lastEventAt = max(session.lastEventAt, eventAt)
                    sessions[sessionID] = session
                case nil:
                    break
                }
            }
            while let chunk = try? handle.read(upToCount: Self.readChunkSize), !chunk.isEmpty {
                framer.consume(chunk, consumeLine)
            }
        }
        let authoritativeTitles = threadTitles.titles(for: Set(sessions.keys))
        historyStore.replaceTokenSessions(sessions.map { id, session in
            session.record(id: id, preferredTitle: authoritativeTitles[id])
        })
    }

    private func migrateSessionTitlesIfNeeded(files: [URL]) {
        guard historyStore.tokenSessionTitlesNeedMigration() else { return }
        var filesBySessionID: [String: URL] = [:]
        var sessionIDChanges: [String: String] = [:]
        for file in files {
            let oldID = file.deletingPathExtension().lastPathComponent
            let sessionID = Self.sessionID(from: file)
            filesBySessionID[sessionID] = file
            if oldID != sessionID { sessionIDChanges[oldID] = sessionID }
        }
        historyStore.renameTokenSessionIDs(sessionIDChanges)
        let existingSessions = historyStore.tokenSessions(limit: 300)
        let titles = threadTitles.titles(for: Set(existingSessions.map(\.sessionID)))
        historyStore.updateTokenSessionTitles(titles)

        let invalidSessions = historyStore.tokenSessionsNeedingTitleRepair()
        var repairs: [String: String] = [:]
        for session in invalidSessions {
            let parsed = filesBySessionID[session.sessionID].flatMap(firstRealUserTitle(in:))
            repairs[session.sessionID] = parsed ?? CodexSessionTitle.fallback(startedAt: session.firstEventAt)
        }
        historyStore.updateTokenSessionTitles(repairs)
        historyStore.completeTokenSessionTitleMigration()
    }

    private func firstRealUserTitle(in url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var framer = JSONLLineFramer()
        var result: String?
        while result == nil,
              let chunk = try? handle.read(upToCount: Self.readChunkSize),
              !chunk.isEmpty {
            framer.consume(chunk) { line in
                guard result == nil,
                      case .userMessage(let text) = CodexLogParser.parse(line: line) else { return }
                result = CodexSessionTitle.fromUserMessage(text)
            }
        }
        return result
    }

    private static func sessionID(from url: URL) -> String {
        let stem = url.deletingPathExtension().lastPathComponent
        guard let match = stem.range(
            of: #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#,
            options: .regularExpression
        ) else {
            return stem
        }
        return String(stem[match])
    }
}
