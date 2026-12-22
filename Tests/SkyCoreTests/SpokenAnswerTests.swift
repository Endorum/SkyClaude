import Testing
@testable import SkyCore

@Suite struct SpokenAnswerTests {
    @Test func plainYes() {
        for t in ["Ja.", "ja", "Ja, bitte.", "ja genau", "Jawohl!", "Genau.", "Richtig", "Stimmt.", "Okay", "ok, mach das",
                  "Die ist richtig.", "Yes", "Yeah, go ahead", "Yes, that's right.", "Sure", "Passt."] {
            #expect(SpokenAnswer.classify(t) == .yes(remark: nil), "\(t)")
        }
    }

    @Test func plainNo() {
        for t in ["Nein.", "nein", "Nee", "Nö.", "Nein danke", "Nicht senden!", "Stimmt nicht.", "Falsch", "Abbrechen", "Stopp",
                  "No", "Nope.", "Cancel", "Don't", "Lass das."] {
            #expect(SpokenAnswer.classify(t) == .no(remark: nil), "\(t)")
        }
    }

    @Test func noWithACorrectionKeepsTheOriginalWording() {
        #expect(SpokenAnswer.classify("Nein, nimm felix.s@web.de") == .no(remark: "nimm felix.s@web.de"))
        #expect(SpokenAnswer.classify("Nein, die andere Adresse.") == .no(remark: "die andere Adresse"))
        #expect(SpokenAnswer.classify("Falsch, es ist Felix Bergmann") == .no(remark: "es ist Felix Bergmann"))
        #expect(SpokenAnswer.classify("No, use the work address") == .no(remark: "use the work address"))
    }

    @Test func yesWithAnAddition() {
        #expect(SpokenAnswer.classify("Ja, und setz Anna in CC") == .yes(remark: "und setz Anna in CC"))
    }

    @Test func aNegationAfterYesWins() {
        #expect(SpokenAnswer.classify("Ja nein, doch nicht") == .no(remark: "doch nicht"))
        #expect(SpokenAnswer.classify("ok nicht") == .no(remark: nil))
    }

    @Test func anythingElseIsUnclear() {
        for t in ["", "   ", "vielleicht", "Hm, weiß nicht", "Welche Adresse meinst du?", "felix@web.de"] {
            #expect(SpokenAnswer.classify(t) == .unclear, "\(t)")
        }
    }
}

@Suite struct YesNoInTheLoopTests {
    final class VoiceUI: AgentUI, @unchecked Sendable {
        let answers: Locked<[YesNoAnswer]>
        let asked = Locked<[(String, Bool)]>([])
        init(_ answers: [YesNoAnswer]) { self.answers = Locked(answers) }
        func phaseChanged(_ phase: AgentPhase) async {}
        func overlay(_ command: Command) async {}
        func willAct(_ command: Command, at point: Point?) async {}
        func say(_ text: String) async {}
        func confirm(_ question: String) async -> Bool { false }
        func ask(_ question: String) async -> String? { "felix.b@web.de" }
        func yesNo(_ question: String, irreversible: Bool) async -> YesNoAnswer {
            asked.mutate { $0.append((question, irreversible)) }
            return answers.mutate { $0.isEmpty ? YesNoAnswer(yes: false) : $0.removeFirst() }
        }
    }

    private func run(_ script: [String], ui: VoiceUI, policy: ConfirmPolicy = .ask,
                     observation: Observation = makeObservation()) async -> (TaskResult, Rig) {
        let rig = Rig(observation: observation)
        let loop = AgentLoop(perceiver: rig.perceiver, actuator: rig.actuator, makeBrain: { _ in
            let b = ScriptedBrain(script); rig.brains.mutate { $0.append(b) }; return b
        }, ui: ui, config: rig.config, onEvent: { e in rig.events.mutate { $0.append(e) } })
        return (await loop.run(TaskRequest(prompt: "mail Felix", confirmPolicy: policy), id: "t"), rig)
    }

    @Test func yesContinuesTheReply() async {
        let ui = VoiceUI([YesNoAnswer(yes: true)])
        let (r, rig) = await run(["yesno \"Is felix@x.de right?\"\nclick 1,1\nlook", "done"], ui: ui)
        #expect(r.status == .done)
        #expect(rig.actuator.performed.get().count == 1)
        #expect(rig.outcomes[0] == "yesno \"Is felix@x.de right?\" -> answered: yes")
        #expect(ui.asked.get().first?.1 == false)                    // not presented as an irreversible approval
    }

    @Test func noStopsTheReplyAndPassesTheCorrectionOn() async {
        let ui = VoiceUI([YesNoAnswer(yes: false, remark: "nimm felix.b@web.de")])
        let (_, rig) = await run(["yesno \"Is felix@x.de right?\"\nclick 1,1\nlook", "done"], ui: ui)
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.outcomes[0].contains("answered: no — the user said: \"nimm felix.b@web.de\""))
        #expect(rig.message(0, 1).contains("The user said no and added: \"nimm felix.b@web.de\". Use that."))
    }

    @Test func aYesToAQuestionIsNotAnApprovalForSending() async {
        let send = AXElementInfo(id: 3, role: "button", title: "Send", frame: Rect(x: 100, y: 100, width: 60, height: 20))
        let ui = VoiceUI([YesNoAnswer(yes: true), YesNoAnswer(yes: true)])
        let (_, rig) = await run(["yesno \"Is felix@x.de right?\"\npress #3 \"Send\"\nlook", "done"], ui: ui,
                                 observation: makeObservation(elements: [send]))
        #expect(ui.asked.get().count == 2)                           // the question, then the approval for Send
        #expect(ui.asked.get()[1].1 == true)
        #expect(rig.actuator.performed.get() == [.press(3)])
    }

    @Test func confirmDenialWithARemarkReachesTheModel() async {
        let ui = VoiceUI([YesNoAnswer(yes: false, remark: "erst noch den Anhang dazu")])
        let (_, rig) = await run(["confirm \"Send it?\"\nclick 1,1\nlook", "done"], ui: ui)
        #expect(rig.actuator.performed.get().isEmpty)
        #expect(rig.message(0, 1).contains("said: \"erst noch den Anhang dazu\". Act on that."))
    }

    @Test func unattendedRunsEndWithTheQuestion() async {
        let ui = VoiceUI([])
        let (r, _) = await run(["yesno \"Is felix@x.de right?\""], ui: ui, policy: .deny)
        #expect(r.status == .needsInput)
        #expect(ui.asked.get().isEmpty)
    }

    @Test func parsesAndRenders() throws {
        #expect(try Command.parse("yesno \"Right one?\"") == .yesNo("Right one?"))
        #expect(try Command.parse(Command.yesNo("ä?").rendered) == .yesNo("ä?"))
        #expect(throws: ParseError.self) { try Command.parse("yesno is it right") }
    }
}
