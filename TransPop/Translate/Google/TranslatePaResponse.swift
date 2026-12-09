import Foundation

/// `translate-pa`'s answer (keyed JSON) → `Translation`. Everything is optional so format drift
/// degrades gracefully.
nonisolated struct TranslatePaResponse: Decodable {
    struct DictGroup: Decodable {
        struct Entry: Decodable {
            let word: String?
            let reverseTranslation: [String]?
        }

        let pos: String?
        let entry: [Entry]?
    }

    struct DefinitionGroup: Decodable {
        struct Entry: Decodable {
            let gloss: String?
            let example: String?
        }

        let pos: String?
        let entry: [Entry]?
    }

    let translation: String?
    let sourceLanguage: String?
    let sourceTransliteration: String?
    let bilingualDictionary: [DictGroup]?
    let definitions: [DefinitionGroup]?

    static func parse(_ data: Data, query: String) throws -> Translation {
        let response: TranslatePaResponse
        do {
            response = try JSONDecoder().decode(TranslatePaResponse.self, from: data)
        } catch {
            throw TranslationError.unexpectedResponse
        }
        guard let text = response.translation, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationError.unexpectedResponse
        }

        var translation = Translation(text: keepingLineBreaks(of: query, in: text),
                                      detectedSource: response.sourceLanguage, word: nil)
        if GoogleEngine.isSingleWord(query) {
            let word = WordInfo(
                source: query.trimmingCharacters(in: .whitespacesAndNewlines),
                phonetic: response.sourceTransliteration.flatMap { $0.isEmpty ? nil : $0 },
                alternatives: (response.bilingualDictionary ?? []).flatMap { group in
                    (group.entry ?? []).compactMap { entry in
                        guard let term = entry.word, !term.isEmpty else { return nil }
                        return WordInfo.Alternative(term: term, partOfSpeech: group.pos ?? "",
                                                    backTranslations: entry.reverseTranslation ?? [])
                    }
                },
                definitions: (response.definitions ?? []).flatMap { group in
                    (group.entry ?? []).compactMap { entry in
                        guard let gloss = entry.gloss, !gloss.isEmpty else { return nil }
                        return WordInfo.Definition(partOfSpeech: group.pos ?? "", gloss: gloss, example: entry.example)
                    }
                }
            )
            translation.word = word.isEmpty ? nil : word
        }
        return translation
    }

    /// The phonetics in a `ROMANIZATION_SOURCE` answer, if any.
    static func phonetic(in data: Data) -> String? {
        let parsed = try? JSONDecoder().decode(TranslatePaResponse.self, from: data)
        return parsed?.sourceTransliteration.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The endpoint sometimes turns a single line break after a sentence into a blank line
    /// ("1. Open the app.\n2. Press the key." comes back with "\n\n" between the items), where gtx
    /// keeps the source's breaks. When the translation has as many lines as the source, it gets the
    /// source's breaks back; otherwise it is left as it came.
    static func keepingLineBreaks(of source: String, in translated: String) -> String {
        let sourceLines = source.split(separator: "\n", omittingEmptySubsequences: true)
        let translatedLines = translated.split(separator: "\n", omittingEmptySubsequences: true)
        guard sourceLines.count > 1, sourceLines.count == translatedLines.count else { return translated }

        // The source's breaks between lines, in order ("\n", "\n\n", with any blank lines).
        let breaks = zip(sourceLines, sourceLines.dropFirst()).map { line, next in
            source[line.endIndex..<next.startIndex]
        }
        var result = String(translatedLines[0])
        for (lineBreak, line) in zip(breaks, translatedLines.dropFirst()) {
            result += lineBreak + line
        }
        return result
    }
}
