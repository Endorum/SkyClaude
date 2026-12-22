import Foundation
import Testing
@testable import SkyCore

private func p(_ x: Double, _ y: Double) -> Point { Point(x: x, y: y) }

private func message(_ line: String) -> String {
    do { _ = try Command.parse(line); return "<no error>" } catch let e as ParseError { return e.message } catch { return "<other>" }
}

@Suite struct DSLGrammarTests {
    @Test func pointerCommands() throws {
        #expect(try Command.parse("click 10,20") == .click(p(10, 20), button: .left, count: 1))
        #expect(try Command.parse("double_click 10,20") == .click(p(10, 20), button: .left, count: 2))
        #expect(try Command.parse("triple_click 10,20") == .click(p(10, 20), button: .left, count: 3))
        #expect(try Command.parse("right_click 10,20") == .click(p(10, 20), button: .right, count: 1))
        #expect(try Command.parse("move 5,6") == .move(p(5, 6)))
        #expect(try Command.parse("drag 1,2 30,40") == .drag(p(1, 2), p(30, 40)))
        #expect(try Command.parse("scroll 100,200 0,5") == .scroll(at: p(100, 200), dx: 0, dy: 5))
    }

    @Test func keyboardCommands() throws {
        #expect(try Command.parse(#"type "hello""#) == .type("hello"))
        #expect(try Command.parse("key cmd+shift+t") == .key("shift+cmd+t"))
        #expect(try Command.parse("key return") == .key("return"))
    }

    @Test func accessibilityCommands() throws {
        #expect(try Command.parse("press #12") == .press(12))
        #expect(try Command.parse(#"set #3 "value""#) == .set(3, "value"))
        #expect(try Command.parse("focus #7") == .focus(7))
    }

    @Test func helperCommands() throws {
        #expect(try Command.parse(#"open_app "Safari""#) == .openApp("Safari"))
        #expect(try Command.parse(#"open_url "https://example.com/a?b=1""#) == .openURL("https://example.com/a?b=1"))
        #expect(try Command.parse("wait 1.5") == .wait(1.5))
        #expect(try Command.parse("wait_change 3") == .waitChange(3))
    }

    @Test func overlayCommands() throws {
        #expect(try Command.parse(#"circle 10,20 30 "here""#) == .circle(p(10, 20), radius: 30, label: "here"))
        #expect(try Command.parse("circle 10,20 30") == .circle(p(10, 20), radius: 30, label: nil))
        #expect(try Command.parse(#"highlight 1,2,3,4 "box""#) == .highlight(Rect(x: 1, y: 2, width: 3, height: 4), label: "box"))
        #expect(try Command.parse("highlight 1,2,3,4") == .highlight(Rect(x: 1, y: 2, width: 3, height: 4), label: nil))
        #expect(try Command.parse(#"arrow 1,2 3,4 "go""#) == .arrow(p(1, 2), p(3, 4), label: "go"))
        #expect(try Command.parse("arrow 1,2 3,4") == .arrow(p(1, 2), p(3, 4), label: nil))
        #expect(try Command.parse(#"label 5,6 "text""#) == .label(p(5, 6), "text"))
        #expect(try Command.parse("clear") == .clear)
    }

    @Test func conversationCommands() throws {
        #expect(try Command.parse(#"say "hi""#) == .say("hi"))
        #expect(try Command.parse(#"confirm "Send it?""#) == .confirm("Send it?"))
        #expect(try Command.parse(#"ask "Which one?""#) == .ask("Which one?"))
        #expect(try Command.parse("look") == .look)
        #expect(try Command.parse(#"done "all good""#) == .done("all good"))
        #expect(try Command.parse("done") == .done(""))
        #expect(try Command.parse(#"fail "nope""#) == .fail("nope"))
        #expect(try Command.parse("fail") == .fail(""))
    }

    @Test func verbsAreCaseInsensitive() throws {
        #expect(try Command.parse("CLICK 1,2") == .click(p(1, 2), button: .left, count: 1))
        #expect(try Command.parse("Double_Click 1,2") == .click(p(1, 2), button: .left, count: 2))
        #expect(try Command.parse("LOOK") == .look)
    }

    @Test func surroundingWhitespaceIsIgnored() throws {
        #expect(try Command.parse("   click   1,2  ") == .click(p(1, 2), button: .left, count: 1))
    }
}

@Suite struct DSLLeniencyTests {
    @Test func spacesAroundCommas() throws {
        #expect(try Command.parse("click 10, 20") == .click(p(10, 20), button: .left, count: 1))
        #expect(try Command.parse("click 10 ,20") == .click(p(10, 20), button: .left, count: 1))
        #expect(try Command.parse("drag 1, 2 3 , 4") == .drag(p(1, 2), p(3, 4)))
        #expect(try Command.parse("highlight 1, 2, 3, 4") == .highlight(Rect(x: 1, y: 2, width: 3, height: 4), label: nil))
    }

    @Test func parentheses() throws {
        #expect(try Command.parse("click (10,20)") == .click(p(10, 20), button: .left, count: 1))
        #expect(try Command.parse("click(10, 20)") == .click(p(10, 20), button: .left, count: 1))
        #expect(try Command.parse("drag (1,2) (3,4)") == .drag(p(1, 2), p(3, 4)))
        #expect(try Command.parse("scroll (1,2) (0,-3)") == .scroll(at: p(1, 2), dx: 0, dy: -3))
    }

    @Test func decimals() throws {
        #expect(try Command.parse("click 10.5,20") == .click(p(10.5, 20), button: .left, count: 1))
        #expect(try Command.parse("circle 1.25,2.5 3.75") == .circle(p(1.25, 2.5), radius: 3.75, label: nil))
    }

    @Test func namedCoordinatesAreRejected() {
        #expect(throws: ParseError.self) { try Command.parse("click x=10 y=20") }
    }

    @Test func idsWithOrWithoutHash() throws {
        #expect(try Command.parse("press 12") == .press(12))
        #expect(try Command.parse("focus 7") == .focus(7))
        #expect(try Command.parse(#"set 3 "v""#) == .set(3, "v"))
        #expect(throws: ParseError.self) { try Command.parse("press #abc") }
        #expect(throws: ParseError.self) { try Command.parse("press") }
        var label: String?
        #expect(try Command.parse("press #1 2", expectedTitle: &label) == .press(1))   // trailing text is the echoed title
        #expect(label == "2")
    }

    @Test func jsonStringEscapes() throws {
        #expect(try Command.parse(#"type "a\nb\tc\"d\\e\u00e9""#) == .type("a\nb\tc\"d\\eé"))
        #expect(try Command.parse(#"say "\ud83d\ude00""#) == .say("😀"))
    }

    @Test func typePreservesInnerWhitespaceWhenQuoted() throws {
        #expect(try Command.parse(#"type "  two  spaces  ""#) == .type("  two  spaces  "))
        #expect(try Command.parse(#"type """#) == .type(""))
    }

    @Test func unquotedTextIsNeverTakenAsAnArgument() throws {
        // Conversational verbs followed by bare prose are prose ("unknown command" → ignored by the loop) …
        for line in ["say hello there", "done finished the task", "Done with step one, now the second part.",
                     "fail could not do it"] {
            #expect { try Command.parse(line) } throws: { ($0 as? ParseError)?.message.hasPrefix("unknown command") == true }
        }
        // … while action verbs with unquoted text are hard errors that abort the batch.
        // (`confirm` and `ask` are in this group on purpose: a malformed safety prompt must stop the batch.)
        for line in ["type hello", "open_app Safari", "set #4 hello world", "label 1,2 look here", "open_url https://example.org",
                     "ask which one", "confirm really?"] {
            #expect { try Command.parse(line) } throws: { ($0 as? ParseError)?.message.contains("double quotes") == true }
        }
        #expect(try Command.parse("done") == .done(""))
        #expect(try Command.parse("fail") == .fail(""))
        #expect(try Command.parse("done „Fertig“") == .done("Fertig"))
    }

    @Test func scrollAmountsAreClamped() throws {
        #expect(try Command.parse("scroll 5,5 0,100000") == .scroll(at: p(5, 5), dx: 0, dy: 50))
        #expect(try Command.parse("scroll 5,5 -900,3") == .scroll(at: p(5, 5), dx: -50, dy: 3))
    }

    @Test func fallbackStripsOnePairOfMatchingQuotes() throws {
        #expect(try Command.parse("say “hello there”") == .say("hello there"))
        #expect(try Command.parse("say ‘hello’") == .say("hello"))
        #expect(try Command.parse("say 'hello'") == .say("hello"))
        // invalid JSON (bad escape / inner quotes) still yields the text
        #expect(try Command.parse(#"type "C:\path""#) == .type(#"C:\path"#))
        #expect(try Command.parse(#"say "he said "hi" ok""#) == .say(#"he said "hi" ok"#))
        // only one pair
        #expect(try Command.parse("say ''x''") == .say("'x'"))
    }

    @Test func requiredStringsMustBePresent() {
        for line in ["type", "say", "confirm", "ask", "open_app", "open_url", "set #1", "label 1,2"] {
            #expect(throws: ParseError.self, "\(line)") { try Command.parse(line) }
        }
    }

    @Test func keyIsNormalised() throws {
        #expect(try Command.parse("key Command+Shift+T") == .key("shift+cmd+t"))
        #expect(try Command.parse("key ⌘⇧t") == .key("shift+cmd+t"))
        #expect(try Command.parse("key ctrl-c") == .key("ctrl+c"))
        #expect(try Command.parse("key Enter") == .key("return"))
    }

    @Test func invalidKeyNamesTheKey() {
        let m = message("key cmd+bogus")
        #expect(m.contains("cmd+bogus"))
        #expect(throws: ParseError.self) { try Command.parse("key") }
    }

    @Test func scrollDeltasMayBeNegative() throws {
        #expect(try Command.parse("scroll 10,20 -3,-4") == .scroll(at: p(10, 20), dx: -3, dy: -4))
        #expect(try Command.parse("scroll 10,20 0, -4") == .scroll(at: p(10, 20), dx: 0, dy: -4))
    }

    @Test func negativeOrNonNumericCoordinatesAreErrors() {
        for line in ["click -1,20", "click 10,-20", "click a,b", "click", "click 10", "move 1,", "drag 1,2",
                     "drag 1,2 -3,4", "scroll -1,2 0,1", "scroll 1,2", "circle 1,2", "circle 1,2 -5",
                     "highlight 1,2,3", "highlight 1,2,-3,4", "arrow 1,2", "label -1,2 \"x\"", "click 1,2 3,4"] {
            #expect(throws: ParseError.self, "\(line)") { try Command.parse(line) }
        }
        #expect(message("click -1,20").contains("negative"))
    }

    @Test func waitClamps() throws {
        #expect(try Command.parse("wait 100") == .wait(30))
        #expect(try Command.parse("wait -2") == .wait(0))
        #expect(try Command.parse("wait_change 31") == .waitChange(30))
        #expect(try Command.parse("wait 0.25") == .wait(0.25))
        #expect(try Command.parse("wait 2s") == .wait(2))
        #expect(throws: ParseError.self) { try Command.parse("wait") }
        #expect(throws: ParseError.self) { try Command.parse("wait soon") }
    }

    @Test func unknownVerb() {
        #expect(throws: ParseError("unknown command: frobnicate")) { try Command.parse("frobnicate 1,2") }
        #expect(throws: ParseError("unknown command: Sure")) { try Command.parse("Sure, I will click now") }
        #expect(throws: ParseError.self) { try Command.parse("") }
        #expect(throws: ParseError.self) { try Command.parse("123") }
    }

    @Test func argumentlessVerbsRejectTrailingText() {
        #expect(throws: ParseError.self) { try Command.parse("look now") }
        #expect(throws: ParseError.self) { try Command.parse("clear 1") }
    }

    @Test func verbSpellingVariants() throws {
        #expect(try Command.parse("double-click 1,2") == .click(p(1, 2), button: .left, count: 2))
        #expect(try Command.parse("doubleclick 1,2") == .click(p(1, 2), button: .left, count: 2))
        #expect(try Command.parse("openurl \"https://a.b\"") == .openURL("https://a.b"))
    }

    @Test func explicitClickCountSuffix() throws {
        #expect(try Command.parse("right_click 1,2 x2") == .click(p(1, 2), button: .right, count: 2))
        #expect(try Command.parse("click 1,2 x4") == .click(p(1, 2), button: .left, count: 4))
    }
}

@Suite struct DSLRenderTests {
    static let samples: [Command] = [
        .click(p(10, 20), button: .left, count: 1),
        .click(p(10.5, 20.25), button: .left, count: 2),
        .click(p(0, 0), button: .left, count: 3),
        .click(p(1, 2), button: .right, count: 1),
        .click(p(1, 2), button: .right, count: 2),
        .click(p(1, 2), button: .left, count: 5),
        .move(p(3, 4)),
        .drag(p(1, 2), p(3.5, 4)),
        .scroll(at: p(5, 6), dx: -2, dy: 7),
        .type("line1\nline2\t\"quoted\" \\ back / slash é 😀 \u{1}\u{2028}  "),
        .type(""),
        .type("  "),
        .key("shift+cmd+t"),
        .key("return"),
        .key("cmd++"),
        .key("ctrl+-"),
        .key("f12"),
        .press(12),
        .set(3, "new \"value\""),
        .focus(0),
        .openApp("Visual Studio Code"),
        .openURL("https://example.com/path?q=a b&c=\"d\""),
        .wait(1.5),
        .wait(0),
        .waitChange(30),
        .circle(p(1, 2), radius: 30, label: "here"),
        .circle(p(1, 2), radius: 30.5, label: nil),
        .circle(p(1, 2), radius: 3, label: ""),
        .highlight(Rect(x: 1, y: 2, width: 3.5, height: 4), label: "box"),
        .highlight(Rect(x: 1, y: 2, width: 3, height: 4), label: nil),
        .arrow(p(1, 2), p(3, 4), label: "go"),
        .arrow(p(1, 2), p(3, 4), label: nil),
        .label(p(1, 2), "text with, comma"),
        .clear,
        .say("hello"),
        .confirm("Really?"),
        .ask("Which?"),
        .look,
        .done("summary"),
        .done(""),
        .fail("reason"),
        .fail(""),
    ]

    @Test(arguments: samples) func roundTrips(_ c: Command) throws {
        let line = c.rendered
        #expect(!line.contains("\n") && !line.contains("\r"))
        #expect(try Command.parse(line) == c, "\(line)")
    }

    @Test func canonicalRendering() {
        #expect(Command.click(p(10, 20), button: .left, count: 1).rendered == "click 10,20")
        #expect(Command.click(p(10, 20), button: .left, count: 2).rendered == "double_click 10,20")
        #expect(Command.click(p(10, 20), button: .left, count: 3).rendered == "triple_click 10,20")
        #expect(Command.click(p(10.5, 20), button: .right, count: 1).rendered == "right_click 10.5,20")
        #expect(Command.drag(p(1, 2), p(3, 4)).rendered == "drag 1,2 3,4")
        #expect(Command.scroll(at: p(1, 2), dx: 0, dy: -3).rendered == "scroll 1,2 0,-3")
        #expect(Command.type("a\"b").rendered == #"type "a\"b""#)
        #expect(Command.key("shift+cmd+t").rendered == "key shift+cmd+t")
        #expect(Command.press(4).rendered == "press #4")
        #expect(Command.set(4, "v").rendered == #"set #4 "v""#)
        #expect(Command.openURL("https://a.b/c").rendered == #"open_url "https://a.b/c""#)
        #expect(Command.wait(2).rendered == "wait 2")
        #expect(Command.waitChange(0.5).rendered == "wait_change 0.5")
        #expect(Command.circle(p(1, 2), radius: 3, label: nil).rendered == "circle 1,2 3")
        #expect(Command.highlight(Rect(x: 1, y: 2, width: 3, height: 4), label: "b").rendered == #"highlight 1,2,3,4 "b""#)
        #expect(Command.clear.rendered == "clear")
        #expect(Command.look.rendered == "look")
        #expect(Command.done("").rendered == #"done """#)
    }
}

@Suite struct KeyNamesTests {
    @Test func tables() {
        #expect(KeyNames.named == ["return", "tab", "space", "delete", "forwarddelete", "esc", "up", "down", "left", "right",
                                   "home", "end", "pageup", "pagedown",
                                   "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12"])
        #expect(KeyNames.modifiers == ["cmd", "ctrl", "opt", "shift", "fn"])
    }

    @Test(arguments: [
        ("Command+Shift+T", "shift+cmd+t"),
        ("⌘⇧t", "shift+cmd+t"),
        ("⌘⇧T", "shift+cmd+t"),
        ("ctrl-c", "ctrl+c"),
        ("Enter", "return"),
        ("return", "return"),
        ("cmd+shift+t", "shift+cmd+t"),
        ("fn+cmd+shift+opt+ctrl+a", "ctrl+opt+shift+cmd+fn+a"),
        ("alt+tab", "opt+tab"),
        ("Option+Left", "opt+left"),
        ("control+escape", "ctrl+esc"),
        ("cmd + space", "cmd+space"),
        ("backspace", "delete"),
        ("cmd+backspace", "cmd+delete"),
        ("Page_Up", "pageup"),
        ("pgdn", "pagedown"),
        ("F5", "f5"),
        ("cmd+f12", "cmd+f12"),
        ("a", "a"),
        ("A", "a"),
        ("cmd+,", "cmd+,"),
        ("cmd++", "cmd++"),
        ("cmd+-", "cmd+-"),
        ("ctrl--", "ctrl+-"),
        ("⌘+", "cmd++"),
        ("-", "-"),
        ("+", "+"),
        ("⌘↩", "cmd+return"),
        ("⌥⌫", "opt+delete"),
        ("⌃↑", "ctrl+up"),
        ("cmd+cmd+a", "cmd+a"),
        ("arrowdown", "down"),
        ("spacebar", "space"),
        ("  cmd+a  ", "cmd+a"),
    ]) func normalizes(_ input: String, _ expected: String) {
        #expect(KeyNames.normalize(input) == expected)
    }

    @Test(arguments: ["", "  ", "cmd", "cmd+shift", "cmd+", "bogus", "cmd+bogus", "a+b", "cmd+a+b", "f13", "⌘"])
    func rejects(_ input: String) {
        #expect(KeyNames.normalize(input) == nil)
    }

    @Test func canonicalFormsAreStable() {
        for k in KeyNames.named { #expect(KeyNames.normalize(k) == k) }
        #expect(KeyNames.normalize("ctrl+opt+shift+cmd+fn+f1") == "ctrl+opt+shift+cmd+fn+f1")
    }
}

@Suite struct StreamingLineParserTests {
    private func commands(_ lines: [ParsedLine]) -> [Command?] { lines.map { try? $0.result.get() } }

    @Test func emitsOnlyWhenNewlineArrives() {
        let sp = StreamingLineParser()
        #expect(sp.feed("click 10,20").isEmpty)
        let out = sp.feed("\n")
        #expect(out == [ParsedLine(raw: "click 10,20", result: .success(.click(p(10, 20), button: .left, count: 1)))])
        #expect(sp.finish().isEmpty)
    }

    @Test func multipleLinesInOneChunkKeepOrder() {
        let sp = StreamingLineParser()
        let out = sp.feed("click 1,2\nlook\nmove 3")
        #expect(commands(out) == [.click(p(1, 2), button: .left, count: 1), .look])
        #expect(sp.feed(",4\n").map(\.raw) == ["move 3,4"])
    }

    @Test func finishFlushesPartialLineOnce() {
        let sp = StreamingLineParser()
        #expect(sp.feed("done \"ok\"").isEmpty)
        #expect(commands(sp.finish()) == [.done("ok")])
        #expect(sp.finish().isEmpty)
        // reusable afterwards
        #expect(commands(sp.feed("look\n")) == [.look])
    }

    @Test func handlesCRLFIncludingSplitBetweenChunks() {
        let sp = StreamingLineParser()
        #expect(commands(sp.feed("look\r\nclear\r")) == [.look])
        let out = sp.feed("\nclick 1,2\r\n")
        #expect(out.map(\.raw) == ["clear", "click 1,2"])
        #expect(commands(out) == [.clear, .click(p(1, 2), button: .left, count: 1)])
    }

    @Test func everySplitPositionGivesTheSameResult() {
        let text = "say \"héllo 😀 e\u{301} wörld\"\r\n- click 10, 20\n```\ntype \"a b\\n\\\"c\\\"\"\n\n// note\n`look`\ndone \"x\""
        let whole = StreamingLineParser()
        let expected = whole.feed(text) + whole.finish()
        #expect(expected.count == 5)
        #expect(commands(expected) == [.say("héllo 😀 e\u{301} wörld"), .click(p(10, 20), button: .left, count: 1),
                                       .type("a b\n\"c\""), .look, .done("x")])
        let scalars = Array(text.unicodeScalars)
        for i in 0...scalars.count {
            let sp = StreamingLineParser()
            var a = String.UnicodeScalarView(); a.append(contentsOf: scalars[..<i])
            var b = String.UnicodeScalarView(); b.append(contentsOf: scalars[i...])
            let got = sp.feed(String(a)) + sp.feed(String(b)) + sp.finish()
            #expect(got == expected, "split at \(i)")
        }
        // one scalar at a time
        let sp = StreamingLineParser()
        var got: [ParsedLine] = []
        for s in scalars { got += sp.feed(String(Character(s))) }
        got += sp.finish()
        #expect(got == expected)
    }

    @Test func skipsBlankFenceAndCommentLines() {
        let sp = StreamingLineParser()
        let out = sp.feed("\n   \n```\n```text\n  ``` \n// a comment\n  // indented comment\nlook\n")
        #expect(commands(out) == [.look])
    }

    @Test func stripsListMarkersAndBackticks() {
        let sp = StreamingLineParser()
        let out = sp.feed("- click 1,2\n* look\n`clear`\n- `move 3,4`\n  - say \"hi\"\n")
        #expect(commands(out) == [.click(p(1, 2), button: .left, count: 1), .look, .clear, .move(p(3, 4)), .say("hi")])
        #expect(out.map(\.raw) == ["- click 1,2", "* look", "`clear`", "- `move 3,4`", "- say \"hi\""])
    }

    @Test func rawIsTrimmedOriginalAndErrorsAreReported() {
        let sp = StreamingLineParser()
        let out = sp.feed("   bogus 1,2  \n")
        #expect(out == [ParsedLine(raw: "bogus 1,2", result: .failure(ParseError("unknown command: bogus")))])
    }

    @Test func newlineEscapeInsideQuotedStringDoesNotSplit() {
        let sp = StreamingLineParser()
        #expect(sp.feed("type \"a\\").isEmpty)
        #expect(commands(sp.feed("nb\"\n")) == [.type("a\nb")])
    }
}

@Test func clickOnAnElementIdIsTreatedAsPress() throws {
    #expect(try Command.parse("click #5") == .press(5))
    #expect(try Command.parse("click 5,6") == .click(Point(x: 5, y: 6), button: .left, count: 1))
}

@Test func htmlBreaksAreSkippedByTheStreamingParser() {
    let p = StreamingLineParser()
    let lines = p.feed("press #5\n<br>\n<br/>\nlook\n")
    #expect(lines.map(\.raw) == ["press #5", "look"])
}
