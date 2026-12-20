import CompassClient
import CompassCore
import SwiftUI

/// Where a pasted key is: not checked yet, being checked, or the answer.
enum KeyCheckPhase: Equatable {
    case idle, checking, savedUnchecked
    case done(KeyCheck.Verdict)
}

enum AgentPage: Equatable {
    case picker, others, chatGPT, setup(String)

    var title: String {
        switch self {
        case .picker: return "Choose your AI"
        case .others: return "Other providers"
        case .chatGPT: return "ChatGPT"
        case .setup("Local"): return "Ollama"
        case .setup(let name): return "\(name) API key"
        }
    }

    var parent: AgentPage {
        switch self {
        case .setup("OpenAI"), .setup("Anthropic"), .chatGPT, .others, .picker: return .picker
        case .setup: return .others
        }
    }
}

extension OnboardingView {
    static let manualProviders: [(value: String, title: String)] = [
        ("OpenAI", "OpenAI API key"), ("Anthropic", "Claude"), ("Gemini", "Gemini"),
        ("OpenRouter", "OpenRouter"), ("DeepSeek", "DeepSeek"), ("Local", "Ollama"),
    ]

    var hasKey: Bool { BrainLaunch.provider(named: state.provider).keyAccount.map(state.keyIsSaved) ?? true }

    var agentBar: some View {
        HStack {
            if agentPage == .picker {
                Text("Compass").font(.system(.title3, weight: .bold)).foregroundStyle(OB.ink)
                    .obLabel(progressLabel)
                Spacer()
                Button("Skip") { move { $0.skip(facts) } }
                    .buttonStyle(OBTextButton())
                    .obControl("Skip", hint: skipHint)
            } else {
                Button { showAgentPage(agentPage.parent) } label: {
                    Label("Back", systemImage: "chevron.left").labelStyle(.titleAndIcon)
                }
                .buttonStyle(OBTextButton())
                .keyboardShortcut(.cancelAction)
                .obControl("Back", hint: "Returns to \(agentPage.parent.title)")
                Spacer()
            }
        }
        .frame(minHeight: 30)
    }

    func showAgentPage(_ page: AgentPage) {
        if agentPage == .chatGPT { state.cancelChatGPTSignIn?() }
        keyDraft = KeychainDraft()
        keyCheck = .idle
        agentPage = page
    }

    func useProvider(_ name: String) {
        state.chooseModel(name)
        showAgentPage(.picker)
        primary()
    }

    /// With a saved key, speech to text and the safety check can still use the network.
    static let demoLine = "Demo runs on this Mac and never acts. It shows a plan and where it would act. Pick a real model to get work done."

    static let firstLookHint = "A dry run with no model, no key and no permission: Compass turns the words into a "
        + "scroll and shows it. Nothing moves, nothing is captured and nothing leaves this Mac."

    /// What the first look did, in one line; nil before it ran.
    var firstLookLine: String? {
        switch state.firstLookState {
        case .idle: return nil
        case .running: return state.brainNote ?? "Starting Compass on this Mac"
        case .done:
            let time = state.firstLookMS.map { " in \($0) ms" } ?? ""
            return "Done\(time): \u{201C}\(AppState.instantDemoText)\u{201D} became a scroll, with no model. Dry run, nothing moved."
        case .failed(let why): return why
        }
    }

    /// "See it work first", before any choice: the instant dry run (OnboardingFlow.firstLookAllowed).
    @ViewBuilder var firstLookSection: some View {
        if state.firstLookAvailable || state.firstLookState != .idle {
            HStack(spacing: 10) {
                Button(state.firstLookState == .idle ? "See it work first: try \u{201C}\(AppState.instantDemoText)\u{201D}"
                                                     : "Try \u{201C}\(AppState.instantDemoText)\u{201D} again") {
                    state.runFirstLook()
                }
                .buttonStyle(OBTextButton(accent: true))
                .disabled(state.firstLook || !state.firstLookAvailable)
                .obControl("See it work first: try \(AppState.instantDemoText)", hint: Self.firstLookHint)
                if let line = firstLookLine {
                    Text(line).font(.callout).foregroundStyle(OB.ink2).lineLimit(2)
                        .obLabel(line)
                }
            }
        }
    }

    var agentStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch agentPage {
            case .picker, .others:
                providerList
                if agentPage == .others { firstLookSection }
            case .chatGPT:
                chatGPTSetup
            case .setup("Local"):
                let model = state.provider == "Local" ? state.model : ModelChoice.preselectedModel(provider: "Local")
                Text(BrainLaunch.localPullHint(model: model)).foregroundStyle(OB.ink2)
                Button("Use Ollama") { useProvider("Local") }
                    .buttonStyle(OBPrimaryButton())
                    .obControl("Use Ollama", hint: "Uses \(model) on this Mac")
            case .setup(let name):
                keySetup(BrainLaunch.provider(named: name))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { if state.agentAccounts.isEmpty && !isStatic { state.checkAgentAccounts() } }
    }

    var chatGPTStatus: String {
        switch state.agentAccounts[.codex] {
        case .signedIn: return "Signed in"
        case .checking, nil: return "Checking…"
        case .missing: return "Codex required"
        case .unknown, .timedOut: return "Check sign-in"
        default: return "Sign in"
        }
    }

    func providerStatus(_ name: String) -> String {
        guard let account = BrainLaunch.provider(named: name).keyAccount else { return "On this Mac" }
        if state.keyIsSaved(account) { return "Saved" }
        return name == "OpenAI" ? "Add key" : "API key required"
    }

    var providerList: some View {
        VStack(spacing: 0) {
            if agentPage == .picker {
                providerRow("ChatGPT", icon: "chatgpt", status: chatGPTStatus,
                            hint: "Use your ChatGPT plan through Codex") {
                    if state.agentAccounts[.codex] == .signedIn {
                        useProvider(ChatGPTPlan.providerName)
                    } else {
                        showAgentPage(.chatGPT)
                    }
                }
                rowDivider
            }
            ForEach(Self.manualProviders, id: \.value) { provider in
                let page = AgentPage.setup(provider.value)
                if page.parent == agentPage {
                    providerRow(provider.title, icon: providerIcon(provider.value), status: providerStatus(provider.value),
                                hint: "Set up \(page.title)") { showAgentPage(page) }
                    rowDivider
                }
            }
            if agentPage == .picker {
                providerRow("Other providers", icon: "ellipsis.circle", hint: "Gemini, OpenRouter, DeepSeek, Ollama or Demo") {
                    showAgentPage(.others)
                }
            } else {
                providerRow("Demo", icon: "play.circle", status: "Dry run only", hint: Self.demoLine) {
                    useProvider("Demo")
                }
            }
        }
        .background(OB.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(OB.line, lineWidth: 1).allowsHitTesting(false))
    }

    var rowDivider: some View { Rectangle().fill(OB.line).frame(height: 1).accessibilityHidden(true) }

    func providerIcon(_ provider: String) -> String {
        switch provider {
        case "Anthropic": return "claude"
        case "Gemini": return "sparkle"
        case "OpenRouter": return "arrow.triangle.branch"
        case "DeepSeek": return "water.waves"
        case "Local": return "desktopcomputer"
        default: return "key.horizontal"
        }
    }

    @ViewBuilder func providerMark(_ icon: String) -> some View {
        switch icon {
        case "chatgpt":
            Canvas { context, size in
                context.translateBy(x: size.width / 2, y: size.height / 2)
                var loop = Path()
                loop.move(to: CGPoint(x: 0, y: -5.2))
                loop.addLine(to: CGPoint(x: -9, y: 0))
                loop.addArc(center: CGPoint(x: -0.6, y: -8.6), radius: 8.4,
                            startAngle: .degrees(180), endAngle: .degrees(327), clockwise: false)
                for _ in 0..<6 {
                    context.stroke(loop, with: .color(OB.ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                    context.rotate(by: .degrees(60))
                }
            }
        case "claude":
            ZStack {
                ForEach(0..<6) { i in
                    Capsule().fill(Color(nsColor: NSColor(hex: 0xD97757)))
                        .frame(width: 3.6, height: 34)
                        .rotationEffect(.degrees(Double(i * 30 + 12)))
                }
            }
        default:
            Image(systemName: icon).font(.system(size: 28, weight: .medium))
                .foregroundStyle(icon == "ellipsis.circle" ? OB.ink2 : OB.ink)
                .scaleEffect(x: icon == "key.horizontal" ? -1 : 1)
        }
    }

    func providerRow(_ title: String, icon: String, status: String = "", hint: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 18) {
                providerMark(icon).frame(width: 36, height: 36)
                Text(title).font(.system(.title, weight: .semibold)).foregroundStyle(OB.ink)
                Spacer(minLength: 0)
                if !status.isEmpty { Text(status).font(.title2).foregroundStyle(OB.ink2) }
                Image(systemName: "chevron.right").font(.system(.title3, weight: .semibold)).foregroundStyle(OB.ink2)
            }
            .padding(.horizontal, 24)
            .frame(minHeight: agentPage == .picker ? 82 : 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .obControl(title, hint: hint, value: status)
    }

    @ViewBuilder var chatGPTSetup: some View {
        if state.agentAccounts[.codex] == .checking {
            Text("Checking for Codex…").foregroundStyle(OB.ink2)
        } else if state.agentAccounts[.codex] == .signedIn {
            Button("Continue with ChatGPT") { useProvider(ChatGPTPlan.providerName) }
                .buttonStyle(OBPrimaryButton())
                .obControl("Continue with ChatGPT", hint: "Use your ChatGPT plan through Codex")
        } else {
            Text(state.chatgptSignIn.summary).foregroundStyle(OB.ink2)
            ChatGPTSignInControls(state: state)
            if case .waiting = state.chatgptSigningIn {
                EmptyView()
            } else {
                Button("Check again") { state.checkAgentAccounts() }
                    .buttonStyle(OBTextButton(accent: true))
                    .obControl("Check again", hint: "Checks whether Codex is signed in with ChatGPT")
            }
        }
    }

    @ViewBuilder func keySetup(_ provider: BrainLaunch.Provider) -> some View {
        if let account = provider.keyAccount {
            if state.keyIsSaved(account) && !keyDraft.replacing {
                HStack(spacing: 16) {
                    Button("Use saved key") { useProvider(provider.name) }
                        .buttonStyle(OBPrimaryButton())
                        .keyboardShortcut(.defaultAction)
                        .obControl("Use saved key", hint: "Use the \(provider.name) key saved in Keychain")
                    Button("Replace key") { keyDraft.beginReplacement(); keyCheck = .idle }
                        .buttonStyle(OBTextButton())
                        .obControl("Replace key", hint: "Paste a new \(provider.name) key")
                }
            } else {
                Text("Compass checks your key and saves it in your login Keychain.")
                    .font(.body).foregroundStyle(OB.ink2)
                Group {
                    if isStatic {
                        OBFieldLook(text: "Paste your API key", placeholder: true)
                    } else {
                        SecureField("Paste your API key", text: $keyDraft.value)
                            .textFieldStyle(.roundedBorder).controlSize(.large)
                            .disabled(keyCheck == .checking)
                            .onSubmit { if keyDraft.canSave { keyCheck = .checking } }
                            .onChange(of: keyDraft.value) { _, _ in
                                if keyDraft.canSave, case .done = keyCheck { keyCheck = .idle }
                            }
                    }
                }
                .obControl("Paste your API key", hint: "Checked with \(provider.name) and saved in your login Keychain")
                HStack(spacing: 16) {
                    Button(keyCheck == .checking ? "Checking…" : "Save and continue") { keyCheck = .checking }
                        .buttonStyle(OBPrimaryButton())
                        .disabled(!keyDraft.canSave || keyCheck == .checking)
                        .obControl("Save and continue", hint: "Checks your key with \(provider.name) and saves it in Keychain")
                        .task(id: keyCheck) {
                            if keyCheck == .checking { await checkAndSaveKey(provider) }
                        }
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
            }
        }
    }

    func checkAndSaveKey(_ provider: BrainLaunch.Provider) async {
        let key = keyDraft.value
        let base = KeyCheck.vendor(provider: provider.name).flatMap { state.brainBaseURL(vendor: $0) }
        let cleartext = ProcessInfo.processInfo.environment["COMPASS_ALLOW_CLEARTEXT_BASE_URL"] == "1"
        let verdict = await KeyCheck.check(provider: provider.name, key: key, baseURL: base,
                                           allowCleartext: cleartext, send: Self.send)
        // Going back cancels the field's task. Never save a late reply for a discarded draft.
        guard !Task.isCancelled, agentPage == .setup(provider.name), keyDraft.value == key else { return }
        if verdict.saves { saveKey(provider, result: .done(verdict)) }
        else { keyCheck = .done(verdict) }
    }

    func saveKey(_ provider: BrainLaunch.Provider, result: KeyCheckPhase) {
        keyCheck = result
        guard let account = provider.keyAccount,
              keyDraft.save(using: { KeychainStore.save($0, account: account) }) else { return }
        state.keySaved(account: account, selectProvider: true)
        if result == .done(.valid) {
            showAgentPage(.picker)
            primary()
        }
    }

    static func send(_ request: URLRequest) async -> Int? {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }
}
