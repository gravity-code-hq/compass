import Testing
@testable import CompassCore

@Test func configuredProvidersGoStraightToPermissions() {
    #expect(OnboardingStep.allCases == [.agent, .permissions])
    #expect(OnboardingFlow.resume(saved: nil, hasProvider: true).step == .permissions)
    #expect(OnboardingFlow.resume(saved: nil, hasProvider: false).step == .agent)
}

@Test func connectingOrDeferringAnAccountNeverFinishesSetup() {
    for covered in [true, false] {
        var flow = OnboardingFlow()
        flow.next(consentCovered: covered)
        #expect(flow.step == .permissions)
        #expect(!flow.finished)
    }
}

@Test func nothingCanFinishBeforeConsentFromAnyEntryPoint() {
    for saved in [nil, "agent", "share", "permissions", "voice", "practice", "unknown"] {
        for ready in [true, false] {
            var flow = OnboardingFlow.resume(saved: saved, hasProvider: ready)
            for _ in 0..<3 {
                flow.next(consentCovered: false)
                #expect(!flow.finished)
                #expect(flow.step == .permissions)
            }
            flow.next(consentCovered: true)
            #expect(flow.finished)
        }
    }
}

@Test func changingProvidersRechecksConsent() {
    var flow = OnboardingFlow(step: .permissions)
    flow.changeProvider()
    #expect(flow.step == .agent)
    flow.next(consentCovered: true)
    flow.next(consentCovered: false)
    #expect(!flow.finished)
    flow.next(consentCovered: true)
    #expect(flow.finished)
    flow.changeProvider()
    #expect(flow.step == .permissions)
}

@Test func aRelaunchResumesAtTheCurrentOrLegacyPage() {
    for key in ["share", "permissions", "voice", "practice"] {
        #expect(OnboardingFlow.resume(saved: key, hasProvider: false).step == .permissions)
    }
    #expect(OnboardingFlow.resume(saved: "agent", hasProvider: true).step == .agent)
}
