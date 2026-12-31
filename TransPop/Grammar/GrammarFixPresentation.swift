import Foundation

/// How a grammar fix shows in the popup: changes marked, the change count, and a note when only
/// spelling was checked.
enum GrammarFixPresentation {
    /// - Parameter customLLMChosen: The custom LLM is the grammar engine already (this text was kept on the
    ///   Mac because it looks sensitive), so the note doesn't suggest choosing it.
    static func make(_ result: GrammarFixResult, customLLMChosen: Bool = false) -> RewritePresentation {
        RewritePresentation(
            input: result.input,
            output: result.text,
            showsChanges: true,
            canToggleChanges: false,
            noChangesMessage: result.engine == .spellingOnly ? "No spelling mistakes found." : "No mistakes found.",
            note: result.note.map { note($0, customLLMChosen: customLLMChosen) }
        )
    }

    static func note(_ note: GrammarFixResult.Note, customLLMChosen: Bool = false) -> RewritePresentation.Note {
        switch note {
        case .modelUnavailable(.appleIntelligenceNotEnabled):
            .init(text: "Only spelling was checked. Turn on Apple Intelligence to fix grammar.", link: .appleIntelligenceSettings)
        case .modelUnavailable(.modelNotReady):
            .init(text: "Only spelling was checked. Apple Intelligence is still getting ready. Try again later.")
        case .modelUnavailable(.deviceNotEligible) where customLLMChosen:
            .init(text: "Only spelling was checked: this Mac doesn't support Apple Intelligence.")
        case .modelUnavailable(.deviceNotEligible):
            .init(text: "Only spelling was checked: this Mac doesn't support Apple Intelligence. To fix grammar, choose Custom LLM in Settings.",
                  link: .transPopSettings)
        case .languageNotSupported(let language):
            .init(text: "Only spelling was checked: Apple Intelligence doesn't support \(language.displayName).")
        case .guardrailViolation:
            .init(text: "Apple Intelligence wouldn't check this text, so only spelling was checked.")
        case .couldNotFix:
            .init(text: "Couldn't fix the grammar of this text. Only spelling was checked.")
        }
    }
}
