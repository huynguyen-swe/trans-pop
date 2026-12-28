import Foundation

/// Google Translate's unofficial key-less `client=gtx` endpoint: the Google engine's fallback when
/// `translate-pa` fails (see DESIGN.md → "Google `gtx` endpoint").
///
/// The text goes in a form-encoded POST body, so long selections never hit URL length limits.
/// Dictionary data, when wanted, comes in the same round trip.
struct GtxEndpoint: GoogleEndpoint {
    static let url = URL(string: "https://translate.google.com/translate_a/single")!

    let kind = GoogleEndpointKind.gtx
    private let client: HTTPClient
    private let timeout: TimeInterval

    init(client: HTTPClient = URLSessionHTTPClient(), timeout: TimeInterval = 6) {
        self.client = client
        self.timeout = timeout
    }

    func translate(_ text: String, from: String, to: String, dictionary: Bool) async throws -> Translation {
        let request = Self.makeRequest(text: text, from: from, to: to, timeout: timeout, dictionary: dictionary)
        let data = try await GoogleHTTP.send(request, with: client)
        return try GtxResponse.parse(data, query: text)
    }

    func phonetic(of word: String, from: String, to: String) async -> String? {
        let request = Self.makeRequest(text: word, from: from, to: to, timeout: timeout, phoneticOnly: true)
        guard let data = try? await GoogleHTTP.send(request, with: client) else { return nil }
        return GtxResponse.phonetic(in: data)
    }

    /// - Parameters:
    ///   - dictionary: Ask for dictionary data too.
    ///   - phoneticOnly: Request only the transliteration (`dt=rm`), nothing else.
    static func makeRequest(text: String, from: String, to: String, timeout: TimeInterval,
                            dictionary: Bool = false, phoneticOnly: Bool = false) -> URLRequest {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: from),
            URLQueryItem(name: "tl", value: to),
            URLQueryItem(name: "dt", value: phoneticOnly ? "rm" : "t"),
            URLQueryItem(name: "dj", value: "1"),
            URLQueryItem(name: "ie", value: "UTF-8"),
            URLQueryItem(name: "oe", value: "UTF-8"),
        ]
        if !phoneticOnly, dictionary {
            items += [
                // Part-of-speech labels in the target language ("danh từ" when translating into
                // Vietnamese), as Google Translate shows them; definitions stay in the source language.
                URLQueryItem(name: "hl", value: to),
                URLQueryItem(name: "dt", value: "bd"),
                URLQueryItem(name: "dt", value: "md"),
                URLQueryItem(name: "dt", value: "ex"),
                URLQueryItem(name: "dt", value: "rm"),
            ]
        }
        components.queryItems = items

        var request = URLRequest(url: components.url!, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(GoogleHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = GoogleHTTP.formBody([("q", text)])
        return request
    }
}
