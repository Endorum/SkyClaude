import Foundation
import Testing
@testable import SkyCore

private let sendButton = AXElementInfo(id: 3, role: "button", title: "Send", frame: Rect(x: 100, y: 100, width: 60, height: 20))
private let okButton = AXElementInfo(id: 1, role: "button", title: "OK", frame: Rect(x: 10, y: 10, width: 40, height: 20))
private let passwordField = AXElementInfo(id: 2, role: "textfield", title: "Password", value: "hunter2",
                                          frame: Rect(x: 10, y: 50, width: 100, height: 20), secure: true)

@Suite struct AgentLoopTests {

    @Test func runsBatchThenFinishesOnVerifiedDone() async {
        let rig = Rig(["click 10,20\ntype \"hi\"\nlook", "done \"all good\""])
        let r = await rig.run()
        #expect(r.status == .done)
        #expect(r.summary == "all good")
        #expect(r.turns == 2)
        #expect(r.actions == 2)
        #expect(rig.actuator.performed.get() == [.click(Point(x: 10, y: 20), button: .left, count: 1), .type("hi")])
        #expect(r.usage.inputTokens == 20)
        #expect(rig.brains.get().count == 1)
        #expect(await eventually { rig.brains.get()[0].shutdowns.get() == 1 })
        #expect(rig.actuator.releases.get() >= 1)
    }

    @Test func firstMessageCarriesTaskScreenElementsAndImage() async {
        let rig = Rig(["done"], observation: makeObservation(elements: [okButton]))
        _ = await rig.run(TaskRequest(prompt: "press OK"))
        let first = rig.brains.get()[0].received.get()[0]
        #expect(first.imageJPEG != nil)
        #expect(first.text.contains("TASK: press OK"))
        #expect(first.text.contains("SCREEN: 1470x956"))
        #expect(first.text.contains("#1 button \"OK\" at 30,20 size 40x20"))
        #expect(!first.text.contains("RESULTS"))
    }

    @Test func laterMessagesCarryResultsButNotTheTask() async {
        let rig = Rig(["click 10,20\nlook", "done"])
        _ = await rig.run()
        let second = rig.message(0, 1)
        #expect(second.contains("RESULTS:"))
        #expect(second.contains("click 10,20 -> ok"))
        #expect(!second.contains("TASK:"))
    }

    @Test func batchStopsAtFirstFailedAction() async {
        let rig = Rig(["click 1,1\nclick 2,2\nclick 3,3\nlook", "done"])
        rig.actuator.failOn.set(.click(Point(x: 2, y: 2), button: .left, count: 1))
        let r = await rig.run()
        #expect(rig.actuator.performed.get() == [.click(Point(x: 1, y: 1), button: .left, count: 1)])
        #expect(rig.outcomes == ["click 1,1 -> ok", "click 2,2 -> error: boom", "click 3,3 -> skipped: not executed"])
        #expect(r.actions == 1)
        #expect(rig.message(0, 1).contains("click 2,2 -> error: boom"))
    }

    @Test func doneInSameReplyAsActionsIsDeferredUntilVerified() async {
        let rig = Rig(["click 1,1\ndone \"too early\"", "done \"verified\""])
        let r = await rig.run()
        #expect(r.status == .done)
        #expect(r.summary == "verified")
        #expect(r.turns == 2)
        #expect(rig.message(0, 1).contains("NOTE: You wrote done in the same reply as actions"))
    }

    @Test func proseIsIgnoredButCommandsStillRun() async {
        let rig = Rig(["I will click the button now.\nclick 5,5\nlook", "done"])
        _ = await rig.run()
        #expect(rig.actuator.performed.get().count == 1)
        #expect(rig.outcomes.first == "I will click the button now. -> ignored: not a command")
    }

    @Test func malformedKnownCommandAbortsTheBatch() async {
        let rig = Rig(["click abc\nclick 5,5\nlook", "done"])
        _ = await rig.run()
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.outcomes[0].hasPrefix("click abc -> error:"))
        #expect(rig.outcomes[1] == "click 5,5 -> skipped: not executed")
    }

    @Test func nothingAfterLookIsExecuted() async {
        let rig = Rig(["click 1,1\nlook\nclick 2,2", "done"])
        _ = await rig.run()
        #expect(rig.actuator.performed.get().count == 1)
    }

    @Test func forbiddenAppIsRefused() async {
        let rig = Rig(["click 5,5\nlook", "fail \"cannot\""], observation: makeObservation(bundleID: "com.apple.keychainaccess"))
        let r = await rig.run()
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.outcomes[0].contains("error: refused"))
        #expect(r.status == .failed)
    }

    @Test func leavingAForbiddenAppIsAllowed() async {
        let rig = Rig(["open_app \"Notes\"\nlook", "done"], observation: makeObservation(bundleID: "com.apple.keychainaccess"))
        _ = await rig.run()
        #expect(rig.actuator.performed.get() == [.openApp("Notes")])
    }

    @Test func protectedAppOfTheTaskIsRefused() async {
        let rig = Rig(["type \"rm -rf\"\nlook", "fail"], observation: makeObservation(bundleID: "com.apple.Terminal"))
        _ = await rig.run(TaskRequest(prompt: "x", protectedBundleIDs: ["com.apple.Terminal"]))
        #expect(rig.actuator.performed.get().isEmpty)
    }

    @Test func typingIntoSecureFieldIsRefusedUsingLiveState() async {
        let rig = Rig(["type \"secret\"\nlook", "fail"])
        rig.config.liveState = { LiveState(bundleID: "com.example.app", secureInputActive: true) }
        _ = await rig.run()
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.outcomes[0].contains("password field"))
    }

    @Test func outOfScreenCoordinatesAreRefused() async {
        let rig = Rig(["click 5000,10\nlook", "fail"])
        _ = await rig.run()
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.outcomes[0].contains("outside the screen"))
    }

    @Test func sensitiveClickAsksTheUserAndRunsWhenApproved() async {
        let rig = Rig(["click 120,110\nlook", "done"], observation: makeObservation(elements: [sendButton]))
        _ = await rig.run()
        #expect(rig.ui.confirms.get().count == 1)
        #expect(rig.ui.confirms.get()[0].contains("Send"))
        #expect(rig.actuator.performed.get().count == 1)
    }

    @Test func sensitiveClickIsDroppedWhenUserDeclines() async {
        let rig = Rig(["press #3\nclick 1,1\nlook", "fail"], observation: makeObservation(elements: [sendButton]))
        rig.ui.confirmAnswer.set(false)
        _ = await rig.run()
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.message(0, 1).contains("did not approve"))
    }

    @Test func headlessDenyPolicyNeverAsksAndRefuses() async {
        let rig = Rig(["press #3\nlook", "fail"], observation: makeObservation(elements: [sendButton]))
        _ = await rig.run(TaskRequest(prompt: "x", confirmPolicy: .deny))
        #expect(rig.ui.confirms.get().isEmpty)
        #expect(rig.actuator.performed.get().isEmpty)
    }

    @Test func explicitConfirmCoversTheSensitiveClickThatFollows() async {
        let rig = Rig(["confirm \"Send the email to Bob?\"\npress #3\nlook", "done"], observation: makeObservation(elements: [sendButton]))
        _ = await rig.run()
        #expect(rig.ui.confirms.get() == ["Send the email to Bob?"])
        #expect(rig.actuator.performed.get() == [.press(3)])
    }

    @Test func deniedConfirmAbortsTheRestOfTheReply() async {
        let rig = Rig(["confirm \"Delete all?\"\nkey cmd+delete\nlook", "fail"])
        rig.ui.confirmAnswer.set(false)
        _ = await rig.run()
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.outcomes[0] == "confirm \"Delete all?\" -> denied by the user")
    }

    @Test func userInputAbortsBatchAndIsReportedToTheModel() async {
        let rig = Rig(["click 1,1\nclick 2,2\nlook", "done"])
        rig.activity = FakeActivity([999, 0.0, 999])      // quiet before 1st action, active before 2nd, then quiet
        let r = await rig.run()
        #expect(rig.actuator.performed.get().count == 1)
        #expect(rig.outcomes[1] == "click 2,2 -> skipped: the user took control")
        #expect(rig.events.get().contains { if case .userInterrupted = $0 { return true }; return false })
        #expect(rig.ui.phases.get().contains(.paused))
        #expect(rig.message(0, 1).contains("you have control back"))
        #expect(r.status == .done)
        #expect(rig.activity!.synthetic.get() == 1)
    }

    @Test func stopEndsARunningTask() async {
        let rig = Rig()
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let b = ScriptedBrain([]); b.hang.set(true); rig.brains.mutate { $0.append(b) }; return b
        }, ui: rig.ui, config: rig.config)
        async let result = loop.run(TaskRequest(prompt: "x"), id: "t")
        // wait until the model call is in flight, then stop
        while rig.brains.get().first?.received.get().isEmpty ?? true { try? await Task.sleep(nanoseconds: 1_000_000) }
        loop.stop()
        let r = await result
        #expect(r.status == .stopped)
        #expect(await eventually { rig.brains.get()[0].shutdowns.get() == 1 })
    }

    @Test func stopBeforeRunReturnsStoppedImmediately() async {
        let rig = Rig(["click 1,1\nlook"])
        let loop = rig.loop()
        loop.stop()
        let r = await loop.run(TaskRequest(prompt: "x"), id: "t")
        #expect(r.status == .stopped)
        #expect(rig.actuator.performed.get().isEmpty)
    }

    @Test func turnLimitFailsTheTask() async {
        let rig = Rig(Array(repeating: "wait 0\nlook", count: 10))
        let r = await rig.run(TaskRequest(prompt: "x", maxTurns: 4))
        #expect(r.status == .failed)
        #expect(r.turns == 4)
        #expect(r.summary.contains("limit of 4 turns"))
    }

    @Test func repliesWithoutEffectFailAsStalled() async {
        let rig = Rig(["look", "look", "look", "click 1,1"])
        let r = await rig.run()
        #expect(r.status == .failed)
        #expect(r.summary.contains("No progress"))
        #expect(r.turns == 3)
    }

    @Test func contextRolloverStartsAFreshBrainWithTaskAndHistory() async {
        let rig = Rig(["click 1,1\nlook"], ["done"])
        rig.config.contextTokenBudget = 100           // one image already exceeds it
        let r = await rig.run(TaskRequest(prompt: "long task"))
        #expect(r.status == .done)
        #expect(rig.brains.get().count == 2)
        #expect(await eventually { rig.brains.get()[0].shutdowns.get() == 1 })
        let seed = rig.message(1, 0)
        #expect(seed.contains("TASK: long task"))
        #expect(seed.contains("PROGRESS SO FAR"))
        #expect(seed.contains("click 1,1 -> ok"))
    }

    @Test func twoBrainFailuresInARowFailTheTask() async {
        let rig = Rig()
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let b = ScriptedBrain(["done"]); b.failSends.set(1); rig.brains.mutate { $0.append(b) }; return b
        }, ui: rig.ui, config: rig.config)
        let r = await loop.run(TaskRequest(prompt: "x"), id: "t")
        #expect(r.status == .failed)
        #expect(r.summary.contains("Claude stopped responding"))
        #expect(rig.brains.get().count == 2)
    }

    @Test func oneBrainFailureRecoversWithNewSessionAndTask() async {
        let rig = Rig()
        let made = Locked(0)
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let n = made.mutate { v -> Int in v += 1; return v }
            let b = ScriptedBrain(["done \"ok\""]); if n == 1 { b.failSends.set(1) }
            rig.brains.mutate { $0.append(b) }; return b
        }, ui: rig.ui, config: rig.config)
        let r = await loop.run(TaskRequest(prompt: "retry me"), id: "t")
        #expect(r.status == .done)
        #expect(rig.brains.get().count == 2)
        #expect(rig.message(1, 0).contains("TASK: retry me"))
        #expect(rig.message(1, 0).contains("cut off"))
    }

    @Test func silentModelFailsClosedInsteadOfHanging() async {
        let rig = Rig()
        rig.config.firstTokenTimeout = 0.2
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let b = ScriptedBrain([]); b.hang.set(true); rig.brains.mutate { $0.append(b) }; return b
        }, ui: rig.ui, config: rig.config)
        let r = await loop.run(TaskRequest(prompt: "x"), id: "t")
        #expect(r.status == .failed)
        #expect(r.summary.contains("no response from Claude"))
        #expect(rig.brains.get().count == 2)
    }

    @Test func askWithoutAnswerEndsAsNeedsInput() async {
        let rig = Rig(["ask \"Which account?\""])
        let r = await rig.run()
        #expect(r.status == .needsInput)
        #expect(r.summary == "Which account?")
    }

    @Test func askWithAnswerContinuesAndTellsTheModel() async {
        let rig = Rig(["ask \"Which account?\"", "done"])
        rig.ui.askAnswer.set("the work one")
        let r = await rig.run()
        #expect(r.status == .done)
        #expect(rig.message(0, 1).contains("USER ANSWER to \"Which account?\": the work one"))
    }

    @Test func captureFailureFailsTheTask() async {
        let rig = Rig(["done"])
        rig.perceiver.failObserve.set(true)
        let r = await rig.run()
        #expect(r.status == .failed)
        #expect(r.summary.contains("capture"))
    }

    @Test func guideModeDrawsOverlaysRefusesActionsAndWaitsForTheUser() async {
        let rig = Rig(["clear\ncircle 22,12 16 \"Apple menu\"\nsay \"Click it\"\nclick 22,12\nlook", "clear\ndone \"finished\""])
        let r = await rig.run(TaskRequest(prompt: "how", mode: .guide))
        #expect(r.status == .done)
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.ui.overlays.get().contains(.circle(Point(x: 22, y: 12), radius: 16, label: "Apple menu")))
        #expect(rig.ui.said.get() == ["Click it"])
        #expect(rig.outcomes.contains { $0.hasPrefix("click 22,12 -> error: refused — guide mode") })
        #expect(rig.perceiver.waitForChangeCalls.get() >= 1)
        #expect(rig.ui.overlays.get().last == .clear)
        #expect(rig.ui.phases.get().contains(.waitingForUser))
    }

    @Test func guideModeAdvancesOnUserInputEvenWithoutVisibleChange() async {
        let rig = Rig(["circle 1,1 5\nlook", "clear\ndone \"ok\""])
        rig.perceiver.defaultChange.set(false)                 // nothing the change detector would notice
        rig.activity = FakeActivity([999, 0.0, 0.2])          // no input yet, then input, then a short pause
        rig.config.guideUserPause = 0.1
        rig.config.guideWaitSeconds = 5
        let r = await rig.run(TaskRequest(prompt: "how", mode: .guide))
        #expect(r.status == .done)
        #expect(r.turns == 2)
        #expect(r.seconds < 3)
    }

    @Test func guideModeEndsAfterTwoIdleWaits() async {
        let rig = Rig(Array(repeating: "circle 1,1 5\nlook", count: 5))
        rig.perceiver.defaultChange.set(false)
        rig.config.guideWaitSeconds = 0.05
        let r = await rig.run(TaskRequest(prompt: "how", mode: .guide))
        #expect(r.status == .stopped)
        #expect(r.turns == 2)
    }

    @Test func eventsBracketTheTask() async {
        let rig = Rig(["done \"x\""])
        _ = await rig.run()
        let e = rig.events.get()
        if case .taskStarted(let id, _) = e.first { #expect(id == "t1") } else { Issue.record("first event must be taskStarted") }
        if case .taskEnded(let r) = e.last { #expect(r.status == .done) } else { Issue.record("last event must be taskEnded") }
        #expect(rig.ui.phases.get().last == .finished)
    }
}

@Suite struct SafetyPolicyTests {
    let policy = SafetyPolicy()

    @Test func sensitiveWordsMatchWholeWordsOnly() {
        #expect(policy.isSensitive("Send"))
        #expect(policy.isSensitive("Send Message"))
        #expect(policy.isSensitive("Jetzt kaufen"))
        #expect(policy.isSensitive("Endgültig löschen"))
        #expect(!policy.isSensitive("Alles löschen"))
        #expect(!policy.isSensitive("Löschen"))
        #expect(policy.isSensitive("Empty Trash…"))
        #expect(!policy.isSensitive("Sender"))
        #expect(!policy.isSensitive("Resend later?"))
        #expect(!policy.isSensitive("Postbox"))
        #expect(!policy.isSensitive("OK"))
        #expect(!policy.isSensitive(""))
    }

    @Test func onlyButtonsLinksAndMenuItemsTriggerConfirmation() {
        let field = AXElementInfo(id: 9, role: "textfield", title: "Send", frame: Rect(x: 0, y: 0, width: 50, height: 20))
        let obs = makeObservation(elements: [field])
        let v = policy.check(.click(Point(x: 10, y: 10), button: .left, count: 1), observation: obs,
                             live: LiveState(bundleID: "a", secureInputActive: false), mode: .doIt)
        #expect(v == .allow)
    }

    @Test func settingASecureFieldIsRefused() {
        let obs = makeObservation(elements: [passwordField])
        let v = policy.check(.set(2, "x"), observation: obs, live: LiveState(bundleID: "a", secureInputActive: false), mode: .doIt)
        if case .deny = v {} else { Issue.record("expected deny, got \(v)") }
    }

    @Test func unknownElementIdIsRefused() {
        let v = policy.check(.press(77), observation: makeObservation(), live: LiveState(bundleID: "a", secureInputActive: false), mode: .doIt)
        #expect(v == .deny("no element #77 in the current outline"))
    }

    @Test func namedKeysAreAllowedInSecureFieldsButCharactersAreNot() {
        let live = LiveState(bundleID: "a", secureInputActive: true)
        #expect(policy.check(.key("tab"), observation: makeObservation(), live: live, mode: .doIt) == .allow)
        #expect(policy.check(.key("cmd+a"), observation: makeObservation(), live: live, mode: .doIt) == .allow)
        if case .deny = policy.check(.key("a"), observation: makeObservation(), live: live, mode: .doIt) {} else { Issue.record("expected deny") }
    }

    @Test func nonActionsAreAlwaysAllowed() {
        let live = LiveState(bundleID: "com.apple.keychainaccess", secureInputActive: true)
        #expect(policy.check(.say("hi"), observation: makeObservation(), live: live, mode: .guide) == .allow)
    }
}

@Suite struct PromptsTests {
    @Test func secureValuesNeverReachTheModel() {
        let text = Prompts.turnMessage(task: "t", results: [], notes: [], observation: makeObservation(elements: [passwordField]))
        #expect(!text.contains("hunter2"))
        #expect(text.contains("value=(hidden)"))
        #expect(text.contains("password"))
    }

    @Test func elementListIsCappedKeepingFocusedAndTitledOnes() {
        var els: [AXElementInfo] = (1...200).map {
            AXElementInfo(id: $0, role: "button", title: $0 % 2 == 0 ? "B\($0)" : "", frame: Rect(x: 0, y: Double($0), width: 5, height: 5))
        }
        els[198].focused = true   // id 199, untitled but focused
        let kept = Prompts.selectElements(els, max: 50)
        #expect(kept.count == 50)
        #expect(kept.contains { $0.id == 199 })
        #expect(kept.filter { $0.title.isEmpty }.count == 1)
        #expect(kept.map(\.id) == kept.map(\.id).sorted())
        let text = Prompts.turnMessage(task: nil, results: [], notes: [], observation: makeObservation(elements: els), maxElements: 50)
        #expect(text.contains("(150 more not listed)"))
    }

    @Test func notesAndEmptyOutlineAreRendered() {
        let text = Prompts.turnMessage(task: nil, results: [], notes: ["hello"], observation: makeObservation())
        #expect(text.contains("NOTE: hello"))
        #expect(text.contains("ELEMENTS: none available"))
    }

    @Test func systemPromptsDifferByMode() {
        #expect(Prompts.system(mode: .doIt).contains("open_app"))
        #expect(Prompts.system(mode: .guide).contains("circle X,Y R"))
        #expect(!Prompts.system(mode: .guide).contains("open_app \"Name\""))
    }

    @Test func tokenEstimateCountsImageTiles() {
        let f = Frame(jpeg: Data(), width: 1470, height: 956, timestamp: Date())
        #expect(Prompts.estimateTokens(text: "", frame: f) == 53 * 35)
    }
}

@Suite struct TitleEchoTests {
    let keys = [AXElementInfo(id: 10, role: "button", title: "7", frame: Rect(x: 0, y: 0, width: 10, height: 10)),
                AXElementInfo(id: 18, role: "button", title: "1", frame: Rect(x: 20, y: 0, width: 10, height: 10)),
                AXElementInfo(id: 30, role: "button", title: "Save", frame: Rect(x: 40, y: 0, width: 10, height: 10)),
                AXElementInfo(id: 31, role: "button", title: "Save", frame: Rect(x: 60, y: 0, width: 10, height: 10))]

    @Test func matchingTitleRunsAsWritten() async {
        let rig = Rig(["press #18 \"1\"\nlook", "done"], observation: makeObservation(elements: keys))
        _ = await rig.run()
        #expect(rig.actuator.performed.get() == [.press(18)])
    }

    @Test func mixedUpIdIsCorrectedWhenTheTitleIsUnique() async {
        let rig = Rig(["press #10 \"1\"\nlook", "done"], observation: makeObservation(elements: keys))
        _ = await rig.run()
        #expect(rig.actuator.performed.get() == [.press(18)])
    }

    @Test func ambiguousOrUnknownTitleFailsInsteadOfGuessing() async {
        let rig = Rig(["press #10 \"Save\"\nclick 1,1\nlook", "fail"], observation: makeObservation(elements: keys))
        _ = await rig.run()
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.outcomes[0].contains("element #10 is \"7\", not \"Save\""))
    }

    @Test func parserKeepsTheEchoedTitleOutOfTheCommand() throws {
        let line = StreamingLineParser().feed("press #12 \"Save\"\n")[0]
        #expect(line.result == .success(.press(12)))
        #expect(line.expectedTitle == "Save")
        #expect(StreamingLineParser().feed("press #12\n")[0].expectedTitle == nil)
    }
}
