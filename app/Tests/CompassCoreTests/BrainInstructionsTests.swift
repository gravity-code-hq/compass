import Foundation
import Testing
@testable import CompassCore

/// Standing instructions on their way to the brain the app starts: the
/// launch environment, the limit and the wording. No process is started.
@Suite struct BrainInstructionsTests {
    @Test func theLimitIsTheBrains() {
        // MAX_INSTRUCTIONS_CHARS in src/compass/config.py.
        #expect(BrainLaunch.maxInstructionsChars == 1_500)
        #expect(BrainLaunch.instructionsEnv == "COMPASS_INSTRUCTIONS")
    }

    @Test func theLaunchEnvironmentCarriesTheInstructions() {
        let base = ["PATH": "/usr/bin", "COMPASS_PROVIDER": "ollama:m"]
        let env = BrainLaunch.environment(base: base, instructions: "  Answer in French.\nNever close my editor.\n")
        #expect(env["COMPASS_INSTRUCTIONS"] == "Answer in French.\nNever close my editor.")
        #expect(env["PATH"] == "/usr/bin" && env["COMPASS_PROVIDER"] == "ollama:m", "nothing else changes")
        #expect(env.count == base.count + 1)
    }

    @Test func noInstructionsMeansNoVariableEvenAnInheritedOne() {
        #expect(BrainLaunch.environment(base: ["PATH": "/usr/bin"], instructions: "")["COMPASS_INSTRUCTIONS"] == nil)
        #expect(BrainLaunch.environment(base: [:], instructions: " \n\t ")["COMPASS_INSTRUCTIONS"] == nil)
        // The app was opened from a shell that exports the variable: Settings decides, not the shell.
        let inherited = ["COMPASS_INSTRUCTIONS": "from a shell", "HOME": "/Users/x"]
        #expect(BrainLaunch.environment(base: inherited, instructions: "") == ["HOME": "/Users/x"])
        #expect(BrainLaunch.environment(base: inherited, instructions: "Mine")["COMPASS_INSTRUCTIONS"] == "Mine")
    }

    @Test func theBrainNeverGetsMoreThanItAccepts() {
        // The brain counts code points and refuses to start with more than 1,500.
        let long = String(repeating: "a", count: 1_600)
        #expect(BrainLaunch.environment(base: [:], instructions: long)["COMPASS_INSTRUCTIONS"]?.unicodeScalars.count == 1_500)
        // One family emoji is 7 code points but 1 Swift Character.
        let family = "👨‍👩‍👧‍👦"
        #expect(family.count == 1 && family.unicodeScalars.count == 7)
        let emoji = String(repeating: family, count: 300)  // 300 Characters, 2,100 code points
        let sent = BrainLaunch.environment(base: [:], instructions: emoji)["COMPASS_INSTRUCTIONS"]!
        #expect(sent.unicodeScalars.count == 1_500)
        #expect(!BrainLaunch.instructionsFit(emoji), "Settings refuses it before it gets here")
    }

    @Test func aNulNeverReachesTheEnvironment() {
        let env = BrainLaunch.environment(base: [:], instructions: "Answer\0 in French")
        #expect(env["COMPASS_INSTRUCTIONS"] == "Answer in French")
    }

    @Test func theChildEnvironmentKeepsTheInstructionsAndStillStripsInheritedKeys() {
        let fake = "sk-or-v1-" + String(repeating: "x", count: 16)  // synthetic
        let base = BrainLaunch.environment(base: ["OPENAI_API_KEY": "inherited", "PATH": "/usr/bin"],
                                           instructions: "Answer in French")
        let child = BrainLaunch.childEnvironment(base: base, keys: ["OPENROUTER_API_KEY": fake], ownerToken: "t")
        #expect(child["COMPASS_INSTRUCTIONS"] == "Answer in French")
        #expect(child["OPENAI_API_KEY"] == nil)
        #expect(child["OPENROUTER_API_KEY"] == fake)
        #expect(child["COMPASS_APP_KEYS"] == "OPENROUTER_API_KEY", "the instructions are not listed as a key")
    }

    @Test func savingIsAllowedUpToTheLimitCountedAsTheBrainCounts() {
        #expect(BrainLaunch.instructionsFit(""))
        #expect(BrainLaunch.instructionsFit(String(repeating: "a", count: 1_500)))
        #expect(!BrainLaunch.instructionsFit(String(repeating: "a", count: 1_501)))
        // Blank space around the text is not sent, so it is not counted.
        #expect(BrainLaunch.instructionsFit("  " + String(repeating: "a", count: 1_500) + "\n\n"))
        #expect(BrainLaunch.instructionsCount("  héllo \n") == 5)
        #expect(BrainLaunch.instructionsCount("e\u{301}") == 2, "code points, as Python's len")
    }

    @Test func theCounterReadsInPlainWords() {
        #expect(BrainLaunch.instructionsCounter("") == "0 of 1,500 characters")
        #expect(BrainLaunch.instructionsCounter("Answer in French") == "16 of 1,500 characters")
        #expect(BrainLaunch.instructionsCounter(String(repeating: "a", count: 1_500)) == "1,500 of 1,500 characters")
        #expect(BrainLaunch.instructionsCounter(String(repeating: "a", count: 1_734)) == "1,734 of 1,500 characters")
    }

    @Test func theInstructionsApplyOnlyToABrainTheAppStarts() {
        let local = "ws://127.0.0.1:8765/v1/session"
        #expect(BrainLaunch.appStartsBrain(autoStartBrain: true, brainURL: local))
        #expect(BrainLaunch.instructionsNotAppliedNote(autoStartBrain: true, brainURL: local) == nil)

        // "Start the brain automatically" off: the user runs their own brain.
        #expect(!BrainLaunch.appStartsBrain(autoStartBrain: false, brainURL: local))
        let own = BrainLaunch.instructionsNotAppliedNote(autoStartBrain: false, brainURL: local)
        #expect(own?.contains("\"Start the brain automatically\" is off") == true)
        #expect(own?.contains("COMPASS_INSTRUCTIONS") == true)

        // A brain on another machine is never started by the app.
        let remote = "wss://brain.example.com/v1/session"
        #expect(!BrainLaunch.appStartsBrain(autoStartBrain: true, brainURL: remote))
        #expect(BrainLaunch.instructionsNotAppliedNote(autoStartBrain: true, brainURL: remote)?
            .contains("not on this Mac") == true)
    }

    @Test func theDisclosureLineNamesThePlanner() {
        #expect(BrainLaunch.instructionsSentLine(recipient: "OpenAI")
            == "Your standing instructions go to OpenAI, the planner model, with every request.")
        #expect(BrainLaunch.instructionsSentLine(recipient: "OpenRouter (Google model)").contains("OpenRouter (Google model)"))
        #expect(BrainLaunch.instructionsSentLine(recipient: nil).contains("stay on this Mac"))
    }
}
