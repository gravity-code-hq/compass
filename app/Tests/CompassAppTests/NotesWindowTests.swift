import AppKit
import Foundation
import CompassClient
import CompassCore
import Testing
@testable import CompassApp

private func task(_ id: String, _ session: String?, _ state: String, _ title: String, _ notes: [String] = []) -> TaskRecord {
    TaskRecord(id: UUID().uuidString, run: session.map { TaskBook.run(session: $0, task: id) }, title: title, state: state,
               started: Date(timeIntervalSince1970: 1000), mode: "background", notes: notes)
}

@Test func theNotesWindowShowsTheRunningTask() {
    // Newest first, as AppState keeps them.
    let tasks = [
        task("3", "s_now", "queued", "email it to Sam"),
        task("2", "s_now", "active", "export the report", ["Opened the File menu.", "Export is under Share."]),
        task("1", "s_now", "done", "open the report", ["Found it in Recents."]),
    ]
    let shown = TaskNotes.shown(tasks: tasks, session: "s_now")
    #expect(shown == .init(title: "export the report", notes: ["Opened the File menu.", "Export is under Share."], running: true))
    #expect(TaskNotes.caption(shown) == "Running now")
}

@Test func withNothingRunningItShowsTheMostRecentTask() {
    let tasks = [
        task("2", "s_now", "done", "export the report", ["Saved as report.pdf."]),
        task("1", "s_now", "stopped", "open the report", ["Stopped by you."]),
    ]
    let shown = TaskNotes.shown(tasks: tasks, session: "s_now")
    #expect(shown == .init(title: "export the report", notes: ["Saved as report.pdf."], running: false))
    #expect(TaskNotes.caption(shown) == "Most recent task")
}

@Test func aTaskAnEarlierSessionLeftActiveIsShownAsPast() {
    // The app or the brain quit mid-task: the record never finishes, and nothing runs now.
    let tasks = [task("1", "s_old", "active", "book a table", ["Opened the site."])]
    let shown = TaskNotes.shown(tasks: tasks, session: "s_now")
    #expect(shown?.running == false)
    #expect(shown?.notes == ["Opened the site."])
}

@Test func aRequestStillWaitingItsTurnIsNotTheMostRecentTask() {
    let tasks = [task("2", "s_now", "queued", "email it to Sam"), task("1", "s_now", "done", "export the report", ["Done."])]
    #expect(TaskNotes.shown(tasks: tasks, session: "s_now")?.title == "export the report")
    #expect(TaskNotes.shown(tasks: [task("2", "s_now", "queued", "email it to Sam")], session: "s_now") == nil)
}

@Test func withNoTaskOrNoNotesItSaysSo() {
    #expect(TaskNotes.shown(tasks: [], session: "s_now") == nil)
    #expect(TaskNotes.caption(nil) == "No task yet")
    #expect(TaskNotes.empty == "No notes yet")
    let fresh = TaskNotes.shown(tasks: [task("1", "s_now", "active", "search for Jev")], session: "s_now")
    #expect(fresh?.notes.isEmpty == true && fresh?.running == true)
}

/// Notes arrive in `task.updated`; the window reads the same task list, so it follows them.
@Test func notesFollowEachTaskUpdate() {
    var tasks: [TaskRecord] = []
    func update(_ state: String, _ notes: [String]?) {
        TaskBook.update(TaskUpdated(taskID: "1", state: state, title: "search for Jev", notes: notes), session: "s_now",
                        mode: "background", in: &tasks)
    }
    update("active", nil)
    #expect(TaskNotes.shown(tasks: tasks, session: "s_now")?.notes == [])
    update("active", ["Directory is open."])
    #expect(TaskNotes.shown(tasks: tasks, session: "s_now")?.notes == ["Directory is open."])
    update("active", ["Directory is open.", "Typed Jev."])
    #expect(TaskNotes.shown(tasks: tasks, session: "s_now")?.notes == ["Directory is open.", "Typed Jev."])
    update("active", nil)  // an update without notes keeps the ones shown
    #expect(TaskNotes.shown(tasks: tasks, session: "s_now")?.notes.count == 2)
    update("done", ["Directory is open.", "Typed Jev.", "One result."])
    let done = TaskNotes.shown(tasks: tasks, session: "s_now")
    #expect(done?.running == false && done?.notes.count == 3)
}

@MainActor @Test func keepOnTopIsSavedAndSetsTheWindowLevel() {
    #expect(NotesWindow.level(onTop: true) == .floating)
    #expect(NotesWindow.level(onTop: false) == .normal)

    KeychainStore.service = "ai.compass.notes-window-tests"
    let suite = "ai.compass.app.notes-window-tests"
    let store = UserDefaults(suiteName: suite)!
    store.removePersistentDomain(forName: suite)
    defer { store.removePersistentDomain(forName: suite) }
    let state = AppState(store: store)
    #expect(state.notesOnTop, "on by default")
    state.notesOnTop = false
    #expect(!AppState(store: store).notesOnTop)

    // A window that is never shown: only its level and chrome are checked.
    _ = NSApplication.shared
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered,
                     defer: true)
    NotesWindow.configure(w, onTop: true)
    #expect(w.level == .floating && w.title == "Notes" && w.styleMask.contains(.resizable))
    NotesWindow.apply(onTop: false, to: w)
    #expect(w.level == .normal)
}
