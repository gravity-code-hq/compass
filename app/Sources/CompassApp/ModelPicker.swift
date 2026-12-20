import CompassCore
import SwiftUI

/// Settings > Models: the model as a menu of the provider's models
/// (`ModelChoice.modelOptions`), with "Other…" for a name typed by hand.
/// Picking a row, or submitting a typed name, applies it to the brain.
struct ModelPicker: View {
    @ObservedObject var state: AppState
    /// "Other…" is open: the field takes a model name.
    @ViewState private var typing = false
    @ViewState private var draft = ""
    /// What Ollama has pulled, for the Local provider's rows.
    @ViewState private var pulled: [String] = []

    /// The "Other…" row. No model name holds a NUL.
    private static let other = "\u{0}"

    private var options: [ModelChoice.ModelOption] {
        ModelChoice.modelOptions(provider: state.provider, current: state.model, pulled: pulled)
    }

    var body: some View {
        HStack {
            Picker("Model", selection: Binding(get: {
                typing ? Self.other : ModelChoice.selectedModel(provider: state.provider, current: state.model)
            }, set: pick)) {
                ForEach(options, id: \.model) { Text($0.label).tag($0.model) }
                Divider()
                Text("Other…").tag(Self.other)
            }.labelsHidden().frame(maxWidth: 260, alignment: .trailing)
            if typing {
                TextField("Model name", text: $draft).font(T.mono).textFieldStyle(.roundedBorder).frame(width: 150)
                    .onSubmit(useDraft)
            }
        }
        .onAppear(perform: loadPulled)
        .onChange(of: state.provider) { _, _ in
            typing = false
            loadPulled()
        }
    }

    private func pick(_ value: String) {
        if value == Self.other {
            draft = ""
            typing = true
            return
        }
        typing = false
        guard value != state.model else { return }
        state.model = value
        state.brainSettingsChanged()
    }

    /// The typed name becomes the model; an empty field keeps the one in use.
    private func useDraft() {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        typing = false
        guard !name.isEmpty, name != state.model else { return }
        state.model = name
        state.brainSettingsChanged()
    }

    private func loadPulled() {
        guard BrainLaunch.provider(named: state.provider).vendor == "ollama" else { return }
        state.listOllamaModels { pulled = $0 }
    }
}
