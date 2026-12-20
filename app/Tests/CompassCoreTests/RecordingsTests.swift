import Foundation
import Testing
@testable import CompassCore

/// Task recordings: file names, what is pruned, and when a recording starts
/// and ends. All pure, or on files in a temporary folder.
@Suite struct RecordingsTests {
    static let utc = TimeZone(identifier: "UTC")!
    /// 2026-12-20 14:03:21 UTC.
    static let started = Date(timeIntervalSince1970: 1_797_775_401)

    func file(_ name: String, daysOld: Double, bytes: Int64, now: Date) -> RecordingFiles.File {
        RecordingFiles.File(url: URL(fileURLWithPath: "/tmp/recordings/\(name)"),
                            modified: now.addingTimeInterval(-daysOld * 86_400), bytes: bytes)
    }

    // MARK: Names

    @Test func aRecordingIsNamedByItsLocalDateAndTimeOnly() {
        #expect(RecordingFiles.name(for: Self.started, timeZone: Self.utc) == "2026-12-20 14.03.21.mp4")
        // Local time: the same instant in Kolkata (UTC+5:30) is 19:33.
        let kolkata = TimeZone(identifier: "Asia/Kolkata")!
        #expect(RecordingFiles.name(for: Self.started, timeZone: kolkata) == "2026-12-20 19.33.21.mp4")
        // Whatever the user's locale and calendar, the name keeps this shape.
        let shape = #"^\d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2}\.mp4$"#
        #expect(RecordingFiles.name(for: Date()).range(of: shape, options: .regularExpression) != nil)
    }

    @Test func twoRecordingsStartedInTheSameSecondGetDifferentNames() {
        var taken: Set<String> = []
        let first = RecordingFiles.freeName(for: Self.started, timeZone: Self.utc) { taken.contains($0) }
        taken.insert(first)
        let second = RecordingFiles.freeName(for: Self.started, timeZone: Self.utc) { taken.contains($0) }
        taken.insert(second)
        let third = RecordingFiles.freeName(for: Self.started, timeZone: Self.utc) { taken.contains($0) }
        #expect([first, second, third] == ["2026-12-20 14.03.21.mp4", "2026-12-20 14.03.21 2.mp4", "2026-12-20 14.03.21 3.mp4"])
    }

    @Test func aRecordingInProgressIsToldApartByName() {
        let partial = RecordingFiles.partialName("2026-12-20 14.03.21.mp4")
        #expect(partial == "2026-12-20 14.03.21.partial.mp4")
        #expect(RecordingFiles.isPartial(partial) && !RecordingFiles.isRecording(partial))
        #expect(RecordingFiles.isRecording("2026-12-20 14.03.21.mp4") && !RecordingFiles.isPartial("2026-12-20 14.03.21.mp4"))
        #expect(!RecordingFiles.isRecording("notes.txt") && !RecordingFiles.isRecording(".DS_Store"))
    }

    @Test func theFolderIsInsideTheAppsOwnFolder() {
        let profile = URL(fileURLWithPath: "/p/Library/Application Support/Compass")
        #expect(RecordingFiles.folder(in: profile).path == "/p/Library/Application Support/Compass/Recordings")
    }

    // MARK: Retention

    @Test func recordingsOlderThanFourteenDaysGo() {
        let now = Self.started
        let files = [file("new.mp4", daysOld: 0.5, bytes: 10, now: now), file("old.mp4", daysOld: 14.1, bytes: 10, now: now),
                     file("edge.mp4", daysOld: 13.9, bytes: 10, now: now), file("ancient.mp4", daysOld: 90, bytes: 10, now: now)]
        let gone = RecordingFiles.expired(files, now: now).map(\.lastPathComponent)
        #expect(gone == ["ancient.mp4", "old.mp4"], "oldest first; under 14 days stays")
        #expect(RecordingFiles.maxAge == 14 * 86_400)
    }

    @Test func theOldestGoUntilTheRestFitInTwoGigabytes() {
        let now = Self.started
        let gb: Int64 = 1024 * 1024 * 1024
        #expect(RecordingFiles.maxBytes == 2 * gb)
        let files = [file("a.mp4", daysOld: 5, bytes: gb, now: now), file("b.mp4", daysOld: 4, bytes: gb, now: now),
                     file("c.mp4", daysOld: 3, bytes: gb / 2, now: now), file("d.mp4", daysOld: 1, bytes: gb, now: now)]
        // 3.5 GB: a goes (2.5 left), b goes (1.5 left), the rest fit.
        #expect(RecordingFiles.expired(files, now: now).map(\.lastPathComponent) == ["a.mp4", "b.mp4"])
        // Exactly at the limit: nothing goes.
        #expect(RecordingFiles.expired(Array(files.prefix(2)), now: now).isEmpty)
        // Both rules at once: the old one first, then by size among what is left.
        let mixed = files + [file("old.mp4", daysOld: 20, bytes: 5, now: now)]
        #expect(RecordingFiles.expired(mixed, now: now).map(\.lastPathComponent) == ["old.mp4", "a.mp4", "b.mp4"])
        #expect(RecordingFiles.expired([], now: now).isEmpty)
    }

    @Test func aSmallerLimitIsHonoured() {
        let now = Self.started
        let files = (1...5).map { file("\($0).mp4", daysOld: Double($0), bytes: 100, now: now) }
        #expect(RecordingFiles.expired(files, now: now, maxAge: 3.5 * 86_400, maxBytes: 250).map(\.lastPathComponent)
                == ["5.mp4", "4.mp4", "3.mp4"], "4 and 5 by age, then 3 so that 200 bytes are left")
    }

    @Test func listingReadsFinishedRecordingsOnly() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("recordings-list-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        #expect(RecordingFiles.list(dir).isEmpty, "no folder yet: nothing, and nothing is made")
        #expect(!fm.fileExists(atPath: dir.path))
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let old = Self.started.addingTimeInterval(-20 * 86_400)
        for (name, size, date) in [("2026-11-30 09.00.00.mp4", 300, old), ("2026-12-20 14.03.21.mp4", 700, Self.started),
                                   ("2026-12-20 15.00.00.partial.mp4", 50, Self.started), ("notes.txt", 9, Self.started)] {
            let url = dir.appendingPathComponent(name)
            try Data(count: size).write(to: url)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try fm.createDirectory(at: dir.appendingPathComponent("folder.mp4"), withIntermediateDirectories: true)

        let files = RecordingFiles.list(dir).sorted { $0.bytes < $1.bytes }
        #expect(files.map(\.url.lastPathComponent) == ["2026-11-30 09.00.00.mp4", "2026-12-20 14.03.21.mp4"])
        #expect(files.map(\.bytes) == [300, 700])
        #expect(abs(files[0].modified.timeIntervalSince(old)) < 2)
        #expect(RecordingFiles.partials(dir).map(\.lastPathComponent) == ["2026-12-20 15.00.00.partial.mp4"])
        // With the dates read from disk, the 20-day-old one is the one to go.
        #expect(RecordingFiles.expired(files, now: Self.started).map(\.lastPathComponent) == ["2026-11-30 09.00.00.mp4"])
    }

    @Test func settingsSayWhereRecordingsStayHowLongAndWhatTheyShow() {
        let note = RecordingFiles.settingsNote
        #expect(note.contains("on this Mac") && note.contains("never uploaded"))
        #expect(note.contains("14 days") && note.contains("2 GB"))
        #expect(note.contains("whatever was on screen during the task"))
        #expect(RecordingFiles.summary([]) == "No recordings yet.")
        let one = [file("a.mp4", daysOld: 1, bytes: 1_000_000, now: Self.started)]
        #expect(RecordingFiles.summary(one).hasPrefix("1 recording, "))
        #expect(RecordingFiles.summary(one + one).hasPrefix("2 recordings, "))
    }

    /// Recordings never leave the Mac, so what leaves it does not list them.
    @Test func theDisclosureDoesNotMentionRecordings() {
        for memory in [true, false] {
            let text = Disclosure.firstRun(recipients: ["OpenAI"], memoryOn: memory).lowercased()
            #expect(!text.contains("record") && !text.contains("video"))
        }
    }

    // MARK: When a recording starts and ends

    typealias Action = TaskRecordingPlan.Action

    func plan(enabled: Bool = true) -> TaskRecordingPlan {
        var p = TaskRecordingPlan()
        _ = p.setEnabled(enabled)
        return p
    }

    @Test func aRecordingRunsFromActiveToDone() {
        var p = plan()
        #expect(p.task("s/1", state: "queued", now: 0).isEmpty, "queued: nothing runs yet")
        #expect(!p.recording)
        #expect(p.task("s/1", state: "active", now: 1) == [.start], "also a task that waited in the queue")
        #expect(p.recording && p.active == "s/1" && p.startedAt == 1)
        #expect(p.task("s/1", state: "active", now: 2).isEmpty, "new notes on the same task: still one file")
        #expect(p.task("s/1", state: "done", now: 9) == [.finish])
        #expect(!p.recording && p.active == nil)
        #expect(p.task("s/1", state: "done", now: 10).isEmpty)
    }

    @Test func aStoppedTaskEndsItsRecording() {
        var p = plan()
        _ = p.task("s/1", state: "active", now: 0)
        #expect(p.task("s/1", state: "stopped", now: 3) == [.finish])
        #expect(!p.recording)
    }

    @Test func stopEndsItAndTheSameTaskNeverRecordsAgain() {
        var p = plan()
        _ = p.task("s/1", state: "active", now: 0)
        #expect(p.stop() == [.finish], "Stop, or Esc twice")
        #expect(p.stop().isEmpty)
        // The brain may still send an update of that task before it says stopped.
        #expect(p.task("s/1", state: "active", now: 1).isEmpty)
        #expect(p.task("s/1", state: "stopped", now: 2).isEmpty)
        // The next task records as usual.
        #expect(p.task("s/2", state: "active", now: 3) == [.start])
    }

    @Test func aDisconnectEndsIt() {
        var p = plan()
        _ = p.task("s/1", state: "active", now: 0)
        #expect(p.sessionEnded() == [.finish])
        #expect(!p.recording && p.active == nil)
        #expect(p.sessionEnded().isEmpty)
        // After the reconnect the brain numbers tasks from 1 again.
        #expect(p.task("s2/1", state: "active", now: 5) == [.start])
    }

    @Test func aRecordingEndsAfterTenMinutes() {
        var p = plan()
        #expect(p.maxDuration == 600)
        _ = p.task("s/1", state: "active", now: 100)
        #expect(p.tick(now: 699.9).isEmpty)
        #expect(p.tick(now: 700) == [.finish])
        #expect(p.tick(now: 5_000).isEmpty)
        // The task goes on, but its recording is over: one file per task.
        #expect(p.task("s/1", state: "active", now: 800).isEmpty)
        #expect(p.task("s/1", state: "done", now: 900).isEmpty)
        var off = plan(enabled: false)
        #expect(off.tick(now: 1e9).isEmpty)
    }

    @Test func turningRecordingOffMidTaskEndsIt() {
        var p = plan()
        _ = p.task("s/1", state: "active", now: 0)
        #expect(p.setEnabled(false) == [.finish])
        #expect(!p.recording && !p.enabled)
        // Back on: it waits for the next task to become active.
        #expect(p.setEnabled(true).isEmpty)
        #expect(p.task("s/1", state: "active", now: 5).isEmpty)
        #expect(p.task("s/1", state: "done", now: 6).isEmpty)
        #expect(p.task("s/2", state: "active", now: 7) == [.start])
    }

    @Test func aSecondTaskStartingEndsTheFirstRecording() {
        var p = plan()
        _ = p.task("s/1", state: "active", now: 0)
        #expect(p.task("s/2", state: "active", now: 4) == [.finish, .start])
        #expect(p.active == "s/2" && p.startedAt == 4)
        #expect(p.task("s/1", state: "done", now: 5).isEmpty, "the first task's late end does not touch the second")
        #expect(p.recording)
        #expect(p.task("s/2", state: "done", now: 6) == [.finish])
    }

    @Test func offMeansNothingIsEverStarted() {
        var p = plan(enabled: false)
        #expect(p.task("s/1", state: "active", now: 0).isEmpty)
        #expect(p.stop().isEmpty && p.sessionEnded().isEmpty && p.setEnabled(false).isEmpty)
        #expect(!TaskRecordingPlan().enabled, "off until turned on")
    }

    @Test func aQueuedTaskThatIsDroppedDoesNotEndTheRunningOne() {
        var p = plan()
        _ = p.task("s/1", state: "active", now: 0)
        #expect(p.task("s/2", state: "queued", now: 1).isEmpty)
        #expect(p.task("s/2", state: "stopped", now: 2).isEmpty)
        #expect(p.recording && p.active == "s/1")
        // A task that ran before and is made active again is a new run: a new file.
        _ = p.task("s/1", state: "done", now: 3)
        #expect(p.task("s/1", state: "active", now: 4) == [.start])
    }
}
