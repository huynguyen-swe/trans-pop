import Foundation

/// Why an answer was rejected.
nonisolated enum OutputFailure: Equatable, Sendable {
    case empty
    case otherLanguage
    case wordsChanged
    case length
    /// A `SensitiveTextMask` placeholder is missing or repeated.
    case placeholdersChanged
}

/// One test a model's answer must pass to count as the input text, rewritten, and not an answer
/// to it, an instruction it followed, a translation or something else. Rules are on-device and
/// fast; no model or network call. A feature picks the rules it needs (`RewriteTask.rules`).
protocol OutputRule {
    /// nil when the answer passes. Both texts are trimmed.
    func failure(input: String, output: String) -> OutputFailure?
}

extension Array where Element == OutputRule {
    /// The first rule's failure, or `.empty` for an empty answer; nil when every rule passes.
    func firstFailure(input: String, output: String) -> OutputFailure? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let output = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return .empty }
        for rule in self {
            if let failure = rule.failure(input: input, output: output) { return failure }
        }
        return nil
    }
}
