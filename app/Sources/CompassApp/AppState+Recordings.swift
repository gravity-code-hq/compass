import AppKit
import CompassClient
import CompassCore

/// Task recordings (Settings > Privacy > Record tasks): a video of each task,
/// kept on this Mac. They never leave it, so they are in no disclosure text
/// and the brain is not told. The frames are the ones the session already
/// sent to the brain (`ClientSession.recorder`), never a second capture.
extension AppState {
    /// "Recordings" inside the app's own folder, next to history.json.
    static var recordingsDirectory: URL { RecordingFiles.folder(in: UpdateController.profile) }

    /// Gives the recorder the saved setting and a log line per file. Called
    /// at launch and whenever the recorder is replaced.
    func wireRecordings() {
        recordings.onLog = { NSLog("Compass: %@", $0) }
        recordings.setEnabled(recordTasks)
    }

    /// Only a session that captures the screen is recorded: never the gray
    /// frames of the first look or the self-test.
    func attachRecorder(to session: ClientSession, config: SessionConfig) {
        if config.captureEnabled { session.recorder = recordings }
    }

    /// Settings > Privacy > Show Recordings: the folder in Finder, made first
    /// so there is something to open before the first recording.
    func showRecordings(open: (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        guard recordings.prepareFolder() else { return }
        open(recordings.directory)
    }

    /// Settings > Privacy > Delete All, after the user confirmed. Ends the
    /// recording in progress too; `done` runs on the main queue.
    func deleteAllRecordings(_ done: (() -> Void)? = nil) {
        recordings.deleteAll(done)
    }
}
