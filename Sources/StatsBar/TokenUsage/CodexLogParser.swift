import Foundation

/// A parsed line of a Codex session log. Only the three line kinds the Tokens
/// feature needs are recognized; everything else (messages, tool calls, ...)
/// decodes to nil and is skipped without cost.
enum CodexLogRecord {
    case sessionMeta(id: String?, provider: String?)
    case turnContext(model: String?)
    case tokenCount(usage: TokenUsageVector, rateLimits: ParsedRateLimits?, timestamp: Date?)
    case userMessage(String)
}

/// Rate-limit windows as parsed, before a capture timestamp is attached.
struct ParsedRateLimits {
    var primary: RateLimitWindow?
    var secondary: RateLimitWindow?

    var hasWindow: Bool {
        primary != nil || secondary != nil
    }
}

/// Parses individual `*.jsonl` lines. Kept as a standalone type so additional
/// log sources can be added later without touching the scanner.
enum CodexLogParser {
    static func parse(line: Data) -> CodexLogRecord? {
        guard !line.isEmpty,
              let envelope = try? JSONDecoder().decode(Envelope.self, from: line) else {
            return nil
        }

        switch envelope.type {
        case "session_meta":
            return .sessionMeta(id: envelope.payload?.id, provider: envelope.payload?.modelProvider)

        case "turn_context":
            return .turnContext(model: envelope.payload?.model)

        case "event_msg":
            if envelope.payload?.type == "user_message",
               let text = envelope.payload?.messageText {
                return .userMessage(text)
            }
            guard envelope.payload?.type == "token_count",
                  let usage = envelope.payload?.info?.totalTokenUsage else {
                return nil
            }
            return .tokenCount(
                usage: TokenUsageVector(
                    input: usage.inputTokens ?? 0,
                    cached: usage.cachedInputTokens ?? 0,
                    output: usage.outputTokens ?? 0,
                    reasoning: usage.reasoningOutputTokens ?? 0,
                    total: usage.totalTokens ?? 0
                ),
                rateLimits: parseRateLimits(envelope.payload?.rateLimits),
                timestamp: parseTimestamp(envelope.timestamp)
            )

        case "response_item":
            guard envelope.payload?.type == "message",
                  envelope.payload?.role == "user",
                  let text = envelope.payload?.messageText else {
                return nil
            }
            return .userMessage(text)

        default:
            return nil
        }
    }

    static func parseTimestamp(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        if let date = fractionalTimestampFormatter.date(from: text) {
            return date
        }
        return plainTimestampFormatter.date(from: text)
    }

    private static func parseRateLimits(_ limits: Envelope.Payload.RateLimits?) -> ParsedRateLimits? {
        guard let limits else { return nil }
        let parsed = ParsedRateLimits(
            primary: window(from: limits.primary),
            secondary: window(from: limits.secondary)
        )
        return parsed.hasWindow ? parsed : nil
    }

    private static func window(from window: Envelope.Payload.RateLimits.Window?) -> RateLimitWindow? {
        guard let window, let usedPercent = window.usedPercent else { return nil }
        return RateLimitWindow(
            usedPercent: usedPercent,
            windowMinutes: window.windowMinutes,
            resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }

    /// Scanner-queue only; ISO8601DateFormatter instances are not shared with
    /// the UI thread.
    private static let fractionalTimestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let plainTimestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

/// Frames a byte stream into complete JSONL lines without ever loading a whole
/// file into memory. A trailing partial line (no newline yet) stays unconsumed
/// so the next scan can continue from the middle of it; lines longer than
/// `maximumLineBytes` are dropped whole (never parsed) to keep memory bounded.
struct JSONLLineFramer {
    private let maximumLineBytes: Int
    private var carry = Data()
    private var isDroppingLine = false
    private var streamOffset = 0

    /// Bytes of complete lines handed to the callback so far (dropped long
    /// lines included). Callers add their starting offset to get the new file
    /// offset; a trailing partial line is deliberately not counted.
    private(set) var consumedBytes = 0

    init(maximumLineBytes: Int = 1_048_576) {
        self.maximumLineBytes = maximumLineBytes
    }

    mutating func consume(_ chunk: Data, _ handleLine: (Data) -> Void) {
        let chunkBase = streamOffset
        streamOffset += chunk.count
        var index = chunk.startIndex
        while index < chunk.endIndex {
            guard let newline = chunk[index...].firstIndex(of: 0x0A) else {
                let tail = chunk[index...]
                if !isDroppingLine {
                    if carry.count + tail.count > maximumLineBytes {
                        carry.removeAll(keepingCapacity: true)
                        isDroppingLine = true
                    } else {
                        carry.append(contentsOf: tail)
                    }
                }
                break
            }

            if isDroppingLine {
                isDroppingLine = false
            } else if !carry.isEmpty {
                var line = carry
                line.append(contentsOf: chunk[index..<newline])
                handleLine(line)
            } else if index < newline {
                handleLine(Data(chunk[index..<newline]))
            }

            carry.removeAll(keepingCapacity: true)
            consumedBytes = chunkBase + chunk.distance(from: chunk.startIndex, to: newline) + 1
            index = chunk.index(after: newline)
        }
    }
}

private struct Envelope: Decodable {
    let timestamp: String?
    let type: String?
    let payload: Payload?

    struct Payload: Decodable {
        let type: String?
        let modelProvider: String?
        let model: String?
        let info: Info?
        let rateLimits: RateLimits?
        let role: String?
        let content: [ContentItem]?
        let message: String?
        let id: String?

        enum CodingKeys: String, CodingKey {
            case type
            case model
            case info
            case modelProvider = "model_provider"
            case rateLimits = "rate_limits"
            case role
            case content
            case message
            case id
        }

        var messageText: String? {
            let parts = (content ?? []).compactMap(\.text)
            let combined = ([message].compactMap { $0 } + parts).joined(separator: " ")
            let normalized = combined
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return normalized.isEmpty ? nil : String(normalized.prefix(60))
        }

        struct ContentItem: Decodable {
            let type: String?
            let text: String?
        }

        struct Info: Decodable {
            let totalTokenUsage: Usage?

            enum CodingKeys: String, CodingKey {
                case totalTokenUsage = "total_token_usage"
            }
        }

        struct Usage: Decodable {
            let inputTokens: Int?
            let cachedInputTokens: Int?
            let outputTokens: Int?
            let reasoningOutputTokens: Int?
            let totalTokens: Int?

            enum CodingKeys: String, CodingKey {
                case inputTokens = "input_tokens"
                case cachedInputTokens = "cached_input_tokens"
                case outputTokens = "output_tokens"
                case reasoningOutputTokens = "reasoning_output_tokens"
                case totalTokens = "total_tokens"
            }
        }

        struct RateLimits: Decodable {
            let primary: Window?
            let secondary: Window?

            struct Window: Decodable {
                let usedPercent: Double?
                let windowMinutes: Int?
                let resetsAt: Int64?

                enum CodingKeys: String, CodingKey {
                    case usedPercent = "used_percent"
                    case windowMinutes = "window_minutes"
                    case resetsAt = "resets_at"
                }
            }
        }
    }
}
