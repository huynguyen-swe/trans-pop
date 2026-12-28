import Foundation
import Testing
@testable import TransPop

/// Made-up key, split so secret scanners don't take it for a real one.
private let key = "AKIA" + "IOSFODNN7EXAMPLE"

struct SensitivePromptTests {
    private let text = "Use \(key) for staging and keep it private."
    private var findings: [SensitiveFinding] { SensitiveTextDetector.findings(in: text) }

    @Test func translationChoicesNameTheActionAndTheDestination() {
        let prompt = SensitivePrompt.make(work: .translate, text: text, findings: findings,
                                          destination: "Google", onThisMacAvailable: true)
        #expect(prompt.title == "Looks like an AWS key")
        #expect(prompt.detail == "Nothing has been sent yet.")
        #expect(!prompt.isProblem)
        #expect(prompt.options.map(\.title) == ["Translate on this Mac", "Hide it and translate with Google", "Translate with Google anyway"])
        #expect(prompt.options.allSatisfy { $0.isEnabled })
        #expect(prompt.options.allSatisfy { $0.note == nil })
        #expect(SensitiveChoice.allCases.map(\.directKeyLabel) == [nil, "⌘↩", "⇧⌘↩"])
    }

    @Test func rewriteChoicesNameTheLLMHost() {
        let polish = SensitivePrompt.make(work: .polish, text: text, findings: findings,
                                          destination: "api.example.com", onThisMacAvailable: true)
        #expect(polish.options.map(\.title) == ["Polish on this Mac", "Hide it and polish with api.example.com", "Polish with api.example.com anyway"])
        let grammar = SensitivePrompt.make(work: .fixGrammar, text: text, findings: findings,
                                           destination: "api.example.com", onThisMacAvailable: true)
        #expect(grammar.options.map(\.title).dropFirst().elementsEqual(
            ["Hide it and fix grammar with api.example.com", "Fix grammar with api.example.com anyway"]))
    }

    @Test func withoutAppleOnThisMacIsDimmedWithTheReason() {
        let prompt = SensitivePrompt.make(work: .translate, text: text, findings: findings, destination: "Google",
                                          onThisMacAvailable: false, languagePair: "English → Khmer")
        #expect(prompt.option(.onThisMac) == nil)
        #expect(prompt.options.first?.note == "Apple can't translate English → Khmer")
        let polish = SensitivePrompt.make(work: .polish, text: text, findings: findings,
                                          destination: "api.example.com", onThisMacAvailable: false)
        #expect(polish.option(.onThisMac) == nil)
        #expect(polish.options.first?.note == "Apple Intelligence isn't available")
    }

    @Test func fixGrammarWithoutAppleIntelligenceOffersSpellingOnly() {
        let prompt = SensitivePrompt.make(work: .fixGrammar, text: text, findings: findings,
                                          destination: "api.example.com", onThisMacAvailable: false)
        #expect(prompt.option(.onThisMac)?.title == "Fix spelling only on this Mac")
    }

    @Test func aTextThatIsOnlyTheSecretCantBeHidden() {
        let prompt = SensitivePrompt.make(work: .translate, text: key, findings: SensitiveTextDetector.findings(in: key),
                                          destination: "Google", onThisMacAvailable: true)
        #expect(prompt.option(.hideAndSend) == nil)
        #expect(prompt.options.first { $0.choice == .hideAndSend }?.note == "The whole text is the AWS key")
    }

    @Test func afterAFailureTheFailedChoiceIsGone() {
        let prompt = SensitivePrompt.make(work: .translate, text: text, findings: findings, destination: "Google",
                                          onThisMacAvailable: true)
            .afterFailure(of: .onThisMac, reason: "Apple couldn't translate this text.")
        #expect(prompt.title == "Apple couldn't translate this text.")
        #expect(prompt.detail == "Nothing was sent. The text still looks like it contains an AWS key.")
        #expect(prompt.isProblem)
        #expect(prompt.options.map(\.choice) == [.hideAndSend, .sendAnyway])
        let hidden = SensitivePrompt.make(work: .translate, text: text, findings: findings, destination: "Google",
                                          onThisMacAvailable: true)
            .afterFailure(of: .hideAndSend, reason: "You're offline.")
        #expect(hidden.detail == "The AWS key was never sent.")
        #expect(hidden.options.map(\.choice) == [.onThisMac, .sendAnyway])
    }

    @Test func severalKindsAreListed() {
        let text = "card 4111 1111 1111 1111 and \(key) and " + "AKIA" + "IOSFODNN7EXAMPLF"
        let findings = SensitiveTextDetector.findings(in: text)
        #expect(SensitivePrompt.descriptionPhrase(findings) == "a card number and an AWS key")
        #expect(ProcessedByLabel.service("Google", hidden: findings) == "Processed by Google · card number and AWS key hidden")
        #expect(ProcessedByLabel.service("Google", hidden: nil) == "Processed by Google")
    }

    // MARK: Highlight

    @Test func highlightStartsOnThisMacAndMovesOverEnabledChoices() {
        var prompt = SensitivePrompt.make(work: .translate, text: text, findings: findings,
                                          destination: "Google", onThisMacAvailable: true)
        #expect(prompt.highlighted == .onThisMac)
        prompt.moveHighlight(by: 1)
        #expect(prompt.highlighted == .hideAndSend)
        prompt.moveHighlight(by: 1)
        prompt.moveHighlight(by: 1)
        #expect(prompt.highlighted == .sendAnyway)  // stops at the end
        prompt.moveHighlight(by: -1)
        #expect(prompt.highlighted == .hideAndSend)
    }

    @Test func aHighlightedChoiceRunsByReturnOnly() {
        var prompt = SensitivePrompt.make(work: .translate, text: text, findings: findings,
                                          destination: "Google", onThisMacAvailable: true)
        #expect(prompt.runsByShortcut(.hideAndSend))
        #expect(prompt.runsByShortcut(.sendAnyway))
        #expect(!prompt.runsByShortcut(.onThisMac))  // no shortcut of its own
        prompt.moveHighlight(by: 1)
        #expect(!prompt.runsByShortcut(.hideAndSend))  // shows ↩ now
        #expect(prompt.runsByShortcut(.sendAnyway))
    }

    @Test func dimmedChoicesAreSkippedAndNeverHighlighted() {
        var prompt = SensitivePrompt.make(work: .translate, text: key, findings: SensitiveTextDetector.findings(in: key),
                                          destination: "Google", onThisMacAvailable: false)
        // Neither "on this Mac" nor "hide" can run: Return does nothing until the user moves.
        #expect(prompt.highlighted == nil)
        prompt.highlight(.hideAndSend)
        #expect(prompt.highlighted == nil)
        prompt.moveHighlight(by: 1)
        #expect(prompt.highlighted == .sendAnyway)
        prompt.moveHighlight(by: -1)
        #expect(prompt.highlighted == .sendAnyway)
    }

    @Test func aFailedChoiceLosesTheHighlight() {
        let prompt = SensitivePrompt.make(work: .translate, text: text, findings: findings,
                                          destination: "Google", onThisMacAvailable: true)
            .afterFailure(of: .onThisMac, reason: "Apple couldn't translate this text.")
        #expect(prompt.highlighted == nil)
    }

    // MARK: Excerpt

    @Test func excerptHidesTheSecretAndCutsAtSpaces() {
        let text = "Please remember that for the staging server we use \(key) as the access key from now on, thanks."
        let excerpt = SensitivePrompt.excerpt(of: text, around: SensitiveTextDetector.findings(in: text)[0])
        #expect(excerpt == "… staging server we use AKIA•••••MPLE as the access key from…")
        #expect(!excerpt.contains(key))
    }

    @Test func excerptStaysOnTheFindingsLine() {
        let text = "First line.\nkey: \(key)\nThird line."
        #expect(SensitivePrompt.excerpt(of: text, around: SensitiveTextDetector.findings(in: text)[0]) == "key: AKIA•••••MPLE")
    }

    @Test func hiddenForms() {
        #expect(SensitivePrompt.hiddenForm(of: "4111 1111 1111 1111", kind: .cardNumber) == "4111•••••1111")
        #expect(SensitivePrompt.hiddenForm(of: "hunter2", kind: .password) == "••••••••")
        #expect(SensitivePrompt.hiddenForm(of: "-----BEGIN RSA PRIVATE KEY-----\nMIIE", kind: .privateKey)
                == "-----BEGIN RSA PRIVATE KEY----- …")
        #expect(SensitivePrompt.hiddenForm(of: "abcdefg", kind: .token) == "a•••••g")
    }
}

struct PlaceholderKeepingTaskTests {
    @Test func tellsTheModelToKeepPlaceholdersAndChecksThem() {
        let task = PlaceholderKeepingTask(base: PolishTask())
        #expect(task.instructions.hasPrefix(PolishTask().instructions))
        #expect(task.instructions.hasSuffix(SensitiveTextMask.keepPlaceholdersInstruction))
        #expect(task.rules.firstFailure(input: "Use [[1]] for staging.", output: "Use [[1]] for the staging server.") == nil)
        #expect(task.rules.firstFailure(input: "Use [[1]] for staging.", output: "Use it for the staging server.") == .placeholdersChanged)
        #expect(task.rules.firstFailure(input: "Use [[1]] for staging.", output: "Use [[1]] [[1]] for staging.") == .placeholdersChanged)
    }

    @Test func findsPlaceholders() {
        #expect(SensitiveTextMask.placeholders(in: "a [[1]] b [[12]] c [[x]]") == ["[[1]]", "[[12]]"])
    }
}

struct FlaggedTranslationTests {
    private let english = TranslationPreferences(source: .language(.english), target: .vietnamese)

    @Test func appleForFlaggedTextAsksGoogleForNothing() async throws {
        let google = StubGoogle { _, _, _ in Issue.record("Google must not be asked"); return Translation(text: "") }
        let service = TranslationService(google: google, apple: StubApple(), detector: StubDetector())
        let outcome = try await service.translateFlagged("run", engine: .apple, preferences: english)
        #expect(outcome.translation.text == "apple(run)")
        #expect(outcome.translation.word == nil)
        #expect(google.calls.isEmpty)
    }

    @Test func flaggedTextNeverFallsBack() async {
        let google = StubGoogle { _, _, _ in Issue.record("no fallback to Google"); return Translation(text: "") }
        let apple = StubApple()
        apple.failure = .engineFailed
        let service = TranslationService(google: google, apple: apple, detector: StubDetector())
        await #expect(throws: TranslationError.engineFailed) {
            _ = try await service.translateFlagged("hello there", engine: .apple, preferences: english)
        }
    }

    @Test func flaggedTextIsNeverCached() async throws {
        let google = StubGoogle { text, _, _ in Translation(text: "google(\(text))") }
        let cache = TranslationCache()
        let service = TranslationService(google: google, apple: StubApple(), detector: StubDetector(), cache: cache)
        _ = try await service.translateFlagged("hello there", engine: .google, preferences: english)
        _ = try await service.translateFlagged("hello there", engine: .google, preferences: english)
        #expect(google.calls.count == 2)
        #expect(cache.count == 0)
    }

    @Test func flaggedGoogleWordsHaveNoDictionary() async throws {
        let word = WordInfo(source: "run", phonetic: nil, alternatives: [], definitions: [.init(partOfSpeech: "verb", gloss: "go", example: nil)])
        let google = StubGoogle { _, _, _ in Translation(text: "chạy", word: word) }
        let outcome = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector())
            .translateFlagged("run", engine: .google, preferences: english)
        #expect(google.calls.map(\.dictionary) == [false]) // not even asked for
        #expect(outcome.translation.word == nil)
    }

    @Test func appleAvailabilityFollowsInstalledPairs() async {
        let service = TranslationService(google: StubGoogle { _, _, _ in Translation(text: "") },
                                         apple: StubApple(installed: [(.english, .vietnamese)]), detector: StubDetector(detected: .english))
        #expect(await service.appleCanTranslate("hello", preferences: TranslationPreferences(target: .vietnamese)))
        #expect(!(await service.appleCanTranslate("hello", preferences: TranslationPreferences(target: .japanese))))
    }

    @Test func hiddenTextIsSentAndRestored() async throws {
        let text = "Use \(key) for staging."
        let masked = SensitiveTextMask.hide(text, findings: SensitiveTextDetector.findings(in: text))
        let google = StubGoogle { text, _, _ in Translation(text: text.replacingOccurrences(of: "Use", with: "Dùng")) }
        let outcome = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector())
            .translateFlagged(masked.text, engine: .google, preferences: english)
        #expect(google.calls.map(\.text) == ["Use [[1]] for staging."])
        #expect(SensitiveTextMask.restore(outcome.translation.text, from: masked) == "Dùng \(key) for staging.")
    }
}

@MainActor
struct RewriteRouteTests {
    @Test func onThisMacSkipsTheCustomLLM() async throws {
        let custom = StubRewriteModel { _ in Issue.record("the custom LLM must not be asked"); return "" }
        let apple = StubRewriteModel { StubRewriteModel.echo($0).replacingOccurrences(of: "goes", with: "go") }
        let service = GrammarFixService(rewriter: ModelRewriter(model: apple), customRewriter: { ModelRewriter(model: custom) })
        #expect(service.usesCustomLLM)
        let result = try await service.fix("They goes home after school every day.", route: .onThisMac)
        #expect(result.engine == .appleIntelligence)
        #expect(result.text == "They go home after school every day.")
    }

    @Test func keepingPlaceholdersTellsTheLLM() async throws {
        let custom = StubRewriteModel()
        let service = PolishService(rewriter: ModelRewriter(model: StubRewriteModel()), customRewriter: { ModelRewriter(model: custom) })
        _ = try await service.polish("Please use [[1]] for the staging server today.", route: .chosenKeepingPlaceholders)
        #expect(custom.requests.first?.instructions.contains(SensitiveTextMask.keepPlaceholdersInstruction) == true)
        #expect(custom.requests.first?.prompt.contains("[[1]]") == true)
    }

    @Test func chosenRouteDoesNotMentionPlaceholders() async throws {
        let custom = StubRewriteModel()
        let service = PolishService(rewriter: ModelRewriter(model: StubRewriteModel()), customRewriter: { ModelRewriter(model: custom) })
        _ = try await service.polish("Please use the staging server today.")
        #expect(custom.requests.first?.instructions.contains("placeholder") == false)
    }

    @Test func appleIntelligenceReadiness() {
        let apple = StubRewriteModel()
        apple.unavailability = .appleIntelligenceNotEnabled
        #expect(!GrammarFixService(rewriter: ModelRewriter(model: apple)).appleIntelligenceIsReady(for: "Hello there"))
        #expect(GrammarFixService(rewriter: ModelRewriter(model: StubRewriteModel())).appleIntelligenceIsReady(for: "Hello there"))
        #expect(!GrammarFixService(rewriter: ModelRewriter(model: StubRewriteModel())).usesCustomLLM)
    }
}
