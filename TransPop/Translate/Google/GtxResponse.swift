import Foundation

/// gtx's `dj=1` answer → `Translation`. Everything is optional so format drift degrades gracefully.
nonisolated struct GtxResponse: Decodable {
    struct Sentence: Decodable {
        let trans: String?
        let orig: String?
        let srcTranslit: String?

        enum CodingKeys: String, CodingKey {
            case trans, orig
            case srcTranslit = "src_translit"
        }
    }

    struct DictGroup: Decodable {
        struct Entry: Decodable {
            let word: String?
            let reverseTranslation: [String]?

            enum CodingKeys: String, CodingKey {
                case word
                case reverseTranslation = "reverse_translation"
            }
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

    let sentences: [Sentence]?
    let dict: [DictGroup]?
    let definitions: [DefinitionGroup]?
    let src: String?

    static func parse(_ data: Data, query: String) throws -> Translation {
        // A blocked client gets an HTML captcha page instead of JSON.
        if let first = data.first(where: { !Character(UnicodeScalar($0)).isWhitespace }), first == UInt8(ascii: "<") {
            throw TranslationError.rateLimited
        }

        let response: GtxResponse
        do {
            response = try JSONDecoder().decode(GtxResponse.self, from: data)
        } catch {
            throw TranslationError.unexpectedResponse
        }

        // `sentences` can hold a non-translation element (`src_translit`), skipped here.
        let sentences = response.sentences ?? []
        let text = sentences.compactMap(\.trans).joined()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationError.unexpectedResponse
        }

        var translation = Translation(text: text, detectedSource: response.src, word: nil)
        if GoogleEngine.isSingleWord(query) {
            let source = sentences.compactMap(\.orig).first?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? query.trimmingCharacters(in: .whitespacesAndNewlines)
            let word = WordInfo(
                source: source,
                phonetic: sentences.compactMap(\.srcTranslit).first { !$0.isEmpty },
                alternatives: (response.dict ?? []).flatMap { group in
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

    /// The phonetics in a `dt=rm` answer, if any.
    static func phonetic(in data: Data) -> String? {
        let parsed = try? JSONDecoder().decode(GtxResponse.self, from: data)
        return parsed?.sentences?.compactMap(\.srcTranslit).first { !$0.isEmpty }
    }
}
