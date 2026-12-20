import Foundation
import Testing
@testable import CompassCore

/// The record that lets the user ask again for a task that was cut off by a
/// quit or a crash: what is kept, where, for how long, and what goes on the
/// wire. Files live in the package build folder, never in `~/.compass`.
@Suite struct ResumeTests {
    func scratchDir() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/test-scratch/\(UUID().uuidString)/.compass")
    }

    func mode(_ url: URL) throws -> Int {
        try (FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue & 0o777
    }

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)  // whole seconds: the file keeps no fractions

    func record(_ title: String = "export the report", notes: [String] = [], at: Date = ResumeTests.t0) -> ResumeRecord {
        ResumeRecord(title: title, notes: notes, mode: "background", at: at)
    }

    // MARK: The wire field

    @Test func resumedRoundTripsAndIsAbsentUnlessSet() throws {
        func json(_ p: InputTextAppend) throws -> JSONValue { try JSONValue.from(p) }
        let typed = try json(InputTextAppend(text: "export the report"))
        #expect(typed["resumed"] == nil && typed["replay"] == nil)

        let resumed = InputTextAppend(text: "export the report", resumed: ["opened the Q3 sheet", "chose PDF"])
        let wire = try json(resumed)
        #expect(wire["resumed"]?.array?.compactMap(\.string) == ["opened the Q3 sheet", "chose PDF"])
        #expect(wire["replay"] == nil)
        #expect(try wire.decode(InputTextAppend.self) == resumed)

        // Cut off with no notes is still a resume: an empty list, not an absent field.
        let bare = try json(InputTextAppend(text: "export the report", resumed: []))
        #expect(bare["resumed"]?.array?.isEmpty == true)
        #expect(try bare.decode(InputTextAppend.self).resumed == [])

        // Never together with replay.
        let replay = InputTextAppend(text: "export the report", replay: true, resumed: ["a note"])
        #expect(replay.resumed == nil && replay.replay == true)

        // A request from a client that knows no `resumed` still decodes.
        let old = try JSONDecoder().decode(InputTextAppend.self, from: Data(#"{"text":"scroll down"}"#.utf8))
        #expect(old.resumed == nil)
    }

    @Test func resumeSendsTheLastTenNotesEachCutToThreeHundred() {
        let many = (1...14).map { "step \($0)" }
        #expect(record(notes: many).resumed == (5...14).map { "step \($0)" })
        let long = record(notes: [String(repeating: "é", count: 900), String(repeating: "👍🏽", count: 200)])
        #expect(long.resumed.map(\.unicodeScalars.count) == [300, 300])  // scalars, as the brain counts
        #expect(record().resumed == [])
        // A note that mentions a password or holds something key-like is left out.
        let kept = record(notes: ["opened Settings", "typed the password hunter2", "pasted sk-proj-AbC123dEf456GhI789jKl0"])
        #expect(kept.resumed == ["opened Settings"])
        // A file edited by hand is cut again on the way out.
        var edited = record()
        edited.notes = (1...30).map { "n\($0)" }
        #expect(edited.resumed.count == ResumeRecord.maxNotes)
    }

    // MARK: What is kept

    @Test func onlyTheUsersActiveTaskWithMemoryOnIsKept() {
        func update(_ state: String, origin: String? = "user", title: String = "export the report") -> TaskUpdated {
            TaskUpdated(taskID: "1", state: state, title: title, origin: origin)
        }
        #expect(ResumePolicy.tracks(update("active"), memoryOn: true, firstRun: false))
        #expect(!ResumePolicy.tracks(update("active", origin: "model"), memoryOn: true, firstRun: false))
        #expect(!ResumePolicy.tracks(update("active", origin: nil), memoryOn: true, firstRun: false))
        #expect(!ResumePolicy.tracks(update("active"), memoryOn: false, firstRun: false))
        #expect(!ResumePolicy.tracks(update("active"), memoryOn: true, firstRun: true))
        for ended in ["queued", "done", "stopped"] {
            #expect(!ResumePolicy.tracks(update(ended), memoryOn: true, firstRun: false), "\(ended)")
        }
        // Resume sends the text again as it is, so a request memory would refuse or trim is not kept.
        #expect(!ResumePolicy.tracks(update("active", title: "log in with my password hunter2"), memoryOn: true, firstRun: false))
        #expect(!ResumePolicy.tracks(update("active", title: "paste sk-proj-AbC123dEf456GhI789jKl0 here"), memoryOn: true, firstRun: false))
    }

    // MARK: The file

    @Test func aRunningTaskIsWrittenPrivatelyUpdatedAndRemovedWhenItEnds() throws {
        let dir = scratchDir()
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let store = ResumeStore(directory: dir)
        let url = try #require(store.url)
        #expect(store.contents.isEmpty && !FileManager.default.fileExists(atPath: url.path))

        store.track(record())
        #expect(try mode(dir) == 0o700)
        #expect(try mode(url) == 0o600)
        #expect(ResumeStore(directory: dir).contents.running == record())

        store.track(record(notes: ["opened the Q3 sheet"], at: Self.t0.addingTimeInterval(5)))
        let again = ResumeStore(directory: dir)
        #expect(again.contents.running?.notes == ["opened the Q3 sheet"])
        #expect(again.contents.running?.at == Self.t0.addingTimeInterval(5))
        #expect(again.contents.offer == nil)
        #expect(try mode(url) == 0o600)

        // It ended while the app was running: nothing is left to offer.
        store.finish()
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(ResumeStore(directory: dir).cutOff(now: Self.t0) == nil)
    }

    @Test func aTaskStillOnRecordAtTheNextLaunchIsOfferedUntilAnswered() throws {
        let dir = scratchDir()
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        ResumeStore(directory: dir).track(record(notes: ["opened the Q3 sheet"]))

        // The app quit here. The next launch finds the task and offers it.
        let next = ResumeStore(directory: dir)
        let soon = Self.t0.addingTimeInterval(60)
        #expect(next.cutOff(now: soon) == record(notes: ["opened the Q3 sheet"]))
        #expect(next.contents.running == nil)
        #expect(next.cutOff(now: soon) == record(notes: ["opened the Q3 sheet"]), "asking twice changes nothing")

        // Another task runs and ends meanwhile: the offer stays.
        next.track(record("email it to Sam", at: soon))
        next.finish()
        #expect(ResumeStore(directory: dir).cutOff(now: soon)?.title == "export the report")

        // A newer cut-off task takes the one offer there is.
        next.track(record("email it to Sam", at: soon))
        #expect(ResumeStore(directory: dir).cutOff(now: soon)?.title == "email it to Sam")

        let last = ResumeStore(directory: dir)
        last.dismiss()
        #expect(last.contents.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: try #require(last.url).path))
    }

    @Test func anOfferOlderThanADayIsDeletedWithoutAsking() throws {
        let dir = scratchDir()
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        ResumeStore(directory: dir).track(record())
        let justUnder = Self.t0.addingTimeInterval(ResumeStore.maxAge - 1)
        #expect(ResumeStore(directory: dir).cutOff(now: justUnder) != nil)

        let store = ResumeStore(directory: dir)
        #expect(store.cutOff(now: Self.t0.addingTimeInterval(ResumeStore.maxAge)) == nil, "24 hours old is too old")
        #expect(store.contents.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: try #require(store.url).path))

        // A task cut off more than a day ago is never offered at all.
        ResumeStore(directory: dir).track(record())
        #expect(ResumeStore(directory: dir).cutOff(now: Self.t0.addingTimeInterval(3 * ResumeStore.maxAge)) == nil)
        #expect(ResumeStore(directory: dir).contents.isEmpty)
    }

    @Test func clearRemovesEverythingAndAStoreWithNoFolderWritesNothing() throws {
        let dir = scratchDir()
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let store = ResumeStore(directory: dir)
        store.track(record())
        store.cutOff(now: Self.t0)
        store.track(record("email it to Sam"))
        store.clear()
        #expect(store.contents.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: try #require(store.url).path))

        let memoryOnly = ResumeStore(directory: nil)
        memoryOnly.track(record())
        #expect(memoryOnly.url == nil)
        #expect(memoryOnly.cutOff(now: Self.t0) == record())
        #expect(ResumeStore(directory: nil).contents.isEmpty)
    }

    @Test func aFolderOthersCanWriteIsRefused() throws {
        let dir = scratchDir()
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o777])
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: dir.path)
        let store = ResumeStore(directory: dir)
        store.track(record())
        #expect(throws: MemoryError.folderNotPrivate) { try store.save() }
        #expect(!FileManager.default.fileExists(atPath: try #require(store.url).path))
    }
}
