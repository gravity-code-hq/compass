import CompassCore
import Foundation

/// Standing instructions: the user's own words for every request ("answer in
/// French"). The brain reads them from COMPASS_INSTRUCTIONS when it starts,
/// so they reach only the brain this app starts, and a change restarts it.
extension AppState {
    /// The environment the brain we start builds on: the app's own, with the
    /// standing instructions. None during the first look, which runs the
    /// scripted Demo model before the consent.
    var brainEnvironment: [String: String] {
        BrainLaunch.environment(base: brainBaseEnvironment, instructions: firstLook ? "" : instructions)
    }

    /// The app starts its own brain for the current settings, so the
    /// instructions reach it.
    var instructionsApply: Bool {
        BrainLaunch.appStartsBrain(autoStartBrain: autoStartBrain, brainURL: brainURL)
    }

    /// Under the field when the user runs their own brain: the instructions
    /// are not used there.
    var instructionsNotAppliedNote: String? {
        BrainLaunch.instructionsNotAppliedNote(autoStartBrain: autoStartBrain, brainURL: brainURL)
    }

    /// Who receives the instructions, for "What leaves your Mac" and the
    /// disclosure; nil when there are none or they are not used.
    var instructionsSentLine: String? {
        guard instructionsApply, !BrainLaunch.instructionsText(instructions).isEmpty else { return nil }
        return BrainLaunch.instructionsSentLine(recipient: notesRecipient)
    }

    /// Settings > Privacy > Save. Text over the limit is refused (false) and
    /// nothing changes. A change restarts the brain this app started, the
    /// way saving a key or switching the model does; a brain someone else
    /// runs is left alone.
    @discardableResult
    func saveInstructions(_ text: String) -> Bool {
        guard BrainLaunch.instructionsFit(text) else { return false }
        let new = BrainLaunch.instructionsText(text)
        guard new != instructions else { return true }
        instructions = new
        if brainIsRunning() { applyBrainSettings() }
        return true
    }
}
