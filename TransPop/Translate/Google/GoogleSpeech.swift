import Foundation

/// Pronunciation audio from Google Translate's unofficial `translate_tts` endpoint (no key or
/// signature). Returns MP3 data, a few KB per word, kept in memory only.
struct GoogleSpeech {
    static let endpoint = URL(string: "https://translate.google.com/translate_tts")!

    private let client: HTTPClient
    private let timeout: TimeInterval

    init(client: HTTPClient = URLSessionHTTPClient(), timeout: TimeInterval = 4) {
        self.client = client
        self.timeout = timeout
    }

    /// - Parameter language: Google language code ("en", "zh-CN", …).
    func audio(for text: String, language: String) async throws -> Data {
        let (data, response) = try await client.data(for: Self.makeRequest(text: text, language: language, timeout: timeout))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("audio/") == true,
              !data.isEmpty else {
            throw TranslationError.unexpectedResponse
        }
        return data
    }

    static func makeRequest(text: String, language: String, timeout: TimeInterval) -> URLRequest {
        // `q` is percent-encoded by hand so "+" and "&" survive (see GoogleHTTP.formEncode).
        let query = "ie=UTF-8&client=gtx&tl=\(GoogleHTTP.formEncode(language))&q=\(GoogleHTTP.formEncode(text))"
        var request = URLRequest(url: URL(string: "\(endpoint.absoluteString)?\(query)")!, timeoutInterval: timeout)
        request.setValue(GoogleHTTP.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }
}
