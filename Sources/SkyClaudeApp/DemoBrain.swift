import Foundation
import SkyCore

/// Scripted model for `--demo`: replays a canned multi-turn session with realistic think and stream timing,
/// so every UI state can be seen without Claude or any permissions.
final class DemoBrain: Brain, @unchecked Sendable {
    private let scenario: DemoScenario
    private let screen: Point
    private let lock = NSLock()
    private var turn = 0

    init(scenario: DemoScenario, screen: Point) {
        self.scenario = scenario
        self.screen = screen
    }

    /// Picks the scenario a typed demo prompt asks for: keywords first, else the mode.
    static func scenario(forPrompt prompt: String, mode: TaskMode) -> DemoScenario {
        let p = prompt.lowercased()
        if mode == .guide { return .guide }
        if ["confirm", "send", "senden", "mail", "bestät"].contains(where: p.contains) { return .confirm }
        if ["ask", "which", "welche", "frag"].contains(where: p.contains) { return .ask }
        if ["fail", "export", "fehl"].contains(where: p.contains) { return .fail }
        return .doIt
    }

    static func prompt(for scenario: DemoScenario, lang: Lang) -> String {
        switch scenario {
        case .doIt: return lang.pick("Create a note that says Buy milk", "Erstelle eine Notiz „Milch kaufen“")
        case .guide: return lang.pick("How do I turn on Dark Mode?", "Wie schalte ich den Dunkelmodus ein?")
        case .confirm: return lang.pick("Send the draft to Anna", "Sende den Entwurf an Anna")
        case .ask: return lang.pick("Add the team meeting to my calendar", "Trage das Team-Meeting in meinen Kalender ein")
        case .fail: return lang.pick("Export this sheet as CSV", "Exportiere diese Tabelle als CSV")
        }
    }

    func start() async throws {}
    func shutdown() async {}

    func send(_ message: BrainMessage) -> AsyncThrowingStream<BrainEvent, Error> {
        lock.lock(); turn += 1; let n = turn; lock.unlock()
        let reply = Self.reply(scenario: scenario, turn: n, message: message.text, screen: screen, lang: .current)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(nanoseconds: 750_000_000)                 // time to first token
                    var rest = Substring(reply)
                    while !rest.isEmpty {
                        let piece = rest.prefix(5)
                        continuation.yield(.textDelta(String(piece)))
                        rest = rest.dropFirst(piece.count)
                        try await Task.sleep(nanoseconds: 22_000_000)
                    }
                    continuation.yield(.turnEnd(BrainUsage(inputTokens: 1800, outputTokens: reply.count / 4, costUSD: 0.002)))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Scripts

    static func reply(scenario: DemoScenario, turn: Int, message: String, screen: Point, lang: Lang) -> String {
        let els = DemoPerceiver.elements(screen: screen)
        func center(_ id: Int) -> String {
            let c = els.first { $0.id == id }!.frame.center
            return "\(Int(c.x)),\(Int(c.y))"
        }
        func q(_ en: String, _ de: String) -> String {
            let s = lang.pick(en, de).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(s)\""
        }
        let w = Int(screen.x), h = Int(screen.y)
        let lines: [String]

        switch scenario {
        case .doIt:
            switch turn {
            case 1: lines = ["say \(q("Opening Notes and creating the note.", "Ich öffne Notizen und lege die Notiz an."))",
                             "open_app \"Notes\"", "look"]
            case 2: lines = ["click \(center(1))", "click \(center(2))", "type \(q("Buy milk", "Milch kaufen"))", "key cmd+s",
                             "scroll \(w / 2),\(h / 2) 0,4", "look"]
            case 3: lines = ["click \(center(3))", "wait_change 1", "look"]
            default: lines = ["done \(q("Created a note that says “Buy milk”.", "Notiz „Milch kaufen“ wurde angelegt."))"]
            }
        case .guide:
            switch turn {
            case 1: lines = ["clear", "circle 22,12 18 \(q("Apple menu", "Apple-Menü"))",
                             "say \(q("Click the Apple menu in the top-left corner.", "Klicke oben links auf das Apple-Menü."))", "look"]
            case 2: lines = ["clear", "highlight 8,52,220,24 \(q("System Settings…", "Systemeinstellungen …"))",
                             "arrow \(w / 4),\(h / 4) 232,66 \(q("Choose this entry", "Diesen Eintrag wählen"))",
                             "say \(q("Now choose System Settings.", "Wähle jetzt Systemeinstellungen."))", "look"]
            case 3: lines = ["clear", "circle \(w - 60),\(h - 60) 26 \(q("Dark", "Dunkel"))",
                             "label \(w / 2),\(h / 2) \(q("Appearance is at the top of the list", "„Erscheinungsbild“ steht oben in der Liste"))",
                             "say \(q("Open Appearance and pick Dark.", "Öffne „Erscheinungsbild“ und wähle „Dunkel“."))", "look"]
            default: lines = ["clear", "done \(q("Dark Mode is on.", "Der Dunkelmodus ist eingeschaltet."))"]
            }
        case .confirm:
            if message.contains("did not approve") {
                lines = ["done \(q("Okay — I left the draft unsent.", "In Ordnung – der Entwurf wurde nicht gesendet."))"]
            } else {
                switch turn {
                case 1: lines = ["say \(q("Checking the draft before sending.", "Ich prüfe den Entwurf vor dem Senden."))",
                                 "click \(center(2))", "look"]
                case 2: lines = ["confirm \(q("Send this email to Anna Weber now?", "Diese E-Mail jetzt an Anna Weber senden?"))",
                                 "click \(center(4))", "look"]
                default: lines = ["done \(q("The email to Anna is sent.", "Die E-Mail an Anna wurde gesendet."))"]
                }
            }
        case .ask:
            switch turn {
            case 1: lines = ["say \(q("I found the invitation.", "Ich habe die Einladung gefunden."))",
                             "ask \(q("Which calendar should I use — Work or Private?", "Welchen Kalender soll ich verwenden – Arbeit oder Privat?"))"]
            case 2: lines = ["click \(center(1))", "type \(q("Team meeting", "Team-Meeting"))", "key return", "look"]
            default: lines = ["done \(q("The team meeting is in your calendar.", "Das Team-Meeting steht in deinem Kalender."))"]
            }
        case .fail:
            switch turn {
            case 1: lines = ["say \(q("Looking for the export option.", "Ich suche die Exportfunktion."))", "click \(center(5))", "look"]
            case 2: lines = ["key shift+cmd+e", "look"]
            default: lines = ["fail \(q("This app offers no CSV export.", "Diese App bietet keinen CSV-Export."))"]
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
