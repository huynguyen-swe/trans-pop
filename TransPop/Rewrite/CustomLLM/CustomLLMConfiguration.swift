import Foundation

/// Which model fixes grammar and polishes (Settings → Engines → Grammar and polish engine).
nonisolated enum RewriteEngineKind: String, CaseIterable, Sendable {
    case appleIntelligence
    case customLLM

    var displayName: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .customLLM: "Custom LLM"
        }
    }
}

/// The user's own LLM service: the API URL, key and model. TransPop ships no key and no default
/// service. Requests use the widely supported chat completions format.
nonisolated struct CustomLLMConfiguration: Equatable, Sendable {
    var apiURL: String
    var apiKey: String
    var model: String

    enum URLProblem: Error, Equatable, Sendable {
        case empty
        case invalid
        case plainHTTP

        var message: String {
            switch self {
            case .empty: "Add the API URL."
            case .invalid: "This isn't a valid URL."
            case .plainHTTP: "Use https. Plain http is only allowed for localhost."
            }
        }
    }

    /// `<API URL>/chat/completions`, or why the URL can't be used. A URL that already ends in
    /// `/chat/completions` is used as is. `https` only, except `http` for this Mac
    /// (`localhost`, `127.0.0.1`, `[::1]`), where a model may run without TLS.
    func endpoint() -> Result<URL, URLProblem> {
        var text = apiURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.empty) }
        while text.hasSuffix("/") { text.removeLast() }
        if !text.hasSuffix("/chat/completions") { text += "/chat/completions" }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), let host = url.host(percentEncoded: false),
              !host.isEmpty else { return .failure(.invalid) }
        switch scheme {
        case "https":
            return .success(url)
        case "http":
            return Self.localHosts.contains(host.lowercased()) ? .success(url) : .failure(.plainHTTP)
        default:
            return .failure(.invalid)
        }
    }

    private static let localHosts: Set<String> = ["localhost", "127.0.0.1", "::1", "[::1]"]

    var trimmedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// URL and model are set and the URL can be used.
    var isComplete: Bool {
        if case .success = endpoint(), !trimmedModel.isEmpty { return true }
        return false
    }
}
