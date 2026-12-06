import CSQLite
import Foundation

/// Normalizes Antigravity model identifiers for aggregation, UI display, and
/// pricing lookup.
///
/// Gemini models strip trailing thinking-effort suffixes (`-low`, `-medium`,
/// `-high`, `-xhigh`) and format hyphen-separated segments with leading capitals
/// (e.g. `gemini-4-neon-high` -> `Gemini-4-Neon`). Non-Gemini models (such as
/// Claude or GPT models routed through Antigravity) are preserved verbatim.
enum AntigravityModelNormalizer {
    static let unknownModel = "未知模型"

    private static let effortSuffixes = ["-xhigh", "-high", "-medium", "-low"]

    static func normalize(_ rawModel: String?) -> String {
        guard let rawModel else { return unknownModel }
        let trimmed = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return unknownModel }

        let lowered = trimmed.lowercased()
        guard lowered.hasPrefix("gemini-") else {
            return trimmed
        }

        var base = lowered
        for suffix in effortSuffixes where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
            break
        }

        let formatted = base
            .split(separator: "-", omittingEmptySubsequences: false)
            .map { part -> String in
                guard let first = part.first else { return "" }
                return String(first).uppercased() + part.dropFirst().lowercased()
            }
            .joined(separator: "-")

        return formatted.isEmpty ? unknownModel : formatted
    }
}

/// A parsed line of `~/.gemini/antigravity-cli/brain/<id>/.system_generated/logs/transcript.jsonl`.
enum AntigravityLogRecord {
    case usage(stepIndex: Int, model: String, counts: TokenUsageCounts, timestamp: Date?)
    case userInput(String)
}

enum AntigravityLogParser {
    static func parse(line: Data) -> AntigravityLogRecord? {
        guard !line.isEmpty,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: line) else {
            return nil
        }

        switch envelope.type {
        case "PLANNER_RESPONSE", "CHECKPOINT":
            // Exclude ERROR or incomplete steps whose billing is unverified.
            guard envelope.status == "DONE",
                  let stepIndex = envelope.stepIndex else {
                return nil
            }
            guard envelope.inputTokens != nil
                    || envelope.cacheReadTokens != nil
                    || envelope.outputTokens != nil else {
                return nil
            }

            let input = max(0, envelope.inputTokens ?? 0)
            let cached = max(0, envelope.cacheReadTokens ?? 0)
            let output = max(0, envelope.outputTokens ?? 0)
            let total = input + cached + output
            guard total > 0 else { return nil }

            let model = AntigravityModelNormalizer.normalize(envelope.model)
            let counts = TokenUsageCounts(
                input: input,
                cached: cached,
                output: output,
                reasoning: 0,
                total: total
            )
            return .usage(
                stepIndex: stepIndex,
                model: model,
                counts: counts,
                timestamp: CodexLogParser.parseTimestamp(envelope.createdAt)
            )

        case "USER_INPUT":
            guard let content = envelope.content,
                  let title = extractUserTitle(from: content) else {
                return nil
            }
            return .userInput(title)

        default:
            return nil
        }
    }

    static func extractUserTitle(from content: String) -> String? {
        var text = content
            .replacingOccurrences(of: #"(?i)</?USER_REQUEST>"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // Skip internal Orca / system preamble wrappers so summary DB or session ID wins.
        if text.hasPrefix("[Orca:")
            || text.hasPrefix("You are working inside Orca")
            || text.hasPrefix("──── From:") {
            return nil
        }

        // Take the first non-empty line and strip leading Markdown heading markers.
        let firstLine = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? text
        text = firstLine
            .replacingOccurrences(of: #"^#+\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return String(text.prefix(60))
    }

    private struct Envelope: Decodable {
        let stepIndex: Int?
        let type: String?
        let status: String?
        let model: String?
        let createdAt: String?
        let inputTokens: Int?
        let cacheReadTokens: Int?
        let outputTokens: Int?
        let content: String?

        enum CodingKeys: String, CodingKey {
            case stepIndex = "step_index"
            case type
            case status
            case model
            case createdAt = "created_at"
            case inputTokens = "input_tokens"
            case cacheReadTokens = "cache_read_tokens"
            case outputTokens = "output_tokens"
            case content
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            stepIndex = try? container.decodeIfPresent(Int.self, forKey: .stepIndex)
            type = try? container.decodeIfPresent(String.self, forKey: .type)
            status = try? container.decodeIfPresent(String.self, forKey: .status)
            model = try? container.decodeIfPresent(String.self, forKey: .model)
            createdAt = try? container.decodeIfPresent(String.self, forKey: .createdAt)
            inputTokens = try? container.decodeIfPresent(Int.self, forKey: .inputTokens)
            cacheReadTokens = try? container.decodeIfPresent(Int.self, forKey: .cacheReadTokens)
            outputTokens = try? container.decodeIfPresent(Int.self, forKey: .outputTokens)
            content = try? container.decodeIfPresent(String.self, forKey: .content)
        }
    }
}

/// Read-only cached lookup for Antigravity CLI conversation titles from
/// `~/.gemini/antigravity-cli/conversation_summaries.db`.
final class AntigravityTitleLookup {
    private struct FileSignature: Equatable {
        let size: Int64
        let modifiedAt: TimeInterval
        let walSize: Int64?
        let walModifiedAt: TimeInterval?
    }

    private let databaseURL: URL
    private let fileManager = FileManager.default
    private var signature: FileSignature?
    private var titles: [String: String] = [:]
    private var lookedUpIDs = Set<String>()

    init(databaseURL: URL? = nil) {
        self.databaseURL = databaseURL
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".gemini/antigravity-cli/conversation_summaries.db")
    }

    func titles(for sessionIDs: Set<String>) -> [String: String] {
        guard !sessionIDs.isEmpty, fileManager.fileExists(atPath: databaseURL.path) else {
            return [:]
        }
        let currentSignature = fileSignature()
        if signature != currentSignature {
            signature = currentSignature
            titles.removeAll(keepingCapacity: true)
            lookedUpIDs.removeAll(keepingCapacity: true)
        }
        let unresolvedIDs = sessionIDs.subtracting(lookedUpIDs)
        if !unresolvedIDs.isEmpty {
            loadTitles(for: unresolvedIDs)
            lookedUpIDs.formUnion(unresolvedIDs)
        }
        return titles.filter { sessionIDs.contains($0.key) }
    }

    private func loadTitles(for sessionIDs: Set<String>) {
        var database: OpaquePointer?
        let openResult = sqlite3_open_v2(
            databaseURL.path,
            &database,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
            nil
        )
        guard openResult == SQLITE_OK, let database else {
            if let database { sqlite3_close(database) }
            return
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 100)

        let sortedIDs = sessionIDs.sorted()
        let batchSize = 400
        for start in stride(from: 0, to: sortedIDs.count, by: batchSize) {
            let batch = Array(sortedIDs[start..<min(start + batchSize, sortedIDs.count)])
            let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
            let sql = "SELECT conversation_id, title FROM conversation_summaries WHERE conversation_id IN (\(placeholders)) AND title IS NOT NULL AND title != '';"

            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                  let statement else {
                continue
            }
            defer { sqlite3_finalize(statement) }

            for (index, id) in batch.enumerated() {
                id.withCString { pointer in
                    _ = sqlite3_bind_text(
                        statement,
                        Int32(index + 1),
                        pointer,
                        -1,
                        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                    )
                }
            }

            while sqlite3_step(statement) == SQLITE_ROW {
                guard let idPointer = sqlite3_column_text(statement, 0),
                      let titlePointer = sqlite3_column_text(statement, 1) else {
                    continue
                }
                let id = String(cString: idPointer)
                let rawTitle = String(cString: titlePointer)
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawTitle.isEmpty {
                    titles[id] = String(rawTitle.prefix(60))
                }
            }
        }
    }

    private func fileSignature() -> FileSignature {
        let attrs = try? fileManager.attributesOfItem(atPath: databaseURL.path)
        let walAttrs = try? fileManager.attributesOfItem(atPath: databaseURL.path + "-wal")
        return FileSignature(
            size: (attrs?[.size] as? NSNumber)?.int64Value ?? -1,
            modifiedAt: (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0,
            walSize: (walAttrs?[.size] as? NSNumber)?.int64Value,
            walModifiedAt: (walAttrs?[.modificationDate] as? Date)?.timeIntervalSince1970
        )
    }
}
