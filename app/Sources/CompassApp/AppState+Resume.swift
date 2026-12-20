import CompassClient
import CompassCore
import Foundation

/// Resume after the app or the brain quit or crashed in the middle of a
/// task. While the user's task runs, `resume` keeps its title, latest notes
/// and mode on disk (only with Memory on). A task that ends is dropped; one
/// still on record at the next launch or brain session was cut off, and the
/// popover offers it with Resume and Dismiss. Nothing resumes by itself.
extension AppState {
    /// A task update: keep the user's running task on record with its latest
    /// notes, and drop it once it is no longer active (done, stopped, back in
    /// the queue). Nothing is kept after Stop or Esc twice, until the user
    /// asks again: an update still on its way must not bring the record back.
    func trackForResume(_ t: TaskUpdated, now: Date = Date()) {
        let run = TaskBook.run(session: brainSession, task: t.task_id)
        if ResumePolicy.tracks(t, memoryOn: companion.memoryEnabled, firstRun: forcedMode != nil), session?.stopped != true {
            // An update without notes keeps the ones this task already had.
            let notes = t.notes ?? (resumeRun == run ? resume.contents.running?.notes : nil) ?? []
            resume.track(ResumeRecord(title: t.title, notes: notes, mode: effectiveMode.rawValue, at: now))
            resumeRun = run
        } else if resumeRun == run {
            endTrackedTask()
        }
    }

    /// The task on record ended, or the user stopped it: it is not offered again.
    func endTrackedTask() {
        guard resumeRun != nil else { return }
        resumeRun = nil
        resume.finish()
    }

    /// At launch, on every new brain session and when a session is lost:
    /// nothing of the user's runs now, so a task still on record was cut off.
    /// It becomes the offer; one older than a day is deleted without asking.
    func offerCutOffTask(now: Date = Date()) {
        guard companion.memoryEnabled else {
            forgetResume()
            return
        }
        resumeRun = nil
        resumeOffer = resume.cutOff(now: now)
    }

    /// Memory was turned off or cleared: no record, no offer.
    func forgetResume() {
        resumeRun = nil
        resumeOffer = nil
        resume.clear()
    }

    /// The offer's Resume: the request again, as typed, with the saved notes
    /// as `resumed`. It runs in the mode set now. The row goes at once; the
    /// record goes when the request goes to the brain (`send`), so a brain
    /// that could not be reached leaves it to be offered again.
    func resumeTask() {
        guard let offer = resumeOffer, ask(offer.title, resumed: offer.resumed) else { return }
        resumeOffer = nil
    }

    func dismissResume() {
        resumeOffer = nil
        resume.dismiss()
    }

    /// Hand a request to the session. A Resume takes its offer off the record.
    func send(_ request: PendingText, to session: ClientSession) {
        session.sendText(request.text, replay: request.replay, resumed: request.resumed)
        // Only its own offer: a newer cut-off task may have taken the slot while this one waited.
        guard request.resumed != nil,
              resume.contents.offer?.title.trimmingCharacters(in: .whitespacesAndNewlines) == request.text else { return }
        dismissResume()
    }
}
