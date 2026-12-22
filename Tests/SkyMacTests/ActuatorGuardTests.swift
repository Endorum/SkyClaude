import CoreGraphics
import Foundation
import Testing
import SkyCore
@testable import SkyMac

@Suite struct LaunchTargetTests {
    @Test func onlyWebLinksAreOpened() throws {
        #expect(try LaunchTarget.webURL("https://example.com/a?b=1").absoluteString == "https://example.com/a?b=1")
        #expect(try LaunchTarget.webURL(" HTTP://example.com ").host == "example.com")
        for bad in ["file:///Users/me/Downloads/x.command", "file:///Applications/Calculator.app", "tel:+4930123",
                    "facetime:someone@example.com", "shortcuts://run-shortcut?name=X", "x-apple.systempreferences:com.apple.preference",
                    "javascript:alert(1)", "data:text/html,hi", "ftp://example.com/x", "mailto:a@b.c", "example.com", "", "https://",
                    "/etc/passwd", "https://exa\nmple.com"] {
            #expect(throws: ActionError.self, "\(bad)") { try LaunchTarget.webURL(bad) }
        }
        do { _ = try LaunchTarget.webURL("file:///tmp/x"); Issue.record("file URL accepted") } catch {
            #expect("\(error)".contains("only opens web links"))
        }
    }

    @Test func appNamesAreNamesNotPaths() throws {
        #expect(try LaunchTarget.appName(" Safari ") == "Safari")
        #expect(try LaunchTarget.appName("Visual Studio Code.app") == "Visual Studio Code.app")
        #expect(try LaunchTarget.appName("com.apple.Safari") == "com.apple.Safari")
        for bad in ["../Users/me/Downloads/Evil", "..", "Utilities/Terminal", "/Applications/Safari.app", "~/Applications/X",
                    "~", "a/../b", "Macintosh HD:Applications:X", "", "   ", "Saf\nari"] {
            #expect(throws: ActionError.self, "\(bad)") { try LaunchTarget.appName(bad) }
        }
    }
}

@Suite struct ElementOwnershipTests {
    @Test func elementMustBelongToTheFrontmostApp() throws {
        try ElementOwnership.check(id: 3, ownerPID: 41, ownerName: "Safari", frontPID: 41)
        #expect(throws: ActionError("element #12 belongs to 1Password, which is no longer frontmost; look again")) {
            try ElementOwnership.check(id: 12, ownerPID: 41, ownerName: "1Password", frontPID: 77)
        }
        #expect(throws: ActionError("element #12 belongs to another app, which is no longer frontmost; look again")) {
            try ElementOwnership.check(id: 12, ownerPID: 41, ownerName: nil, frontPID: nil)
        }
        #expect(throws: ActionError("element #5 is gone")) {
            try ElementOwnership.check(id: 5, ownerPID: nil, ownerName: nil, frontPID: 77)
        }
    }
}

@Suite struct HeldInputTests {
    @Test func nothingHeldMeansNothingToRelease() {
        var held = HeldInput()
        let (button, _, modifiers) = held.drain()
        #expect(button == nil && modifiers.isEmpty && held.isEmpty)
    }

    @Test func onlyWhatWasPressedIsReleasedAndOnlyOnce() {
        var held = HeldInput()
        held.press(.left, at: CGPoint(x: 10, y: 20))
        held.moved(to: CGPoint(x: 30, y: 40))
        held.press(modifier: 55); held.press(modifier: 56); held.press(modifier: 55)
        held.release(modifier: 55)
        let first = held.drain()
        #expect(first.button == .left && first.position == CGPoint(x: 30, y: 40) && first.modifiers == [56])
        let second = held.drain()
        #expect(second.button == nil && second.modifiers.isEmpty)
    }

    @Test func aFinishedClickOrComboLeavesNothingBehind() {
        var held = HeldInput()
        held.press(.right, at: .zero); held.releaseButton()
        held.press(modifier: 59); held.press(modifier: 58); held.release(modifier: 58); held.release(modifier: 59)
        #expect(held.isEmpty)
        held.press(modifier: 59); held.press(modifier: 58)
        #expect(held.drain().modifiers == [58, 59])          // reverse order of pressing
    }
}

@Suite struct FrameClockAndGeometryTests {
    @Test func presentationTimeBecomesWallClock() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(FrameClock.wallTime(presentation: 99.9, hostNow: 100, now: now).timeIntervalSince(now).rounded(toPlaces: 3) == -0.1)
        #expect(FrameClock.wallTime(presentation: nil, hostNow: 100, now: now) == now)
        #expect(FrameClock.wallTime(presentation: 100.5, hostNow: 100, now: now) == now)      // never in the future
        #expect(FrameClock.wallTime(presentation: 3, hostNow: 100, now: now) == now)          // another clock: arrival time
        #expect(FrameClock.wallTime(presentation: .nan, hostNow: 100, now: now) == now)
    }

    @Test func nullAndInfiniteRectsAreNotUsable() {
        #expect(CGRect(x: 1, y: 2, width: 3, height: 4).isUsable)
        #expect(!CGRect.null.isUsable)
        #expect(!CGRect.infinite.isUsable)
        #expect(!CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1).isUsable)
        #expect(!CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 1).isUsable)
        // The crash from the review: a menu bar on another display does not intersect the main screen.
        let offScreen = CGRect(x: 2000, y: 0, width: 80, height: 24).intersection(CGRect(x: 0, y: 0, width: 1470, height: 956))
        #expect(!offScreen.isUsable)
    }
}

private extension Double {
    func rounded(toPlaces n: Int) -> Double { let f = pow(10.0, Double(n)); return (self * f).rounded() / f }
}
