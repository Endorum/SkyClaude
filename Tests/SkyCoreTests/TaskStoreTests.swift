import Foundation
import Testing
@testable import SkyCore

private func tempDir() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("skyclaude-tests-\(UUID().uuidString)", isDirectory: true)
}

private func result(_ id: String, _ status: TaskStatus = .done, summary: String = "ok") -> TaskResult {
    TaskResult(id: id, status: status, summary: summary, turns: 4, actions: 9, seconds: 12.5,
               usage: BrainUsage(inputTokens: 1, outputTokens: 2, costUSD: 0.0375))
}

private let t0 = Date(timeIntervalSince1970: 1_800_000_000.123)

@Suite struct TaskStoreTests {
    @Test func createsDirectoryAndDatabaseInWALMode() throws {
        let dir = tempDir().appendingPathComponent("nested/deeper", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        try store.begin(id: "a1", request: TaskRequest(prompt: "p"), startedAt: t0)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("tasks.sqlite3").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("tasks.sqlite3-wal").path))
    }

    @Test func beginRecordsARunningTask() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        try store.begin(id: "abc123", request: TaskRequest(prompt: "Open “Safari” 😀", mode: .guide, model: "sonnet"), startedAt: t0)
        let rec = try store.get(id: "abc123")
        #expect(rec == TaskRecord(id: "abc123", prompt: "Open “Safari” 😀", mode: .guide, model: "sonnet", status: .running,
                                  summary: "", turns: 0, actions: 0, seconds: 0, costUSD: 0, startedAt: t0, endedAt: nil))
    }

    @Test func beginRejectsDuplicateId() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        try store.begin(id: "dup", request: TaskRequest(prompt: "p"), startedAt: t0)
        #expect(throws: (any Error).self) { try store.begin(id: "dup", request: TaskRequest(prompt: "q"), startedAt: t0) }
        #expect(try store.get(id: "dup")?.prompt == "p")
    }

    @Test func finishUpdatesTheRecord() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        try store.begin(id: "abc", request: TaskRequest(prompt: "p"), startedAt: t0)
        let end = t0.addingTimeInterval(12.5)
        try store.finish(result("abc", .failed, summary: "it broke"), endedAt: end)
        let rec = try #require(try store.get(id: "abc"))
        #expect(rec.status == .failed)
        #expect(rec.summary == "it broke")
        #expect(rec.turns == 4)
        #expect(rec.actions == 9)
        #expect(rec.seconds == 12.5)
        #expect(rec.costUSD == 0.0375)
        #expect(rec.endedAt == end)
        #expect(rec.startedAt == t0)
        #expect(rec.mode == .doIt)
        #expect(rec.model == "haiku")
    }

    @Test func finishOfUnknownTaskThrows() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        #expect(throws: (any Error).self) { try store.finish(result("nope"), endedAt: t0) }
    }

    @Test func persistsAcrossReopen() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        do {
            let store = try TaskStore(directory: dir)
            try store.begin(id: "one", request: TaskRequest(prompt: "first", mode: .guide, model: "opus"), startedAt: t0)
            try store.finish(result("one"), endedAt: t0.addingTimeInterval(3))
            try store.begin(id: "two", request: TaskRequest(prompt: "second"), startedAt: t0.addingTimeInterval(10))
        }
        let reopened = try TaskStore(directory: dir)
        let all = try reopened.recent(limit: 10)
        #expect(all.map(\.id) == ["two", "one"])
        #expect(all[1] == TaskRecord(id: "one", prompt: "first", mode: .guide, model: "opus", status: .done, summary: "ok",
                                     turns: 4, actions: 9, seconds: 12.5, costUSD: 0.0375,
                                     startedAt: t0, endedAt: t0.addingTimeInterval(3)))
        #expect(all[0].status == .running)
        // a second migration run on an existing database is a no-op
        _ = try TaskStore(directory: dir)
        #expect(try reopened.recent(limit: 10).count == 2)
    }

    @Test func recentIsNewestFirstAndLimited() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        // inserted out of chronological order
        try store.begin(id: "mid", request: TaskRequest(prompt: "p"), startedAt: t0.addingTimeInterval(50))
        try store.begin(id: "new", request: TaskRequest(prompt: "p"), startedAt: t0.addingTimeInterval(100))
        try store.begin(id: "old", request: TaskRequest(prompt: "p"), startedAt: t0)
        // same timestamp: later insert counts as newer
        try store.begin(id: "new2", request: TaskRequest(prompt: "p"), startedAt: t0.addingTimeInterval(100))
        #expect(try store.recent(limit: 10).map(\.id) == ["new2", "new", "mid", "old"])
        #expect(try store.recent(limit: 2).map(\.id) == ["new2", "new"])
        #expect(try store.recent(limit: 0).isEmpty)
    }

    @Test func getAcceptsUniquePrefix() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        try store.begin(id: "abc123", request: TaskRequest(prompt: "one"), startedAt: t0)
        try store.begin(id: "abd456", request: TaskRequest(prompt: "two"), startedAt: t0)
        try store.begin(id: "abc", request: TaskRequest(prompt: "three"), startedAt: t0)
        try store.begin(id: "a%_x", request: TaskRequest(prompt: "four"), startedAt: t0)
        #expect(try store.get(id: "abd")?.prompt == "two")       // unique prefix
        #expect(try store.get(id: "abc1")?.prompt == "one")
        #expect(try store.get(id: "abc")?.prompt == "three")     // exact match wins over prefix ambiguity
        #expect(try store.get(id: "ab") == nil)                  // ambiguous
        #expect(try store.get(id: "zzz") == nil)
        #expect(try store.get(id: "") == nil)
        #expect(try store.get(id: "a%")?.prompt == "four")       // no LIKE wildcard semantics
        #expect(try store.get(id: "%") == nil)
    }

    @Test func staleRunningTasksBecomeStopped() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        try store.begin(id: "r1", request: TaskRequest(prompt: "p"), startedAt: t0)
        try store.begin(id: "r2", request: TaskRequest(prompt: "p"), startedAt: t0)
        try store.begin(id: "d1", request: TaskRequest(prompt: "p"), startedAt: t0)
        try store.finish(result("d1", .done), endedAt: t0)
        try store.begin(id: "n1", request: TaskRequest(prompt: "p"), startedAt: t0)
        try store.finish(result("n1", .needsInput), endedAt: t0)
        try store.markStaleRunningAsStopped()
        #expect(try store.get(id: "r1")?.status == .stopped)
        #expect(try store.get(id: "r2")?.status == .stopped)
        #expect(try store.get(id: "d1")?.status == .done)
        #expect(try store.get(id: "n1")?.status == .needsInput)
    }

    @Test func taskDirectoryIsCreatedOnDemand() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        let expected = dir.appendingPathComponent("tasks/abc", isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: expected.path))
        let got = store.taskDirectory(id: "abc")
        #expect(got.standardizedFileURL.path == expected.standardizedFileURL.path)
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: expected.path, isDirectory: &isDir) && isDir.boolValue)
    }

    @Test func concurrentUseIsSafe() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try TaskStore(directory: dir)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<40 {
                group.addTask {
                    try? store.begin(id: "t\(i)", request: TaskRequest(prompt: "p\(i)"), startedAt: t0.addingTimeInterval(Double(i)))
                    try? store.finish(result("t\(i)"), endedAt: t0.addingTimeInterval(Double(i) + 1))
                    _ = try? store.recent(limit: 5)
                }
            }
        }
        let all = try store.recent(limit: 100)
        #expect(all.count == 40)
        #expect(all.allSatisfy { $0.status == .done })
        #expect(all.first?.id == "t39")
    }

    @Test func recordIsCodable() throws {
        let rec = TaskRecord(id: "x", prompt: "p", mode: .doIt, model: "haiku", status: .done, summary: "s", turns: 1,
                             actions: 2, seconds: 3, costUSD: 0.5, startedAt: t0, endedAt: nil)
        let data = try JSONEncoder().encode(rec)
        #expect(try JSONDecoder().decode(TaskRecord.self, from: data) == rec)
    }
}

@Suite struct TraceWriterTests {
    private func lines(_ url: URL) throws -> [[String: String]] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).dropLast().map {
            try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String])
        }
    }

    @Test func writesOneJSONObjectPerLine() throws {
        let dir = tempDir().appendingPathComponent("tasks/abc", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let w = try TraceWriter(directory: dir)
        w.log("command", ["raw": "type \"a\nb\"", "outcome": "ok"])
        w.log("note", [:])
        let file = dir.appendingPathComponent("trace.jsonl")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.hasSuffix("\n"))
        let rows = try lines(file)
        #expect(rows.count == 2)
        #expect(rows[0]["kind"] == "command")
        #expect(rows[0]["raw"] == "type \"a\nb\"")
        #expect(rows[0]["outcome"] == "ok")
        #expect(rows[1]["kind"] == "note")
        #expect(Set(rows[1].keys) == ["t", "kind"])
        // ISO8601 with milliseconds, e.g. 2026-12-21T23:59:01.123Z
        let t = try #require(rows[0]["t"])
        #expect(t.wholeMatch(of: #/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z/#) != nil, "\(t)")
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = try #require(f.date(from: t))
        #expect(abs(date.timeIntervalSinceNow) < 60)
        // each line starts with the timestamp, then the kind
        #expect(text.hasPrefix("{\"t\":\"\(t)\",\"kind\":\"command\","))
    }

    @Test func reservedFieldNamesDoNotClobberTimestampOrKind() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = try TraceWriter(directory: dir)
        w.log("real", ["kind": "fake", "t": "never", "x": "1"])
        let rows = try lines(dir.appendingPathComponent("trace.jsonl"))
        #expect(rows.count == 1)
        #expect(rows[0]["kind"] == "real")
        #expect(rows[0]["t"] != "never")
        #expect(rows[0]["_kind"] == "fake")
        #expect(rows[0]["_t"] == "never")
        #expect(rows[0]["x"] == "1")
    }

    @Test func appendsToExistingTrace() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        do { try TraceWriter(directory: dir).log("first", [:]) }
        try TraceWriter(directory: dir).log("second", [:])
        #expect(try lines(dir.appendingPathComponent("trace.jsonl")).map { $0["kind"] } == ["first", "second"])
    }

    @Test func savesFramesWithPaddedTurnNumbers() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = try TraceWriter(directory: dir)
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])
        w.saveFrame(jpeg, turn: 3)
        w.saveFrame(Data([9]), turn: 120)
        #expect(try Data(contentsOf: dir.appendingPathComponent("frames/turn-003.jpg")) == jpeg)
        #expect(try Data(contentsOf: dir.appendingPathComponent("frames/turn-120.jpg")) == Data([9]))
    }

    @Test func concurrentLogsDoNotInterleave() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = try TraceWriter(directory: dir)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<200 { group.addTask { w.log("n", ["i": "\(i)", "pad": String(repeating: "x", count: 500)]) } }
        }
        let rows = try lines(dir.appendingPathComponent("trace.jsonl"))
        #expect(rows.count == 200)
        #expect(Set(rows.compactMap { $0["i"] }) == Set((0..<200).map(String.init)))
    }
}
