import Foundation
import Observation

/// The settings a translation needs, as a value (safe to hand to async work).
nonisolated struct TranslationPreferences: Hashable, Sendable {
    var source: SourceLanguage = .auto
    var target: Language = .vietnamese
    var engine: TranslationEngineKind = .google
    var dictionaryEngine: DictionaryEngineKind = .google
    var fallbackEnabled = true

    /// The same settings translating into `language` from whatever the text is in
    /// (the action menu's "Translate to…").
    func into(_ language: Language) -> TranslationPreferences {
        var preferences = self
        preferences.source = .auto
        preferences.target = language
        return preferences
    }

    /// Setting "Translate from": picking the target language swaps the two.
    mutating func setSource(_ newSource: SourceLanguage) {
        if case .language(let language) = newSource, language == target {
            target = source.language ?? Language.allCases.first { $0 != language }!
        }
        source = newSource
    }

    /// Setting "Translate into": picking the source language swaps the two.
    mutating func setTarget(_ newTarget: Language) {
        if source == .language(newTarget) {
            source = .language(target)
        }
        target = newTarget
    }
}

/// User settings, persisted in `UserDefaults`.
@Observable
final class AppSettings {
    private(set) var preferences: TranslationPreferences {
        didSet { save() }
    }

    /// Shown under the engine picker after Apple was switched back to Google (not persisted).
    var engineNote: String?

    /// The global hotkeys (persisted by `ShortcutStore`).
    var shortcuts: [HotKeyAction: Shortcut]

    /// Which model fixes grammar and polishes.
    var rewriteEngine: RewriteEngineKind {
        didSet { defaults.set(rewriteEngine.rawValue, forKey: Key.rewriteEngine) }
    }
    /// The custom LLM's API URL and model (the key is in the Keychain, see `customLLM`).
    var customLLMURL: String {
        didSet { defaults.set(customLLMURL, forKey: Key.customLLMURL) }
    }
    var customLLMModel: String {
        didSet { defaults.set(customLLMModel, forKey: Key.customLLMModel) }
    }
    @ObservationIgnored private let keychain: KeychainStore

    /// Check text for passwords, keys and card numbers before it leaves the Mac (plan 6). On by default.
    var checksSensitiveText: Bool {
        didSet { defaults.set(checksSensitiveText, forKey: Key.checksSensitiveText) }
    }

    /// Live translation of a screen area (plan 10): its engine and what its box shows.
    var liveEngine: LiveEngineChoice {
        didSet { defaults.set(liveEngine.rawValue, forKey: Key.liveEngine) }
    }
    var liveDisplay: LiveDisplay {
        didSet { defaults.set(liveDisplay.rawValue, forKey: Key.liveDisplay) }
    }
    /// Darken the inside of the live area, so the original under the translation doesn't show.
    /// On by default; it clears while the pointer is over the area.
    var liveDarkensArea: Bool {
        didSet { defaults.set(liveDarkensArea, forKey: Key.liveDarkensArea) }
    }
    /// How much of the video shows through the dark background: 0 is solid black (the default).
    var liveFillTransparency: Double {
        didSet { defaults.set(liveFillTransparency, forKey: Key.liveFillTransparency) }
    }
    /// It ends at 90 %: all the way would look the same as not darkening the area at all.
    static let liveFillTransparencyRange = 0...0.9

    /// How opaque the dark fill is, nil when the area isn't darkened.
    var liveFillOpacity: Double? { liveDarkensArea ? 1 - liveFillTransparency : nil }

    /// The settings live translation (and captions) translate with: the languages as for ⌥D, and
    /// the live engine. Live features never switch engines on their own (plan 13, decision 6): the
    /// fallback switch is for one-off translations, and "Same as Translation engine" means the
    /// same engine choice, not its fallback. When Apple can't translate the pair, the user is asked
    /// before the run starts (`LiveReadiness`).
    var livePreferences: TranslationPreferences {
        var live = preferences
        live.fallbackEnabled = false
        switch liveEngine {
        case .sameAsTranslation: break
        case .google: live.engine = .google
        case .apple: live.engine = .apple
        }
        return live
    }

    /// Whether live translation will ask Google (Settings warns about Google's limits then).
    var liveUsesGoogle: Bool { livePreferences.engine == .google }

    /// Where the custom LLM's requests go ("api.example.com"), for the sensitive text warning.
    var customLLMHost: String {
        URL(string: customLLMURL)?.host() ?? "your LLM"
    }

    /// The custom LLM's settings with its key, read from the Keychain each time.
    var customLLM: CustomLLMConfiguration {
        CustomLLMConfiguration(apiURL: customLLMURL, apiKey: keychain.read() ?? "", model: customLLMModel)
    }

    /// The custom LLM's API key (Keychain).
    var customLLMKey: String {
        get { keychain.read() ?? "" }
        set { keychain.write(newValue) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    private enum Key {
        static let source = "translation.source"
        static let target = "translation.target"
        /// Removed with Reverse (plan 2); deleted from old installs at launch.
        static let removedReverse = "translation.reverse"
        static let engine = "translation.engine"
        static let dictionaryEngine = "dictionary.engine"
        static let fallback = "translation.fallback"
        static let rewriteEngine = "grammar.engine"
        static let customLLMURL = "customLLM.url"
        static let customLLMModel = "customLLM.model"
        static let checksSensitiveText = "privacy.checkSensitiveText"
        static let liveEngine = "live.engine"
        static let liveDisplay = "live.display"
        static let liveDarkensArea = "live.darkensArea"
        static let liveFillTransparency = "live.fillTransparency"
    }

    init(defaults: UserDefaults = .standard, keychain: KeychainStore = .customLLMKey) {
        self.defaults = defaults
        self.keychain = keychain
        rewriteEngine = defaults.string(forKey: Key.rewriteEngine).flatMap(RewriteEngineKind.init(rawValue:)) ?? .appleIntelligence
        customLLMURL = defaults.string(forKey: Key.customLLMURL) ?? ""
        customLLMModel = defaults.string(forKey: Key.customLLMModel) ?? ""
        checksSensitiveText = defaults.object(forKey: Key.checksSensitiveText) as? Bool ?? true
        liveEngine = defaults.string(forKey: Key.liveEngine).flatMap(LiveEngineChoice.init(rawValue:)) ?? .apple
        liveDisplay = defaults.string(forKey: Key.liveDisplay).flatMap(LiveDisplay.init(rawValue:)) ?? .translationOnly
        liveDarkensArea = defaults.object(forKey: Key.liveDarkensArea) as? Bool ?? true
        let transparency = Self.liveFillTransparencyRange
        liveFillTransparency = min(max(defaults.double(forKey: Key.liveFillTransparency), transparency.lowerBound), transparency.upperBound)
        var preferences = TranslationPreferences()
        if let source = defaults.string(forKey: Key.source) { preferences.source = SourceLanguage(storageValue: source) }
        if let target = defaults.string(forKey: Key.target).flatMap(Language.init(code:)) { preferences.target = target }
        if preferences.source == .language(preferences.target) { preferences.source = .auto }
        defaults.removeObject(forKey: Key.removedReverse)
        if let engine = defaults.string(forKey: Key.engine).flatMap(TranslationEngineKind.init(rawValue:)) { preferences.engine = engine }
        if let dictionary = defaults.string(forKey: Key.dictionaryEngine).flatMap(DictionaryEngineKind.init(rawValue:)) {
            preferences.dictionaryEngine = dictionary
        }
        if defaults.object(forKey: Key.fallback) != nil { preferences.fallbackEnabled = defaults.bool(forKey: Key.fallback) }
        self.preferences = preferences
        let store = ShortcutStore(defaults: defaults)
        self.shortcuts = Dictionary(uniqueKeysWithValues: HotKeyAction.allCases.map { ($0, store.load($0)) })
    }

    func shortcut(for action: HotKeyAction) -> Shortcut {
        shortcuts[action] ?? action.defaultShortcut
    }

    func setSource(_ source: SourceLanguage) { preferences.setSource(source) }
    func setTarget(_ target: Language) { preferences.setTarget(target) }
    func setFallbackEnabled(_ enabled: Bool) { preferences.fallbackEnabled = enabled }
    func setDictionaryEngine(_ engine: DictionaryEngineKind) { preferences.dictionaryEngine = engine }

    func setEngine(_ engine: TranslationEngineKind) {
        preferences.engine = engine
        engineNote = nil
    }

    /// Called when Apple is selected but not available for the current languages.
    func fallBackToGoogle(reason: String) {
        guard preferences.engine == .apple else { return }
        preferences.engine = .google
        engineNote = reason
    }

    private func save() {
        defaults.set(preferences.source.storageValue, forKey: Key.source)
        defaults.set(preferences.target.rawValue, forKey: Key.target)
        defaults.set(preferences.engine.rawValue, forKey: Key.engine)
        defaults.set(preferences.dictionaryEngine.rawValue, forKey: Key.dictionaryEngine)
        defaults.set(preferences.fallbackEnabled, forKey: Key.fallback)
    }
}
