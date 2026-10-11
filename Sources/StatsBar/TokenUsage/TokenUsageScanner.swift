import Foundation

/// Incremental scanner for `~/.codex/sessions/**/*.jsonl` and
/// `~/.codex/archived_sessions/**/*.jsonl`.
///
/// Steady-state scans only `stat` every file; a changed file is read from its
/// stored offset, adjacent `token_count` snapshots are diffed and the deltas
/// are upserted into `token_usage_daily` keyed by local day + provider +
/// model. Runs on a private serial utility queue; database access goes through
/// HistoryStore, which serializes on its own connection queue.
final class TokenUsageScanner {
    struct Outcome {
        var newestRateLimit: RateLimitSnapshot?
    }

    private static let readChunkSize = 262_144
    private static let maximumReloadAttempts = 4

    private let historyStore: HistoryStore
    private let roots: [URL]
    private let queue = DispatchQueue(
        label: "com.example.StatsBar.tokenscan",
        qos: .utility
    )
    private let fileManager = FileManager.default

    init(historyStore: HistoryStore, roots: [URL]? = nil) {
        self.historyStore = historyStore
        self.roots = roots ?? Self.defaultRoots()
    }

    static func defaultRoots() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent(".codex/sessions", isDirectory: true),
            home.appendingPathComponent(".codex/archived_sessions", isDirectory: true)
        ]
    }

    /// `reset` clears scan state and aggregates first (the settings page's
    /// "rescan" button); completion runs on the main queue.
    func scan(reset: Bool, completion: @escaping (Outcome) -> Void) {
        queue.async {
            let outcome = self.performScan(reset: reset)
            DispatchQueue.main.async { completion(outcome) }
        }
    }

    private func performScan(reset: Bool) -> Outcome {
        if reset {
            historyStore.resetTokenUsage()
        }

        let files = discoverFiles()
        let storedStates = historyStore.loadTokenScanStates()
        let presentPaths = Set(files.map(\.path))
        let (states, removedPaths) = reconcileStates(
            storedStates,
            files: files,
            presentPaths: presentPaths
        )

        var deltas: [TokenUsageKey: TokenUsageCounts] = [:]
        var costs: [TokenUsageKey: Double] = [:]
        var updatedStates: [TokenScanStateRecord] = []
        var outcome = Outcome()

        for url in files {
            guard let state = processFile(
                at: url,
                previous: states[url.path],
                deltas: &deltas,
                costs: &costs,
                newestRateLimit: &outcome.newestRateLimit
            ) else {
                continue
            }
            updatedStates.append(state)
        }

        historyStore.applyTokenScan(
            deltas: deltas,
            costs: costs,
            updatedStates: updatedStates,
            removedPaths: removedPaths
        )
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

    /// Returns the updated state when the file was touched, or nil when the
    /// stat check says it is unchanged. Read or stat failures leave the
    /// previous state untouched.
    private func processFile(
        at url: URL,
        previous: TokenScanStateRecord?,
        deltas: inout [TokenUsageKey: TokenUsageCounts],
        costs: inout [TokenUsageKey: Double],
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

        for _ in 0..<Self.maximumReloadAttempts {
            while let chunk = try? handle.read(upToCount: Self.readChunkSize),
                  !chunk.isEmpty {
                framer.consume(chunk) { line in
                    self.apply(
                        line,
                        state: &state,
                        deltas: &deltas,
                        costs: &costs,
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
        newestRateLimit: inout RateLimitSnapshot?
    ) {
        switch CodexLogParser.parse(line: line) {
        case .sessionMeta(let provider):
            if let provider, !provider.isEmpty {
                state.provider = provider
            }

        case .turnContext(let model):
            if let model, !model.isEmpty {
                state.model = model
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
}
