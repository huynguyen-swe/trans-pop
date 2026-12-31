import Foundation

/// Why a language model can't be used right now.
nonisolated enum ModelUnavailability: Equatable, Sendable {
    case appleIntelligenceNotEnabled
    case modelNotReady
    case deviceNotEligible
}

nonisolated enum RewriteModelError: Error, Equatable, Sendable {
    /// The piece doesn't fit the model's context; split it and try again.
    case contextTooLong
    /// The model's safety guardrails refused the text.
    case guardrailViolation
    /// The model doesn't support the text's language.
    case unsupportedLanguage
    case unavailable(ModelUnavailability)
    /// A custom LLM's settings are wrong (shown to the user, no fallback, or a wrong key would go
    /// unnoticed).
    case serviceRefused(ServiceIssue)
    /// A custom LLM couldn't be reached for now (offline, timeout, rate limit, server error);
    /// reported to the user, no other engine stands in.
    case serviceUnreachable(String)
    /// The answer was cut off at the response limit.
    case cutOff
    case failed(String)
}

/// Why a custom LLM service refused a request: a settings problem the user has to fix.
nonisolated enum ServiceIssue: Equatable, Sendable {
    case notConfigured
    case invalidURL(CustomLLMConfiguration.URLProblem)
    case keyRefused
    case notFound
    case badRequest(String)
    case unreadableAnswer

    var message: String {
        switch self {
        case .notConfigured: "In Settings, add the custom LLM's API URL and model, or choose another engine."
        case .invalidURL(let problem): problem.message
        case .keyRefused: "The API key was refused."
        case .notFound: "Check the API URL and model."
        case .badRequest(let detail): detail.isEmpty ? "The server refused the request." : "The server refused the request: \(detail)"
        case .unreadableAnswer: "The server's answer couldn't be read."
        }
    }
}

/// How much text a model takes: the model's context decides this, not the feature.
nonisolated struct ModelCapacity: Equatable, Sendable {
    /// The longest piece sent in one request (the answer must fit the context too).
    var maxPieceLength: Int
    /// The longest text the feature accepts with this model.
    var maxTextLength: Int

    /// Apple Intelligence: a 4,096-token context for instructions, the piece and its answer.
    static let appleIntelligence = ModelCapacity(maxPieceLength: 2_000, maxTextLength: 5_000)
    /// A custom LLM: larger contexts are the norm; pieces stay moderate so one slow answer doesn't
    /// hit the timeout.
    static let customLLM = ModelCapacity(maxPieceLength: 4_000, maxTextLength: 20_000)
}

/// A language model that answers one tagged request: Apple Intelligence or the user's own LLM.
protocol RewriteModel {
    var capacity: ModelCapacity { get }
    /// nil when the model can be used.
    var unavailability: ModelUnavailability? { get }
    func supports(_ language: Language) -> Bool
    /// Starts loading the model, to hide part of the first request's delay.
    func prewarm()
    /// The model's answer, as returned (before `TaggedPrompt.unwrap`).
    func respond(to request: TaggedPrompt.Request) async throws -> String
}
