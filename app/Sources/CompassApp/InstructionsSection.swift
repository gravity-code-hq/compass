import CompassClient
import CompassCore
import SwiftUI

/// Settings > Privacy > Standing instructions: what the model should keep in
/// mind on every request, in the user's own words. Saved on Save, not on
/// every key: the brain reads them once at start, so a change restarts the
/// brain the app started.
struct InstructionsSection: View {
    @ObservedObject var state: AppState
    @ViewState private var draft: String
    @ViewState private var saved: String?

    /// `draft`: the text the field opens with (screenshots); nil = the saved text.
    init(state: AppState, draft: String? = nil) {
        self.state = state
        _draft = State(initialValue: draft ?? state.instructions)
    }

    var body: some View {
        let fits = BrainLaunch.instructionsFit(draft)
        let changed = BrainLaunch.instructionsText(draft) != state.instructions
        Section(header: FormHeader("Standing instructions")) {
            Text("What the model should keep in mind on every request, in your own words, such as \"Answer in French\" or \"Never close my editor\". They never override the safety rules or turn confirmations off.")
                .font(T.callout).foregroundStyle(P.ink2)
            TextEditor(text: $draft)
                .font(T.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 92)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surface))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field)
                    .stroke(fits ? P.hairlineStrong : P.cutaway, lineWidth: fits ? 0.5 : 1))
                .accessibilityLabel("Standing instructions")
                .onChange(of: draft) { _, _ in saved = nil }
            HStack {
                Text(BrainLaunch.instructionsCounter(draft)).font(T.caption.monospacedDigit())
                    .foregroundStyle(fits ? P.ink3 : P.cutaway)
                if !fits { Text("Too long to save.").font(T.caption).foregroundStyle(P.cutaway) }
                Spacer()
                if let saved { Text(saved).font(T.caption).foregroundStyle(P.ink2) }
                Button("Save") {
                    if state.saveInstructions(draft) { saved = "Saved" }
                }
                .disabled(!fits || !changed)
                .accessibilityHint("Saves the instructions and restarts the brain Compass started")
            }
            Text("Kept in Compass's settings on this Mac. " + BrainLaunch.instructionsSentLine(recipient: state.notesRecipient)
                 + " Saving restarts the brain Compass started, so the next request uses them.")
                .font(T.callout).foregroundStyle(P.ink2)
            if let note = state.instructionsNotAppliedNote {
                Text(note).font(T.callout).foregroundStyle(P.hold)
            }
        }
    }
}
