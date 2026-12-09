import Foundation

/// Minimal HTTP abstraction so tests can supply canned responses.
protocol HTTPClient {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

/// The session for Google's endpoints. Ephemeral: no cookies, no cache, nothing persisted to disk.
struct URLSessionHTTPClient: HTTPClient {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        // Requests from app bundles over TLS 1.3 get Google's "unusual traffic" 429 page, while the
        // identical request from a command-line tool or over TLS 1.2 succeeds (tested 2026-11-29 on
        // macOS 27). Capping at TLS 1.2 avoids the block; the connection is still encrypted with
        // modern cipher suites.
        configuration.tlsMaximumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: configuration)
    }()

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await Self.session.data(for: request)
    }
}

/// What every request to Google's endpoints shares.
nonisolated enum GoogleHTTP {
    static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36"

    /// Percent-encodes everything except unreserved characters. In particular `+` becomes `%2B`,
    /// because form decoding would otherwise turn it into a space ("C++" → "C  ").
    static func formEncode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        // `alphanumerics` includes non-ASCII letters; restrict to ASCII so everything else is encoded.
        let asciiAllowed = allowed.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(127)))
        return text.addingPercentEncoding(withAllowedCharacters: asciiAllowed) ?? ""
    }

    /// A form body (`name=value&…`), every value encoded with `formEncode`.
    static func formBody(_ fields: [(String, String)]) -> Data {
        Data(fields.map { "\($0.0)=\(formEncode($0.1))" }.joined(separator: "&").utf8)
    }

    static func map(_ error: URLError) -> Error {
        switch error.code {
        case .cancelled:
            CancellationError()
        case .timedOut:
            TranslationError.timedOut
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            TranslationError.offline
        default:
            TranslationError.networkFailure
        }
    }

    /// Sends the request and returns the body of a 2xx answer; 429 is `rateLimited`, other
    /// statuses go to `failure` (which may look at the body) and then `httpStatus`.
    @MainActor static func send(_ request: URLRequest, with client: HTTPClient,
                     failure: (Int, Data) -> Error? = { _, _ in nil }) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await client.data(for: request)
        } catch let error as URLError {
            throw map(error)
        }
        guard let http = response as? HTTPURLResponse else { throw TranslationError.unexpectedResponse }
        switch http.statusCode {
        case 200..<300:
            return data
        case 429:
            throw TranslationError.rateLimited
        default:
            logFailure(http, data: data)
            throw failure(http.statusCode, data) ?? TranslationError.httpStatus(http.statusCode)
        }
    }

    /// Debug builds print what Google actually sent, to tell real rate limiting from parsing problems.
    static func logFailure(_ response: HTTPURLResponse, data: Data) {
        #if DEBUG
        let contentType = response.value(forHTTPHeaderField: "Content-Type") ?? "-"
        let preview = String(decoding: data.prefix(160), as: UTF8.self).replacingOccurrences(of: "\n", with: " ")
        AppLog.print("[google] \(response.url?.host() ?? "-") · HTTP \(response.statusCode) · \(contentType) · \(data.count) B · \(preview)")
        #endif
    }
}
