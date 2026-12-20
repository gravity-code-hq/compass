import AppKit
import CompassClient
import CompassCore
import SwiftUI

/// `CompassApp --render-onboarding DIR`: every onboarding screen to PNG with
/// SwiftUI's ImageRenderer, light and dark, at 2x. Needs no visible screen,
/// no window server capture, no brain, no microphone. A throwaway Keychain
/// service is used so no real key is read, and settings live in a throwaway suite.
@MainActor
enum OnboardingRender {
    struct Shot {
        let name: String
        let step: OnboardingStep
        var grants = [false, false]
        var keyCheck: KeyCheckPhase = .idle
        var provider: String?
        var setup: (AppState) -> Void = { _ in }
    }

    nonisolated static func step(named n: String) -> OnboardingStep {
        n == "agent" || n == "model" ? .agent : .permissions
    }

    static let shots: [Shot] = [
        Shot(name: "setup", step: .permissions) { s in
            s.chatgptSignIn = .chatgpt
            s.provider = ChatGPTPlan.providerName
            s.model = "default"
        },
        Shot(name: "setup-allowed", step: .permissions, grants: [true, true]) { s in
            s.keyIsSaved = { $0 == "OPENAI_API_KEY" }
        },
        Shot(name: "connect", step: .agent) { s in s.provider = "Demo" },
        Shot(name: "connect-error", step: .agent, keyCheck: .done(.refused), provider: "Anthropic"),
    ]

    /// Reset before each preview so previous provider choices never leak through.
    static func reset(_ s: AppState) {
        s.keyIsSaved = { _ in false }  // a first launch: no key saved, no Keychain read
        s.provider = "OpenAI"
        s.model = "gpt-6-luna"
        s.chatgptSignIn = .missing
        s.captureMode = .screen
        s.privateApp = ""
        s.mode = .background
        s.voiceOn = false
        s.confirmRisky = true
        s.demo = .idle
        s.consent = Disclosure.Consent()
    }

    static func run(to dir: String) -> Bool {
        KeychainStore.service = "ai.compass.onboarding-render"
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let out = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // Settings in a throwaway suite, removed afterwards: the user's own are never read or written.
        guard let store = UserDefaults(suiteName: suite) else { return false }
        store.removePersistentDomain(forName: suite)
        AppState.store = store
        HistoryStore.enabled = false
        defer { store.removePersistentDomain(forName: suite) }
        let state = AppState.shared
        var ok = true
        for shot in shots {
            for scheme in [ColorScheme.light, .dark] {
                reset(state)
                shot.setup(state)
                let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                app.appearance = appearance
                let view = OnboardingView(state: state, flow: .init(step: shot.step),
                                          previewGrants: shot.grants,
                                          keyCheck: shot.keyCheck, provider: shot.provider)
                    .environment(\.onboardingStatic, true)
                    .environment(\.colorScheme, scheme)
                let r = ImageRenderer(content: view)
                r.scale = 2
                var image: CGImage?
                (appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance { image = r.cgImage }
                let file = out.appendingPathComponent("\(shot.name)-\(scheme == .dark ? "dark" : "light").png")
                guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]),
                      (try? png.write(to: file)) != nil else {
                    print("failed \(file.path)")
                    ok = false
                    continue
                }
                print(file.path)
            }
        }
        return ok
    }

    static let suite = "ai.compass.app.onboarding-render"
}
