import Foundation
import Testing
@testable import CompassClient
@testable import CompassCore

@Suite struct PlanningTakeoverTests {
    @MainActor @Test func stopPendingPlanningBeforeTheFirstCommand() {
        var cfg = SessionConfig()
        cfg.mode = .drive
        cfg.driveConsent = true
        cfg.captureEnabled = false
        let session = ClientSession(config: cfg)
        session.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": "Thinking"]))
        #expect(session.inFlight == nil && session.queue.isEmpty)
        session.userInput(.interrupt)
        #expect(session.connection.sentEvents == 1)
        session.userInput(.interrupt)
        #expect(session.connection.sentEvents == 1)
        session.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": "Paused"]))
        session.handle(Envelope(type: EventType.labelUpdated, ts: 1, data: ["label": "Thinking"]))
        session.userInput(.interrupt)
        #expect(session.connection.sentEvents == 2)
    }

    @MainActor @Test func takeoverUsesTheExistingInputThresholdAndStopsLateCommands() {
        var config = SessionConfig()
        config.mode = .dryRun
        let s = ClientSession(config: config)
        let tap = UserInputTap(clock: s.clock)
        tap.agentBusy = { s.acceptsTakeover }
        tap.onDecision = { d, _ in s.userInput(d) }
        s.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": "Thinking"]))
        #expect(s.acceptsTakeover)
        #expect(tap.handle(ObservedInput(kind: .keyDown, userData: Compass.eventTag, time: 0)) == .ignore)
        for i in 0..<8 {
            tap.handle(ObservedInput(kind: .mouseMove, time: 0.01 * Double(i), x: 12 * Double(i), y: 0))
        }
        #expect(!s.acceptsTakeover && s.connection.sentEvents == 1)
        s.handle(Envelope(type: EventType.labelUpdated, ts: 1, data: ["label": "Working"]))
        s.handle(Envelope(type: EventType.commands, ts: 1,
                          data: ["cmds": [["cmd_id": "late", "line": "click 10 10", "mode": "dry-run"]]]))
        #expect(!s.acceptsTakeover && !s.busy && s.queue.isEmpty && s.connection.sentEvents == 1)
        s.handle(Envelope(type: EventType.labelUpdated, ts: 2, data: ["label": "Paused"]))
        #expect(!s.acceptsTakeover)
        s.handle(Envelope(type: EventType.labelUpdated, ts: 3, data: ["label": "Working"]))
        #expect(s.acceptsTakeover)
    }

    @MainActor @Test func typingDuringGuideBackgroundOrConfirmationDoesNotCancelTheTask() {
        for mode in InputMode.allCases {
            var config = SessionConfig()
            config.mode = mode
            let s = ClientSession(config: config)
            #expect(!s.acceptsTakeover)
            s.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": "Thinking"]))
            #expect(s.acceptsTakeover == (mode == .dryRun || mode == .drive))
            s.handle(Envelope(type: EventType.labelUpdated, ts: 1, data: ["label": "Waiting for you"]))
            #expect(!s.acceptsTakeover)
            s.handle(Envelope(type: EventType.labelUpdated, ts: 2, data: ["label": "Listening"]))
            #expect(!s.acceptsTakeover)
        }
    }

    // MARK: after a takeover, the user's input is still reported

    func label(_ s: ClientSession, _ text: String) {
        s.handle(Envelope(type: EventType.labelUpdated, ts: 0, data: ["label": .string(text)]))
    }

    /// A session whose task the user took over at `t` (session clock): the
    /// takeover nack is out, and the brain answered Paused unless `paused` is false.
    @MainActor func taken(_ mode: InputMode = .dryRun, at t: Double = 100, paused: Bool = true) -> (ClientSession, () -> [InputNack]) {
        var config = SessionConfig()
        config.mode = mode
        config.driveConsent = true
        config.captureEnabled = false
        let s = ClientSession(config: config)
        final class Sent { var nacks: [InputNack] = [] }
        let sent = Sent()
        s.connection.sentTap = { env in
            if env.type == EventType.inputNack, let n = try? env.payload(InputNack.self) { sent.nacks.append(n) }
        }
        label(s, "Thinking")
        s.userInput(.interrupt, at: t)
        if paused { label(s, "Paused") }
        return (s, { sent.nacks })
    }

    let stillActive = InputNack(scope: .userInput, cmdIDs: [], released: [])

    @Test func takeoverWatchReportsAtMostEvery250msForThirtySeconds() {
        var w = TakeoverWatch()
        func reported(_ times: Double...) -> [Bool] { times.map { w.report(at: $0) } }
        #expect(!w.active(at: 0) && reported(0) == [false])  // no takeover: nothing to report
        w.begin(at: 10)
        #expect(w.active(at: 10) && w.active(at: 39.99) && !w.active(at: 40))
        // The takeover nack itself was the first report.
        #expect(reported(10.1, 10.249, 10.25, 10.3, 10.49, 10.5) == [false, false, true, false, false, true])
        #expect(reported(39.9, 40) == [true, false] && !w.active(at: 39.9))  // past 30 s it is over for good
        w.begin(at: 50)
        #expect(reported(50.25) == [true])
        w.end()
        #expect(!w.active(at: 50.3) && reported(51) == [false])
        #expect(TakeoverWatch.window == 30 && TakeoverWatch.minInterval == 0.25)
    }

    @MainActor @Test func afterATakeoverUserInputIsStillReportedUntilTheTaskGoesOn() throws {
        var config = SessionConfig()
        config.mode = .dryRun
        let s = ClientSession(config: config)
        var sent: [Envelope] = []
        s.connection.sentTap = { sent.append($0) }
        func nacks() -> [Envelope] { sent.filter { $0.type == EventType.inputNack } }

        label(s, "Working")
        s.handle(Envelope(type: EventType.commands, ts: 0, data: ["cmds": [["cmd_id": "a", "line": "wait 2000", "mode": "dry-run"]]]))
        #expect(s.busy && !s.reportsActivity(at: 10))
        s.userInput(.interrupt, at: 10)  // the takeover: stops the command, as before
        #expect(try nacks().map { try $0.payload(InputNack.self) } == [InputNack(scope: .userInput, cmdIDs: ["a"], released: [])])
        #expect(!s.busy && s.inFlight == nil && !s.acceptsTakeover && s.reportsActivity(at: 10) && s.watchesInput)

        // More input: reported with the same scope and nothing else, at most every 250 ms.
        s.userInput(.interrupt, at: 10.1)
        #expect(nacks().count == 1)
        s.userInput(.interrupt, at: 10.25)
        #expect(nacks().count == 2)
        #expect(nacks()[1].data == ["scope": "user-input", "cmd_ids": [], "released": []])  // the whole payload
        s.userInput(.interrupt, at: 10.3)
        #expect(nacks().count == 2)
        // A command the brain sent before it heard of the takeover is dropped and ends nothing.
        s.handle(Envelope(type: EventType.commands, ts: 0, data: ["cmds": [["cmd_id": "late", "line": "click 1 1", "mode": "dry-run"]]]))
        #expect(s.queue.isEmpty && !s.busy && s.reportsActivity(at: 10.4))
        // The brain pauses (it waits for the user to go quiet): still reported.
        label(s, "Paused")
        #expect(s.reportsActivity(at: 10.4) && s.watchesInput && !s.acceptsTakeover)
        s.userInput(.interrupt, at: 10.5)
        s.userInput(.interrupt, at: 10.625)
        s.userInput(.interrupt, at: 10.75)
        #expect(try nacks().dropFirst().map { try $0.payload(InputNack.self) } == [stillActive, stillActive, stillActive])
        // Its next commands: the task goes on, and the report is over.
        s.handle(Envelope(type: EventType.commands, ts: 0, data: ["cmds": []]))
        #expect(!s.reportsActivity(at: 11) && !s.watchesInput)
        s.userInput(.interrupt, at: 11.5)
        #expect(nacks().count == 4)
    }

    @MainActor @Test func theReportOfUserInputEndsWhenTheBrainMovesOnTheUserStopsOrThirtySecondsPass() {
        // Nothing ends it: reported up to 30 s after the takeover, then never again.
        let (quiet, quietNacks) = taken(at: 100)
        #expect(quietNacks().count == 1 && quiet.reportsActivity(at: 129.9))
        quiet.userInput(.interrupt, at: 129.9)
        #expect(quietNacks() == [stillActive, stillActive])  // a takeover while Thinking carries no commands either
        quiet.userInput(.interrupt, at: 130)
        quiet.userInput(.interrupt, at: 131)
        #expect(quietNacks().count == 2 && !quiet.reportsActivity(at: 130))

        // The brain moved on: the task ended, it works again, or it asks the user.
        for next in ["Listening", "Idle", "Thinking", "Working", "Waiting for you"] {
            let (s, _) = taken()
            label(s, next)
            #expect(!s.reportsActivity(at: 101), "\(next)")
        }
        // ...but a label that was on its way before the brain answered the takeover ends nothing.
        let (early, earlyNacks) = taken(paused: false)
        label(early, "Working")
        #expect(early.reportsActivity(at: 101) && !early.acceptsTakeover)
        early.userInput(.interrupt, at: 101)
        #expect(earlyNacks() == [stillActive, stillActive])

        let (done, _) = taken()
        done.handle(Envelope(type: EventType.taskUpdated, ts: 0, data: ["task_id": "1", "state": "done", "title": "x"]))
        #expect(!done.reportsActivity(at: 101))
        let (active, _) = taken()
        active.handle(Envelope(type: EventType.taskUpdated, ts: 0, data: ["task_id": "1", "state": "active", "title": "x"]))
        #expect(active.reportsActivity(at: 101))

        // A confirmation: the user answering the pill is not the user taking over.
        let (asked, askedNacks) = taken()
        asked.handle(Envelope(type: EventType.confirmRequest, ts: 0,
                              data: ["confirm_id": "c1", "summary": "Send it?", "countdown_s": 10]))
        #expect(!asked.reportsActivity(at: 101))
        asked.userInput(.interrupt, at: 101)
        #expect(askedNacks().count == 1)

        // Esc twice and Stop end everything, as before, and this too.
        let (escaped, escapedNacks) = taken()
        escaped.userInput(.killAll, at: 101)
        #expect(escapedNacks().map(\.scope) == [.userInput, .escape] && escaped.stopped && !escaped.reportsActivity(at: 101))
        escaped.userInput(.interrupt, at: 102)
        #expect(escapedNacks().count == 2)
        let (halted, haltedNacks) = taken()
        halted.userStop()
        halted.userInput(.interrupt, at: 102)
        #expect(haltedNacks().map(\.scope) == [.userInput, .escape] && !halted.watchesInput)
    }

    /// Background and Guide: the user's input never interrupts, so there is
    /// no takeover and nothing is reported after one.
    @MainActor @Test func backgroundAndGuideNeverReportUserInput() {
        for mode in [InputMode.background, .guide] {
            let (s, nacks) = taken(mode)
            #expect(nacks().isEmpty && !s.reportsActivity(at: 100.5) && !s.watchesInput, "\(mode)")
            s.userInput(.interrupt, at: 100.5)
            #expect(nacks().isEmpty, "\(mode)")
        }
        for mode in [InputMode.drive, .dryRun] {
            let (s, nacks) = taken(mode)
            s.userInput(.interrupt, at: 100.5)
            #expect(nacks() == [stillActive, stillActive], "\(mode)")
        }
    }

    /// Wired as `start()` wires it: the same tap and the same rule (the
    /// pointer tolerance) decide what counts as the user being active.
    @MainActor @Test func theInputTapAndPointerToleranceDecideWhatIsReported() {
        func wired(_ tolerance: PointerTolerance) -> (ClientSession, UserInputTap, () -> [InputNack]) {
            let (s, nacks) = taken(at: 0)
            let tap = UserInputTap(clock: s.clock)
            tap.tolerance = tolerance
            tap.agentBusy = { s.watchesInput }
            tap.onDecision = { d, input in s.userInput(d, at: input.time) }
            return (s, tap, nacks)
        }
        func move(_ t: Double, _ x: Double) -> ObservedInput { ObservedInput(kind: .mouseMove, time: t, x: x, y: 0) }

        let (_, tap, nacks) = wired(.standard)
        // The user keeps moving the pointer for a second: one report every 250 ms, not one per event.
        for i in 1...128 { tap.handle(move(Double(i) / 128, Double(i))) }
        #expect(nacks() == Array(repeating: stillActive, count: 5))  // the takeover at 0, then 0.25, 0.5, 0.75, 1.0
        // One stray motion event is not the user (Standard: three within 0.25 s).
        #expect(tap.handle(move(5, 300)) == .ignore && nacks().count == 5)
        // A key or a click is; Compass's own events never are.
        #expect(tap.handle(ObservedInput(kind: .keyDown, keyCode: 0, time: 6)) == .interrupt && nacks().count == 6)
        #expect(tap.handle(ObservedInput(kind: .mouseDown, userData: Compass.eventTag, time: 7)) == .ignore && nacks().count == 6)
        #expect(tap.handle(ObservedInput(kind: .mouseDown, time: 7)) == .interrupt && nacks().count == 7)
        // Esc twice still stops everything.
        tap.handle(ObservedInput(kind: .keyDown, keyCode: 53, time: 8))
        #expect(tap.handle(ObservedInput(kind: .keyDown, keyCode: 53, time: 8.3)) == .killAll)
        #expect(nacks().last?.scope == .escape)

        // Assistive: a pointer that drifts in place is not activity; a deliberate move is.
        let (_, steady, drift) = wired(.assistive)
        for i in 1...100 { steady.handle(move(1 + 0.01 * Double(i), Double(i % 3))) }
        #expect(drift().count == 1)
        for i in 1...5 { steady.handle(move(3 + 0.05 * Double(i), 30 * Double(i))) }
        #expect(drift().count == 2)
    }
}
