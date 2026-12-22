import Foundation
import Testing
@testable import SkyCore

private func parse(_ args: String...) throws -> CLICommand { try CLIParser.parse(args).command }

@Suite struct CLIParserTests {
    @Test func runDefaults() throws {
        guard case .run(let o) = try parse("run", "Open Notes") else { Issue.record("not run"); return }
        #expect(o.prompt == "Open Notes" && o.mode == .doIt && o.model == "haiku" && o.confirm == .ask)
        #expect(o.maxTurns == 60 && o.maxSeconds == 600 && !o.json && !o.noWait && !o.quiet && !o.allowTerminal)
    }

    @Test func runWithAllOptionsInAnyOrder() throws {
        guard case .run(let o) = try parse("run", "--mode", "guide", "--model=Sonnet", "How do I", "--json", "--no-wait", "--confirm",
                                           "deny", "--max-turns", "7", "--max-seconds=12.5", "--quiet", "--allow-terminal", "print?")
        else { Issue.record("not run"); return }
        #expect(o.prompt == "How do I print?" && o.mode == .guide && o.model == "sonnet" && o.confirm == .deny)
        #expect(o.maxTurns == 7 && o.maxSeconds == 12.5 && o.json && o.noWait && o.quiet && o.allowTerminal)
    }

    @Test func doubleDashEndsOptions() throws {
        guard case .run(let o) = try parse("run", "--", "--json", "is a flag") else { Issue.record("not run"); return }
        #expect(o.prompt == "--json is a flag" && !o.json)
    }

    @Test func runRejectsBadInput() {
        for bad in [["run"], ["run", "  "], ["run", "x", "--mode", "auto"], ["run", "x", "--model", "gpt"], ["run", "x", "--confirm"],
                    ["run", "x", "--max-turns", "0"], ["run", "x", "--max-seconds", "-3"], ["run", "x", "--frobnicate"],
                    ["run", "x", "--json=yes"]] {
            #expect(throws: CLIUsageError.self) { try CLIParser.parse(bad) }
        }
    }

    @Test func fullModelIdIsAccepted() throws {
        guard case .run(let o) = try parse("run", "x", "--model", "claude-haiku-5-5") else { Issue.record("not run"); return }
        #expect(o.model == "claude-haiku-5-5")
    }

    @Test func simpleCommands() throws {
        #expect(try parse("stop") == .stop)
        #expect(try parse("status") == .status(json: false))
        #expect(try parse("status", "--json") == .status(json: true))
        #expect(try parse("history") == .history(limit: 10, json: false))
        #expect(try parse("history", "-n", "3", "--json") == .history(limit: 3, json: true))
        #expect(try parse("show", "3f2a") == .show(id: "3f2a", json: false))
        #expect(try parse("show", "--json", "3f2a") == .show(id: "3f2a", json: true))
        #expect(try parse("observe") == .observe(imagePath: nil, json: false))
        #expect(try parse("observe", "--image", "/tmp/a.jpg", "--json") == .observe(imagePath: "/tmp/a.jpg", json: true))
        #expect(try parse("doctor") == .doctor(json: false))
        #expect(try parse("--version") == .version)
        #expect(try parse("--help") == .help)
        #expect(try parse() == .help)
        #expect(try parse("run", "--help") == .help)
        for action in AppAction.allCases { #expect(try parse("app", action.rawValue) == .app(action)) }
    }

    @Test func actCollectsLinesAndSplitsNewlines() throws {
        #expect(try parse("act", "click 10,20", "type \"hi\"\nkey return", "--json")
                == .act(lines: ["click 10,20", "type \"hi\"", "key return"], json: true, allowTerminal: false))
        #expect(try parse("act", "scroll 5,5 0,-3", "--allow-terminal") == .act(lines: ["scroll 5,5 0,-3"], json: false, allowTerminal: true))
    }

    @Test func usageErrors() {
        for bad in [["dance"], ["stop", "now"], ["show"], ["show", "a", "b"], ["act"], ["app"], ["app", "explode"],
                    ["history", "-n", "x"], ["status", "--verbose"], ["--socket"], ["--nope", "run", "x"]] {
            #expect(throws: CLIUsageError.self) { try CLIParser.parse(bad) }
        }
    }

    @Test func socketOptionBeforeOrAfterTheCommand() throws {
        #expect(try CLIParser.parse(["--socket", "/tmp/a.sock", "status"]) == CLIInvocation(command: .status(json: false), socketPath: "/tmp/a.sock"))
        #expect(try CLIParser.parse(["status", "--socket=/tmp/b.sock"]).socketPath == "/tmp/b.sock")
        #expect(try CLIParser.parse(["status"]).socketPath == nil)
    }

    @Test func hostTerminalIsProtectedUnlessAllowed() {
        let cases: [(String, String)] = [
            ("Apple_Terminal", "com.apple.Terminal"), ("iTerm.app", "com.googlecode.iterm2"), ("ghostty", "com.mitchellh.ghostty"),
            ("vscode", "com.microsoft.VSCode"), ("WarpTerminal", "dev.warp.Warp-Stable"), ("WezTerm", "com.github.wez.wezterm"),
            ("kitty", "net.kovidgoyal.kitty"),
        ]
        for (term, bundle) in cases {
            #expect(CLIEnvironment.hostTerminalBundleID(["TERM_PROGRAM": term]) == bundle)
            #expect(RunOptions(prompt: "x").taskRequest(environment: ["TERM_PROGRAM": term, "CLAUDECODE": "1"]).protectedBundleIDs == [bundle])
        }
        #expect(CLIEnvironment.hostTerminalBundleID([:]) == nil)
        #expect(CLIEnvironment.hostTerminalBundleID(["__CFBundleIdentifier": "com.example.term"]) == nil)
        #expect(CLIEnvironment.hostTerminalBundleID(["TERM_PROGRAM": "mystery"]) == nil)
        #expect(CLIEnvironment.hostTerminalBundleID(["CLAUDECODE": "1", "__CFBundleIdentifier": "com.example.term"]) == "com.example.term")
        #expect(CLIEnvironment.hostTerminalBundleID(["TERM_PROGRAM": "mystery", "__CFBundleIdentifier": "com.example.term"]) == "com.example.term")

        var o = RunOptions(prompt: "x"); o.allowTerminal = true; o.mode = .guide; o.model = "opus"; o.confirm = .allow; o.maxTurns = 5; o.maxSeconds = 9
        let r = o.taskRequest(environment: ["TERM_PROGRAM": "Apple_Terminal"])
        #expect(r.protectedBundleIDs.isEmpty && r.mode == .guide && r.model == "opus" && r.confirmPolicy == .allow && r.maxTurns == 5 && r.maxSeconds == 9)
    }

    @Test func exitCodes() {
        #expect(CLIExit.code(for: .done) == 0 && CLIExit.code(for: .failed) == 1 && CLIExit.code(for: .stopped) == 2)
        #expect(CLIExit.code(for: .needsInput) == 3 && CLIExit.appError == 4 && CLIExit.usage == 64)
    }

    @Test func helpMentionsEveryCommand() {
        for word in ["run", "stop", "status", "history", "show", "observe", "act", "app start|quit|restart", "doctor", "--version",
                     "--max-seconds", "--allow-terminal", "EXIT CODES"] {
            #expect(CLIHelp.text.contains(word))
        }
    }
}

@Suite struct AppSettingsTests {
    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("skyclaude-settings-\(UUID().uuidString)/config.json")
    }

    @Test func firstRunCreatesTheFileWithDefaults() throws {
        let url = tempFile(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let (s, outcome) = AppSettings.load(from: url)
        #expect(outcome == .created && s == AppSettings())
        #expect(s.hotkey == "ctrl+space" && s.stopHotkey == "ctrl+opt+." && s.defaultMode == .doIt && s.defaultModel == "haiku")
        #expect(s.confirmMode == .strict && s.countdownSeconds == 4 && s.speed == .balanced && s.showEdgeGlow && !s.speakReplies)
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(obj?["hotkey"] as? String == "ctrl+space" && obj?["speakReplies"] as? Bool == false)
    }

    @Test func saveAndLoadRoundTrip() throws {
        let url = tempFile(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var s = AppSettings()
        s.hotkey = "cmd+shift+space"; s.defaultMode = .guide; s.defaultModel = "opus"; s.confirmMode = .countdown
        s.countdownSeconds = 6; s.speed = .fast; s.showEdgeGlow = false; s.pillPosition = Point(x: 700, y: 40)
        try s.save(to: url)
        let (back, outcome) = AppSettings.load(from: url)
        #expect(outcome == .loaded && back == s)
    }

    @Test func unknownKeysAndBadValuesAreTolerated() throws {
        let url = tempFile(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"""
        {"futureThing": {"a": 1}, "defaultModel": "sonnet", "speed": "warp", "countdownSeconds": "soon", "confirmMode": "countdown",
         "hotkey": "not a key combo at all", "showEdgeGlow": 0, "defaultMode": "guide"}
        """#.utf8).write(to: url)
        let (s, outcome) = AppSettings.load(from: url)
        #expect(outcome == .loaded)
        #expect(s.defaultModel == "sonnet" && s.confirmMode == .countdown && s.defaultMode == .guide)   // good keys kept
        #expect(s.speed == .balanced && s.countdownSeconds == 4 && s.hotkey == "ctrl+space" && s.showEdgeGlow) // bad ones defaulted
    }

    @Test func countdownIsClamped() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"countdownSeconds": 900}"#.utf8))
        #expect(s.countdownSeconds == 30)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"countdownSeconds": 0}"#.utf8)).countdownSeconds == 1)
    }

    @Test func corruptFileIsBackedUpAndReplaced() throws {
        let url = tempFile(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ this is not json".utf8).write(to: url)
        let (s, outcome) = AppSettings.load(from: url)
        #expect(outcome == .replacedInvalid && s == AppSettings())
        let backup = url.deletingLastPathComponent().appendingPathComponent("config.invalid.json")
        #expect((try? String(contentsOf: backup, encoding: .utf8)) == "{ this is not json")
        #expect(AppSettings.load(from: url).outcome == .loaded)
    }

    @Test func voiceSettingsDefaultsAndTolerance() throws {
        let d = AppSettings()
        #expect(d.voiceEnabled && d.voiceAutoSubmit && d.voiceLanguage == "auto" && !d.speakReplies)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"voiceEnabled": false, "voiceAutoSubmit": false, "voiceLanguage": "DE", "speakReplies": true}"#.utf8))
        #expect(!s.voiceEnabled && !s.voiceAutoSubmit && s.voiceLanguage == "de" && s.speakReplies)
        let bad = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"voiceLanguage": "klingon", "voiceEnabled": "yes"}"#.utf8))
        #expect(bad.voiceLanguage == "auto" && bad.voiceEnabled)
        let url = tempFile(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var w = AppSettings(); w.voiceLanguage = "en"; w.voiceAutoSubmit = false
        try w.save(to: url)
        #expect(AppSettings.load(from: url).settings == w)
    }

    @Test func speedFactors() {
        #expect(ActionSpeed.deliberate.factor == 0.5 && ActionSpeed.balanced.factor == 1 && ActionSpeed.fast.factor == 2)
    }
}

@Suite struct CommandDescriberTests {
    private let obs = makeObservation(elements: [
        AXElementInfo(id: 1, role: "button", title: "Save", frame: Rect(x: 100, y: 100, width: 80, height: 30)),
        AXElementInfo(id: 2, role: "textfield", title: "Name", frame: Rect(x: 100, y: 200, width: 200, height: 24)),
        AXElementInfo(id: 3, role: "button", title: "", frame: Rect(x: 400, y: 400, width: 20, height: 20)),
    ])

    private func en(_ line: String) -> String? { CommandDescriber.describe(raw: line, in: obs, lang: .en) }
    private func de(_ line: String) -> String? { CommandDescriber.describe(raw: line, in: obs, lang: .de) }

    @Test func pointerCommandsNameTheirTarget() {
        #expect(en("click 120,110") == "Clicking “Save”")
        #expect(en("click 900,900") == "Clicking")
        #expect(en("click 410,410") == "Clicking")                       // untitled element
        #expect(en("double_click 120,110") == "Double-clicking “Save”")
        #expect(en("right_click 120,110") == "Right-clicking “Save”")
        #expect(en("triple_click 150,210") == "Triple-clicking “Name”")
        #expect(en("move 1,1") == "Moving the pointer")
        #expect(en("drag 1,1 5,5") == "Dragging")
        #expect(en("scroll 5,5 0,3") == "Scrolling down")
        #expect(en("scroll 5,5 0,-3") == "Scrolling up")
        #expect(en("scroll 5,5 -4,1") == "Scrolling left")
    }

    @Test func keyboardAndElementCommands() {
        #expect(en("type \"my secret text\"") == "Typing…")
        #expect(en("key cmd+s") == "Pressing ⌘S")
        #expect(en("key shift+cmd+t") == "Pressing ⇧⌘T")
        #expect(en("key return") == "Pressing ↩")
        #expect(en("press #1") == "Pressing “Save”")
        #expect(en("press #99") == "Pressing")
        #expect(en("set #2 \"Alex\"") == "Filling in “Name”")
        #expect(en("focus #2") == "Focusing “Name”")
    }

    @Test func helpersAndConversation() {
        #expect(en("open_app \"Notes\"") == "Opening Notes")
        #expect(en("open_url \"https://www.example.com/a/b?c=d\"") == "Opening example.com")
        #expect(en("wait 2") == "Waiting")
        #expect(en("wait_change 2") == "Waiting for the screen")
        #expect(en("circle 5,5 10 \"here\"") == "Showing you where")
        #expect(en("say \"Almost there\"") == "Almost there")
        #expect(en("look") == "Looking at the screen")
        #expect(en("done \"ok\"") == "Done")
        #expect(en("this is prose") == nil)
        #expect(en("") == nil)
    }

    @Test func german() {
        #expect(de("click 120,110") == "Klicke auf „Save“")
        #expect(de("double_click 900,900") == "Doppelklick")
        #expect(de("type \"x\"") == "Tippe…")
        #expect(de("key cmd+s") == "Drücke ⌘S")
        #expect(de("set #2 \"Alex\"") == "Fülle „Name“ aus")
        #expect(de("open_app \"Notizen\"") == "Öffne Notizen")
        #expect(de("scroll 5,5 0,3") == "Scrolle nach unten")
    }

    @Test func longTitlesAreTruncated() {
        let long = makeObservation(elements: [AXElementInfo(id: 1, role: "button", title: String(repeating: "Very long title ", count: 5),
                                                            frame: Rect(x: 0, y: 0, width: 50, height: 50))])
        let s = CommandDescriber.describe(.press(1), in: long, lang: .en)
        #expect(s.count <= "Pressing “”".count + 32 && s.hasSuffix("…”"))
    }

    @Test func keyDisplayAndLanguage() {
        #expect(KeyDisplay.symbols("ctrl+opt+space") == "⌃⌥Space")
        #expect(KeyDisplay.symbols("ctrl+opt+.") == "⌃⌥.")
        #expect(KeyDisplay.symbols("cmd+f5") == "⌘F5")
        #expect(KeyDisplay.symbols("esc") == "⎋")
        #expect(Lang.from(preferredLanguages: ["de-DE", "en-US"]) == .de)
        #expect(Lang.from(preferredLanguages: ["fr-FR", "en-GB"]) == .en)
        #expect(Lang.from(preferredLanguages: []) == .en)
    }
}

@Suite struct OverlayGeometryTests {
    private let screen = Rect(x: 0, y: 0, width: 1470, height: 956)
    private let size = Point(x: 120, y: 28)
    private func rect(_ p: Point) -> Rect { Rect(x: p.x, y: p.y, width: size.x, height: size.y) }
    private func inside(_ p: Point) -> Bool { p.x >= 8 && p.y >= 8 && p.x + size.x <= 1462 && p.y + size.y <= 948 }

    @Test func prefersBelowCentred() {
        let target = Rect(x: 600, y: 300, width: 80, height: 40)
        let p = OverlayGeometry.labelOrigin(size: size, target: target, screen: screen)
        #expect(p == Point(x: 580, y: 350))
    }

    @Test func neverCoversTheTargetOrLeavesTheScreen() {
        let targets = [
            Rect(x: 0, y: 0, width: 44, height: 24),            // top-left corner (Apple menu)
            Rect(x: 1400, y: 0, width: 70, height: 24),         // top-right
            Rect(x: 700, y: 930, width: 60, height: 26),        // bottom edge (Dock)
            Rect(x: 0, y: 900, width: 50, height: 56),          // bottom-left
            Rect(x: 1440, y: 500, width: 30, height: 30),       // right edge
            Rect(x: 100, y: 40, width: 1270, height: 880),      // huge target: only a sliver of room
        ]
        for t in targets.dropLast() {
            let p = OverlayGeometry.labelOrigin(size: size, target: t, screen: screen)
            #expect(inside(p), "label leaves the screen for \(t)")
            #expect(OverlayGeometry.overlap(rect(p), t) == 0, "label covers \(t)")
        }
        let p = OverlayGeometry.labelOrigin(size: size, target: targets.last!, screen: screen)
        #expect(inside(p))                                       // always on screen even when overlap is unavoidable
    }

    @Test func fullScreenTargetStillYieldsAnOnScreenSpot() {
        let p = OverlayGeometry.labelOrigin(size: size, target: screen, screen: screen)
        #expect(inside(p))
    }
}

@Suite struct VoiceTriggerTests {
    @Test func holdingStartsAfterTheThresholdAndReleaseSubmits() {
        var t = VoiceTrigger()
        t.keyDown(at: 10)
        #expect(t.holdElapsed(at: 10.1) == .none)                 // too early
        #expect(t.holdElapsed(at: 10.25) == .start)
        #expect(t.active == .hold)
        #expect(t.holdElapsed(at: 10.5) == .none)                 // already listening
        #expect(t.keyUp(at: 12, autoSubmit: true) == .finish(submit: true))
        #expect(t.active == nil)
    }

    @Test func autoSubmitSettingIsHonoured() {
        var t = VoiceTrigger()
        t.keyDown(at: 0); _ = t.holdElapsed(at: 0.3)
        #expect(t.keyUp(at: 1, autoSubmit: false) == .finish(submit: false))
    }

    @Test func aShortTapDoesNothing() {
        var t = VoiceTrigger()
        t.keyDown(at: 5)
        #expect(t.keyUp(at: 5.1, autoSubmit: true) == .none)
        #expect(t.holdElapsed(at: 5.25) == .none)                 // the timer fires after the release
        #expect(t.active == nil)
    }

    @Test func keyRepeatDoesNotRestartTheHold() {
        var t = VoiceTrigger()
        t.keyDown(at: 1); t.keyDown(at: 1.2)
        #expect(t.holdElapsed(at: 1.25) == .start)
    }

    @Test func clickingTogglesAndNeverSubmits() {
        var t = VoiceTrigger()
        #expect(t.toggle() == .start)
        #expect(t.active == .toggle)
        #expect(t.toggle() == .finish(submit: false))
        #expect(t.active == nil)
    }

    @Test func holdWhileToggleRecordingIsIgnored() {
        var t = VoiceTrigger()
        _ = t.toggle()
        t.keyDown(at: 0)
        #expect(t.holdElapsed(at: 0.3) == .none)
        #expect(t.keyUp(at: 1, autoSubmit: true) == .none)
        #expect(t.active == .toggle)
    }

    @Test func autoStopFinishesAndSubmitsOnlyForPushToTalk() {
        var t = VoiceTrigger()
        t.keyDown(at: 0); _ = t.holdElapsed(at: 0.3)
        #expect(t.autoStop(autoSubmit: true) == .finish(submit: true))
        #expect(t.keyUp(at: 5, autoSubmit: true) == .none)        // the later release must not finish twice
        _ = t.toggle()
        #expect(t.autoStop(autoSubmit: true) == .finish(submit: false))
        #expect(t.autoStop(autoSubmit: true) == .none)
    }

    @Test func cancelStopsARecordingOnce() {
        var t = VoiceTrigger()
        #expect(t.cancel() == .none)
        _ = t.toggle()
        #expect(t.cancel() == .cancel)
        #expect(t.cancel() == .none)
        t.keyDown(at: 0)
        _ = t.cancel()
        #expect(t.holdElapsed(at: 0.3) == .none)                  // a pending hold is forgotten too
    }
}

@Test func typingWithOptionHeldIsNotPushToTalk() {
    var t = VoiceTrigger(holdThreshold: 0.35)
    t.keyDown(at: 0)
    #expect(t.otherKeyPressed() == .none)                 // ⌥L typed quickly: the pending hold is dropped
    #expect(t.holdElapsed(at: 0.4) == .none)
    #expect(t.keyUp(at: 0.5, autoSubmit: true) == .none)

    t.keyDown(at: 1)
    #expect(t.holdElapsed(at: 1.4) == .start)             // held alone: listening
    #expect(t.otherKeyPressed() == .cancel)               // … then a character key: it was typing after all
    #expect(t.keyUp(at: 2, autoSubmit: true) == .none)

    t.keyDown(at: 3)
    #expect(t.holdElapsed(at: 3.4) == .start)
    #expect(t.keyUp(at: 5, autoSubmit: true) == .finish(submit: true))
    #expect(t.otherKeyPressed() == .none)                 // ordinary typing afterwards is unaffected
}
