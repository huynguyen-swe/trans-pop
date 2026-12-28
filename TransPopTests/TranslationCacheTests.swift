import Foundation
import Testing
@testable import TransPop

struct TranslationCacheTests {
    private func outcome(_ text: String) -> TranslationOutcome {
        TranslationOutcome(translation: Translation(text: text, detectedSource: "en", word: nil), engine: .google, usedFallback: false)
    }

    private func key(_ text: String) -> TranslationCache.Key {
        TranslationCache.Key(text: text, preferences: TranslationPreferences())
    }

    @Test func evictsTheLeastRecentlyUsedEntry() {
        let cache = TranslationCache(capacity: 2)
        cache.insert(outcome("a"), for: key("a"))
        cache.insert(outcome("b"), for: key("b"))
        _ = cache.value(for: key("a"))          // "a" is now the most recent
        cache.insert(outcome("c"), for: key("c")) // evicts "b"
        #expect(cache.value(for: key("a")) != nil)
        #expect(cache.value(for: key("b")) == nil)
        #expect(cache.value(for: key("c")) != nil)
        #expect(cache.count == 2)
    }

    @Test func differentSettingsAreDifferentEntries() {
        let cache = TranslationCache()
        cache.insert(outcome("x"), for: key("hello"))
        var japanese = TranslationPreferences()
        japanese.setTarget(.japanese)
        #expect(cache.value(for: TranslationCache.Key(text: "hello", preferences: japanese)) == nil)
    }
}

struct TranslationServiceCacheTests {
    @Test func repeatingALookupUsesTheCache() async throws {
        let google = StubGoogle { text, _, _ in Translation(text: "google(\(text))", detectedSource: "en", word: nil) }
        let service = TranslationService(google: google, apple: StubApple(), detector: StubDetector())
        _ = try await service.translate("hello world", preferences: TranslationPreferences())
        let second = try await service.translate("hello world", preferences: TranslationPreferences())
        #expect(second.translation.text == "google(hello world)")
        #expect(google.calls.count == 1)
    }

    @Test func fallbackAnswersAreNotCached() async throws {
        var googleFails = true
        let google = StubGoogle { text, _, _ in
            if googleFails { throw TranslationError.rateLimited }
            return Translation(text: "google(\(text))", detectedSource: "en", word: nil)
        }
        let service = TranslationService(google: google, apple: StubApple(), detector: StubDetector())
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese)
        let first = try await service.translate("hello world", preferences: preferences)
        #expect(first.usedFallback)
        googleFails = false
        let second = try await service.translate("hello world", preferences: preferences)
        #expect(second.engine == .google)
        #expect(!second.usedFallback)
    }

    /// Google's one answer says there is no dictionary data; with Apple, its own request may have failed.
    @Test func wordsWithoutDictionaryDataAreCachedOnlyFromGoogle() async throws {
        let google = StubGoogle { text, _, _ in Translation(text: "google(\(text))", detectedSource: "en", word: nil) }
        let service = TranslationService(google: google, apple: StubApple(), detector: StubDetector())
        _ = try await service.translate("run", preferences: TranslationPreferences())
        _ = try await service.translate("run", preferences: TranslationPreferences())
        #expect(google.calls.count == 1)

        let apple = TranslationPreferences(source: .language(.english), target: .vietnamese, engine: .apple)
        _ = try await service.translate("run", preferences: apple)
        _ = try await service.translate("run", preferences: apple)
        #expect(google.calls.count == 3)
    }

    /// What live translation cached (no dictionary asked for) doesn't answer ⌥D on the same text.
    @Test func aTranslationWithoutTheDictionaryIsAnotherEntry() async throws {
        let google = StubGoogle { text, _, _ in Translation(text: "google(\(text))", detectedSource: "en", word: nil) }
        let service = TranslationService(google: google, apple: StubApple(), detector: StubDetector())
        for dictionary in [false, true, false, true] {
            _ = try await service.translate("traffic light", preferences: TranslationPreferences(), dictionary: dictionary)
        }
        #expect(google.calls.map(\.dictionary) == [false, true])
    }

    @Test func failuresAreNotCached() async throws {
        var fail = true
        let google = StubGoogle { text, _, _ in
            if fail { throw TranslationError.offline }
            return Translation(text: "ok", detectedSource: "en", word: nil)
        }
        let preferences = TranslationPreferences(fallbackEnabled: false)
        let service = TranslationService(google: google, apple: StubApple(), detector: StubDetector())
        await #expect(throws: TranslationError.offline) {
            try await service.translate("hello world", preferences: preferences)
        }
        fail = false
        #expect(try await service.translate("hello world", preferences: preferences).translation.text == "ok")
    }
}
