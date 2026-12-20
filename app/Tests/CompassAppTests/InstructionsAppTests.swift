import Foundation
import CompassClient
import CompassCore
import Testing
@testable import CompassApp

/// An AppState on throwaway settings whose brain is never started: the
/// "is our brain running" answer and the restart are replaced.
@MainActor
private func instructionsState(_ suite: String, fresh: Bool = true, brainRunning: Bool = false)
    -> (state: AppState, restarts: () -> Int) {
    KeychainStore.service = "ai.compass.instructions-tests"
    let store = UserDefaults(suiteName: suite)!
    if fresh { store.removePersistentDomain(forName: suite) }
    let s = AppState(store: store)
    s.keyIsSaved = { _ in false }
    s.recordReadiness = { _ in }
    s.tasks = []
    s.provider = "OpenAI"
    s.model = "gpt-6-luna"
    s.brainBaseEnvironment = ["PATH": "/usr/bin"]
    s.brainIsRunning = { brainRunning }
    var count = 0
    s.applyBrainSettings = { count += 1 }
    return (s, { count })
}

@MainActor @Test func savedInstructionsReachTheBrainsEnvironmentAndSurviveARelaunch() {
    let suite = "ai.compass.app.instructions-saved-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let (state, _) = instructionsState(suite)
    #expect(state.instructions.isEmpty)
    #expect(state.brainEnvironment[BrainLaunch.instructionsEnv] == nil)

    #expect(state.saveInstructions("  Answer in French.\n"))
    #expect(state.instructions == "Answer in French.")
    #expect(state.brainEnvironment == ["PATH": "/usr/bin", "COMPASS_INSTRUCTIONS": "Answer in French."])

    let (relaunched, _) = instructionsState(suite, fresh: false)
    #expect(relaunched.instructions == "Answer in French.")
    #expect(relaunched.brainEnvironment["COMPASS_INSTRUCTIONS"] == "Answer in French.")

    #expect(relaunched.saveInstructions(""))
    #expect(relaunched.brainEnvironment["COMPASS_INSTRUCTIONS"] == nil)
}

@MainActor @Test func changingTheInstructionsRestartsTheBrainTheAppStarted() {
    let suite = "ai.compass.app.instructions-restart-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let (state, restarts) = instructionsState(suite, brainRunning: true)
    #expect(state.saveInstructions("Answer in French"))
    #expect(restarts() == 1)
    #expect(state.saveInstructions("Answer in French  "))
    #expect(restarts() == 1, "the same text again restarts nothing")
    #expect(state.saveInstructions("Answer in Spanish"))
    #expect(restarts() == 2)
    #expect(state.saveInstructions(""))
    #expect(restarts() == 3, "removing them restarts too: the brain must forget them")
}

@MainActor @Test func withNoBrainOfOursRunningNothingIsRestarted() {
    let suite = "ai.compass.app.instructions-idle-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let (state, restarts) = instructionsState(suite, brainRunning: false)
    #expect(state.saveInstructions("Answer in French"))
    #expect(restarts() == 0)
    #expect(state.brainEnvironment["COMPASS_INSTRUCTIONS"] == "Answer in French", "the next start has them")
}

@MainActor @Test func instructionsOverTheLimitAreNotSaved() {
    let suite = "ai.compass.app.instructions-limit-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let (state, restarts) = instructionsState(suite, brainRunning: true)
    #expect(state.saveInstructions("Keep it short"))
    #expect(!state.saveInstructions(String(repeating: "a", count: BrainLaunch.maxInstructionsChars + 1)))
    #expect(state.instructions == "Keep it short")
    #expect(restarts() == 1)
    #expect(state.saveInstructions(String(repeating: "a", count: BrainLaunch.maxInstructionsChars)))
    #expect(state.brainEnvironment["COMPASS_INSTRUCTIONS"]?.unicodeScalars.count == 1_500)
}

@MainActor @Test func theFirstLookBrainGetsNoInstructionsAndAnInheritedVariableIsDropped() {
    let suite = "ai.compass.app.instructions-firstlook-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let (state, _) = instructionsState(suite)
    state.brainBaseEnvironment = ["COMPASS_INSTRUCTIONS": "from a shell"]
    #expect(state.brainEnvironment["COMPASS_INSTRUCTIONS"] == nil, "the field is empty: nothing is passed")
    state.saveInstructions("Answer in French")
    #expect(state.brainEnvironment["COMPASS_INSTRUCTIONS"] == "Answer in French")
    state.firstLook = true  // the scripted Demo model, before the consent
    #expect(state.brainEnvironment["COMPASS_INSTRUCTIONS"] == nil)
}

/// The app's own start path, up to the point where a process would start:
/// with no brain installed nothing runs, and the environment the start would
/// have used is checked.
@MainActor @Test func startingTheBrainHandsItTheInstructions() async {
    let suite = "ai.compass.app.instructions-launch-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let (state, _) = instructionsState(suite)
    state.brainBaseEnvironment = ["PATH": "/usr/bin", "COMPASS_INSTRUCTIONS": "from a shell"]
    state.brainKeys = { _ in [:] }
    state.brain.install = BrainLaunch.Install(python: "/nonexistent/compass/python", root: "/nonexistent/compass")
    state.brain.bundlePath = "/nonexistent/Compass.app"
    state.saveInstructions("Answer in French")

    var port = 0
    for _ in 0..<20 {
        port = Int.random(in: 20000...40000)
        if !BrainProcess.listening(host: "127.0.0.1", port: port) { break }
    }
    var outcome: BrainProcess.Outcome?
    state.ensureBrain("ws://127.0.0.1:\(port)/v1/session") { outcome = $0 }
    let deadline = Date().addingTimeInterval(10)
    // The answer comes on the main queue: sleeping lets it in.
    while outcome == nil, Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }

    #expect(outcome == .failed(BrainLaunch.notInstalledMessage), "no brain is installed there: nothing was started")
    #expect(!state.brain.running)
    #expect(state.brain.baseEnvironment == ["PATH": "/usr/bin", "COMPASS_INSTRUCTIONS": "Answer in French"])
}

@MainActor @Test func settingsSayWhereTheInstructionsGoAndWhenTheyDoNotApply() {
    let suite = "ai.compass.app.instructions-disclosure-tests"
    defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
    let (state, _) = instructionsState(suite)
    #expect(state.instructionsSentLine == nil, "no instructions: nothing to say")
    let before = state.disclosureText

    state.saveInstructions("Answer in French")
    #expect(state.instructionsSentLine == "Your standing instructions go to OpenAI, the planner model, with every request.")
    #expect(state.disclosureText == before + " " + state.instructionsSentLine!)
    #expect(state.instructionsNotAppliedNote == nil)

    // The user runs their own brain: the app passes nothing, and says so.
    state.autoStartBrain = false
    #expect(state.instructionsSentLine == nil)
    #expect(state.disclosureText == before)
    #expect(state.instructionsNotAppliedNote?.contains("Not used now") == true)
}
