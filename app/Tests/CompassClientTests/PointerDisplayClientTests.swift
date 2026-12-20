import Foundation
import Testing
@testable import CompassClient
@testable import CompassCore

/// A request waits for the first frame of the display the user points at
/// when capture has to move there. Fake pointer, displays, capture move and
/// timer: no ScreenCaptureKit capture starts, no socket opens, no time passes.
@MainActor
@Suite struct PointerDisplayClientTests {
    static let main = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1512, heightPt: 982, scale: 2)
    static let second = DisplayGeometry(id: 2, x: 1512, y: 0, widthPt: 1920, heightPt: 1080, scale: 1)

    @MainActor final class Rig {
        let session: ClientSession
        var sent: [Envelope] = []
        var moves: [UInt32] = []
        var timers: [(delay: Double, fire: () -> Void)] = []
        var pointer = CGPoint(x: 700, y: 400)
        var displays = [PointerDisplayClientTests.main, PointerDisplayClientTests.second]

        /// A session whose capture "runs" on `capturing` (a capturer that was never started).
        init(config: SessionConfig = SessionConfig(), capturing: UInt32? = 1) {
            session = ClientSession(config: config)
            session.connection.sentTap = { [unowned self] in sent.append($0) }
            session.readSelection = { nil }
            session.pointerLocation = { [unowned self] in pointer }
            session.connectedDisplays = { [unowned self] in displays }
            session.moveCapture = { [unowned self] in moves.append($0); capture(on: $0) }
            session.later = { [unowned self] delay, work in timers.append((delay, work)) }
            if let capturing { capture(on: capturing) }
        }

        func capture(on display: UInt32) {
            var options = session.configCapture()
            options.displayID = display
            session.capturer = ScreenCapturer(options: options, clock: session.clock) { _ in }
            session.capturing = true
        }

        var types: [String] { sent.map(\.type) }
    }

    @Test func aTypedRequestWaitsForTheFirstFrameOfThePointersDisplay() {
        let rig = Rig()
        rig.session.sendText("what is on screen")
        #expect(rig.moves.isEmpty && rig.timers.isEmpty)
        #expect(rig.types == [EventType.inputTextAppend], "same display: sent at once, as before")

        rig.pointer = CGPoint(x: 2000, y: 500)  // now on the second display
        rig.session.sendText("close this window")
        #expect(rig.moves == [2])
        #expect(rig.timers.map(\.delay) == [1.5])
        #expect(rig.types == [EventType.inputTextAppend], "held until the brain has a frame of display 2")

        // A frame of the old display, still on its way, releases nothing.
        rig.session.frameSent(of: 1)
        #expect(rig.sent.count == 1)

        rig.session.frameSent(of: 2)
        #expect(rig.sent.count == 2)
        #expect(rig.sent[1].data["text"]?.string == "close this window")

        // The timer fires afterwards and sends nothing twice; later requests go at once.
        rig.timers[0].fire()
        rig.session.frameSent(of: 2)
        #expect(rig.sent.count == 2)
        rig.session.sendText("and the next one")
        #expect(rig.sent.count == 3 && rig.moves == [2])
    }

    @Test func withNoFrameInTimeTheRequestGoesAnyway() {
        let rig = Rig()
        var logs: [String] = []
        rig.session.events.log = { logs.append($0) }
        rig.pointer = CGPoint(x: 2000, y: 500)
        rig.session.sendText("close this window")
        #expect(rig.sent.isEmpty && rig.moves == [2])
        rig.timers[0].fire()  // 1.5 s passed with no frame of display 2
        #expect(rig.types == [EventType.inputTextAppend])
        #expect(logs.contains { $0.contains("sending the request anyway") })
        rig.session.frameSent(of: 2)  // the late frame sends nothing again
        #expect(rig.sent.count == 1)
    }

    @Test func aSpokenRequestWaitsTooAndRequestsKeepTheirOrder() {
        let rig = Rig()
        rig.pointer = CGPoint(x: 2000, y: 500)
        rig.session.endAudio()
        rig.session.sendText("then this")  // asked while the first still waits: behind it, no second move
        #expect(rig.sent.isEmpty && rig.moves == [2] && rig.timers.count == 1)
        rig.session.frameSent(of: 2)
        #expect(rig.types == [EventType.inputAudioEnd, EventType.inputTextAppend])
        // The pointer is the one at the moment the user let go, on the second display.
        #expect(rig.sent[0].data["pointer"]?["x"]?.double == 2000)
    }

    @Test func nothingMovesForOneDisplayPrivateModeATargetAppOrARunningTask() throws {
        let one = Rig()
        one.displays = [Self.main]
        one.pointer = CGPoint(x: 2000, y: 500)
        one.session.sendText("scroll down")
        #expect(one.moves.isEmpty && one.sent.count == 1)

        var privateMode = SessionConfig()
        privateMode.captureMode = .app
        privateMode.targetApp = "PrivateTestTarget"
        let shared = Rig(config: privateMode)
        shared.pointer = CGPoint(x: 2000, y: 500)
        shared.session.sendText("scroll down")
        shared.session.endAudio()
        #expect(shared.moves.isEmpty && shared.sent.count == 2)

        var targeted = SessionConfig()
        targeted.targetApp = "PrivateTestTarget"  // whole screen, input aimed at one app
        let aimed = Rig(config: targeted)
        aimed.pointer = CGPoint(x: 2000, y: 500)
        aimed.session.sendText("scroll down")
        #expect(aimed.moves.isEmpty && aimed.sent.count == 1)

        // Capture is off (or never started): nothing to move.
        let off = Rig(capturing: nil)
        off.pointer = CGPoint(x: 2000, y: 500)
        off.session.sendText("scroll down")
        #expect(off.moves.isEmpty && off.sent.count == 1)

        // A task is running: its request queues behind it on the display it started on.
        let busy = Rig()
        busy.pointer = CGPoint(x: 2000, y: 500)
        let active = Envelope(type: EventType.taskUpdated, ts: 0, data: try JSONValue.from(
            TaskUpdated(taskID: "1", state: "active", title: "export the report", origin: "user")))
        busy.session.handle(active)
        busy.session.sendText("and email it")
        #expect(busy.moves.isEmpty && busy.sent.count == 1)
        // Once it is done, the next request moves capture.
        let done = Envelope(type: EventType.taskUpdated, ts: 0, data: try JSONValue.from(
            TaskUpdated(taskID: "1", state: "done", title: "export the report", origin: "user")))
        busy.session.handle(done)
        busy.session.sendText("what is this window")
        #expect(busy.moves == [2] && busy.sent.count == 1)
    }

    @Test func stopOrCloseDropsARequestThatStillWaits() {
        let rig = Rig()
        rig.pointer = CGPoint(x: 2000, y: 500)
        rig.session.sendText("close this window")
        var stops = 0
        rig.session.events.stopped = { stops += 1 }
        rig.session.userStop()
        #expect(stops == 1)
        rig.session.frameSent(of: 2)
        rig.timers[0].fire()
        #expect(!rig.types.contains(EventType.inputTextAppend), "stopped before it went: it never goes")

        let closing = Rig()
        closing.pointer = CGPoint(x: 2000, y: 500)
        closing.session.sendText("close this window")
        closing.session.close()
        closing.timers[0].fire()
        #expect(!closing.types.contains(EventType.inputTextAppend))
    }

    @Test func captureRestartsOnTheDisplayItWasMovedTo() {
        let rig = Rig()
        #expect(rig.session.capturedDisplay == 1)
        rig.session.captureDisplay = 2
        #expect(rig.session.configCapture().displayID == 2)
        // Never in Private mode: the shared app's own display is found at start.
        var privateMode = SessionConfig()
        privateMode.captureMode = .app
        privateMode.targetApp = "PrivateTestTarget"
        let shared = ClientSession(config: privateMode)
        shared.captureDisplay = 2
        #expect(shared.configCapture().displayID == CaptureOptions().displayID)
    }

    /// Resume (the app's offer after a quit or crash) goes out as a typed
    /// request with the saved notes, and never as a replay.
    @Test func aResumedRequestCarriesItsNotesAndNoReplay() {
        let rig = Rig()
        rig.session.sendText("export the report", resumed: ["opened the Q3 sheet", "chose PDF"])
        rig.session.sendText("export the report", resumed: [])
        rig.session.sendText("export the report")
        rig.session.sendText("export the report", replay: true, resumed: ["a note"])
        #expect(rig.types == Array(repeating: EventType.inputTextAppend, count: 4))
        #expect(rig.sent[0].data["resumed"]?.array?.compactMap(\.string) == ["opened the Q3 sheet", "chose PDF"])
        #expect(rig.sent[0].data["replay"] == nil)
        #expect(rig.sent[1].data["resumed"]?.array?.isEmpty == true)  // cut off with no notes is still a resume
        #expect(rig.sent[1].data["replay"] == nil)
        #expect(rig.sent[2].data["resumed"] == nil)
        #expect(rig.sent[3].data["replay"]?.bool == true && rig.sent[3].data["resumed"] == nil)
    }
}
