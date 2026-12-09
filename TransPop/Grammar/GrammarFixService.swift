import Foundation

nonisolated struct GrammarFixResult: Equatable, Sendable {
    enum Engine: String, Sendable {
        case appleIntelligence = "Apple Intelligence"
        case customLLM = "Custom LLM"
        case spellingOnly = "Spelling only"
    }

    /// Why only spelling was checked.
    enum Note: Equatable, Sendable {
        case modelUnavailable(ModelUnavailability)
        case languageNotSupported(Language)
        /// Apple Intelligence's guardrails refused the text.
        case guardrailViolation
        /// The model's answer was rejected or the model failed.
        case couldNotFix
    }

    /// The text that was checked (trimmed).
    var input: String
    var text: String
    var engine: Engine
    var note: Note?

    var hasChanges: Bool { text != input }
}

nonisolated enum GrammarFixError: LocalizedError, Equatable, Sendable {
    case noText
    /// Longer than the chosen engine takes (its `ModelCapacity.maxTextLength`).
    case tooLong(Int)
    case notAvailable(Language?)
    /// The custom LLM's settings need fixing.
    case service(ServiceIssue)
    /// The custom LLM couldn't be reached (no fallback to another engine).
    case serviceUnreachable(String)

    var errorDescription: String? {
        switch self {
        case .noText:
            "No text selected."
        case .tooLong(let limit):
            "Grammar fixing works on up to \(limit.formatted()) characters with this engine."
        case .notAvailable(let language?):
            "Grammar check isn't available for \(language.displayName)."
        case .notAvailable(nil):
            "Grammar check isn't available for this language."
        case .service(let issue):
            issue.message
        case .serviceUnreachable(let reason):
            "Your LLM couldn't be reached (\(reason)). Try again later."
        }
    }
}

/// Fixes grammar with the chosen engine: the custom LLM, or Apple Intelligence. The engines don't
/// stand in for each other: a custom LLM that is misconfigured or unreachable is reported. Within
/// an engine, spelling only (`NSSpellChecker`) is the fallback when the answer is rejected, and,
/// for Apple Intelligence, when it can't be used, doesn't support the language or its guardrails
/// refuse the text.
final class GrammarFixService {
    private let rewriter: ModelRewriter
    /// The custom LLM, when the user chose it (read for every request).
    private let customRewriter: () -> ModelRewriter?
    private let task: GrammarFixTask
    private let spelling: SpellingChecking
    private let detector: LanguageDetecting
    private let log = AppLog(category: "grammar")

    init(rewriter: ModelRewriter = ModelRewriter(),
         customRewriter: @escaping () -> ModelRewriter? = { nil },
         task: GrammarFixTask = GrammarFixTask(),
         spelling: SpellingChecking = SpellingCorrector(),
         detector: LanguageDetecting = LanguageDetector()) {
        self.rewriter = rewriter
        self.customRewriter = customRewriter
        self.task = task
        self.spelling = spelling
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
    func fix(_ rawText: String, route: RewriteRoute = .chosen) async throws -> GrammarFixResult {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw GrammarFixError.noText }
        let language = detector.detect(text)

        let task: RewriteTask = route == .chosenKeepingPlaceholders ? PlaceholderKeepingTask(base: self.task) : self.task
        if route != .onThisMac, let custom = customRewriter() {
            guard text.count <= custom.capacity.maxTextLength else {
                throw GrammarFixError.tooLong(custom.capacity.maxTextLength)
            }
            do {
                let fixed = try await custom.rewrite(text, with: task)
                return GrammarFixResult(input: text, text: fixed, engine: .customLLM)
            } catch where error is CancellationError || Task.isCancelled {
                throw CancellationError()
            } catch RewriteModelError.serviceRefused(let issue) {
                throw GrammarFixError.service(issue)
            } catch RewriteModelError.serviceUnreachable(let reason) {
                throw GrammarFixError.serviceUnreachable(reason)
            } catch {
                log.info("custom LLM answer not used: \(error)")
                return try spellingOnly(text, language: language, note: .couldNotFix)
            }
        }

        guard text.count <= rewriter.capacity.maxTextLength else {
            throw GrammarFixError.tooLong(rewriter.capacity.maxTextLength)
        }
        switch rewriter.readiness(for: language) {
        case .unavailable(let reason):
            return try spellingOnly(text, language: language, note: .modelUnavailable(reason))
        case .languageNotSupported(let language):
            return try spellingOnly(text, language: language, note: .languageNotSupported(language))
        case .ready:
            break
        }

        do {
            let fixed = try await rewriter.rewrite(text, with: task)
            return GrammarFixResult(input: text, text: fixed, engine: .appleIntelligence)
        } catch where error is CancellationError || Task.isCancelled {
            // Cancelled (the popup closed): stop, whatever error the model threw for it, instead of
            // treating it as a failed answer and falling back.
            throw CancellationError()
        } catch RewriteModelError.guardrailViolation {
            return try spellingOnly(text, language: language, note: .guardrailViolation)
        } catch RewriteModelError.unavailable(let reason) {
            return try spellingOnly(text, language: language, note: .modelUnavailable(reason))
        } catch RewriteModelError.unsupportedLanguage {
            let guess = language ?? detector.bestGuess(text, among: Language.allCases)
            return try spellingOnly(text, language: language,
                                    note: guess.map(GrammarFixResult.Note.languageNotSupported) ?? .couldNotFix)
        } catch {
            log.info("model answer not used: \(error)")
            return try spellingOnly(text, language: language, note: .couldNotFix)
        }
    }

    private func spellingOnly(_ text: String, language: Language?, note: GrammarFixResult.Note) throws -> GrammarFixResult {
        let spellLanguage = language ?? detector.bestGuess(text, among: Language.allCases)
        if let spellLanguage, !spelling.supports(spellLanguage) {
            throw GrammarFixError.notAvailable(spellLanguage)
        }
        let fixed = spelling.correct(text, language: spellLanguage)
        return GrammarFixResult(input: text, text: fixed, engine: .spellingOnly, note: note)
    }
}
