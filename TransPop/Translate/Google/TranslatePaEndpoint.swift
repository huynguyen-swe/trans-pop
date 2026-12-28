import Foundation

/// `translate-pa.googleapis.com/v1/translate`, called the way Google's own Translate browser
/// extension calls it: its client name (`gtx`) and the key it ships with (`BundledKeys`). It serves
/// a newer model than gtx ("Apple company" → "Công ty Apple" instead of "công ty táo").
/// See DESIGN.md → "Google `translate-pa` endpoint".
struct TranslatePaEndpoint: GoogleEndpoint {
    static let url = URL(string: "https://translate-pa.googleapis.com/v1/translate")!

    let kind = GoogleEndpointKind.translatePa
    private let client: HTTPClient
    private let timeout: TimeInterval
    private let key: String

    init(client: HTTPClient = URLSessionHTTPClient(), timeout: TimeInterval = 6,
         key: String = BundledKeys.googleTranslateExtension) {
        self.client = client
        self.timeout = timeout
        self.key = key
    }

    func translate(_ text: String, from: String, to: String, dictionary: Bool) async throws -> Translation {
        let request = Self.makeRequest(text: text, from: from, to: to, timeout: timeout, key: key, dictionary: dictionary)
        let data = try await GoogleHTTP.send(request, with: client, failure: Self.keyFailure)
        return try TranslatePaResponse.parse(data, query: text)
    }

    func phonetic(of word: String, from: String, to: String) async -> String? {
        let request = Self.makeRequest(text: word, from: from, to: to, timeout: timeout, key: key, phoneticOnly: true)
        guard let data = try? await GoogleHTTP.send(request, with: client) else { return nil }
        return TranslatePaResponse.phonetic(in: data)
    }

    /// A POST with `X-HTTP-Method-Override: GET`: Google APIs take it as a GET, so the text and the
    /// key stay out of the URL (the extension sends a GET with both in it; a plain form POST gets 400).
    /// - Parameters:
    ///   - dictionary: Ask for dictionary data too, with part-of-speech labels in the target language
    ///     (`query.display_language`), as gtx's `hl` does.
    ///   - phoneticOnly: Request only the source transliteration.
    static func makeRequest(text: String, from: String, to: String, timeout: TimeInterval, key: String,
                            dictionary: Bool = false, phoneticOnly: Bool = false) -> URLRequest {
        var fields = [
            ("params.client", "gtx"),
            ("query.source_language", from),
            ("query.target_language", to),
        ]
        if phoneticOnly {
            fields.append(("data_types", "ROMANIZATION_SOURCE"))
        } else {
            fields.append(("data_types", "TRANSLATION"))
            if dictionary {
                fields += [
                    ("query.display_language", to),
                    ("data_types", "BILINGUAL_DICTIONARY_FULL"),
                    ("data_types", "MONOLINGUAL_DEFINITIONS"),
                    // Without it the definitions come without their examples.
                    ("data_types", "EXAMPLE_SENTENCES_SOURCE"),
                    ("data_types", "ROMANIZATION_SOURCE"),
                ]
            }
        }
        fields.append(("query.text", text))

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("GET", forHTTPHeaderField: "X-HTTP-Method-Override")
        request.setValue(key, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(GoogleHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = GoogleHTTP.formBody(fields)
        return request
    }

    /// 401 and 403, or a 400 that names the key (`API_KEY_INVALID`, "API key not valid"), mean
    /// Google no longer takes the key. A 400 for anything else is an ordinary HTTP error.
    static func keyFailure(status: Int, body: Data) -> Error? {
        switch status {
        case 401, 403:
            TranslatePaError.keyRejected
        case 400 where String(decoding: body, as: UTF8.self).contains("API_KEY"):
            TranslatePaError.keyRejected
        default:
            nil
        }
    }
}

nonisolated enum TranslatePaError: Error, Equatable {
    /// Google rejected the key: changed, restricted or blocked.
    case keyRejected
}
