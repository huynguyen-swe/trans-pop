import Foundation

/// Languages offered in Settings: the common ones, including every language Apple's
/// Translation framework supports. Raw values are Google codes.
nonisolated enum Language: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case arabic = "ar"
    case chineseSimplified = "zh-CN"
    case chineseTraditional = "zh-TW"
    case czech = "cs"
    case danish = "da"
    case dutch = "nl"
    case english = "en"
    case filipino = "tl"
    case finnish = "fi"
    case french = "fr"
    case german = "de"
    case greek = "el"
    case hebrew = "iw"
    case hindi = "hi"
    case hungarian = "hu"
    case indonesian = "id"
    case italian = "it"
    case japanese = "ja"
    case khmer = "km"
    case korean = "ko"
    case lao = "lo"
    case malay = "ms"
    case norwegian = "no"
    case polish = "pl"
    case portuguese = "pt"
    case romanian = "ro"
    case russian = "ru"
    case spanish = "es"
    case swedish = "sv"
    case thai = "th"
    case turkish = "tr"
    case ukrainian = "uk"
    case vietnamese = "vi"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .arabic: "Arabic"
        case .chineseSimplified: "Chinese (Simplified)"
        case .chineseTraditional: "Chinese (Traditional)"
        case .czech: "Czech"
        case .danish: "Danish"
        case .dutch: "Dutch"
        case .english: "English"
        case .filipino: "Filipino"
        case .finnish: "Finnish"
        case .french: "French"
        case .german: "German"
        case .greek: "Greek"
        case .hebrew: "Hebrew"
        case .hindi: "Hindi"
        case .hungarian: "Hungarian"
        case .indonesian: "Indonesian"
        case .italian: "Italian"
        case .japanese: "Japanese"
        case .khmer: "Khmer"
        case .korean: "Korean"
        case .lao: "Lao"
        case .malay: "Malay"
        case .norwegian: "Norwegian"
        case .polish: "Polish"
        case .portuguese: "Portuguese"
        case .romanian: "Romanian"
        case .russian: "Russian"
        case .spanish: "Spanish"
        case .swedish: "Swedish"
        case .thai: "Thai"
        case .turkish: "Turkish"
        case .ukrainian: "Ukrainian"
        case .vietnamese: "Vietnamese"
        }
    }

    /// The language's own name ("Tiếng Việt", "日本語"), for search and as a hint in the picker.
    var nativeName: String {
        Locale(identifier: appleIdentifier).localizedString(forIdentifier: appleIdentifier) ?? displayName
    }

    /// Code for Google (`sl` / `tl`).
    var googleCode: String { rawValue }

    /// Identifier for Apple's Translation and NaturalLanguage frameworks.
    var appleIdentifier: String {
        switch self {
        case .chineseSimplified: "zh-Hans"
        case .chineseTraditional: "zh-Hant"
        case .hebrew: "he"
        case .filipino: "fil"
        case .norwegian: "nb"
        default: rawValue
        }
    }

    var localeLanguage: Locale.Language { Locale.Language(identifier: appleIdentifier) }

    /// Sorted by English name, for pickers.
    static let sortedByName: [Language] = allCases.sorted { $0.displayName < $1.displayName }

    /// Maps codes from Google ("zh-CN", "iw") or NaturalLanguage / Apple ("zh-Hans", "he", "nb")
    /// to a supported language.
    init?(code: String) {
        let normalized = code.lowercased()
        switch normalized {
        case "zh", "zh-cn", "zh-hans", "zh-sg":
            self = .chineseSimplified
            return
        case "zh-tw", "zh-hant", "zh-hk", "zh-mo":
            self = .chineseTraditional
            return
        case "he", "iw":
            self = .hebrew
            return
        case "fil", "tl":
            self = .filipino
            return
        case "nb", "nn", "no":
            self = .norwegian
            return
        default:
            break
        }
        let base = normalized.split(separator: "-").first.map(String.init) ?? normalized
        guard base != "zh", let language = Language(rawValue: base) else { return nil }
        self = language
    }

    /// True when `query` matches the English name, native name or code (case- and accent-insensitive).
    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return displayName.range(of: query, options: options) != nil
            || nativeName.range(of: query, options: options) != nil
            || googleCode.range(of: query, options: options) != nil
    }
}

/// "Translate from": a language, or detect it from the text.
nonisolated enum SourceLanguage: Hashable, Sendable {
    case auto
    case language(Language)

    var googleCode: String {
        switch self {
        case .auto: "auto"
        case .language(let language): language.googleCode
        }
    }

    var displayName: String {
        switch self {
        case .auto: "Detect language"
        case .language(let language): language.displayName
        }
    }

    var language: Language? {
        if case .language(let language) = self { return language }
        return nil
    }

    /// Stored as "auto" or the language code.
    var storageValue: String { googleCode }

    init(storageValue: String) {
        self = storageValue == "auto" ? .auto : Language(code: storageValue).map(SourceLanguage.language) ?? .auto
    }
}

nonisolated enum TranslationEngineKind: String, CaseIterable, Sendable {
    case google
    case apple

    var displayName: String {
        switch self {
        case .google: "Google"
        case .apple: "Apple"
        }
    }

    var other: TranslationEngineKind { self == .google ? .apple : .google }
}

/// The engine for live translation of a screen area (plan 10). Apple is the default (2026-12-13):
/// a film means one request per subtitle line, and Apple sends none.
nonisolated enum LiveEngineChoice: String, CaseIterable, Sendable {
    /// The Translation engine with its fallback, as for ⌥D.
    case sameAsTranslation
    /// Only Google, no fallback.
    case google
    /// Only Apple, no fallback: nothing leaves the Mac.
    case apple

    var displayName: String {
        switch self {
        case .sameAsTranslation: "Same as Translation engine"
        case .google: "Google"
        case .apple: "Apple (on this Mac)"
        }
    }
}

/// What the live translation box shows (plan 10).
nonisolated enum LiveDisplay: String, CaseIterable, Sendable {
    /// The translation alone, covering the original.
    case translationOnly
    /// The original above its translation.
    case translationAndOriginal

    var displayName: String {
        switch self {
        case .translationOnly: "Translation only"
        case .translationAndOriginal: "Translation and original"
        }
    }
}

/// Only Google for now; kept separate so other dictionary sources can be added later.
nonisolated enum DictionaryEngineKind: String, CaseIterable, Sendable {
    case google

    var displayName: String { "Google" }
}
