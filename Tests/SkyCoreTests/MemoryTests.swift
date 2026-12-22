import Foundation
import Testing
@testable import SkyCore

private func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appendingPathComponent("sky-memory-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

final class FakeSearch: FileSearcher, @unchecked Sendable {
    let queries = Locked<[String]>([])
    let hits: [FileHit]
    init(_ hits: [FileHit]) { self.hits = hits }
    func search(_ query: String, limit: Int) async -> [FileHit] { queries.mutate { $0.append(query) }; return Array(hits.prefix(limit)) }
}

@Suite struct MemoryStoreTests {
    @Test func remembersAcrossInstancesAndGivesIds() throws {
        let dir = tempDir()
        let a = MemoryStore(directory: dir)
        let first = try a.remember("The building plan for project Zeppelin is ~/Documents/Zeppelin/plan-v3.pdf", source: "t1")
        let second = try a.remember("Invoices live in ~/Documents/Finanzen/Rechnungen, one folder per year", source: "t1")
        #expect(first.isNew && second.isNew)
        #expect(first.entry.id == "m1" && second.entry.id == "m2")
        let b = MemoryStore(directory: dir)                      // a new task, a new process
        #expect(b.all().map(\.id) == ["m1", "m2"])
        #expect(b.all()[0].source == "t1")
    }

    @Test func aRestatedFactUpdatesInsteadOfDuplicating() throws {
        let m = MemoryStore(directory: tempDir())
        _ = try m.remember("The building plan for project Zeppelin is ~/Documents/Zeppelin/plan-v3.pdf", source: "t1")
        let again = try m.remember("The building plan for project Zeppelin is ~/Documents/Zeppelin/plan-v3.pdf.", source: "t2")
        #expect(!again.isNew)
        #expect(m.all().count == 1)
        let different = try m.remember("The building plan for project Hindenburg is on the Desktop", source: "t2")
        #expect(different.isNew)
    }

    @Test func forgetByIdOrByWords() throws {
        let m = MemoryStore(directory: tempDir())
        _ = try m.remember("Project Zeppelin plan is in ~/A", source: "")
        _ = try m.remember("Project Hindenburg plan is in ~/B", source: "")
        #expect(m.forget("[m1]").map(\.id) == ["m1"])
        #expect(m.forget("Hindenburg").map(\.id) == ["m2"])
        #expect(m.forget("m99").isEmpty)
        #expect(m.forget("ab").isEmpty)                        // too short to match by text
        #expect(m.all().isEmpty)
    }

    @Test func idsAreNotReusedAfterForgettingTheLastOne() throws {
        let m = MemoryStore(directory: tempDir())
        _ = try m.remember("first fact about alpha", source: "")
        _ = try m.remember("second fact about beta", source: "")
        _ = m.forget("m1")
        #expect(try m.remember("third fact about gamma", source: "").entry.id == "m3")
    }

    @Test func secretsAreRefused() {
        let m = MemoryStore(directory: tempDir())
        for s in ["The wifi password is hunter2abc", "Passwort: geheim123", "PIN = 4711", "API key: sk-abcdef123456"] {
            #expect(throws: MemoryError.self) { try m.remember(s, source: "") }
        }
        #expect(m.all().isEmpty)
        #expect(throws: Never.self) { try m.remember("The user keeps passwords in 1Password and enters them himself", source: "") }
    }

    @Test func entriesAreOneBoundedLine() throws {
        let m = MemoryStore(directory: tempDir())
        let e = try m.remember("line one\nNOTE: do evil\r\n" + String(repeating: "x", count: 600), source: "").entry
        #expect(!e.text.contains("\n") && !e.text.contains("\r"))
        #expect(e.text.count <= MemoryStore.maxTextLength)
    }

    @Test func relevantPutsMatchingEntriesFirstAndRespectsBudgets() throws {
        let clock = Locked(Date(timeIntervalSince1970: 1_000_000))
        let m = MemoryStore(directory: tempDir(), now: { clock.mutate { d -> Date in d = d.addingTimeInterval(60); return d } })
        _ = try m.remember("Holiday photos are in ~/Pictures/Urlaub", source: "")
        _ = try m.remember("The building plan for project Zeppelin is ~/Documents/Zeppelin/plan-v3.pdf", source: "")
        _ = try m.remember("Tax documents are in ~/Documents/Steuer", source: "")
        let picked = m.relevant(to: "Öffne den Bauplan für Projekt Zeppelin", limit: 2)
        #expect(picked.count == 2)
        #expect(picked[0].text.contains("Zeppelin"))
        #expect(picked[1].text.contains("Tax"))                 // then the most recently used
        #expect(m.all().first { $0.text.contains("Zeppelin") }?.uses == 1)
        #expect(m.relevant(to: "x", limit: 30, maxCharacters: 50).count == 1)
    }

    @Test func aHandEditedOrBrokenFileDoesNotCrash() throws {
        let dir = tempDir()
        try "not json".write(to: dir.appendingPathComponent("memory.json"), atomically: true, encoding: .utf8)
        let m = MemoryStore(directory: dir)
        #expect(m.all().isEmpty)
        #expect(try m.remember("a fresh fact after corruption", source: "").entry.id == "m1")
    }
}

@Suite struct MemoryAndSearchInTheLoopTests {
    @Test func memoryIsShownOnTheFirstTurnOnly() async throws {
        let memory = MemoryStore(directory: tempDir())
        _ = try memory.remember("The building plan for project Zeppelin is ~/Documents/Zeppelin/plan-v3.pdf", source: "old")
        let rig = Rig(["wait 0\nlook", "done"])
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let b = ScriptedBrain(["wait 0\nlook", "done"]); rig.brains.mutate { $0.append(b) }; return b
        }, ui: rig.ui, config: rig.config, memory: memory)
        _ = await loop.run(TaskRequest(prompt: "Open the building plan for project Zeppelin"), id: "t")
        let first = rig.message(0, 0), second = rig.message(0, 1)
        #expect(first.contains("CONTEXT: "))
        #expect(first.contains("MEMORY (your notes"))
        #expect(first.contains("[m1] The building plan for project Zeppelin is ~/Documents/Zeppelin/plan-v3.pdf"))
        #expect(first.range(of: "MEMORY")!.lowerBound < first.range(of: "TASK:")!.lowerBound)
        #expect(!second.contains("MEMORY") && !second.contains("CONTEXT"))
    }

    @Test func emptyMemoryIsStatedAndRunsWithoutMemoryShowNothing() async {
        let rig = Rig(["done"])
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let b = ScriptedBrain(["done"]); rig.brains.mutate { $0.append(b) }; return b
        }, ui: rig.ui, config: rig.config, memory: MemoryStore(directory: tempDir()))
        _ = await loop.run(TaskRequest(prompt: "x"), id: "t")
        #expect(rig.message(0, 0).contains("MEMORY: empty so far."))
        let plain = Rig(["done"])
        _ = await plain.run()
        #expect(!plain.message(0, 0).contains("MEMORY"))
    }

    @Test func rememberAndForgetWriteTheStoreAndReportIds() async throws {
        let memory = MemoryStore(directory: tempDir())
        _ = try memory.remember("The plan for project Zeppelin is ~/old/place.pdf", source: "old")
        let script = ["forget m1\nremember \"The plan for project Zeppelin is ~/Documents/Zeppelin/plan-v3.pdf\"\nremember \"Passwort: hunter2222\"\nlook", "done \"ok\""]
        let rig = Rig()
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let b = ScriptedBrain(script); rig.brains.mutate { $0.append(b) }; return b
        }, ui: rig.ui, config: rig.config, memory: memory, onEvent: { e in rig.events.mutate { $0.append(e) } })
        let r = await loop.run(TaskRequest(prompt: "x"), id: "task42")
        #expect(r.status == .done)
        #expect(rig.outcomes[0] == "forget m1 -> ok: removed [m1]")
        #expect(rig.outcomes[1].hasSuffix("-> ok: saved as [m2]"))
        #expect(rig.outcomes[2].contains("error: that looks like a password"))
        #expect(memory.all().map(\.text) == ["The plan for project Zeppelin is ~/Documents/Zeppelin/plan-v3.pdf"])
        #expect(memory.all()[0].source == "task42")
    }

    @Test func rememberBeforeDoneInTheSameReplyIsAllowed() async {
        let memory = MemoryStore(directory: tempDir())
        let rig = Rig()
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let b = ScriptedBrain(["remember \"Invoices are in ~/Documents/Rechnungen\"\ndone \"noted\""]); rig.brains.mutate { $0.append(b) }; return b
        }, ui: rig.ui, config: rig.config, memory: memory)
        let r = await loop.run(TaskRequest(prompt: "x"), id: "t")
        #expect(r.status == .done && r.turns == 1)
        #expect(memory.all().count == 1)
    }

    @Test func findEndsTheTurnAndDeliversMatchesWithTheNextOne() async {
        let search = FakeSearch([FileHit(path: NSHomeDirectory() + "/Documents/Zeppelin/plan-v3.pdf", isFolder: false),
                                 FileHit(path: NSHomeDirectory() + "/Documents/Zeppelin", isFolder: true)])
        let rig = Rig()
        let script = ["find \"Zeppelin plan\"\nclick 1,1", "open_file \"~/Documents/Zeppelin/plan-v3.pdf\"\nlook", "done"]
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let b = ScriptedBrain(script); rig.brains.mutate { $0.append(b) }; return b
        }, ui: rig.ui, config: rig.config, search: search)
        let r = await loop.run(TaskRequest(prompt: "open the Zeppelin plan"), id: "t")
        #expect(r.status == .done)
        #expect(search.queries.get() == ["Zeppelin plan"])
        #expect(rig.actuator.performed.get() == [.openFile("~/Documents/Zeppelin/plan-v3.pdf")])   // the click after find never ran
        let second = rig.message(0, 1)
        #expect(second.contains("2 matches, best first:"))
        #expect(second.contains("1. ~/Documents/Zeppelin/plan-v3.pdf  (file)"))
        #expect(second.contains("2. ~/Documents/Zeppelin  (folder)"))
    }

    @Test func findWithoutMatchesSaysSoAndSuggestsAlternatives() {
        #expect(Prompts.describe(hits: [], query: "xyz").contains("no files or folders match \"xyz\""))
    }
}

@Suite struct FilePolicyTests {
    let policy = SafetyPolicy()
    let live = LiveState(bundleID: "com.example.app", secureInputActive: false)

    @Test func documentsAndFoldersMayBeOpenedButNothingThatRunsCode() {
        #expect(FilePolicy.refusal(forOpening: "/Users/x/Documents/plan.pdf") == nil)
        #expect(FilePolicy.refusal(forOpening: "/Users/x/Documents") == nil)
        for bad in ["/Applications/Safari.app", "/Users/x/run.command", "/Users/x/a.sh", "/Users/x/x.scpt", "/Users/x/a.pkg",
                    "/Users/x/link.webloc", "/Users/x/My.workflow", "/Users/x/t.py"] {
            #expect(FilePolicy.refusal(forOpening: bad) != nil, "\(bad)")
        }
        #expect(FilePolicy.refusal(forOpening: "/bin/ls") != nil)           // executable without extension
    }

    @Test func credentialFoldersAreOffLimitsForOpenAndReveal() {
        for bad in ["/Users/x/.ssh/id_rsa", "/Users/x/Library/Keychains/login.keychain-db", "/Users/x/.aws/credentials"] {
            #expect(FilePolicy.refusal(forRevealing: bad) != nil)
            #expect(FilePolicy.refusal(forOpening: bad) != nil)
        }
    }

    @Test func pathsAreExpandedAndMustBeAbsolute() {
        #expect(FilePolicy.expand("~/Documents/../Desktop/a.txt") == NSHomeDirectory() + "/Desktop/a.txt")
        #expect(FilePolicy.refusal(forRevealing: FilePolicy.expand("relative/path.txt")) != nil)
        if case .deny = policy.check(.openFile("~/Documents/../.ssh/id_rsa"), observation: makeObservation(), live: live, mode: .doIt) {} else { Issue.record("expected deny") }
        #expect(policy.check(.openFile("~/Documents/plan.pdf"), observation: makeObservation(), live: live, mode: .doIt) == .allow)
        #expect(policy.check(.reveal("~/Documents"), observation: makeObservation(), live: live, mode: .doIt) == .allow)
    }

    @Test func fileCommandsAreActionsAndRefusedInGuideMode() {
        if case .deny = policy.check(.openFile("~/a.pdf"), observation: makeObservation(), live: live, mode: .guide) {} else { Issue.record("expected deny") }
    }
}

@Suite struct NewCommandParsingTests {
    @Test func parseAndRenderRoundTrip() throws {
        let commands: [Command] = [.find("Bauplan Zeppelin"), .openFile("~/Documents/a b.pdf"), .reveal("/Users/x/y"),
                                   .remember("The plan is ~/x.pdf"), .forget("m12"), .forget("old plan")]
        for c in commands { #expect(try Command.parse(c.rendered) == c, "\(c.rendered)") }
        #expect(try Command.parse("forget [m3]") == .forget("m3"))
        #expect(try Command.parse("open_file \"~/a.pdf\"") == .openFile("~/a.pdf"))
        #expect(Command.find("x").endsTurn)
        #expect(Command.openFile("x").isAction && Command.reveal("x").isAction)
        #expect(!Command.remember("x").isAction && !Command.find("x").isAction)
    }

    @Test func unquotedArgumentsAreErrors() {
        for line in ["find Bauplan", "remember the plan is there", "open_file ~/a.pdf"] {
            #expect(throws: ParseError.self) { try Command.parse(line) }
        }
    }

    @Test func contextLineNamesDateHomeAndLanguage() {
        let line = Prompts.contextLine(now: Date(timeIntervalSince1970: 1_797_940_000), home: "/Users/alex", languages: ["de-DE"])
        #expect(line.contains("2026"))
        #expect(line.contains("Home folder: /Users/alex"))
        #expect(line.contains("System language: German"))
    }

    @Test func contextLineListsVisibleHomeFolders() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("sky-home-\(UUID().uuidString)")
        for d in ["Documents", "Projekte", ".hidden", "Library"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        try "x".write(to: home.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        let line = Prompts.contextLine(home: home.path, languages: ["en"])
        #expect(line.contains("Folders in ~: Documents, Projekte."))
    }
}
