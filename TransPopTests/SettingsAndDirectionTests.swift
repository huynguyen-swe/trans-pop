import Foundation
import Testing
@testable import TransPop

struct LanguageTests {
    @Test func mapsGoogleAndAppleCodes() {
        #expect(Language(code: "en") == .english)
        #expect(Language(code: "en-US") == .english)
        #expect(Language(code: "zh-CN") == .chineseSimplified)
        #expect(Language(code: "zh-Hans") == .chineseSimplified)
        #expect(Language(code: "zh-TW") == .chineseTraditional)
        #expect(Language(code: "zh-Hant") == .chineseTraditional)
        #expect(Language(code: "de") == .german)
        #expect(Language(code: "he") == .hebrew)
        #expect(Language(code: "iw") == .hebrew)
        #expect(Language(code: "nb") == .norwegian)
        #expect(Language(code: "fil") == .filipino)
        #expect(Language(code: "xx") == nil)
        #expect(Language.chineseSimplified.appleIdentifier == "zh-Hans")
        #expect(Language.hebrew.appleIdentifier == "he")
    }

    @Test func everyLanguageMapsBackFromItsOwnCodes() {
        for language in Language.allCases {
            #expect(Language(code: language.googleCode) == language)
            #expect(Language(code: language.appleIdentifier) == language)
        }
    }

    @Test func searchMatchesEnglishNativeNameAndCodeIgnoringAccents() {
        #expect(Language.vietnamese.matches("viet"))
        #expect(Language.vietnamese.matches("tieng viet"))
        #expect(Language.japanese.matches("日本"))
        #expect(Language.german.matches("DE"))
        #expect(!Language.german.matches("vietnam"))
        #expect(Language.english.matches(""))
    }

    @Test func pickerListIsSortedByName() {
        let names = Language.sortedByName.map(\.displayName)
        #expect(names == names.sorted())
        #expect(Language.allCases.count >= 30)
    }

    @Test func sourceLanguageRoundTripsThroughStorage() {
        #expect(SourceLanguage(storageValue: "auto") == .auto)
        #expect(SourceLanguage(storageValue: "ja") == .language(.japanese))
        #expect(SourceLanguage(storageValue: "xx") == .auto)
    }
}

struct TranslationPreferencesTests {
    @Test func pickingTheTargetAsSourceSwapsThem() {
        var preferences = TranslationPreferences(source: .language(.english), target: .vietnamese)
        preferences.setSource(.language(.vietnamese))
        #expect(preferences.source == .language(.vietnamese))
        #expect(preferences.target == .english)
    }

    @Test func pickingTheTargetAsSourceFromDetectPicksAnotherTarget() {
        var preferences = TranslationPreferences(source: .auto, target: .vietnamese)
        preferences.setSource(.language(.vietnamese))
        #expect(preferences.source == .language(.vietnamese))
        #expect(preferences.target != .vietnamese)
    }

    @Test func pickingTheSourceAsTargetSwapsThem() {
        var preferences = TranslationPreferences(source: .language(.english), target: .vietnamese)
        preferences.setTarget(.english)
        #expect(preferences.source == .language(.vietnamese))
        #expect(preferences.target == .english)
    }

    @Test func intoTranslatesFromAnyLanguage() {
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese, engine: .apple).into(.japanese)
        #expect(preferences.source == .auto)
        #expect(preferences.target == .japanese)
        #expect(preferences.engine == .apple)
    }

    @Test func oldReverseSettingIsRemoved() {
        let defaults = UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!
        defaults.set(true, forKey: "translation.reverse")
        _ = AppSettings(defaults: defaults)
        #expect(defaults.object(forKey: "translation.reverse") == nil)
    }

    @Test func settingsPersistAndKeepDefaults() {
        let defaults = UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!
        let first = AppSettings(defaults: defaults)
        #expect(first.preferences == TranslationPreferences())
        first.setSource(.language(.english))
        first.setEngine(.apple)
        first.setFallbackEnabled(false)

        let second = AppSettings(defaults: defaults)
        #expect(second.preferences.source == .language(.english))
        #expect(second.preferences.engine == .apple)
        #expect(!second.preferences.fallbackEnabled)
    }

    @Test func liveTranslationSettingsHaveDefaultsAndPersist() {
        let defaults = UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!
        let first = AppSettings(defaults: defaults)
        #expect(first.liveEngine == .apple)
        #expect(first.liveDisplay == .translationOnly)
        #expect(first.liveDarkensArea)
        #expect(first.liveFillOpacity == 1)
        first.liveFillTransparency = 0.25
        #expect(first.liveFillOpacity == 0.75)
        first.liveEngine = .google
        first.liveDisplay = .translationAndOriginal
        first.liveDarkensArea = false

        let second = AppSettings(defaults: defaults)
        #expect(second.liveEngine == .google)
        #expect(second.liveDisplay == .translationAndOriginal)
        #expect(!second.liveDarkensArea)
        #expect(second.liveFillTransparency == 0.25)
        #expect(second.liveFillOpacity == nil)
    }

    /// A running live translation follows the opacity this way.
    @Test func theFillOpacityCanBeFollowed() async {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!)
        var values = Observations({ settings.liveFillOpacity }).makeAsyncIterator()
        #expect(await values.next() == 1)
        settings.liveFillTransparency = 0.5
        #expect(await values.next() == 0.5)
        settings.liveDarkensArea = false
        #expect(await values.next() == .some(nil))
    }

    @Test func aStoredTransparencyOutOfRangeIsBroughtIn() {
        let defaults = UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!
        defaults.set(3.0, forKey: "live.fillTransparency")
        #expect(AppSettings(defaults: defaults).liveFillTransparency == 0.9)
    }

    @Test func liveTranslationUsesItsOwnEngineAlone() {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!)
        settings.setSource(.language(.english))
        settings.setTarget(.japanese)
        settings.liveEngine = .sameAsTranslation
        #expect(settings.livePreferences.engine == settings.preferences.engine)
        #expect(settings.preferences.fallbackEnabled) // ⌥D falls back…
        #expect(!settings.livePreferences.fallbackEnabled) // …live translation never does
        settings.setEngine(.apple)
        #expect(settings.livePreferences.engine == .apple)
        #expect(!settings.livePreferences.fallbackEnabled)
        settings.setEngine(.google)

        settings.liveEngine = .apple
        #expect(settings.livePreferences.engine == .apple)
        #expect(!settings.livePreferences.fallbackEnabled) // never falls back to Google
        #expect(settings.livePreferences.source == .language(.english))
        #expect(settings.livePreferences.target == .japanese)
        #expect(settings.preferences.engine == .google) // ⌥D keeps its own engine

        settings.liveEngine = .google
        #expect(settings.livePreferences.engine == .google)
        #expect(!settings.livePreferences.fallbackEnabled)
    }

    @Test func settingsWarnWhenLiveTranslationUsesGoogle() {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!)
        #expect(!settings.liveUsesGoogle) // the default, Apple
        settings.liveEngine = .sameAsTranslation
        #expect(settings.liveUsesGoogle)
        settings.setEngine(.apple)
        #expect(!settings.liveUsesGoogle)
        settings.liveEngine = .google
        #expect(settings.liveUsesGoogle)
    }

    @Test func sensitiveTextCheckIsOnByDefaultAndPersists() {
        let defaults = UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!
        let first = AppSettings(defaults: defaults)
        #expect(first.checksSensitiveText)
        first.checksSensitiveText = false
        #expect(!AppSettings(defaults: defaults).checksSensitiveText)
    }

    @Test func customLLMHostNamesWhereTextGoes() {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!)
        settings.customLLMURL = "https://api.example.com/v1"
        #expect(settings.customLLMHost == "api.example.com")
        settings.customLLMURL = ""
        #expect(settings.customLLMHost == "your LLM")
    }

    @Test func fallingBackToGoogleLeavesANote() {
        let settings = AppSettings(defaults: UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!)
        settings.setEngine(.apple)
        settings.fallBackToGoogle(reason: "not installed")
        #expect(settings.preferences.engine == .google)
        #expect(settings.engineNote == "not installed")
        settings.setEngine(.apple)
        #expect(settings.engineNote == nil)
    }
}
