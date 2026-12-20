import Foundation

public enum OnboardingStep: String, CaseIterable, Sendable {
    case agent, permissions

    public var key: String { rawValue }
    public var name: String { self == .agent ? "Connect your AI" : "Set up Compass" }
}

/// Skip account setup when the app already has a provider. Finishing always
/// checks consent for the current recipients, including after a provider change.
public struct OnboardingFlow: Equatable, Sendable {
    public private(set) var step: OnboardingStep
    public private(set) var finished = false

    public init(step: OnboardingStep = .agent) {
        self.step = step
    }

    public static func resume(saved: String?, hasProvider: Bool) -> Self {
        switch saved {
        case "agent": return Self()
        case "share", "permissions", "voice", "practice": return Self(step: .permissions)
        default: return Self(step: hasProvider ? .permissions : .agent)
        }
    }

    public mutating func changeProvider() {
        if !finished { step = .agent }
    }

    public mutating func next(consentCovered: Bool) {
        switch step {
        case .agent: step = .permissions
        case .permissions: finished = finished || consentCovered
        }
    }

    /// Local-only dry runs are isolated from normal sessions.
    public static func firstLookAllowed(autoStartBrain: Bool, brainURL: String, sessionOpen: Bool) -> Bool {
        autoStartBrain && BrainLaunch.localEndpoint(brainURL) != nil && !sessionOpen
    }

    /// The model the first look's brain runs: scripted, no key, no network.
    public static let firstLookProvider = "Demo"
}
