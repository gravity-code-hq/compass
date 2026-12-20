import Foundation
import Testing
@testable import CompassCore

/// Whole-display capture follows the pointer to another display when the
/// user asks for something. Synthetic displays only.
@Suite struct PointerDisplayTests {
    /// The main display, one to its right, and one to its left and lower.
    static let main = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1512, heightPt: 982, scale: 2)
    static let right = DisplayGeometry(id: 2, x: 1512, y: 0, widthPt: 1920, heightPt: 1080, scale: 1)
    static let left = DisplayGeometry(id: 3, x: -1280, y: 200, widthPt: 1280, heightPt: 720, scale: 1)
    static let all = [main, right, left]

    func to(_ x: Double, _ y: Double, displays: [DisplayGeometry] = PointerDisplayTests.all, capturing: UInt32? = 1,
            mode: CaptureMode = .screen, targetApp: String? = nil, taskRunning: Bool = false) -> UInt32? {
        PointerDisplay.toSwitch(pointer: (x, y), displays: displays, capturing: capturing, mode: mode, targetApp: targetApp,
                                taskRunning: taskRunning)
    }

    @Test func captureMovesToTheDisplayThePointerIsOn() {
        #expect(to(700, 400) == nil)  // already the captured display
        #expect(to(2000, 500) == 2)
        #expect(to(-600, 500) == 3)
        #expect(to(700, 400, capturing: 2) == 1)  // and back
        #expect(to(2000, 500, capturing: 2) == nil)
    }

    @Test func aPointOnAnEdgeBelongsToTheDisplayThatStartsThere() {
        // The shared edge of main and right: x 1512 is the first column of the right display.
        #expect(to(1512, 300) == 2)
        #expect(to(1511.5, 300) == nil)
        #expect(to(1512, 300, capturing: 2) == nil)
        #expect(to(1511.5, 300, capturing: 2) == 1)
        // The left display ends where main starts: x 0 is main's.
        #expect(to(0, 500, capturing: 3) == 1)
        #expect(to(-0.5, 500, capturing: 1) == 3)
        // Top edges count, bottom edges do not.
        #expect(to(-600, 200) == 3)
        #expect(to(-600, 199.5) == nil)
        #expect(to(-600, 920) == nil)  // one past its last row: on no display
        #expect(to(-1280, 919.5) == 3)  // its far corner
    }

    @Test func aPointerOnNoDisplayMovesNothing() {
        #expect(to(-600, 50) == nil)  // above the left display, beside main
        #expect(to(9000, 9000) == nil)
        #expect(to(.nan, 10) == nil)
        #expect(to(2000, 1079.9, capturing: 1) == 2)
        #expect(to(2000, 1080, capturing: 1) == nil)  // below the right display
    }

    @Test func nothingMovesWithOneDisplayATargetAppPrivateModeOrARunningTask() {
        #expect(to(700, 400, displays: [Self.main]) == nil)
        #expect(to(2000, 500, displays: [Self.main]) == nil)
        #expect(to(2000, 500, displays: []) == nil)
        // Private mode, with and without a chosen app, and a target app on the whole screen.
        #expect(to(2000, 500, mode: .app, targetApp: "Mail") == nil)
        #expect(to(2000, 500, mode: .app) == nil)
        #expect(to(2000, 500, targetApp: "Mail") == nil)
        // Never in the middle of a running task: its frames and targets are of the display it started on.
        #expect(to(2000, 500, taskRunning: true) == nil)
        // Nothing is being captured (capture off, or it failed to start): nothing to move.
        #expect(to(2000, 500, capturing: nil) == nil)
        // The captured display was unplugged: capture moves to where the pointer is.
        #expect(to(700, 400, displays: [Self.main, Self.left], capturing: 2) == 1)
    }

    // MARK: Waiting for the new display's first frame

    @Test func heldRequestsGoInOrderOnTheFirstFrameOfTheAwaitedDisplay() {
        var wait = DisplayWait()
        var sent: [String] = []
        #expect(!wait.waiting && wait.frame(of: 2).isEmpty)

        let token = wait.begin(2)
        wait.hold { sent.append("first") }
        wait.hold { sent.append("second") }
        #expect(wait.waiting && wait.display == 2)

        // Frames of the old display, still on their way, release nothing.
        #expect(wait.frame(of: 1).isEmpty && wait.frame(of: 3).isEmpty)
        #expect(sent.isEmpty && wait.waiting)

        wait.frame(of: 2).forEach { $0() }
        #expect(sent == ["first", "second"])
        #expect(!wait.waiting)

        // Later frames and the old timeout find nothing to send.
        #expect(wait.frame(of: 2).isEmpty)
        #expect(wait.expire(token).isEmpty)
        #expect(sent == ["first", "second"])
    }

    @Test func theTimeoutSendsAnywayAndOnlyEndsItsOwnWait() {
        var wait = DisplayWait()
        var sent: [String] = []
        let first = wait.begin(2)
        wait.hold { sent.append("a") }
        wait.expire(first).forEach { $0() }  // no frame came in time
        #expect(sent == ["a"] && !wait.waiting)
        #expect(wait.frame(of: 2).isEmpty, "the late frame sends nothing twice")

        // A second wait: the first wait's timeout, firing late, must not end it.
        let second = wait.begin(3)
        wait.hold { sent.append("b") }
        #expect(wait.expire(first).isEmpty)
        #expect(wait.waiting && sent == ["a"])
        wait.expire(second).forEach { $0() }
        #expect(sent == ["a", "b"])
        #expect(DisplayWait.limit == 1.5)
    }

    @Test func aCancelledWaitSendsNothing() {
        var wait = DisplayWait()
        var sent = 0
        let token = wait.begin(2)
        wait.hold { sent += 1 }
        wait.cancel()  // the user stopped, or the session closed
        #expect(!wait.waiting)
        #expect(wait.frame(of: 2).isEmpty && wait.expire(token).isEmpty)
        #expect(sent == 0)
    }
}
