import AppKit
import CompassClient
import CompassCore
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var state: AppState
    @StateObject var perms = PermissionsModel()
    @ViewState var flow: OnboardingFlow
    @ViewState var provider: String
    @ViewState var keyDraft = KeychainDraft()
    @ViewState var keyCheck: KeyCheckPhase
    @Environment(\.onboardingStatic) var isStatic
    @ScaledMetric(relativeTo: .largeTitle) var titleSize: CGFloat = 25

    /// Screenshots only, in the order Accessibility, Screen Recording.
    var previewGrants: [Bool]?
    var finish: () -> Void

    static let size = CGSize(width: 550, height: 466)

    init(state: AppState, flow: OnboardingFlow? = nil, previewGrants: [Bool]? = nil,
         keyCheck: KeyCheckPhase = .idle, provider: String? = nil, finish: @escaping () -> Void = {}) {
        self.state = state
        _flow = State(initialValue: flow ?? Self.initialFlow(state))
        _provider = State(initialValue: provider ?? Self.initialProvider(state))
        _keyCheck = State(initialValue: keyCheck)
        self.previewGrants = previewGrants
        self.finish = finish
    }

    static func hasProvider(_ state: AppState) -> Bool {
        let current = BrainLaunch.provider(named: state.provider)
        return state.useChatGPTPlan ? state.chatgptSignIn.usable
            : !current.scripted && (current.keyAccount.map(state.keyIsSaved) ?? true)
    }

    static func initialFlow(_ state: AppState) -> OnboardingFlow {
        .resume(saved: state.onboarded ? nil : state.onboardingResumeStep, hasProvider: hasProvider(state))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "location.north.circle.fill").font(.system(size: 27))
                    .foregroundStyle(OB.accentText).accessibilityHidden(true)
                Text(flow.step.name).font(.system(size: titleSize, weight: .bold)).tracking(-0.5)
                    .foregroundStyle(OB.ink).obLabel(flow.step.name).accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, 30).padding(.top, 38).padding(.bottom, 16)
            if isStatic {
                content.frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView { content }.id(flow.step)
            }
            Rectangle().fill(OB.line).frame(height: 1).accessibilityHidden(true)
            HStack {
                if flow.step == .agent {
                    let title = Self.hasProvider(state) ? "Cancel" : "Set up later"
                    Button(title) {
                        resetDraft()
                        provider = Self.initialProvider(state)
                        advance()
                    }
                    .buttonStyle(OBTextButton()).keyboardShortcut(.cancelAction)
                    .obControl(title, hint: "Keep the existing provider and review permissions")
                    Spacer()
                    agentAction
                } else {
                    Text("Press Esc twice to stop Compass.").font(.callout).foregroundStyle(OB.ink2)
                        .obLabel("Press Escape twice to stop Compass.")
                    Spacer()
                    let title = state.disclosureAccepted ? "Open Compass" : "Agree and open Compass"
                    let hint = state.disclosureAccepted ? "Open the command box" : "Accept sharing and open the command box"
                    continueButton(title, hint: hint) {
                        if !state.disclosureAccepted { state.acceptDisclosure() }
                        advance()
                    }
                }
            }
            .padding(.horizontal, 30).padding(.vertical, 15)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(OB.surface).ignoresSafeArea()
        .onAppear {
            guard !isStatic else { return }
            perms.poll()
            remember()
        }
        .onDisappear { perms.stopPolling() }
        .onChange(of: flow.step) { _, _ in if !isStatic { remember() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            perms.refresh()
        }
    }

    var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if flow.step == .agent { agentStep } else { permissionsStep }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 30).padding(.bottom, 14)
    }

    func remember() {
        if !state.onboarded { state.onboardingResumeStep = flow.step.key }
    }

    func advance() {
        flow.next(consentCovered: state.disclosureAccepted)
        guard flow.finished else { return }
        state.onboarded = true
        state.onboardingResumeStep = nil
        finish()
    }

    func continueButton(_ title: String, hint: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(OBPrimaryButton()).keyboardShortcut(.defaultAction)
            .obControl(title, hint: hint)
    }

    @ViewBuilder var permissionsStep: some View {
        HStack(spacing: 6) {
            Text(Self.hasProvider(state) ? "Using \(Self.providerName(state.provider))" : "No AI connected")
                .font(.body).foregroundStyle(OB.ink2)
            Button("Change") {
                provider = Self.initialProvider(state)
                flow.changeProvider()
            }
            .buttonStyle(OBTextButton(accent: true))
            .obControl("Change", hint: "Choose another AI provider")
        }
        VStack(spacing: 0) {
            permissionRow("hand.tap.fill", ControlPermission.name(),
                          ControlPermission.note() ?? "Click and type for you.",
                          allowed: previewGrants?[0] ?? perms.accessibility, pane: "Privacy_Accessibility")
            OBSeparator()
            permissionRow("rectangle.dashed.badge.record", "Screen Recording", "See what’s on your screen.",
                          allowed: previewGrants?[1] ?? perms.screen, pane: "Privacy_ScreenCapture")
        }
        .obGroup()
        if !state.disclosureAccepted {
            VStack(alignment: .leading, spacing: 6) {
                Text(state.disclosureText).font(.body).foregroundStyle(OB.ink).lineSpacing(2)
                    .textSelection(.enabled).obLabel(state.disclosureText)
                if let new = state.disclosureNewLine {
                    Text(new).fontWeight(.semibold).foregroundStyle(OB.ink)
                }
                Text(state.captureMode == .screen
                     ? "Limit screen sharing to one app in Settings → Privacy."
                     : state.sendingText)
            }
            .font(.callout).foregroundStyle(OB.ink2).fixedSize(horizontal: false, vertical: true)
        }
    }

    func permissionRow(_ icon: String, _ name: String, _ detail: String, allowed: Bool, pane: String) -> some View {
        OBRow(title: name, detail: detail) {
            Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(OB.ink)
        } accessory: {
            if allowed {
                Label("Allowed", systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon)
                    .font(.system(.body, weight: .medium)).foregroundStyle(OB.ok)
                    .obLabel("\(name): allowed")
            } else {
                Button("Open Settings") { PermissionsModel.open(pane) }
                    .buttonStyle(OBSecondaryButton())
                    .obControl("Open System Settings for \(name)", hint: "Turn on Compass in Privacy & Security → \(name)")
            }
        }
    }
}

// MARK: - Environment

private struct OnboardingStaticKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True while rendering onboarding to PNG: AppKit-backed controls are
    /// drawn as lookalikes, which ImageRenderer can draw.
    var onboardingStatic: Bool {
        get { self[OnboardingStaticKey.self] }
        set { self[OnboardingStaticKey.self] = newValue }
    }
}

/// A text field or menu drawn in SwiftUI (PNG renderer only).
struct OBFieldLook: View {
    let text: String
    var placeholder = false
    var mono = false
    var menu = false
    var body: some View {
        HStack {
            Text(text).font(mono ? .system(.body, design: .monospaced) : .body)
                .foregroundStyle(placeholder ? OB.ink2 : OB.ink).lineLimit(1)
            Spacer(minLength: 4)
            if menu { Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(OB.ink2) }
        }
        .padding(.horizontal, 8).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 6).fill(OB.surface))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(OB.line, lineWidth: 1))
    }
}
