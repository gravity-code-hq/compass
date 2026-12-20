import CoreVideo
import Foundation
import Testing
@testable import CompassClient
@testable import CompassCore

/// Stands in for the video writer: remembers what it was given and leaves a
/// small file where the video would be.
final class FakeRecordingSink: RecordingSink, @unchecked Sendable {
    let url: URL
    var frames: [(jpeg: Data, time: Double)] = []
    var finishes = 0
    var fails = false
    init(url: URL) { self.url = url }

    func append(jpeg: Data, at time: Double) {
        if frames.isEmpty { FileManager.default.createFile(atPath: url.path, contents: Data("video".utf8)) }
        frames.append((jpeg, time))
    }

    func finish() -> Bool {
        finishes += 1
        return !fails && !frames.isEmpty
    }
}

/// What a session told its recorder.
final class RecordingSpy: TaskRecording {
    var tasks: [String] = []
    var frames: [CapturedFrame] = []
    var stops = 0
    var ends = 0
    func task(_ key: String, state: String) { tasks.append("\(key) \(state)") }
    func frame(_ frame: CapturedFrame) { frames.append(frame) }
    func stopped() { stops += 1 }
    func sessionEnded() { ends += 1 }
}

/// The task recorder with a fake writer, a fake clock and a temporary
/// folder: when a file starts and ends, what goes into it, what is pruned.
@Suite struct TaskRecorderTests {
    static let utc = TimeZone(identifier: "UTC")!
    /// 2026-12-20 14:03:21 UTC.
    static let started = Date(timeIntervalSince1970: 1_797_775_401)
    static let display = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 320, heightPt: 240, scale: 1)

    final class Rig: @unchecked Sendable {
        let dir: URL
        let recorder: TaskRecorder
        var sinks: [FakeRecordingSink] = []
        var clock = 0.0
        var wall = TaskRecorderTests.started
        var caps: [(delay: TimeInterval, fire: () -> Void)] = []
        var failing = false

        init(enabled: Bool = true) {
            dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("recorder-\(UUID().uuidString)", isDirectory: true)
                .appendingPathComponent("Recordings", isDirectory: true)
            recorder = TaskRecorder(directory: dir)
            recorder.now = { [unowned self] in clock }
            recorder.date = { [unowned self] in wall }
            recorder.timeZone = { TaskRecorderTests.utc }
            recorder.makeSink = { [unowned self] url in
                let sink = FakeRecordingSink(url: url)
                sink.fails = failing
                sinks.append(sink)
                return sink
            }
            // No real timer: the test fires the cap itself.
            recorder.scheduleCap = { [unowned self] delay, work in
                caps.append((delay, work))
                return {}
            }
            recorder.setEnabled(enabled)
        }

        deinit { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }

        var names: [String] {
            recorder.flush()
            return ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
        }

        func frame(_ seq: UInt32, ts: Double, captured: Double? = nil, jpeg: Data = Data([0xFF, 0xD8])) {
            recorder.frame(CapturedFrame(jpeg: jpeg, seq: seq, ts: ts, width: 320, height: 240,
                                         display: TaskRecorderTests.display, captured: captured))
        }

        func put(_ name: String, bytes: Int, daysOld: Double) throws {
            let fm = FileManager.default
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(name)
            try Data(count: bytes).write(to: url)
            try fm.setAttributes([.modificationDate: wall.addingTimeInterval(-daysOld * 86_400)], ofItemAtPath: url.path)
        }
    }

    func mode(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    }

    // MARK: One file per task

    @Test func aTaskBecomesOneFileNamedByWhenItStarted() {
        let rig = Rig()
        rig.recorder.task("s/1", state: "active")
        #expect(rig.recorder.isRecording)
        rig.frame(1, ts: 4.0, captured: 3.9, jpeg: Data([1]))
        rig.frame(2, ts: 4.6, captured: 9.0, jpeg: Data([2]))  // never later than when it was sent
        rig.frame(3, ts: 6.0, jpeg: Data([3]))  // capture time unknown: when it was sent
        #expect(rig.names == ["2026-12-20 14.03.21.partial.mp4"], "in progress until it is finalized")
        rig.recorder.task("s/1", state: "done")
        #expect(!rig.recorder.isRecording)

        #expect(rig.names == ["2026-12-20 14.03.21.mp4"])
        let sink = rig.sinks[0]
        #expect(rig.sinks.count == 1 && sink.finishes == 1)
        #expect(sink.frames.map(\.time) == [3.9, 4.6, 6.0], "each frame at its own capture time")
        #expect(sink.frames.map(\.jpeg) == [Data([1]), Data([2]), Data([3])], "the very bytes that went to the brain")
        // Private: the folder for the user alone, the file too.
        #expect(mode(rig.dir) == 0o700)
        #expect(mode(rig.dir.appendingPathComponent("2026-12-20 14.03.21.mp4")) == 0o600)
    }

    @Test func framesWhileNothingIsRecordedAreIgnored() {
        let rig = Rig()
        rig.frame(1, ts: 1)  // connected and idle: no task
        rig.recorder.task("s/1", state: "queued")
        rig.frame(2, ts: 2)  // a queued task is not running
        #expect(rig.names.isEmpty && rig.sinks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path), "not even the folder is made")

        rig.recorder.task("s/1", state: "active")
        rig.frame(3, ts: 3)
        rig.recorder.task("s/1", state: "done")
        rig.frame(4, ts: 4)  // after the task: ignored again
        rig.frame(5, ts: 5)
        #expect(rig.names == ["2026-12-20 14.03.21.mp4"])
        #expect(rig.sinks.count == 1 && rig.sinks[0].frames.map(\.time) == [3])
    }

    @Test func withRecordingOffNothingIsWritten() {
        let rig = Rig(enabled: false)
        #expect(!rig.recorder.enabled)
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        rig.recorder.task("s/1", state: "done")
        #expect(rig.names.isEmpty && rig.sinks.isEmpty && !rig.recorder.isRecording)
        #expect(!FileManager.default.fileExists(atPath: rig.dir.path))
        #expect(!TaskRecorder(directory: rig.dir).enabled, "off until turned on")
    }

    @Test func aTaskThatSentNoFrameLeavesNoFile() {
        let rig = Rig()
        rig.recorder.task("s/1", state: "active")
        rig.recorder.task("s/1", state: "stopped")
        #expect(rig.names.isEmpty)
        #expect(rig.sinks.count == 1 && rig.sinks[0].finishes == 1)
    }

    // MARK: What ends a recording

    @Test func stopEndsTheRecordingAndTheTaskIsNotRecordedTwice() {
        let rig = Rig()
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        rig.recorder.stopped()  // Stop, or Esc twice
        #expect(!rig.recorder.isRecording)
        rig.frame(2, ts: 2)
        rig.recorder.task("s/1", state: "active")  // an update the brain sent before it heard the stop
        rig.frame(3, ts: 3)
        rig.recorder.task("s/1", state: "stopped")
        #expect(rig.names == ["2026-12-20 14.03.21.mp4"])
        #expect(rig.sinks.count == 1 && rig.sinks[0].frames.count == 1)
    }

    @Test func aDisconnectEndsTheRecording() {
        let rig = Rig()
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        rig.recorder.sessionEnded()
        #expect(!rig.recorder.isRecording)
        #expect(rig.names == ["2026-12-20 14.03.21.mp4"])
        // The next session's first task has the same task id and still records.
        rig.wall = Self.started.addingTimeInterval(60)
        rig.recorder.task("s2/1", state: "active")
        rig.frame(1, ts: 0.5)
        rig.recorder.task("s2/1", state: "done")
        #expect(rig.names == ["2026-12-20 14.03.21.mp4", "2026-12-20 14.04.21.mp4"])
    }

    @Test func aRecordingStopsAfterTenMinutes() throws {
        let rig = Rig()
        rig.clock = 50
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        #expect(rig.caps.map(\.delay) == [600], "a timer for the cap, set when the recording starts")
        rig.clock = 649
        rig.recorder.tick()
        rig.frame(2, ts: 2)
        #expect(rig.recorder.isRecording)
        rig.clock = 650
        try #require(rig.caps.first).fire()  // the timer
        #expect(!rig.recorder.isRecording)
        rig.frame(3, ts: 3)  // the task goes on, the recording does not
        rig.recorder.task("s/1", state: "active")
        rig.recorder.task("s/1", state: "done")
        #expect(rig.names == ["2026-12-20 14.03.21.mp4"])
        #expect(rig.sinks.count == 1 && rig.sinks[0].frames.count == 2)
    }

    @Test func aLateTimerStillCannotLetARecordingRunOn() {
        let rig = Rig()
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        rig.clock = 601  // the timer never fired
        rig.frame(2, ts: 601)  // the next frame notices
        #expect(!rig.recorder.isRecording)
        #expect(rig.names == ["2026-12-20 14.03.21.mp4"])
        #expect(rig.sinks[0].frames.count == 1)
    }

    @Test func turningRecordingOffMidTaskFinalizesTheFile() {
        let rig = Rig()
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        rig.recorder.setEnabled(false)
        #expect(!rig.recorder.isRecording)
        rig.frame(2, ts: 2)
        #expect(rig.names == ["2026-12-20 14.03.21.mp4"], "finalized, not thrown away")
        #expect(rig.sinks[0].finishes == 1 && rig.sinks[0].frames.count == 1)
        // On again mid-task: recording starts with the next task.
        rig.recorder.setEnabled(true)
        rig.frame(3, ts: 3)
        rig.recorder.task("s/1", state: "done")
        rig.recorder.flush()
        #expect(rig.sinks.count == 1)
    }

    @Test func aSecondTaskStartingEndsTheFirstFileAndStartsItsOwn() {
        let rig = Rig()
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        rig.recorder.task("s/2", state: "active")  // same second on the wall clock
        rig.frame(2, ts: 2)
        rig.frame(3, ts: 3)
        rig.recorder.task("s/2", state: "done")
        #expect(rig.names == ["2026-12-20 14.03.21 2.mp4", "2026-12-20 14.03.21.mp4"])
        #expect(rig.sinks.map(\.frames.count) == [1, 2])
        #expect(rig.sinks.map(\.finishes) == [1, 1])
    }

    // MARK: Never in the way of sending frames

    @Test func whenTheWriterFallsBehindFramesAreDroppedNotQueued() {
        let rig = Rig()
        rig.recorder.maxPending = 4
        rig.recorder.task("s/1", state: "active")
        rig.recorder.flush()
        // The writer is busy: nothing on its queue moves.
        let gate = DispatchSemaphore(value: 0)
        rig.recorder.queue.async { gate.wait() }
        let before = Date()
        for i in 1...50 { rig.frame(UInt32(i), ts: Double(i)) }
        #expect(Date().timeIntervalSince(before) < 1, "handing frames over never waits for the writer")
        #expect(rig.recorder.framesDropped == 46)
        gate.signal()
        rig.recorder.task("s/1", state: "done")
        #expect(rig.names == ["2026-12-20 14.03.21.mp4"])
        #expect(rig.sinks[0].frames.map(\.time) == [1, 2, 3, 4])
        // Caught up: frames are taken again.
        rig.recorder.task("s/2", state: "active")
        rig.frame(60, ts: 60)
        rig.recorder.task("s/2", state: "done")
        rig.recorder.flush()
        #expect(rig.sinks.last?.frames.count == 1 && rig.recorder.framesDropped == 46)
    }

    // MARK: Files

    @Test func aRecordingThatCannotBeFinalizedIsRemoved() {
        let rig = Rig()
        rig.failing = true
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        #expect(rig.names == ["2026-12-20 14.03.21.partial.mp4"])
        rig.recorder.task("s/1", state: "done")
        #expect(rig.names.isEmpty)
    }

    @Test func aRecordingLeftByAKilledRunIsRemovedAtLaunch() throws {
        let rig = Rig(enabled: false)  // also with recording off
        try rig.put("2026-12-19 10.00.00.partial.mp4", bytes: 40, daysOld: 1)
        try rig.put("2026-12-19 09.00.00.mp4", bytes: 40, daysOld: 1)
        try rig.put("2026-12-01 09.00.00.mp4", bytes: 40, daysOld: 19)  // past its 14 days
        try rig.put("notes.txt", bytes: 4, daysOld: 30)
        rig.recorder.tidy()
        #expect(rig.names == ["2026-12-19 09.00.00.mp4", "notes.txt"])
        // With no folder at all, launch makes none.
        let none = Rig()
        none.recorder.tidy()
        #expect(none.names.isEmpty && !FileManager.default.fileExists(atPath: none.dir.path))
    }

    @Test func tidyingNeverTouchesTheRecordingInProgress() {
        let rig = Rig()
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        rig.recorder.tidy()
        #expect(rig.names == ["2026-12-20 14.03.21.partial.mp4"])
        rig.recorder.task("s/1", state: "done")
        #expect(rig.names == ["2026-12-20 14.03.21.mp4"])
    }

    @Test func startingARecordingPrunesByAgeAndByTotalSize() throws {
        let rig = Rig()
        rig.recorder.maxBytes = 1_000
        try rig.put("2026-12-01 08.00.00.mp4", bytes: 10, daysOld: 19)  // too old
        try rig.put("2026-12-10 08.00.00.mp4", bytes: 600, daysOld: 10)  // oldest of the rest: over the size
        try rig.put("2026-12-15 08.00.00.mp4", bytes: 500, daysOld: 5)
        try rig.put("2026-12-19 08.00.00.mp4", bytes: 400, daysOld: 1)
        try rig.put("2026-12-19 09.00.00.partial.mp4", bytes: 9, daysOld: 1)  // never finalized
        try rig.put("keep.txt", bytes: 5_000, daysOld: 400)  // not a recording: never touched
        #expect(rig.names.count == 6, "nothing is pruned until a recording starts")
        rig.recorder.task("s/1", state: "active")
        #expect(rig.names == ["2026-12-15 08.00.00.mp4", "2026-12-19 08.00.00.mp4", "keep.txt"])
        rig.frame(1, ts: 1)
        rig.recorder.task("s/1", state: "done")
        #expect(rig.names == ["2026-12-15 08.00.00.mp4", "2026-12-19 08.00.00.mp4", "2026-12-20 14.03.21.mp4", "keep.txt"])
    }

    @MainActor @Test func deleteAllRemovesEveryRecordingAndEndsTheOneInProgress() async throws {
        let rig = Rig()
        try rig.put("2026-12-19 09.00.00.mp4", bytes: 40, daysOld: 1)
        try rig.put("keep.txt", bytes: 4, daysOld: 1)
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        var listed: [RecordingFiles.File]?
        rig.recorder.list { listed = $0 }
        var deleted = false
        rig.recorder.deleteAll { deleted = true }
        #expect(!rig.recorder.isRecording)
        #expect(rig.names == ["keep.txt"])
        // The answers come on the main queue.
        let deadline = Date().addingTimeInterval(5)
        while !(deleted && listed != nil), Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(deleted)
        #expect(listed?.map(\.url.lastPathComponent) == ["2026-12-19 09.00.00.mp4"], "the one in progress is not listed")
    }

    @Test func quittingFinalizesTheRecordingInProgress() {
        let rig = Rig()
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        rig.recorder.shutdown()
        #expect(!rig.recorder.isRecording)
        // Read without another flush: shutdown itself waited for the file.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: rig.dir.path)) ?? []
        #expect(names == ["2026-12-20 14.03.21.mp4"])
    }

    @Test func showingTheFolderMakesItPrivate() {
        let rig = Rig(enabled: false)
        #expect(rig.recorder.prepareFolder())
        #expect(mode(rig.dir) == 0o700)
        #expect(rig.recorder.prepareFolder(), "already there")
        // A folder that was open to others is closed before anything is written into it.
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rig.dir.path)
        rig.recorder.setEnabled(true)
        rig.recorder.task("s/1", state: "active")
        rig.frame(1, ts: 1)
        rig.recorder.task("s/1", state: "done")
        #expect(rig.names == ["2026-12-20 14.03.21.mp4"])
        #expect(mode(rig.dir) == 0o700)
        // Something that is not a folder in its place: nothing is recorded, nothing is replaced.
        let blocked = Rig()
        try? FileManager.default.createDirectory(at: blocked.dir.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("mine".utf8).write(to: blocked.dir)
        #expect(!blocked.recorder.prepareFolder())
        blocked.recorder.task("s/1", state: "active")
        blocked.frame(1, ts: 1)
        blocked.recorder.task("s/1", state: "done")
        blocked.recorder.flush()
        #expect(blocked.sinks.isEmpty)
        #expect((try? Data(contentsOf: blocked.dir)) == Data("mine".utf8))
    }

    // MARK: The seam in the session

    func session(ownerToken: String? = nil) -> (ClientSession, RecordingSpy) {
        var cfg = SessionConfig()
        cfg.captureEnabled = false
        cfg.inputTap = false
        cfg.ownerToken = ownerToken
        let s = ClientSession(config: cfg)
        let spy = RecordingSpy()
        s.recorder = spy
        return (s, spy)
    }

    func frame(_ seq: UInt32) -> CapturedFrame {
        CapturedFrame(jpeg: Data([UInt8(seq)]), seq: seq, ts: Double(seq), width: 320, height: 240, display: Self.display)
    }

    /// The capture holds a frame back (a focused password field it cannot
    /// hide, Accessibility off): it is not sent, so it is not recorded.
    @MainActor @Test func heldFramesNeverReachTheRecorder() async throws {
        let (s, spy) = session()
        s.connection.isOpen = true  // as if the brain were connected; nothing is on the socket
        let capture = s.newCapturer()  // wired to the session the way live capture is
        var verdict = SecureFieldMask.Verdict.hold(.noBounds)
        capture.secureFields = { _ in verdict }
        for _ in 0..<3 {
            capture.emit(try SecureFieldMaskTests.white(), width: 160, height: 120, changed: [], area: SecureFieldMaskTests.area)
        }
        verdict = .hold(.noAccess)
        capture.emit(try SecureFieldMaskTests.white(), width: 160, height: 120, changed: [], area: SecureFieldMaskTests.area)
        try await Task.sleep(nanoseconds: 100_000_000)  // frames reach the session on the main queue
        #expect(spy.frames.isEmpty && s.connection.sentFrames == 0)

        // The same path lets a frame through once it may be sent, so the check above is not empty.
        verdict = .mask([])
        capture.emit(try SecureFieldMaskTests.white(), width: 160, height: 120, changed: [], area: SecureFieldMaskTests.area)
        let deadline = Date().addingTimeInterval(5)
        while spy.frames.isEmpty, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(spy.frames.count == 1 && s.connection.sentFrames == 1)
        #expect(spy.frames.first?.width == 160)
    }

    @Test func onlyFramesThatWentToTheBrainAreRecorded() {
        let (closed, closedSpy) = session()
        closed.sendFrame(frame(1))  // no connection: nothing is sent
        #expect(closedSpy.frames.isEmpty && closed.connection.sentFrames == 0)

        // A brain that has not proved it is the one the app started gets no frame.
        let (unproven, spy) = session(ownerToken: "token")
        unproven.connection.isOpen = true
        unproven.sendFrame(frame(1))
        #expect(spy.frames.isEmpty && unproven.connection.sentFrames == 0)
        unproven.brainVerified = true
        unproven.sendFrame(frame(2))
        unproven.sendFrame(frame(3))
        #expect(spy.frames.map(\.seq) == [2, 3] && unproven.connection.sentFrames == 2)
        #expect(spy.frames.map(\.jpeg) == [Data([2]), Data([3])], "the frame that was sent, as it was sent")
    }

    @Test func theSessionTellsTheRecorderAboutTasksStopAndItsEnd() {
        let (s, spy) = session()
        func update(_ id: String, _ state: String) {
            s.handle(Envelope(type: EventType.taskUpdated, ts: 0, data: ["task_id": .string(id), "state": .string(state), "title": "search"]))
        }
        update("2", "queued")
        update("1", "active")
        update("1", "done")
        update("2", "active")  // the queued request's turn
        #expect(spy.tasks == ["/2 queued", "/1 active", "/1 done", "/2 active"])

        s.userStop()
        #expect(spy.stops == 1 && spy.ends == 0)
        s.userInput(.killAll)  // Esc twice
        #expect(spy.stops == 2)

        s.close()
        #expect(spy.ends == 1)
        #expect(s.recorder == nil, "a closed session never touches the recorder again")
    }

    @Test func aSessionWithoutARecorderRecordsNothing() {
        var cfg = SessionConfig()
        cfg.captureEnabled = false
        cfg.inputTap = false
        #expect(ClientSession(config: cfg).recorder == nil, "compass-client and the self-test set none")
    }
}
