import Foundation

/// A translation backend.
protocol Translator {
    /// - Parameters:
    ///   - from: Source language code (e.g. "en"), or "auto" to detect.
    ///   - to: Target language code (e.g. "vi").
    ///   - dictionary: Whether to ask for dictionary data too, in the same request.
    func translate(_ text: String, from: String, to: String, dictionary: Bool) async throws -> Translation
}

extension Translator {
    func translate(_ text: String, from: String, to: String) async throws -> Translation {
        try await translate(text, from: from, to: to, dictionary: true)
    }
}

nonisolated struct Translation: Equatable, Sendable {
    /// The full translated text.
    var text: String
    /// Source language detected by the backend, when it reports one.
    var detectedSource: String?
    /// Dictionary data, when it was asked for and there is some.
    var word: WordInfo?
}

nonisolated struct WordInfo: Equatable, Sendable {
    struct Alternative: Equatable, Sendable {
        var term: String
        var partOfSpeech: String
        var backTranslations: [String]
    }

    struct Definition: Equatable, Sendable {
        var partOfSpeech: String
        var gloss: String
        var example: String?
    }

    /// The word or phrase looked up.
    var source: String
    var phonetic: String?
    var alternatives: [Alternative]
    var definitions: [Definition]

    var isEmpty: Bool { alternatives.isEmpty && definitions.isEmpty }
}

nonisolated enum TranslationError: LocalizedError, Equatable {
    case offline
    case networkFailure
    case timedOut
    case rateLimited
    case httpStatus(Int)
    case unexpectedResponse
    /// Apple's language pack for the pair isn't installed (or the pair isn't supported), and the
    /// source language isn't known ("Detect language" found none with a pack).
    case engineUnavailable
    /// Apple's languages for this pair aren't on this Mac (or Apple doesn't translate it). Named, so
    /// the user knows which languages are missing (plan 13, decision 7).
    case appleUnavailable(from: Language, to: Language)
    /// Apple's translation failed for another reason.
    case engineFailed

    /// Short, user-facing messages for the popup.
    var errorDescription: String? {
        switch self {
        case .offline:
            "You're offline."
        case .networkFailure:
            "Couldn't reach Google."
        case .timedOut:
            "Google didn't respond. Try again later."
        case .rateLimited:
            "Google is limiting requests. Try again in a few minutes."
        case .httpStatus(let code):
            "Google returned error \(code)."
        case .unexpectedResponse:
            "Google sent an unexpected response."
        case .engineUnavailable:
            "Apple can't translate this language pair yet."
        case .appleUnavailable(let source, let target):
            "Apple can't translate \(source.displayName) → \(target.displayName) on this Mac."
        case .engineFailed:
            "Apple couldn't translate this text."
        }
    }
}
