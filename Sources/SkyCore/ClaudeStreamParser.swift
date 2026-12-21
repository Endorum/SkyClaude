import Foundation

/// One meaningful event from the `claude -p --output-format stream-json` stdout stream.
public enum ClaudeStreamEvent: Equatable, Sendable {
    /// `system/init`. The CLI emits it at the start of every turn (not at launch).
    case initInfo(model: String, apiKeySource: String)
    case textDelta(String)
    /// A successful `result`. `costUSD` is the cost of this turn only.
    case turnEnd(BrainUsage)
    /// The `result` of a turn that was aborted by an interrupt control request.
    /// Token counts are zero in that case; `costUSD` is what the partial turn cost.
    case interrupted(BrainUsage)
    /// Acknowledgement of a control request we sent (e.g. interrupt).
    case controlResponse(requestID: String)
    /// A failed `result` (`is_error`): unknown model, auth failure, rate limit, …
    case error(BrainError)
    /// The assistant message was started a second time within one turn after text had already been streamed
    /// (the CLI retried the request). Lines already executed would be repeated, so the turn must be abandoned.
    case restarted

    /// True for the events that close a turn (exactly one per `result` line).
    public var endsTurn: Bool {
        switch self {
        case .turnEnd, .interrupted, .error: return true
        default: return false
        }
    }
}

/// Turns stdout JSON lines into events. Stateful only for the cost bookkeeping:
/// `total_cost_usd` in `result` is cumulative for the process, callers want the per-turn delta.
/// Unknown event types, thinking deltas and non-JSON lines are ignored.
public struct ClaudeStreamParser: Sendable {
    private var lastTotalCost: Double = 0
    private var rateLimitNote: String?
    private var textSeenThisTurn = false

    public init() {}

    public mutating func parse(line: String) -> [ClaudeStreamEvent] {
        parse(line: Data(line.utf8))
    }

    public mutating func parse(line: Data) -> [ClaudeStreamEvent] {
        guard !line.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = object["type"] as? String else { return [] }
        switch type {
        case "stream_event":
            if let event = object["event"] as? [String: Any], event["type"] as? String == "message_start",
               textSeenThisTurn {
                textSeenThisTurn = false
                return [.restarted]
            }
            guard let event = object["event"] as? [String: Any],
                  event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String, !text.isEmpty else { return [] }
            textSeenThisTurn = true
            return [.textDelta(text)]
        case "system":
            guard object["subtype"] as? String == "init" else { return [] }
            return [.initInfo(model: object["model"] as? String ?? "",
                              apiKeySource: object["apiKeySource"] as? String ?? "")]
        case "result":
            textSeenThisTurn = false
            return [parseResult(object)]
        case "control_response":
            guard let response = object["response"] as? [String: Any],
                  let id = response["request_id"] as? String else { return [] }
            return [.controlResponse(requestID: id)]
        case "rate_limit_event":
            noteRateLimit(object["rate_limit_info"] as? [String: Any] ?? [:])
            return []
        default:
            return []
        }
    }

    private mutating func parseResult(_ object: [String: Any]) -> ClaudeStreamEvent {
        let usageObject = object["usage"] as? [String: Any] ?? [:]
        func int(_ key: String) -> Int { (usageObject[key] as? NSNumber)?.intValue ?? 0 }
        var usage = BrainUsage(inputTokens: int("input_tokens"), outputTokens: int("output_tokens"),
                               cacheReadTokens: int("cache_read_input_tokens"),
                               cacheWriteTokens: int("cache_creation_input_tokens"))
        if let total = (object["total_cost_usd"] as? NSNumber)?.doubleValue {
            usage.costUSD = max(0, total - lastTotalCost)
            lastTotalCost = max(lastTotalCost, total)
        }
        guard (object["is_error"] as? Bool) == true else {
            rateLimitNote = nil
            return .turnEnd(usage)
        }
        if let reason = object["terminal_reason"] as? String, reason.hasPrefix("aborted") {
            return .interrupted(usage)
        }
        var message = (object["result"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if message.isEmpty, let errors = object["errors"] as? [String], !errors.isEmpty {
            message = errors.joined(separator: "; ")
        }
        if message.isEmpty {
            message = (object["subtype"] as? String) ?? (object["terminal_reason"] as? String) ?? "unknown error"
        }
        if let status = (object["api_error_status"] as? NSNumber)?.intValue {
            message += " (HTTP \(status))"
        }
        if let note = rateLimitNote {
            message += " (\(note))"
            rateLimitNote = nil
        }
        return .error(BrainError("claude: " + message))
    }

    private mutating func noteRateLimit(_ info: [String: Any]) {
        guard let status = info["status"] as? String, status == "rejected" else {
            rateLimitNote = nil
            return
        }
        var note = "rate limit reached"
        if let kind = info["rateLimitType"] as? String { note += ": \(kind)" }
        if let resets = (info["resetsAt"] as? NSNumber)?.doubleValue {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            note += ", resets \(formatter.string(from: Date(timeIntervalSince1970: resets)))"
        }
        rateLimitNote = note
    }
}
