import AppKit
import Foundation
import CompassClient
import CompassCore
import SwiftUI
import Testing
@testable import CompassApp

/// An AppState on throwaway settings whose recorder writes into a temporary
/// folder: never the user's settings, never the real Recordings folder.
@MainActor
private func recordingState(_ suite: String, fresh: Bool = true) -> (state: AppState, folder: URL) {
    KeychainStore.service = "ai.compass.recordings-tests"
    let store = UserDefaults(suiteName: suite)!
    if fresh { store.removePersistentDomain(forName: suite) }
    let s = AppState(store: store)
    s.keyIsSaved = { _ in false }
    s.recordReadiness = { _ in }
    s.tasks = []
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("recordings-app-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("Recordings", isDirectory: true)
    s.recordings = TaskRecorder(directory: folder)
    return (s, folder)
}

private func cleanUp(_ suite: String, _ folders: URL...) {
    UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    folders.forEach { try? FileManager.default.removeItem(at: $0.deletingLastPathComponent()) }
}

@MainActor @Test func recordingTasksIsOffUntilTurnedOnAndIsSaved() {
    let suite = "ai.compass.app.recordings-saved-tests"
    let (state, folder) = recordingState(suite)
    defer { cleanUp(suite, folder) }
    #expect(!state.recordTasks, "off by default")
    #expect(!state.recordings.enabled)

    state.recordTasks = true
    #expect(state.recordings.enabled)
    let (relaunched, folder2) = recordingState(suite, fresh: false)
    defer { cleanUp(suite, folder2) }
    #expect(relaunched.recordTasks)
    #expect(relaunched.recordings.enabled, "the recorder gets the saved setting")

    relaunched.recordTasks = false
    let (again, folder3) = recordingState(suite, fresh: false)
    defer { cleanUp(suite, folder3) }
    #expect(!again.recordTasks && !again.recordings.enabled)
    // The folder follows the app's own (Application Support/Compass/Recordings).
    #expect(AppState.recordingsDirectory.lastPathComponent == "Recordings")
    #expect(AppState.recordingsDirectory.deletingLastPathComponent() == UpdateController.profile)
}

@MainActor @Test func turningRecordingOffMidTaskEndsTheRecording() {
    let suite = "ai.compass.app.recordings-toggle-tests"
    let (state, folder) = recordingState(suite)
    defer { cleanUp(suite, folder) }
    state.recordTasks = true
    state.recordings.task("s/1", state: "active")
    #expect(state.recordings.isRecording)
    state.recordTasks = false
    #expect(!state.recordings.isRecording)
    // Back on: the task already running is not picked up again.
    state.recordTasks = true
    state.recordings.task("s/1", state: "active")
    #expect(!state.recordings.isRecording)
    state.recordings.task("s/2", state: "active")
    #expect(state.recordings.isRecording)
    state.recordings.sessionEnded()
    #expect(state.recordings.flush())
    // No frame was ever sent, so no video was written.
    #expect(RecordingFiles.list(folder).isEmpty && RecordingFiles.partials(folder).isEmpty)
}

@MainActor @Test func onlyASessionThatCapturesTheScreenGetsTheRecorder() {
    let suite = "ai.compass.app.recordings-session-tests"
    let (state, folder) = recordingState(suite)
    defer { cleanUp(suite, folder) }
    var cfg = SessionConfig()
    cfg.inputTap = false
    let capturing = ClientSession(config: cfg)
    state.attachRecorder(to: capturing, config: cfg)
    #expect(capturing.recorder === state.recordings)

    // The first look and the self-test send plain gray frames: nothing to record.
    let quietConfig = AppState.withoutCapture(cfg, drawOnScreen: false)
    let quiet = ClientSession(config: quietConfig)
    state.attachRecorder(to: quiet, config: quietConfig)
    #expect(quiet.recorder == nil)
}

@MainActor @Test func showRecordingsOpensThePrivateFolder() throws {
    let suite = "ai.compass.app.recordings-show-tests"
    let (state, folder) = recordingState(suite)
    defer { cleanUp(suite, folder) }
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    var opened: [URL] = []
    state.showRecordings { opened.append($0) }  // never Finder in a test
    #expect(opened == [folder])
    let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? NSNumber
    #expect(mode?.intValue == 0o700, "made before it is opened, for the user alone")
}

@MainActor @Test func deleteAllRemovesEveryRecording() async throws {
    let suite = "ai.compass.app.recordings-delete-tests"
    let (state, folder) = recordingState(suite)
    defer { cleanUp(suite, folder) }
    let fm = FileManager.default
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in ["2026-12-19 09.00.00.mp4", "2026-12-20 14.03.21.mp4", "2026-12-20 15.00.00.partial.mp4"] {
        try Data(count: 64).write(to: folder.appendingPathComponent(name))
    }
    try Data("mine".utf8).write(to: folder.appendingPathComponent("notes.txt"))
    var done = false
    state.deleteAllRecordings { done = true }
    let deadline = Date().addingTimeInterval(5)
    while !done, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
    #expect(done)
    #expect(try fm.contentsOfDirectory(atPath: folder.path) == ["notes.txt"], "only recordings go")
}

/// Recordings never leave the Mac: what the app says leaves it is the same
/// with recording on, and does not speak of them.
@MainActor @Test func recordingsAreNotInWhatLeavesTheMac() {
    let suite = "ai.compass.app.recordings-disclosure-tests"
    let (state, folder) = recordingState(suite)
    defer { cleanUp(suite, folder) }
    state.provider = "OpenAI"
    state.model = "gpt-6-luna"
    let before = (state.disclosureText, state.sendingText, state.menuBarTitle)
    state.recordTasks = true
    #expect(state.disclosureText == before.0 && state.sendingText == before.1 && state.menuBarTitle == before.2)
    #expect(!state.disclosureText.lowercased().contains("record"))
}

/// The Settings section itself, laid out in a view that is never put in a
/// window: it builds with recording off and on, and counts what is there.
@MainActor @Test func theSettingsSectionLaysOutWithoutAWindow() async throws {
    _ = NSApplication.shared
    let suite = "ai.compass.app.recordings-section-tests"
    let (state, folder) = recordingState(suite)
    defer { cleanUp(suite, folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data(count: 2_000_000).write(to: folder.appendingPathComponent("2026-12-20 14.03.21.mp4"))
    let host = NSHostingView(rootView: Form { RecordingsSection(state: state) }.formStyle(.grouped).frame(width: 530))
    host.layoutSubtreeIfNeeded()
    #expect(host.fittingSize.width >= 530 && host.fittingSize.height > 60)
    state.recordTasks = true
    host.layoutSubtreeIfNeeded()
    #expect(host.fittingSize.height > 60)
    // What the section shows next to the buttons.
    var files: [RecordingFiles.File]?
    state.recordings.list { files = $0 }
    let deadline = Date().addingTimeInterval(5)
    while files == nil, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
    #expect(RecordingFiles.summary(files ?? []) == "1 recording, 2 MB")
}
