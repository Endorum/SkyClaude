import Testing
@testable import SkyCore

@Test func contractsCompile() {
    #expect(Command.look.endsTurn)
    #expect(!Command.click(Point(x: 1, y: 2), button: .left, count: 1).endsTurn)
}
