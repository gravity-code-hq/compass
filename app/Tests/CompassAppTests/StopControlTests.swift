import AppKit
import Foundation
import CompassClient
import CompassCore
import Testing
@testable import CompassApp

/// An AppState on its own throwaway settings; no brain, no session, no hotkey.
@MainActor
private func stopState(_ suite: String, fresh: Bool = true, seed: (UserDefaults) -> Void = { _ in }) -> AppState {
    KeychainStore.service = "ai.compass.stop-control-tests"
    let store = UserDefaults(suiteName: suite)!
    if fresh { store.removePersistentDomain(forName: suite) }
    seed(store)
    let s = AppState(store: store)
    s.keyIsSaved = { _ in false }
    s.recordReadiness = { _ in }
    s.tasks = []  // never the history on this Mac
    return s
}

@MainActor @Test func aNewInstallGetsTheStopShortcutAndARemovedOneStaysRemoved() {
    let suite = "ai.compass.app.stop-default-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let first = stopState(suite)
    #expect(first.companion.stop == .defaultStop)
    #expect(first.companion.stop?.display == "⇧⌘.")
    #expect(first.companion.talk != first.companion.stop && first.companion.open != first.companion.stop)
    #expect(first.stopHint == "Stop (⇧⌘. or Esc twice)")

    // It was saved, so the next launch has it without asking the default again.
    #expect(stopState(suite, fresh: false).companion.stop == .defaultStop)

    first.companion.stop = nil  // Settings > Shortcuts > Remove
    let later = stopState(suite, fresh: false)
    #expect(later.companion.stop == nil, "removed on purpose: it is not given again")
    #expect(later.stopHint == "Stop (Esc twice)")
}

@MainActor @Test func theDefaultStopShortcutNeverReplacesTheUsersOwnShortcuts() {
    let suite = "ai.compass.app.stop-clash-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    // Saved before the default existed: talk is ⇧⌘. and there is no stop shortcut.
    let state = stopState(suite) { store in
        var saved = CompanionSettings()
        saved.talk = .defaultStop
        saved.save(to: store)
    }
    #expect(state.companion.talk == .defaultStop)
    #expect(state.companion.stop == nil)

    // A stop shortcut the user picked is kept.
    let own = Shortcut("control+option+cmd+.")!
    let kept = stopState(suite) { store in
        var saved = CompanionSettings()
        saved.stop = own
        saved.save(to: store)
    }
    #expect(kept.companion.stop == own)
}

@MainActor @Test func changingTheStopShortcutRegistersTheShortcutsAgain() {
    let suite = "ai.compass.app.stop-register-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let state = stopState(suite)
    var registered = 0
    state.shortcutsChanged = { registered += 1 }
    state.companion.stop = Shortcut("option+cmd+.")!
    #expect(registered == 1)
    state.companion.stop = nil
    #expect(registered == 2)
    state.companion.memoryEnabled.toggle()
    #expect(registered == 2, "only a shortcut change registers again")
}

@MainActor @Test func stopIsEnabledOnlyWhileSomethingOfThisSessionRuns() {
    let suite = "ai.compass.app.stop-enabled-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let state = stopState(suite)
    state.brainSession = "s_now"
    #expect(!state.canStop)

    func record(_ session: String, _ taskState: String) -> TaskRecord {
        TaskRecord(id: UUID().uuidString, run: TaskBook.run(session: session, task: "1"), title: "search", state: taskState,
                   started: Date(), mode: "background")
    }
    // A record left "active" by an earlier session never finishes: nothing to stop.
    state.tasks = [record("s_old", "active")]
    #expect(!state.canStop)

    state.tasks = [record("s_now", "active")]
    #expect(state.canStop)
    state.tasks = [record("s_now", "queued")]
    #expect(state.canStop)
    state.tasks = [record("s_now", "done")]
    #expect(!state.canStop)
    state.tasks = [record("s_now", "stopped")]
    #expect(!state.canStop)

    // A request still on its way to the brain, and the agent thinking before a task exists.
    state.pendingText = ["search for Jev"]
    #expect(state.canStop)
    state.stop()
    #expect(state.pendingText.isEmpty && !state.canStop, "Stop drops the waiting request")

    state.status = .connected
    for busy in [BuddyState.thinking, .working, .waiting] {
        state.label = busy
        #expect(state.canStop, "\(busy)")
    }
    for idle in [BuddyState.idle, .listening, .done, .error, .paused] {
        state.label = idle
        #expect(!state.canStop, "\(idle)")
    }
    state.label = .working
    state.status = .off
    #expect(!state.canStop, "a label left from a closed session is nothing to stop")
}

@MainActor @Test func theStopMenuItemShowsTheShortcutsModifiers() {
    #expect(AppDelegate.menuModifiers([.shift, .cmd]) == [.shift, .command])
    #expect(AppDelegate.menuModifiers([.control, .option]) == [.control, .option])
    #expect(AppDelegate.menuModifiers([]) == [])
}
