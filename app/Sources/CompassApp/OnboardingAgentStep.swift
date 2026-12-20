import CompassClient
import CompassCore
import SwiftUI

/// Where a pasted key is: not checked yet, being checked, or the answer.
enum KeyCheckPhase: Equatable {
    case idle, checking, savedUnchecked
    case done(KeyCheck.Verdict)
}

extension OnboardingView {
    static let manualProviders: [(value: String, title: String)] = [
        ("OpenAI", "OpenAI API key"), ("Anthropic", "Claude (Anthropic API key)"),
        ("Gemini", "Gemini"), ("OpenRouter", "OpenRouter"), ("DeepSeek", "DeepSeek"), ("Local", "Ollama"),
    ]

    static func providerName(_ name: String) -> String {
        if name == ChatGPTPlan.providerName { return "ChatGPT" }
        return manualProviders.first { $0.value == name }?.title ?? name
    }

    static func initialProvider(_ state: AppState) -> String {
        if state.provider != "Demo" { return state.provider }
        return state.chatgptSignIn.canSignIn || state.chatgptSignIn.usable ? ChatGPTPlan.providerName : "OpenAI"
    }

    func resetDraft() {
        if provider == ChatGPTPlan.providerName { state.cancelChatGPTSignIn?() }
        keyDraft = KeychainDraft()
        keyCheck = .idle
    }

    var agentStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Provider").font(.headline).foregroundStyle(OB.ink)
            Group {
                if isStatic {
                    OBFieldLook(text: Self.providerName(provider), menu: true)
                } else {
                    Picker("Provider", selection: Binding(get: { provider }, set: { name in
                        guard name != provider else { return }
                        resetDraft()
                        provider = name
                    })) {
                        Text("ChatGPT").tag(ChatGPTPlan.providerName)
                        ForEach(Self.manualProviders, id: \.value) { item in
                            Text(item.title).tag(item.value)
                        }
                    }
                    .labelsHidden().controlSize(.large).frame(maxWidth: .infinity)
                }
            }
            .obControl("Provider", hint: "Choose how Compass connects to AI", value: Self.providerName(provider))

            if provider == ChatGPTPlan.providerName {
                if state.chatgptSignIn.usable {
                    Text("Signed in through Codex").foregroundStyle(OB.ink2)
                } else {
                    Text(state.chatgptSignIn.summary).foregroundStyle(OB.ink2)
                    ChatGPTSignInControls(state: state)
                    if state.chatgptSignIn == .missing || state.chatgptSignIn == .unknown {
                        Button("Check again") { state.checkChatGPTPlan() }
                            .buttonStyle(OBTextButton(accent: true))
                            .obControl("Check again", hint: "Check the Codex sign-in on this Mac")
                    }
                }
            } else if provider == "Local" {
                let model = state.provider == "Local" ? state.model : ModelChoice.preselectedModel(provider: "Local")
                Text(BrainLaunch.localPullHint(model: model)).foregroundStyle(OB.ink2)
            } else {
                keySetup(BrainLaunch.provider(named: provider))
            }
        }
        .padding(18).obGroup()
        .onChange(of: provider, initial: true) { _, name in
            if !isStatic, name == ChatGPTPlan.providerName, state.chatgptSignIn == .unchecked {
                state.checkChatGPTPlan()
            }
        }
    }

    @ViewBuilder var agentAction: some View {
        let chosen = BrainLaunch.provider(named: provider)
        if let account = chosen.keyAccount, !state.keyIsSaved(account) || keyDraft.replacing {
            continueButton(keyCheck == .checking ? "Checking…" : "Save and continue",
                           hint: "Check the key with \(provider) and save it in Keychain") {
                keyCheck = .checking
            }
            .disabled(!keyDraft.canSave || keyCheck == .checking)
            .task(id: keyCheck) {
                if keyCheck == .checking { await checkAndSaveKey(chosen) }
            }
        } else if provider != ChatGPTPlan.providerName || state.chatgptSignIn.usable {
            continueButton("Continue", hint: "Review permissions for \(Self.providerName(provider))") {
                state.chooseModel(provider)
                advance()
            }
        }
    }

    @ViewBuilder func keySetup(_ provider: BrainLaunch.Provider) -> some View {
        if let account = provider.keyAccount {
            if state.keyIsSaved(account) && !keyDraft.replacing {
                HStack {
                    Text("Saved in Keychain").foregroundStyle(OB.ink2)
                    Button("Replace key") {
                        keyDraft.beginReplacement()
                        keyCheck = .idle
                    }
                    .buttonStyle(OBTextButton(accent: true))
                    .obControl("Replace key", hint: "Paste a new \(provider.name) key")
                }
            } else {
                HStack(spacing: 10) {
                    Group {
                        if isStatic {
                            OBFieldLook(text: "Paste your \(provider.name) API key", placeholder: true)
                        } else {
                            SecureField("Paste your \(provider.name) API key", text: $keyDraft.value)
                                .textFieldStyle(.roundedBorder).controlSize(.large)
                                .disabled(keyCheck == .checking)
                                .onSubmit { if keyDraft.canSave { keyCheck = .checking } }
                                .onChange(of: keyDraft.value) { _, _ in
                                    if keyDraft.canSave, case .done = keyCheck { keyCheck = .idle }
                                }
                        }
                    }
                    .obControl("Paste your \(provider.name) API key", hint: "Checked with \(provider.name) and saved in your login Keychain")
                    let path = provider.name == "OpenRouter" ? "openrouter.ai/keys" : provider.keyHint
                    if let url = URL(string: "https://" + path) {
                        Button("Get a key") { NSWorkspace.shared.open(url) }
                            .buttonStyle(OBTextButton(accent: true))
                            .obControl("Get a key", hint: "Opens \(provider.name) in your browser")
                    }
                }
            }
            if keyDraft.saveFailed {
                Text("Could not save to Keychain. Try again.").foregroundStyle(OB.ink)
            } else if keyCheck == .savedUnchecked {
                Text("Key saved without verification.").foregroundStyle(OB.ink2)
            } else if case .done(let verdict) = keyCheck {
                Text(verdict.message).foregroundStyle(OB.ink).obLabel(verdict.message)
                if (verdict == .unreachable || verdict == .refused) && keyDraft.canSave {
                    Button("Save without checking") { saveKey(provider, result: .savedUnchecked) }
                        .buttonStyle(OBTextButton(accent: true))
                        .obControl("Save without checking", hint: "Save this key in Keychain without verifying it")
                }
            } else if !state.keyIsSaved(account) || keyDraft.replacing {
                Text("Compass checks your key and saves it in your login Keychain.")
                    .font(.callout).foregroundStyle(OB.ink2)
            }
        }
    }

    func checkAndSaveKey(_ provider: BrainLaunch.Provider) async {
        let key = keyDraft.value
        let base = KeyCheck.vendor(provider: provider.name).flatMap { state.brainBaseURL(vendor: $0) }
        let cleartext = ProcessInfo.processInfo.environment["COMPASS_ALLOW_CLEARTEXT_BASE_URL"] == "1"
        let verdict = await KeyCheck.check(provider: provider.name, key: key, baseURL: base,
                                           allowCleartext: cleartext, send: Self.send)
        // Changing selection cancels the check. Never save a late reply for a discarded draft.
        guard !Task.isCancelled, flow.step == .agent, self.provider == provider.name, keyDraft.value == key else { return }
        if verdict.saves { saveKey(provider, result: .done(verdict)) }
        else { keyCheck = .done(verdict) }
    }

    func saveKey(_ provider: BrainLaunch.Provider, result: KeyCheckPhase) {
        keyCheck = result
        guard let account = provider.keyAccount,
              keyDraft.save(using: { KeychainStore.save($0, account: account) }) else { return }
        state.keySaved(account: account, selectProvider: true)
        if result == .done(.valid) { advance() }
    }

    static func send(_ request: URLRequest) async -> Int? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}
