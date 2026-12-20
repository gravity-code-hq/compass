import CompassClient
import CompassCore

extension AppState {
    /// Something is running that Stop would stop: the Stop menu item is
    /// enabled only then. Stopping itself is `stop()`, the same path for the
    /// popover's button, the pill's button, the menu item and the shortcut.
    var canStop: Bool {
        let prefix = TaskBook.run(session: brainSession, task: "")
        let mine = tasks.filter { $0.run?.hasPrefix(prefix) ?? false }
        let busy = status == .connected && (label == .thinking || label == .working || label == .waiting)
        return StopShortcut.canStop(activeTask: mine.contains { $0.state == "active" },
                                    queuedTask: mine.contains { $0.state == "queued" },
                                    pendingRequest: !pendingText.isEmpty, firstLook: firstLook, agentBusy: busy)
    }

    /// "Stop" with its shortcut, for tooltips: "Stop (⇧⌘. or Esc twice)".
    var stopHint: String {
        companion.stop.map { "Stop (\($0.display) or Esc twice)" } ?? "Stop (Esc twice)"
    }
}
