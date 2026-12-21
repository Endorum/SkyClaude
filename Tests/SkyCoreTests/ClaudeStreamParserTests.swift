import Foundation
import Testing
@testable import SkyCore

/// Driven by real `claude -p --output-format stream-json` output recorded from CLI 2.1.354
/// (sanitised: plugin list, usage scopes, credential expiry and home paths removed).
private func fixtureLines(_ name: String) throws -> [String] {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "jsonl", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
}

private func parseAll(_ name: String) throws -> [ClaudeStreamEvent] {
    var parser = ClaudeStreamParser()
    return try fixtureLines(name).flatMap { parser.parse(line: $0) }
}

private func text(_ events: [ClaudeStreamEvent]) -> String {
    events.map { if case .textDelta(let t) = $0 { return t } else { return "" } }.joined()
}

private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

@Test func parsesTextOnlyTurn() throws {
    let events = try parseAll("text_turn")
    #expect(events.first == .initInfo(model: "claude-haiku-5-5", apiKeySource: "none"))
    #expect(text(events) == "Hello, friend, there!")
    guard case .turnEnd(let usage) = try #require(events.last) else {
        Issue.record("last event is not turnEnd: \(String(describing: events.last))"); return
    }
    #expect(usage.inputTokens == 2)
    #expect(usage.outputTokens == 11)
    #expect(usage.cacheReadTokens == 0)
    #expect(usage.cacheWriteTokens == 639)
    #expect(close(usage.costUSD, 0.0001335))
    // exactly: init, 4 deltas, turnEnd — everything else in the recording is ignored
    #expect(events.count == 6)
}

@Test func reportsPerTurnCostDeltaAcrossTwoTurns() throws {
    let events = try parseAll("two_turns")
    let usages: [BrainUsage] = events.compactMap { if case .turnEnd(let u) = $0 { return u } else { return nil } }
    #expect(usages.count == 2)
    #expect(close(usages[0].costUSD, 0.0001318))
    // total_cost_usd in the second result is 0.00015107 (cumulative)
    #expect(close(usages[1].costUSD, 0.00015107 - 0.0001318))
    #expect(usages[1].cacheReadTokens == 647)
    #expect(usages[1].cacheWriteTokens == 43)
    #expect(text(events) == "OKMarzipan.")
    // the CLI repeats `init` at the start of every turn
    #expect(events.filter { if case .initInfo = $0 { return true } else { return false } }.count == 2)
}

@Test func invalidModelBecomesReadableError() throws {
    let events = try parseAll("invalid_model")
    #expect(events.first == .initInfo(model: "not-a-real-model-xyz", apiKeySource: "none"))
    guard case .error(let error) = try #require(events.last) else {
        Issue.record("last event is not an error: \(String(describing: events.last))"); return
    }
    #expect(error.message.contains("issue with the selected model (not-a-real-model-xyz)"))
    #expect(!events.contains { if case .turnEnd = $0 { return true } else { return false } })
    #expect(text(events).isEmpty)
}

@Test func interruptedTurnThenNormalTurn() throws {
    let events = try parseAll("interrupted_then_turn")
    // thinking / signature deltas of the recording are ignored
    #expect(text(events) == "# The LongRivers.")
    #expect(events.contains(.controlResponse(requestID: "85fb7067-670d-48d0-9738-046cf83177af")))
    let terminals = events.filter {
        switch $0 { case .interrupted, .turnEnd, .error: return true; default: return false }
    }
    #expect(terminals.count == 2)
    guard case .interrupted(let partial) = terminals[0], case .turnEnd(let usage) = terminals[1] else {
        Issue.record("unexpected terminal events: \(terminals)"); return
    }
    #expect(close(partial.costUSD, 0.0002337))
    #expect(close(usage.costUSD, 0.00026605 - 0.0002337))
    #expect(usage.outputTokens == 7)
}

@Test func ignoresGarbageAndUnknownLines() {
    var parser = ClaudeStreamParser()
    #expect(parser.parse(line: "").isEmpty)
    #expect(parser.parse(line: "not json at all").isEmpty)
    #expect(parser.parse(line: "[1,2,3]").isEmpty)
    #expect(parser.parse(line: #"{"type":"some_future_event","payload":{"x":1}}"#).isEmpty)
    #expect(parser.parse(line: #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hm"}}}"#).isEmpty)
    #expect(parser.parse(line: #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"ok\n"}}}"#) == [.textDelta("ok\n")])
}

@Test func errorResultWithoutTextFallsBackToErrorsAndRateLimitInfo() {
    var parser = ClaudeStreamParser()
    // Synthetic (cannot be provoked on demand): a rejected rate-limit event followed by an error result.
    #expect(parser.parse(line: #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1797907800,"rateLimitType":"five_hour"}}"#).isEmpty)
    let events = parser.parse(line: #"{"type":"result","subtype":"error_during_execution","is_error":true,"errors":["boom","bang"],"total_cost_usd":0,"usage":{}}"#)
    guard case .error(let error) = events.first, events.count == 1 else {
        Issue.record("expected one error, got \(events)"); return
    }
    #expect(error.message.contains("boom; bang"))
    #expect(error.message.contains("rate limit"))
    #expect(error.message.contains("five_hour"))
}

@Test func secondMessageStartAfterTextIsReportedAsRestart() {
    var p = ClaudeStreamParser()
    let start = #"{"type":"stream_event","event":{"type":"message_start","message":{}}}"#
    let delta = #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"click 1,1\n"}}}"#
    #expect(p.parse(line: start) == [])
    #expect(p.parse(line: delta) == [.textDelta("click 1,1\n")])
    #expect(p.parse(line: start) == [.restarted])
    // a new turn starts clean
    let result = #"{"type":"result","subtype":"success","is_error":false,"usage":{},"total_cost_usd":0}"#
    _ = p.parse(line: result)
    #expect(p.parse(line: start) == [])
}
