import Foundation
import Testing
@testable import TransPop

/// Google stand-in: answers from a closure and records each call.
final class StubGoogle: GoogleTranslating {
    var calls: [(text: String, from: String, to: String, dictionary: Bool)] = []
    /// Waited for before each answer, for a slow Google.
    var delay: (() async -> Void)?
    var answer: (String, String, String) throws -> Translation

    init(answer: @escaping (String, String, String) throws -> Translation) {
        self.answer = answer
    }

    func translate(_ text: String, from: String, to: String, dictionary: Bool) async throws -> Translation {
        calls.append((text, from, to, dictionary))
        await delay?()
        return try answer(text, from, to)
    }
}

final class StubApple: AppleTranslating {
    var installed: Set<String>
    var calls: [(text: String, from: Language, to: Language)] = []
    var failure: TranslationError?
    private(set) var availabilityChecks = 0
    private(set) var invalidations = 0

    init(installed: [(Language, Language)] = [(.english, .vietnamese)]) {
        self.installed = Set(installed.map { "\($0.0.rawValue)>\($0.1.rawValue)" })
    }

    func invalidateAvailability() {
        invalidations += 1
    }

    func availability(from source: Language, to target: Language) async -> AppleAvailability {
        availabilityChecks += 1
        return installed.contains("\(source.rawValue)>\(target.rawValue)") ? .installed : .needsDownload
    }

    func translate(_ text: String, from source: Language, to target: Language) async throws -> Translation {
        calls.append((text, source, target))
        if let failure { throw failure }
        guard await availability(from: source, to: target) == .installed else { throw TranslationError.appleUnavailable(from: source, to: target) }
        return Translation(text: "apple(\(text))", detectedSource: source.googleCode, word: nil)
    }
}

struct StubDetector: LanguageDetecting {
    var detected: Language?
    func detect(_ text: String) -> Language? { detected }
    func bestGuess(_ text: String, among candidates: [Language]) -> Language? { detected ?? candidates.first }
}

private let sampleWord = WordInfo(source: "run", phonetic: "rən", alternatives: [], definitions: [
    .init(partOfSpeech: "động từ", gloss: "move fast", example: nil),
])

struct TranslationServiceTests {
    private func googleAnswering(detected: String = "en", word: WordInfo? = nil) -> StubGoogle {
        StubGoogle { text, _, to in Translation(text: "google(\(text))→\(to)", detectedSource: detected, word: word) }
    }

    // MARK: Engines

    @Test func googleIsUsedByDefault() async throws {
        let google = googleAnswering()
        let apple = StubApple()
        let outcome = try await TranslationService(google: google, apple: apple, detector: StubDetector())
            .translate("hello world", preferences: TranslationPreferences())
        #expect(outcome.engine == .google)
        #expect(!outcome.usedFallback)
        #expect(google.calls.count == 1)
        #expect(apple.calls.isEmpty)
    }

    @Test func appleTranslatesAndGoogleAddsDictionaryForAWord() async throws {
        let google = googleAnswering(word: sampleWord)
        let apple = StubApple()
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese, engine: .apple)
        let outcome = try await TranslationService(google: google, apple: apple, detector: StubDetector())
            .translate("run", preferences: preferences)
        #expect(outcome.engine == .apple)
        #expect(outcome.translation.text == "apple(run)")
        #expect(outcome.translation.word == sampleWord)
        #expect(google.calls.count == 1)
    }

    /// Plan 17: the dictionary comes with every Google translation, in the same request.
    @Test(arguments: ["run", "traffic light", "The walk is short, and the view from the pier is worth it."])
    func googleAsksForTheDictionaryWithAnyText(_ text: String) async throws {
        let google = googleAnswering(word: sampleWord)
        let outcome = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector())
            .translate(text, preferences: TranslationPreferences())
        #expect(google.calls.map(\.dictionary) == [true])
        #expect(outcome.translation.word == sampleWord)
    }

    @Test(arguments: [TranslationEngineKind.google, .apple])
    func liveTranslationNeverAsksForTheDictionary(_ engine: TranslationEngineKind) async throws {
        let google = googleAnswering()
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese, engine: engine)
        _ = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector())
            .translate("run", preferences: preferences, dictionary: false) { _ in Issue.record("nothing to wait for") }
        #expect(google.calls.map(\.dictionary) == (engine == .google ? [false] : []))
    }

    /// Apple's translation is handed over while Google still works on the dictionary.
    @Test func appleTranslationDoesNotWaitForTheDictionary() async throws {
        let google = googleAnswering(word: sampleWord)
        let (answers, answer) = AsyncStream.makeStream(of: Void.self)
        google.delay = { for await _ in answers { break } }
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese, engine: .apple)
        var early: [Translation] = []
        let outcome = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector())
            .translate("run", preferences: preferences) { translation in
                early.append(translation)
                answer.yield() // Google answers only now: waiting for it first would never end.
            }
        #expect(early == [Translation(text: "apple(run)", detectedSource: "en", word: nil)])
        #expect(outcome.translation.text == "apple(run)")
        #expect(outcome.translation.word == sampleWord)
    }

    @Test func appleKeepsItsTranslationWhenTheDictionaryFails() async throws {
        let google = StubGoogle { _, _, _ in throw TranslationError.offline }
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese, engine: .apple)
        let outcome = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector())
            .translate("run", preferences: preferences)
        #expect(outcome.translation == Translation(text: "apple(run)", detectedSource: "en", word: nil))
        #expect(!outcome.usedFallback)
    }

    @Test func appleSentencesNeverContactGoogle() async throws {
        let google = googleAnswering()
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese, engine: .apple)
        let outcome = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector())
            .translate("Apple company", preferences: preferences)
        #expect(outcome.translation.text == "apple(Apple company)")
        #expect(google.calls.isEmpty)
    }

    @Test func appleWithDetectLanguageUsesAnInstalledSource() async throws {
        let apple = StubApple(installed: [(.english, .vietnamese)])
        let preferences = TranslationPreferences(source: .auto, target: .vietnamese, engine: .apple)
        _ = try await TranslationService(google: googleAnswering(), apple: apple, detector: StubDetector(detected: nil))
            .translate("chat", preferences: preferences)
        #expect(apple.calls.first?.from == .english)
    }

    @Test func appleWithConfidentDetectionChecksOnlyThatPair() async throws {
        let apple = StubApple(installed: [(.english, .vietnamese)])
        let preferences = TranslationPreferences(source: .auto, target: .vietnamese, engine: .apple)
        let outcome = try await TranslationService(google: googleAnswering(), apple: apple, detector: StubDetector(detected: .english))
            .translate("The cache is invalidated whenever the schema changes.", preferences: preferences)
        #expect(outcome.engine == .apple)
        // One check in the service, one in the translator before translating; no scan of all languages.
        #expect(apple.availabilityChecks <= 2)
    }

    @Test func appleWithDetectedButMissingPairFallsBackToGoogle() async throws {
        let apple = StubApple(installed: [(.english, .vietnamese)])
        let preferences = TranslationPreferences(source: .auto, target: .vietnamese, engine: .apple)
        let outcome = try await TranslationService(google: googleAnswering(), apple: apple, detector: StubDetector(detected: .japanese))
            .translate("キャッシュは無効になります", preferences: preferences)
        #expect(outcome.engine == .google)
        #expect(outcome.usedFallback)
        #expect(apple.calls.isEmpty)
    }

    /// Without fallback (live translation), the error names the detected pair (plan 13, decision 7).
    @Test func appleWithDetectedButMissingPairNamesItWithoutFallback() async throws {
        let apple = StubApple(installed: [(.english, .vietnamese)])
        var preferences = TranslationPreferences(source: .auto, target: .vietnamese, engine: .apple)
        preferences.fallbackEnabled = false
        let google = googleAnswering()
        await #expect(throws: TranslationError.appleUnavailable(from: .greek, to: .vietnamese)) {
            _ = try await TranslationService(google: google, apple: apple, detector: StubDetector(detected: .greek))
                .translate("Καλημέρα σε όλους", preferences: preferences)
        }
        #expect(google.calls.isEmpty) // nothing sent
        #expect(TranslationError.appleUnavailable(from: .greek, to: .vietnamese).localizedDescription
            == "Apple can't translate Greek → Vietnamese on this Mac.")
    }

    @Test func appleReturnsTextAlreadyInTheTargetLanguageAsIs() async throws {
        let apple = StubApple()
        let preferences = TranslationPreferences(source: .auto, target: .vietnamese, engine: .apple)
        let outcome = try await TranslationService(google: googleAnswering(), apple: apple, detector: StubDetector(detected: .vietnamese))
            .translate("xin chào", preferences: preferences)
        #expect(outcome.translation.text == "xin chào")
        #expect(apple.calls.isEmpty)
    }

    // MARK: Fallback

    @Test func googleFailureFallsBackToApple() async throws {
        let google = StubGoogle { _, _, _ in throw TranslationError.rateLimited }
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese)
        let outcome = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector())
            .translate("hello world", preferences: preferences)
        #expect(outcome.engine == .apple)
        #expect(outcome.usedFallback)
    }

    @Test func appleUnavailableFallsBackToGoogle() async throws {
        let apple = StubApple(installed: [])
        let preferences = TranslationPreferences(source: .language(.japanese), target: .vietnamese, engine: .apple)
        let outcome = try await TranslationService(google: googleAnswering(), apple: apple, detector: StubDetector())
            .translate("こんにちは", preferences: preferences)
        #expect(outcome.engine == .google)
        #expect(outcome.usedFallback)
    }

    @Test func fallbackOffReportsThePrimaryError() async {
        let google = StubGoogle { _, _, _ in throw TranslationError.offline }
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese, fallbackEnabled: false)
        await #expect(throws: TranslationError.offline) {
            try await TranslationService(google: google, apple: StubApple(), detector: StubDetector())
                .translate("hello world", preferences: preferences)
        }
    }

    @Test func bothFailingReportsThePrimaryError() async {
        let google = StubGoogle { _, _, _ in throw TranslationError.rateLimited }
        let apple = StubApple()
        apple.failure = .engineFailed
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese)
        await #expect(throws: TranslationError.rateLimited) {
            try await TranslationService(google: google, apple: apple, detector: StubDetector())
                .translate("hello world", preferences: preferences)
        }
    }

    // MARK: Direction with Google

    @Test func googleSendsOneRequestWithTheSettingsAsTheyAre() async throws {
        let google = googleAnswering(detected: "vi")
        // Text already in the target language is still sent From → Into, once (Reverse is gone).
        _ = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector(detected: .vietnamese))
            .translate("bộ nhớ đệm", preferences: TranslationPreferences(source: .language(.english), target: .vietnamese))
        #expect(google.calls.map(\.from) == ["en"])
        #expect(google.calls.map(\.to) == ["vi"])
    }

    @Test func translateToUsesDetectionAndThePickedLanguage() async throws {
        let google = googleAnswering()
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese).into(.japanese)
        _ = try await TranslationService(google: google, apple: StubApple(), detector: StubDetector(detected: nil))
            .translate("hello", preferences: preferences)
        #expect(google.calls.map(\.from) == ["auto"])
        #expect(google.calls.map(\.to) == ["ja"])
    }
}
