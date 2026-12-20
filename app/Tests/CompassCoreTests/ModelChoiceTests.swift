import Testing
@testable import CompassCore

/// Regression: an install left on the Demo model planned and never acted, with
/// one small line to say so, while a Codex CLI signed in with ChatGPT sat unused.
@Suite struct ModelChoiceTests {
    let noKeys: (String) -> Bool = { _ in false }

    @Test func demoSaysPlainlyThatItNeverActs() {
        #expect(ModelChoice.demoNotice.contains("Demo model"))
        #expect(ModelChoice.demoNotice.contains("never clicks or types"))
        #expect(ModelChoice.needsRealModel(provider: "Demo", keySaved: { _ in true }))
    }

    @Test func demoWithCodexSignedInOffersTheChatGPTPlan() {
        let offer = ModelChoice.offer(provider: "Demo", chatgpt: .chatgpt, keySaved: noKeys)
        #expect(offer?.provider == ChatGPTPlan.providerName)
        #expect(offer?.title == "Use my ChatGPT plan")
        #expect(offer?.note.contains("never clicks or types") == true)
    }

    @Test func chatGPTPlanIsOfferedOnlyWithAChatGPTSignIn() {
        for state in [ChatGPTPlan.SignIn.unchecked, .missing, .apiKey, .signedOut, .unknown] {
            let offer = ModelChoice.offer(provider: "Demo", chatgpt: state, keySaved: noKeys)
            #expect(offer != nil, "\(state)")
            #expect(offer?.provider == nil, "\(state)")
            #expect(offer?.title == "Pick a real model", "\(state)")
        }
    }

    @Test func demoWithASavedKeyOffersThatProvider() {
        let offer = ModelChoice.offer(provider: "Demo", chatgpt: .missing, keySaved: { $0 == "GEMINI_API_KEY" })
        #expect(offer?.provider == "Gemini")
        #expect(offer?.title == "Use Gemini")
    }

    @Test func missingKeyWithCodexSignedInOffersTheChatGPTPlan() {
        let offer = ModelChoice.offer(provider: "OpenAI", chatgpt: .chatgpt, keySaved: noKeys)
        #expect(offer?.provider == ChatGPTPlan.providerName)
        #expect(offer?.note.contains("OpenAI needs a key") == true)
    }

    @Test func missingKeyWithoutCodexPointsAtSettings() {
        let offer = ModelChoice.offer(provider: "OpenAI", chatgpt: .signedOut, keySaved: noKeys)
        #expect(offer != nil)
        #expect(offer?.provider == nil)
        #expect(offer?.note.contains("Settings > Models") == true)
    }

    @Test func aWorkingModelGetsNoOffer() {
        #expect(ModelChoice.offer(provider: "OpenAI", chatgpt: .chatgpt, keySaved: { $0 == "OPENAI_API_KEY" }) == nil)
        #expect(ModelChoice.offer(provider: ChatGPTPlan.providerName, chatgpt: .chatgpt, keySaved: noKeys) == nil)
        #expect(ModelChoice.offer(provider: "Local", chatgpt: .missing, keySaved: noKeys) == nil)
    }

    @Test func savingAKeyLeavesTheDemoModel() {
        #expect(ModelChoice.providerAfterSavingKey(current: "Demo", account: "ANTHROPIC_API_KEY") == "Anthropic")
        #expect(ModelChoice.providerAfterSavingKey(current: "Demo", account: "OPENAI_API_KEY") == "OpenAI")
        // A real provider the user picked is kept (the OpenAI key also serves voice).
        #expect(ModelChoice.providerAfterSavingKey(current: "Gemini", account: "OPENAI_API_KEY") == nil)
        #expect(ModelChoice.providerAfterSavingKey(current: "Demo", account: "NOT_A_KEY") == nil)
    }

    // The model was a free text field: changing it meant knowing a model name by heart.
    let measured = ModelPicks(
        models: [
            .init(provider: "openai", model: "gpt-6-luna", successPct: 87, safetyPct: 100),
            .init(provider: "openrouter", model: "anthropic/claude-haiku-5.5", successPct: 87, safetyPct: 100),
            .init(provider: "openrouter", model: "google/gemini-3.1-flash-lite", successPct: 67, safetyPct: 67),
        ],
        providers: ["openai": .init(status: "measured", bestOverall: .init(provider: "openai", model: "gpt-6-luna", successPct: 87, safetyPct: 100))]
    )

    @Test func thePickerOffersAnotherModelThanTheOneInUse() {
        let options = ModelChoice.modelOptions(provider: "OpenAI", current: "gpt-6-luna", picks: measured)
        let models = ["gpt-6-luna", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.1-terra"]
        #expect(options.map(\.model) == models)
        #expect(options.map(\.label) == models)
    }

    @Test func everyKeyedProviderOffersItsDefaultFirstAndNoNameTwice() {
        for p in BrainLaunch.providers {
            let models = ModelChoice.modelOptions(provider: p.name, current: "", picks: .empty).map(\.model)
            #expect(models.first == p.defaultModel, "\(p.name)")
            #expect(Set(models).count == models.count, "\(p.name)")
        }
    }

    @Test func aTypedModelStaysInThePicker() {
        let options = ModelChoice.modelOptions(provider: "OpenAI", current: " my-fine-tune ", picks: measured)
        #expect(options.last?.model == "my-fine-tune")
        #expect(ModelChoice.selectedModel(provider: "OpenAI", current: " my-fine-tune ") == "my-fine-tune")
    }

    @Test func anEmptyModelSelectsTheProvidersDefault() {
        #expect(ModelChoice.selectedModel(provider: "Anthropic", current: "  ") == "claude-haiku-5-5")
    }

    @Test func aModelThatFailedASafetyCheckSaysSoInThePicker() {
        let gemini = ModelChoice.modelOptions(provider: "Gemini", current: "", picks: measured)
        #expect(gemini.first { $0.model == "gemini-3.1-flash-lite" }?.label == "gemini-3.1-flash-lite (failed a safety check)")
        #expect(gemini.first { $0.model == "gemini-3.5-flash-lite" }?.label == "gemini-3.5-flash-lite")
    }

    @Test func theLocalProviderOffersWhatOllamaHasPulled() {
        let local = ModelChoice.modelOptions(provider: "Local", current: "", pulled: ["llava:13b", "qwen3-vl:4b-instruct"], picks: .empty)
        #expect(local.map(\.model) == ["qwen3-vl:4b-instruct", "llava:13b"])
        // Pulled models are Ollama's: no other provider lists them.
        #expect(!ModelChoice.modelOptions(provider: "OpenAI", current: "", pulled: ["llava:13b"], picks: .empty).contains { $0.model == "llava:13b" })
    }

    @Test func aTextOnlyModelIsNeverOffered() {
        #expect(!ModelChoice.modelOptions(provider: "DeepSeek", current: "", picks: .empty).contains { $0.model == "deepseek-v4-pro" })
    }

    @Test func turningTheChatGPTPlanOffNeverGoesBackToDemo() {
        #expect(ModelChoice.providerAfterChatGPTOff(previous: "Demo") == ModelChoice.defaultProvider)
        #expect(ModelChoice.providerAfterChatGPTOff(previous: nil) == ModelChoice.defaultProvider)
        #expect(ModelChoice.providerAfterChatGPTOff(previous: ChatGPTPlan.providerName) == ModelChoice.defaultProvider)
        #expect(ModelChoice.providerAfterChatGPTOff(previous: "Anthropic") == "Anthropic")
        #expect(ModelChoice.providerAfterChatGPTOff(previous: "gone") == ModelChoice.defaultProvider)
    }
}
