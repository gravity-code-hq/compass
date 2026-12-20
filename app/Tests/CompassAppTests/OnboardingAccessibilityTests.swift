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

@Test func onboardingControlsStandOut() {
    #expect(OB.contrast(OB.accentTextHex.dark, OB.cardHex.dark) >= 3)
    #expect(OB.contrast(OB.accentTextHex.light, OB.cardHex.light) >= 3)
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
func spoken(_ step: OnboardingStep, _ state: AppState, provider: String? = nil) async -> [OBAccessibilityLog.Entry] {
    try? await Task.sleep(nanoseconds: 2_000_000)
    _ = NSApplication.shared
    OBAccessibilityLog.entries = []
    OBAccessibilityLog.recording = true
    defer { OBAccessibilityLog.recording = false }
    let r = ImageRenderer(content: OnboardingView(state: state, flow: .init(step: step), previewGrants: [true, false], provider: provider)
        .environment(\.onboardingStatic, true))
    r.scale = 0.25  // only the view bodies matter here, not the pixels
    let image = r.cgImage
    #expect(image != nil, "\(step.name): did not render")
    return OBAccessibilityLog.entries
}

/// What each screen must give VoiceOver, controls and text.
let expectedLabels: [OnboardingStep: [String]] = [
    .agent: ["Connect your AI", "Provider", "Paste your OpenAI API key", "Save and continue", "Get a key"],
    .permissions: ["Set up Compass", "Accessibility: allowed", "Open System Settings for Screen Recording",
                   "Press Escape twice to stop Compass", "Open Compass"],
]

@MainActor
@Test func everyOnboardingScreenGivesVoiceOverLabelsAndHints() async {
    let state = onboardingState()
    for step in OnboardingStep.allCases {
        let entries = await spoken(step, state)
        let labels = entries.map(\.label)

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
@Test func setupOnlyOffersTheConnectionAndScreenControls() async {
    let state = onboardingState()
    let controls = Set(await spoken(.permissions, state).filter(\.control).map(\.label))
    #expect(controls == ["Change", "Open System Settings for Screen Recording", "Open Compass"])
    #expect(state.voiceOn)
}

@MainActor
@Test func setupUsesAnExistingProviderWithoutShowingThePicker() {
    let state = onboardingState()
    #expect(OnboardingView.initialFlow(state).step == .agent)
    state.keyIsSaved = { $0 == "OPENAI_API_KEY" }
    #expect(OnboardingView.initialFlow(state).step == .permissions)
    state.provider = ChatGPTPlan.providerName
    #expect(OnboardingView.initialFlow(state).step == .permissions)
    state.chatgptSignIn = .signedOut
    #expect(OnboardingView.initialFlow(state).step == .agent)
    state.provider = "Local"
    #expect(OnboardingView.initialFlow(state).step == .permissions)
}

@MainActor
@Test func permissionsAsksForConsentWithoutASharingPicker() async {
    let state = onboardingState()
    state.consent = Disclosure.Consent()
    #expect(state.captureMode == .screen)
    let entries = await spoken(.permissions, state)
    #expect(entries.contains { $0.label == state.disclosureText })
    #expect(entries.contains { $0.control && $0.label == "Agree and open Compass" })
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
@Test func changingThePickerDoesNotSwitchTheRunningModelOrMixCredentials() async {
    let state = onboardingState()
    state.provider = ChatGPTPlan.providerName
    state.model = "default"
    state.keyIsSaved = { $0 == "OPENAI_API_KEY" }
    let saved = await spoken(.agent, state, provider: "OpenAI").filter(\.control).map(\.label)
    #expect(saved.contains("Replace key") && saved.contains("Continue"))
    #expect(!saved.contains("Paste your OpenAI API key"))
    let claude = await spoken(.agent, state, provider: "Anthropic").filter(\.control).map(\.label)
    #expect(claude.contains("Paste your Anthropic API key"))
    #expect(!claude.contains("Replace key"))
    #expect(claude.contains("Save and continue") && !claude.contains("Continue"))
    #expect(state.provider == ChatGPTPlan.providerName && state.model == "default")
}

@MainActor
@Test func everyKeyProviderHasItsOwnFieldAndSaveAction() async {
    let state = onboardingState()
    for provider in BrainLaunch.providers where provider.keyAccount != nil {
        let controls = Set(await spoken(.agent, state, provider: provider.name).filter(\.control).map(\.label))
        #expect(controls.filter { $0.hasPrefix("Paste your") } == ["Paste your \(provider.name) API key"])
        #expect(controls.contains("Save and continue") && !controls.contains("Continue"))
    }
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
