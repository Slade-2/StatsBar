import CSQLite
import Foundation

enum CodexSessionTitle {
    private static let injectionTagPattern = #"(?is)<(INSTRUCTIONS|environment_context|permissions|skills_instructions|developer_instructions|codex_apps_open_page|external_codex_apps_open_page|agent_instructions|system_reminder|task_context|user_info|app_context)\b[^>]*>.*?</\1\s*>"#
    private static let injectionTagStartPattern = #"(?i)^\s*<\s*(?:INSTRUCTIONS|environment_context|permissions|skills_instructions|developer_instructions|codex_apps_open_page|external_codex_apps_open_page|agent_instructions|system_reminder|task_context|user_info|app_context)\b"#
    private static let userPromptHeadingPattern = #"(?im)^\s*#{1,6}\s*(?:my request|user request|用户请求|本轮需求|需求)\s*:?[ \t]*$"#

    static func fromUserMessage(_ message: String) -> String? {
        var text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        let startsWithAgents = text.range(
            of: #"(?i)^\s*#\s*AGENTS\.md instructions\b"#,
            options: .regularExpression
        ) != nil
        if startsWithAgents {
            if let range = text.range(of: userPromptHeadingPattern, options: .regularExpression) {
                text = String(text[range.upperBound...])
            } else if text.range(of: #"(?is)<INSTRUCTIONS\b[^>]*>.*?</INSTRUCTIONS\s*>"#, options: .regularExpression) != nil {
                text = text.replacingOccurrences(
                    of: #"(?im)^\s*#\s*AGENTS\.md instructions[^\r\n]*(?:\r?\n|$)"#,
                    with: "",
                    options: .regularExpression
                )
            } else {
                return nil
            }
        }

        text = text.replacingOccurrences(
            of: injectionTagPattern,
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"(?im)^\s*#\s*AGENTS\.md instructions[^\r\n]*(?:\r?\n|$)"#,
            with: " ",
            options: .regularExpression
        )
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              text.range(
                of: #"(?i)^#\s*AGENTS\.md instructions\b"#,
                options: .regularExpression
              ) == nil,
              text.range(of: injectionTagStartPattern, options: .regularExpression) == nil else {
            return nil
        }

        return normalized(text)
    }

    static func fromThreadTitle(_ title: String) -> String? {
        let lowered = title.lowercased()
        guard !lowered.contains("<instructions")
                && !lowered.contains("<environment_context") else {
            return nil
        }
        return normalized(title)
    }

    static func fallback(startedAt: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MM-dd HH:mm"
        return "会话 \(formatter.string(from: startedAt))"
    }

    private static func normalized(_ value: String) -> String? {
        var text = value
        text = text.replacingOccurrences(
            of: injectionTagPattern,
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"(?m)^\s*#+\s*"#,
            with: "",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"\s+"#,
            with: " ",
            options: .regularExpression
        )
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return String(text.prefix(60))
    }
}

/// Read-only, cached lookup for Codex desktop's authoritative sidebar titles.
/// SQLite is only opened when a session log changes or a title migration runs.
final class CodexThreadTitleLookup {
    private struct FileSignature: Equatable {
        let path: String
        let size: Int64
        let modifiedAt: TimeInterval
        let walModifiedAt: TimeInterval?
        let walSize: Int64?
    }

    private let root: URL
    private let fileManager = FileManager.default
    private var signatures: [FileSignature]?
    private var titles: [String: String] = [:]
    private var lookedUpIDs = Set<String>()

    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex", isDirectory: true)
    }

    func titles(for sessionIDs: Set<String>) -> [String: String] {
        guard !sessionIDs.isEmpty else { return [:] }
        let files = stateFiles()
        let currentSignatures = files.map { signature(for: $0) }
        if signatures != currentSignatures {
            signatures = currentSignatures
            titles.removeAll(keepingCapacity: true)
            lookedUpIDs.removeAll(keepingCapacity: true)
        }
        let unresolvedIDs = sessionIDs.subtracting(lookedUpIDs)
        if !unresolvedIDs.isEmpty {
            loadTitles(for: unresolvedIDs, from: files)
            lookedUpIDs.formUnion(unresolvedIDs)
        }
        return titles.filter { sessionIDs.contains($0.key) }
    }

    private func loadTitles(for sessionIDs: Set<String>, from files: [URL]) {
        for idBatch in sessionIDs.sorted().chunked(into: 400) {
            let placeholders = Array(repeating: "?", count: idBatch.count).joined(separator: ",")
            let sql = "SELECT id, title FROM threads WHERE id IN (\(placeholders)) AND title IS NOT NULL AND title != '';"
            for url in files {
                var database: OpaquePointer?
                let result = sqlite3_open_v2(
                    url.path,
                    &database,
                    SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
                    nil
                )
                guard result == SQLITE_OK, let database else {
                    if let database { sqlite3_close(database) }
                    continue
                }
                defer { sqlite3_close(database) }
                sqlite3_busy_timeout(database, 100)

                var statement: OpaquePointer?
                guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
                      let statement else {
                    continue
                }
                defer { sqlite3_finalize(statement) }

                for (index, id) in idBatch.enumerated() {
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
                    let title = String(cString: titlePointer)
                    if titles[id] == nil, let cleanTitle = CodexSessionTitle.fromThreadTitle(title) {
                        titles[id] = cleanTitle
                    }
                }
            }
        }
    }

    private func stateFiles() -> [URL] {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }
        return contents
            .filter { $0.lastPathComponent.range(of: #"^state_.*\.sqlite$"#, options: .regularExpression) != nil }
            .sorted { $0.path < $1.path }
    }

    private func signature(for url: URL) -> FileSignature {
        let attributes = try? fileManager.attributesOfItem(atPath: url.path)
        let walPath = url.path + "-wal"
        let walAttributes = try? fileManager.attributesOfItem(atPath: walPath)
        return FileSignature(
            path: url.path,
            size: (attributes?[.size] as? NSNumber)?.int64Value ?? -1,
            modifiedAt: (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0,
            walModifiedAt: (walAttributes?[.modificationDate] as? Date)?.timeIntervalSince1970,
            walSize: (walAttributes?[.size] as? NSNumber)?.int64Value
        )
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map { start in
            Array(self[start..<Swift.min(start + size, count)])
        }
    }
}
