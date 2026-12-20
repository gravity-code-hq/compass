import AppKit
import CompassClient
import CompassCore
import SwiftUI

/// Which task's notes the Notes window shows. Pure, so the choice is tested.
enum TaskNotes {
    struct Shown: Equatable {
        var title: String
        var notes: [String]
        /// The task runs now; false for the most recent finished one.
        var running: Bool
    }

    /// The running task of this brain session, else the most recent task
    /// that has started (`tasks` is newest first; a request still waiting its
    /// turn has no notes yet and is skipped). nil when there is no task.
    static func shown(tasks: [TaskRecord], session: String?) -> Shown? {
        if let i = TaskBook.activeIndex(session: session, in: tasks) {
            return Shown(title: tasks[i].title, notes: tasks[i].notes, running: true)
        }
        // A record an earlier session left "active" never finished: it is shown as past.
        guard let last = tasks.first(where: { $0.state != "queued" }) else { return nil }
        return Shown(title: last.title, notes: last.notes, running: false)
    }

    /// The line under the title.
    static func caption(_ shown: Shown?) -> String {
        guard let shown else { return "No task yet" }
        return shown.running ? "Running now" : "Most recent task"
    }

    static let empty = "No notes yet"
}

/// The Notes window: the notes the agent keeps for the running task (the
/// brain sends them with every `task.updated`), or for the most recent task.
/// Read-only; it follows the task list, so it updates as notes arrive.
struct NotesView: View {
    @ObservedObject var state: AppState

    static let size = CGSize(width: 340, height: 300)

    var body: some View {
        let shown = TaskNotes.shown(tasks: state.tasks, session: state.brainSession)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(shown?.title ?? "Notes").font(T.headline).foregroundStyle(P.ink).lineLimit(2)
                    HStack(spacing: 5) {
                        if shown?.running == true { Circle().fill(P.canopy).frame(width: 6, height: 6).accessibilityHidden(true) }
                        Text(TaskNotes.caption(shown)).font(T.caption).foregroundStyle(P.ink2)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                Toggle("Keep on top", isOn: $state.notesOnTop)
                    .toggleStyle(.checkbox).font(T.callout).foregroundStyle(P.ink2)
                    .help("Keep this window above other apps' windows")
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
            Rectangle().fill(P.hairline).frame(height: 1).accessibilityHidden(true)
            notes(shown?.notes ?? [])
        }
        .frame(minWidth: 280, idealWidth: Self.size.width, maxWidth: .infinity,
               minHeight: 180, idealHeight: Self.size.height, maxHeight: .infinity)
        .background(P.surface)
        .tint(P.canopy)
    }

    @ViewBuilder func notes(_ lines: [String]) -> some View {
        if lines.isEmpty {
            Text(TaskNotes.empty).font(T.body).foregroundStyle(P.ink3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        // Keyed by position: two equal notes are still two rows.
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(i + 1)").font(T.mono).foregroundStyle(P.ink3)
                                    .frame(minWidth: 16, alignment: .trailing).accessibilityHidden(true)
                                Text(line).font(T.body).foregroundStyle(P.ink)
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            }
                            .id(i)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                }
                // The newest note stays in view as notes arrive.
                .onChange(of: lines.count) { _, count in proxy.scrollTo(count - 1, anchor: .bottom) }
                .onAppear { proxy.scrollTo(lines.count - 1, anchor: .bottom) }
            }
        }
    }
}

/// The Notes window itself: small, resizable, and above other apps' windows
/// while "Keep on top" is on.
enum NotesWindow {
    static func level(onTop: Bool) -> NSWindow.Level { onTop ? .floating : .normal }

    static func configure(_ w: NSWindow, onTop: Bool) {
        w.title = "Notes"
        w.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        w.setContentSize(NotesView.size)
        w.contentMinSize = CGSize(width: 280, height: 180)
        w.hidesOnDeactivate = false
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.setAccessibilityLabel("Compass notes")
        apply(onTop: onTop, to: w)
    }

    static func apply(onTop: Bool, to w: NSWindow) {
        w.level = level(onTop: onTop)
    }
}
