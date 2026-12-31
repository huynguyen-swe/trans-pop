import Foundation

nonisolated struct PolishResult: Equatable, Sendable {
    /// The text that was polished (trimmed).
    var input: String
    var text: String

    var hasChanges: Bool { text != input }
}

nonisolated enum PolishError: LocalizedError, Equatable, Sendable {
    case noText
    /// Longer than the chosen engine takes (its `ModelCapacity.maxTextLength`).
    case tooLong(Int)
    case unavailable(ModelUnavailability)
    case notSupported(Language)
    case guardrailViolation
    case failed
    /// The custom LLM's settings need fixing.
    case service(ServiceIssue)
    /// The custom LLM couldn't be reached (no fallback to another engine).
    case serviceUnreachable(String)

    var errorDescription: String? {
        switch self {
        case .noText:
            "No text selected."
        case .tooLong(let limit):
            "Polish works on up to \(limit.formatted()) characters with this engine."
        case .unavailable(.appleIntelligenceNotEnabled):
            "Polish needs Apple Intelligence. Turn it on, or use a custom LLM."
        case .unavailable(.modelNotReady):
            "Apple Intelligence is still getting ready. Try again later."
        case .unavailable(.deviceNotEligible):
            "This Mac doesn't support Apple Intelligence. To polish text, choose Custom LLM in Settings."
        case .notSupported(let language):
            "Polish isn't available for \(language.displayName)."
        case .guardrailViolation:
            "Apple Intelligence can't polish this text."
        case .failed:
            "Couldn't polish this text."
        case .service(let issue):
            issue.message
        case .serviceUnreachable(let reason):
            "Your LLM couldn't be reached (\(reason)). Try again later."
        }
    }
}

/// Polishes text with the chosen engine: the custom LLM, or Apple Intelligence. No fallback of
/// any kind: the engines don't stand in for each other, and spelling fixes aren't a polish, so
/// when the engine can't be used or its answer is rejected, the popup says so.
final class PolishService {
    private let rewriter: ModelRewriter
    private let customRewriter: () -> ModelRewriter?
    private let task: PolishTask
    private let detector: LanguageDetecting
    private let log = AppLog(category: "polish")

    init(rewriter: ModelRewriter = ModelRewriter(),
         customRewriter: @escaping () -> ModelRewriter? = { nil },
         task: PolishTask = PolishTask(),
         detector: LanguageDetecting = LanguageDetector()) {
        self.rewriter = rewriter
        self.customRewriter = customRewriter
        self.task = task
        self.detector = detector
    }

    func prewarm() {
        rewriter.prewarm()
    }

    /// Whether the custom LLM is the chosen engine (read for every request).
    var usesCustomLLM: Bool { customRewriter() != nil }

    /// Whether Apple Intelligence can work on `text` now (else Fix grammar checks spelling only,
    /// and Polish can't run on this Mac).
    func appleIntelligenceIsReady(for text: String) -> Bool {
        rewriter.readiness(for: detector.detect(text)) == .ready
    }

    /// - Parameter route: The chosen engine, or another one for this request only (plan 6).
    func polish(_ rawText: String, route: RewriteRoute = .chosen) async throws -> PolishResult {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw PolishError.noText }
        let language = detector.detect(text)

        let task: RewriteTask = route == .chosenKeepingPlaceholders ? PlaceholderKeepingTask(base: self.task) : self.task
        if route != .onThisMac, let custom = customRewriter() {
            guard text.count <= custom.capacity.maxTextLength else {
                throw PolishError.tooLong(custom.capacity.maxTextLength)
            }
            do {
                return PolishResult(input: text, text: try await custom.rewrite(text, with: task))
            } catch where error is CancellationError || Task.isCancelled {
                throw CancellationError()
            } catch RewriteModelError.serviceRefused(let issue) {
                throw PolishError.service(issue)
            } catch RewriteModelError.serviceUnreachable(let reason) {
                throw PolishError.serviceUnreachable(reason)
            } catch {
                log.info("custom LLM answer not used: \(error)")
                throw PolishError.failed
            }
        }

        guard text.count <= rewriter.capacity.maxTextLength else {
            throw PolishError.tooLong(rewriter.capacity.maxTextLength)
        }
        switch rewriter.readiness(for: language) {
        case .unavailable(let reason): throw PolishError.unavailable(reason)
        case .languageNotSupported(let language): throw PolishError.notSupported(language)
        case .ready: break
        }

        do {
            return PolishResult(input: text, text: try await rewriter.rewrite(text, with: task))
        } catch where error is CancellationError || Task.isCancelled {
            // Cancelled (the popup closed): stop, whatever error the model threw for it, instead of
            // treating it as a failed answer and falling back.
            throw CancellationError()
        } catch RewriteModelError.guardrailViolation {
            throw PolishError.guardrailViolation
        } catch RewriteModelError.unavailable(let reason) {
            throw PolishError.unavailable(reason)
        } catch RewriteModelError.unsupportedLanguage {
            if let guess = language ?? detector.bestGuess(text, among: Language.allCases) {
                throw PolishError.notSupported(guess)
            }
            throw PolishError.failed
        } catch {
            log.info("model answer not used: \(error)")
            throw PolishError.failed
        }
    }
}
