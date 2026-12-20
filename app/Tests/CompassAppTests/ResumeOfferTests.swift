import Foundation
import Testing
@testable import CompassClient
@testable import CompassCore
@testable import CompassApp

/// A task that was running when the app or the brain quit is offered again,
/// never resumed by itself. Settings go to a throwaway suite and the record
/// to a folder in the package build folder: never the user's settings or
/// `~/.compass`. No brain runs and no socket opens.
@MainActor
@Suite struct ResumeOfferTests {
    final class Home {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/test-scratch/\(UUID().uuidString)/.compass")
        let suite = "ai.compass.app.resume-tests.\(UUID().uuidString)"
        var file: URL { dir.appendingPathComponent("resume.json") }
        var onDisk: ResumeStore.Contents { ResumeStore(directory: dir).contents }
        var fileExists: Bool { FileManager.default.fileExists(atPath: file.path) }

        deinit {
            try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }

        /// The app as it launches: same settings and folder as the launch before.
        @MainActor func launch() -> AppState {
            KeychainStore.service = "ai.compass.resume-tests"  // never the real keys
            let s = AppState(store: UserDefaults(suiteName: suite)!, memory: MemoryStore(directory: dir),
                             resume: ResumeStore(directory: dir))
            s.keyIsSaved = { _ in false }
            s.recordReadiness = { _ in }
            s.readPermissions = { .init(screenRecording: true, accessibility: true, microphone: .allowed) }
            s.tasks = []  // never the history on this Mac
            s.provider = "OpenAI"
            s.model = "gpt-6-luna"
            s.captureMode = .screen
            s.consent = Disclosure.Consent(accepted: Set(s.recipients(includeLive: true)))
            s.brainSession = "s_now"
            return s
        }
    }

    func update(_ state: String, id: String = "1", title: String = "export the report", notes: [String]? = nil,
                origin: String? = "user") -> TaskUpdated {
        TaskUpdated(taskID: id, state: state, title: title, notes: notes, origin: origin)
    }

    /// A session wired like a real one but never started; what it sends is read here.
    func session(_ state: AppState, connected: Bool = true) -> (ClientSession, () -> [Envelope]) {
        let s = ClientSession(config: SessionConfig())
        var sent: [Envelope] = []
        s.connection.sentTap = { sent.append($0) }
        s.readSelection = { nil }
        state.session = s
        state.wire(s)
        if connected { state.status = .connected }
        return (s, { sent.filter { $0.type == EventType.inputTextAppend } })
    }

    // MARK: The record's life

    @Test func theUsersActiveTaskIsKeptWithItsLatestNotesAndDroppedWhenItEnds() {
        let home = Home()
        let state = home.launch()
        #expect(state.resumeOffer == nil && !home.fileExists)

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        state.trackForResume(update("active", notes: []), now: t0)
        #expect(home.onDisk.running == ResumeRecord(title: "export the report", notes: [], mode: "background", at: t0))
        #expect(state.resumeOffer == nil, "a task that runs is not an offer")

        state.trackForResume(update("active", notes: ["opened the Q3 sheet"]), now: t0.addingTimeInterval(4))
        state.trackForResume(update("active", notes: ["opened the Q3 sheet", "chose PDF"]), now: t0.addingTimeInterval(9))
        #expect(home.onDisk.running?.notes == ["opened the Q3 sheet", "chose PDF"])
        #expect(home.onDisk.running?.at == t0.addingTimeInterval(9))
        // An update that carries no notes keeps the ones the task had.
        state.trackForResume(update("active"), now: t0.addingTimeInterval(12))
        #expect(home.onDisk.running?.notes == ["opened the Q3 sheet", "chose PDF"])

        state.trackForResume(update("done", notes: ["exported"]), now: t0.addingTimeInterval(20))
        #expect(!home.fileExists && state.resumeRun == nil)

        // The next one stops instead: gone as well.
        state.trackForResume(update("active", id: "2", title: "email it to Sam"), now: t0)
        #expect(home.onDisk.running?.title == "email it to Sam")
        state.trackForResume(update("stopped", id: "2", title: "email it to Sam"), now: t0)
        #expect(!home.fileExists)
        #expect(home.launch().resumeOffer == nil, "nothing was cut off, so the next launch offers nothing")
    }

    @Test func aTaskTheModelAddedTheFirstRunAndAWaitingRequestAreNeverKept() {
        let home = Home()
        let state = home.launch()
        state.trackForResume(update("active", origin: "model"))
        state.trackForResume(update("active", origin: nil))
        state.trackForResume(update("queued"))
        #expect(!home.fileExists)

        state.forcedMode = .dryRun  // the first-run dry run
        state.trackForResume(update("active"))
        #expect(!home.fileExists)
        state.forcedMode = nil

        // Another task ending (one the model added) leaves the user's record alone.
        state.trackForResume(update("active", id: "1"))
        state.trackForResume(update("done", id: "2", title: "step two", origin: "model"))
        #expect(home.onDisk.running?.title == "export the report")
        // The mode it ran in is on the record.
        #expect(home.onDisk.running?.mode == state.effectiveMode.rawValue)
    }

    @Test func withMemoryOffNothingIsKeptAndTurningItOffDeletesTheRecord() {
        let home = Home()
        let state = home.launch()
        state.trackForResume(update("active", notes: ["opened the Q3 sheet"]))
        #expect(home.fileExists)

        state.companion.memoryEnabled = false
        #expect(!home.fileExists && state.resumeRun == nil)
        state.trackForResume(update("active", notes: ["opened the Q3 sheet", "chose PDF"]))
        #expect(!home.fileExists, "Memory is off: the running task is not kept")

        // A record left by an earlier launch is deleted at the next one, not offered.
        ResumeStore(directory: home.dir).track(ResumeRecord(title: "export the report", notes: [], mode: "background", at: Date()))
        #expect(home.fileExists)
        let next = home.launch()  // Memory is still off in the saved settings
        #expect(!next.companion.memoryEnabled)
        #expect(next.resumeOffer == nil && !home.fileExists)

        // An offer on screen goes with Memory, and with Clear memory.
        next.companion.memoryEnabled = true
        next.trackForResume(update("active"))
        let third = home.launch()
        #expect(third.resumeOffer?.title == "export the report")
        third.clearMemory()
        #expect(third.resumeOffer == nil && !home.fileExists)
    }

    // MARK: The offer

    @Test func theNextLaunchOffersTheCutOffTaskAndDismissRemovesIt() {
        let home = Home()
        let before = home.launch()
        before.trackForResume(update("active", notes: ["opened the Q3 sheet"]))
        // The app quit (or crashed) here.

        let state = home.launch()
        let offer = state.resumeOffer
        #expect(offer?.title == "export the report" && offer?.notes == ["opened the Q3 sheet"])
        #expect(offer?.offerLine == "Compass was cut off while working on “export the report”.")
        #expect(home.onDisk.offer == offer && home.onDisk.running == nil)
        #expect(state.pendingText.isEmpty && state.session == nil, "offered, never resumed by itself")

        // Unanswered, it is still there after another relaunch, and while another task runs and ends.
        let again = home.launch()
        #expect(again.resumeOffer == offer)
        again.trackForResume(update("active", id: "7", title: "open Mail"))
        again.trackForResume(update("done", id: "7", title: "open Mail"))
        #expect(again.resumeOffer == offer && home.onDisk.offer == offer)

        again.dismissResume()
        #expect(again.resumeOffer == nil && !home.fileExists)
        #expect(home.launch().resumeOffer == nil)
    }

    @Test func aRecordOlderThanADayIsDeletedAtLaunchWithoutAsking() {
        let home = Home()
        let old = ResumeRecord(title: "export the report", notes: [], mode: "background",
                               at: Date().addingTimeInterval(-ResumeStore.maxAge - 60))
        ResumeStore(directory: home.dir).track(old)
        #expect(home.fileExists)
        let state = home.launch()
        #expect(state.resumeOffer == nil && !home.fileExists)

        // One from an hour ago is offered.
        ResumeStore(directory: home.dir).track(ResumeRecord(title: "export the report", notes: [], mode: "background",
                                                            at: Date().addingTimeInterval(-3600)))
        #expect(home.launch().resumeOffer != nil)
    }

    @Test func aTaskCutOffByALostBrainIsOfferedInTheNextSession() {
        let home = Home()
        let state = home.launch()
        let (first, _) = session(state)
        first.events.connected(SessionCreated(session: "s1"))
        state.trackForResume(update("active", notes: ["opened the Q3 sheet"]))
        #expect(state.resumeOffer == nil)

        // The brain died: the session is gone and so is its task.
        state.failPending("The network connection was lost.")
        #expect(state.resumeOffer?.title == "export the report" && state.resumeRun == nil)

        // A task still on record when a new session opens is offered the same way.
        state.dismissResume()
        state.trackForResume(update("active", id: "3", title: "open Mail"))
        let (second, _) = session(state)
        second.events.connected(SessionCreated(session: "s2"))
        #expect(state.resumeOffer?.title == "open Mail")
        #expect(home.onDisk.running == nil)
    }

    // MARK: Resume and stop

    @Test func resumeSendsTheRequestAgainWithItsNotesAndRemovesTheRecord() throws {
        let home = Home()
        let notes = (1...12).map { "step \($0) " + String(repeating: "x", count: 400) }
        home.launch().trackForResume(update("active", notes: notes))

        let state = home.launch()
        #expect(state.resumeOffer != nil)
        let (_, sent) = session(state)
        state.draft = "something else I was typing"
        state.resumeTask()

        let request = try #require(sent().first)
        #expect(sent().count == 1)
        #expect(request.data["text"]?.string == "export the report")
        #expect(request.data["replay"] == nil, "a resume is the user asking: never a replay")
        let list = try #require(request.data["resumed"]?.array)
        let resumed = list.compactMap(\.string)
        #expect(resumed.count == 10 && resumed.first?.hasPrefix("step 3 ") == true && resumed.last?.hasPrefix("step 12 ") == true)
        #expect(resumed.allSatisfy { $0.unicodeScalars.count == 300 })
        #expect(try request.payload(InputTextAppend.self).resumed == resumed)

        #expect(state.resumeOffer == nil && !home.fileExists)
        #expect(state.draft == "something else I was typing")
        state.resumeTask()  // nothing left to resume
        #expect(sent().count == 1)

        // The resumed task is the user's and runs: it is on record again, with its new notes.
        state.trackForResume(update("active", id: "1", notes: ["exported"]))
        #expect(home.onDisk.running?.notes == ["exported"] && home.onDisk.offer == nil)
    }

    @Test func aTaskCutOffWithNoNotesResumesWithAnEmptyList() throws {
        let home = Home()
        home.launch().trackForResume(update("active"))
        let state = home.launch()
        let (_, sent) = session(state)
        state.resumeTask()
        let request = try #require(sent().first)
        #expect(request.data["resumed"]?.array?.isEmpty == true)
        #expect(request.data["replay"] == nil)
    }

    @Test func resumeBeforeTheBrainIsUpWaitsAndKeepsTheRecordUntilItIsSent() throws {
        let home = Home()
        home.launch().trackForResume(update("active", notes: ["opened the Q3 sheet"]))
        let state = home.launch()
        state.status = .connecting  // the brain is still starting; nothing connects in this test
        state.resumeTask()
        #expect(state.pendingText == [PendingText(text: "export the report", resumed: ["opened the Q3 sheet"])])
        #expect(state.resumeOffer == nil, "the row goes at once")
        #expect(home.onDisk.offer != nil, "the record stays until the request went to the brain")

        // The brain could not be reached: the request is dropped and the offer is back.
        state.failPending("The brain could not start.")
        #expect(state.pendingText.isEmpty && state.resumeOffer?.title == "export the report")

        // This time the session opens: the queued request goes with its notes, and the record with it.
        state.status = .connecting
        state.resumeTask()
        let (s, sent) = session(state, connected: false)
        s.events.connected(SessionCreated(session: "s1"))
        let request = try #require(sent().first)
        #expect(request.data["resumed"]?.array?.compactMap(\.string) == ["opened the Q3 sheet"])
        #expect(request.data["replay"] == nil)
        #expect(state.resumeOffer == nil && !home.fileExists && state.pendingText.isEmpty)
    }

    @Test func aMissingPermissionKeepsTheOffer() {
        let home = Home()
        home.launch().trackForResume(update("active"))
        let state = home.launch()
        state.readPermissions = { .init(screenRecording: false, accessibility: true, microphone: .allowed) }
        let (_, sent) = session(state)
        state.resumeTask()
        #expect(sent().isEmpty && state.resumeOffer != nil && home.onDisk.offer != nil)
        #expect(state.answerIsProblem)
    }

    @Test func aTaskTheUserStoppedIsNotOfferedAgain() {
        let home = Home()
        let state = home.launch()
        let (s, _) = session(state)
        state.trackForResume(update("active", notes: ["opened the Q3 sheet"]))
        #expect(home.fileExists)
        state.stop()  // the popover's Stop, the menu item, the shortcut
        #expect(!home.fileExists && state.resumeRun == nil)
        // An update that was still on its way does not bring the record back.
        state.trackForResume(update("active", notes: ["opened the Q3 sheet", "chose PDF"]))
        #expect(!home.fileExists)

        // Esc twice reaches the app through the session.
        s.resumeInput()  // the user asked again
        state.trackForResume(update("active", id: "2", title: "open Mail"))
        #expect(home.onDisk.running?.title == "open Mail")
        s.userInput(.killAll)
        #expect(!home.fileExists)
        #expect(home.launch().resumeOffer == nil)
    }
}
