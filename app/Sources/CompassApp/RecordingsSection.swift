import CompassClient
import CompassCore
import SwiftUI

/// Settings > Privacy > Task recordings: the switch (off until turned on),
/// the folder and Delete All. The videos stay on this Mac, so this section
/// is the only place that speaks of them: "What leaves your Mac" does not.
struct RecordingsSection: View {
    @ObservedObject var state: AppState
    @ViewState private var files: [RecordingFiles.File] = []
    @ViewState private var confirmDelete = false

    var body: some View {
        Section(header: FormHeader("Task recordings")) {
            Toggle(isOn: $state.recordTasks) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Record tasks")
                    Text(RecordingFiles.settingsNote).font(T.callout).foregroundStyle(P.ink2)
                }
            }
            LabeledContent(RecordingFiles.summary(files)) {
                HStack {
                    Button("Show Recordings") { state.showRecordings() }
                        .accessibilityHint("Opens the Recordings folder in Finder")
                    Button("Delete All") { confirmDelete = true }
                        .disabled(files.isEmpty)
                }
            }
        }
        .confirmationDialog("Delete all recordings?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) { state.deleteAllRecordings { refresh() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every recording on this Mac is deleted, and a recording in progress ends. This cannot be undone.")
        }
        .onAppear { refresh() }
        .onChange(of: state.recordTasks) { _, _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    /// The count and size, read off the main thread.
    private func refresh() {
        state.recordings.list { files = $0 }
    }
}
