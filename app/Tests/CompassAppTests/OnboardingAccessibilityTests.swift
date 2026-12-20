import AppKit
import CompassClient
import CompassCore
import SwiftUI
import Testing
@testable import CompassApp

// MARK: - Contrast (WCAG 2.1 AA)

@Test func onboardingTextMeetsAAContrastInLightAndDark() {
    #expect(abs(OB.contrast(0x000000, 0xFFFFFF) - 21) < 0.01)
    for p in OB.textPairs {
        let light = OB.contrast(p.text.light, p.on.light)
        let dark = OB.contrast(p.text.dark, p.on.dark)
        #expect(light >= 4.5, "\(p.name), light: \(light)")
        #expect(dark >= 4.5, "\(p.name), dark: \(dark)")
    }
}

@Test func heroTextAndControlsStandOut() {
    // The welcome's words sit on the sky; every stop of it passes AA.
    for stop in OB.skyLight { #expect(OB.contrast(OB.heroInkHex.light, stop) >= 4.5) }
    for stop in OB.skyDark { #expect(OB.contrast(OB.heroInkHex.dark, stop) >= 4.5) }
    // Buttons and selected borders against the page: 3:1 for non-text (WCAG 1.4.11).
    #expect(OB.contrast(OB.actionHex.light, OB.surfaceHex.light) >= 3)
    #expect(OB.contrast(OB.actionHex.dark, OB.surfaceHex.dark) >= 3)
    #expect(OB.contrast(OB.okHex.light, OB.cardHex.light) >= 3)
    #expect(OB.contrast(OB.okHex.dark, OB.cardHex.dark) >= 3)
}

// MARK: - VoiceOver labels on every screen
//
// SwiftUI builds its AppKit accessibility tree only for a connected
// accessibility client, so a test process sees an empty tree. Instead every
// onboarding control sets its label and hint through `obControl` (and every
// heading or status through `obLabel`), which records what it set while the
// real view body runs. Each screen is rendered once and the record checked.

@MainActor
func onboardingState() -> AppState {
    KeychainStore.service = "ai.compass.onboarding-tests"  // never the real keys
    let suite = "ai.compass.app.onboarding-tests"
    let store = UserDefaults(suiteName: suite)!  // never the real settings
    store.removePersistentDomain(forName: suite)
    let s = AppState(store: store)
    s.keyIsSaved = { _ in false }
    s.chatgptSignIn = .chatgpt  // no `codex` process in tests
    s.agentAccounts = [.codex: .signedIn, .claude: .missing, .antigravity: .missing]  // no CLI runs in tests
    s.provider = "OpenAI"
    s.model = "gpt-6-luna"
    s.voiceOn = true
    s.consent = Disclosure.Consent(accepted: Set(s.recipients(includeLive: false)))
    return s
}

/// Renders one screen and returns what it gave VoiceOver. Yields the main
/// actor first, so tests in other suites waiting on the main queue keep running.
@MainActor
func spoken(_ step: OnboardingStep, _ state: AppState, page: AgentPage = .picker) async -> [OBAccessibilityLog.Entry] {
    try? await Task.sleep(nanoseconds: 2_000_000)
    _ = NSApplication.shared
    OBAccessibilityLog.entries = []
    OBAccessibilityLog.recording = true
    defer { OBAccessibilityLog.recording = false }
    let r = ImageRenderer(content: OnboardingView(state: state, flow: .walked(to: step), previewGrants: [true, false, false], agentPage: page)
        .environment(\.onboardingStatic, true))
    r.scale = 0.25  // only the view bodies matter here, not the pixels
    let image = r.cgImage
    #expect(image != nil, "\(step.name): did not render")
    return OBAccessibilityLog.entries
}

/// What each screen must give VoiceOver, controls and text.
let expectedLabels: [OnboardingStep: [String]] = [
    .agent: ["Step 1 of 3: Agent", "Choose your AI", "ChatGPT", "OpenAI API key", "Claude", "Other providers", "Skip"],
    .permissions: ["Step 2 of 3: Permissions", "Let Compass see, hear and act", "Accessibility: ", "Screen Recording: ",
                   "Microphone: ", "Back", "Continue"],
    .voice: ["Step 3 of 3: Voice", "Talk to it", "to talk, in any app", "cloud transcription", "Also speak replies",
             "Play a test reply", "Skip", "Continue"],
    .practice: ["Practice, optional", "Try it safely", "Show me", "Practice: ", "on your screen", "Mode: Background",
                "Mode: Guide", "Press Escape twice to stop everything", "asks first", "to open Compass from any app",
                "Open Compass at login", "Remember my recent tasks", "Back", "Done"],
]

@MainActor
@Test func everyOnboardingScreenGivesVoiceOverLabelsAndHints() async {
    let state = onboardingState()
    for step in OnboardingStep.allCases {
        let entries = await spoken(step, state)
        let labels = entries.map(\.label)
        if step == .voice {
            #expect(!labels.contains { $0.contains("Download") || $0.contains("On this Mac") })
        }
        #expect(entries.contains { $0.control }, "\(step.name): no controls")
        for want in expectedLabels[step] ?? [] {
            #expect(labels.contains { $0.contains(want) }, "\(step.name): nothing labelled \"\(want)\"")
        }
        for e in entries {
            #expect(!e.label.isEmpty, "\(step.name): an element with no label")
            if e.control { #expect(!(e.hint ?? "").isEmpty, "\(step.name): \"\(e.label)\" has no hint") }
        }
    }
}

@MainActor
@Test func skipIsNeverOfferedOnPermissions() async {
    let state = onboardingState()
    for step in OnboardingStep.allCases {
        let offersSkip = await spoken(step, state).contains { $0.control && $0.label == "Skip" }
        #expect(offersSkip == OnboardingFlow.walked(to: step).canSkip, "\(step.name)")
        if step == .permissions { #expect(!offersSkip, "\(step.name) offers Skip") }
    }
}

@MainActor
@Test func permissionsAsksForConsentWithoutASharingPicker() async {
    let state = onboardingState()
    state.consent = Disclosure.Consent()
    #expect(state.captureMode == .screen)
    let entries = await spoken(.permissions, state)
    #expect(entries.contains { $0.label == state.disclosureText })
    #expect(entries.contains { $0.control && $0.label == "Agree and continue" })
    #expect(!entries.contains { $0.control && $0.label.hasPrefix("Share:") })
    #expect(!state.disclosureAccepted)
}

@MainActor
@Test func privateModeSurvivesRerunningOnboarding() async {
    let original = onboardingState()
    original.onboarded = true
    original.captureMode = .app
    original.privateApp = "Safari"
    let state = AppState(store: original.defaults)
    state.keyIsSaved = { _ in false }
    state.consent = Disclosure.Consent()
    let entries = await spoken(.permissions, state)
    #expect(!entries.contains { $0.control && $0.label.contains("App to share") })
    #expect(state.captureMode == .app)
    #expect(state.sharedApp == "Safari")
}

@MainActor
@Test func pickerKeepsChatGPTAndOpenAIKeysSeparate() async {
    let state = onboardingState()
    for saved in [false, true] {
        state.keyIsSaved = { saved && $0 == "OPENAI_API_KEY" }
        let view = OnboardingView(state: state)
        #expect(view.chatGPTStatus == "Signed in")
        #expect(view.providerStatus("OpenAI") == (saved ? "Saved" : "Add key"))
        #expect(view.providerStatus("Anthropic") == "API key required")
        let entries = await spoken(.agent, state)
        let controls = entries.filter(\.control).map(\.label)
        #expect(Set(controls) == ["Skip", "ChatGPT", "OpenAI API key", "Claude", "Other providers"])
        let setup = await spoken(.agent, state, page: .setup("OpenAI")).filter(\.control).map(\.label)
        #expect(setup.contains("Back"))
        #expect(setup.contains("Use saved key") == saved)
        #expect(setup.contains("Replace key") == saved)
        #expect(setup.contains("Paste your API key") == !saved)
        #expect(setup.contains("Save and continue") == !saved)
    }
}

@MainActor
@Test func providerDetailsAreIndependentOfTheCurrentChoice() async {
    let state = onboardingState()
    state.provider = ChatGPTPlan.providerName
    state.model = "default"
    state.agentAccounts = [.codex: .signedOut, .claude: .signedIn]
    state.chatgptSignIn = .signedOut
    state.keyIsSaved = { $0 == "OPENAI_API_KEY" }
    let chat = await spoken(.agent, state, page: .chatGPT).map(\.label)
    #expect(chat.contains("Check again"))
    #expect(!chat.contains("Continue with ChatGPT"))
    let claude = await spoken(.agent, state, page: .setup("Anthropic")).map(\.label)
    #expect(claude.contains("Anthropic API key"))
    #expect(claude.contains("Paste your API key"))
    #expect(!claude.contains("Use saved key"))
    let others = await spoken(.agent, state, page: .others).filter(\.control).map(\.label)
    #expect(Set(others) == ["Back", "Gemini", "OpenRouter", "DeepSeek", "Ollama", "Demo", "See it work first: try scroll down"])
    #expect(AgentPage.setup("Gemini").parent == .others)
    #expect(AgentPage.setup("OpenAI").parent == .picker)
    #expect(AgentPage.setup("Anthropic").parent == .picker)
    #expect(state.provider == ChatGPTPlan.providerName && state.model == "default")
}

@MainActor
@Test func savingAnOnboardingKeySelectsItsProviderOnce() {
    let state = onboardingState()
    state.provider = ChatGPTPlan.providerName
    var changes = 0
    state.applyBrainSettings = { changes += 1 }
    state.keySaved(account: "OPENAI_API_KEY", selectProvider: true)
    #expect(state.provider == "OpenAI")
    #expect(state.model == ModelChoice.preselectedModel(provider: "OpenAI"))
    #expect(changes == 1)
    state.keySaved(account: "ANTHROPIC_API_KEY")
    #expect(state.provider == "OpenAI")
}
