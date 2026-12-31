#if DEBUG
import Foundation

/// Debug-only: fixed popup states for `--selftest-popup-grammar <case> --snapshot <png> [--dark]`,
/// so the layout can be checked without a model or a selection.
enum RewritePopupSamples {
    static let names = [
        "fix", "no-mistakes", "spelling-only", "spelling-only-preparing", "spelling-only-unsupported",
        "could-not-fix", "vietnamese", "japanese",
        "polish", "polish-changes", "nothing-to-polish", "checking", "polishing", "long",
        "translation", "translation-word", "short", "short-translation", "message",
    ]

    /// Text read from a screen area, for `--selftest-popup-read-text [--long]`.
    static let shortReadText = "Ticket prices have risen 20% compared to last year."
    static let longReadText = (1...6).map { index in
        "Paragraph \(index). The museum opens at nine and closes at six, except on public holidays, when "
            + "it closes at four. Tickets bought online are valid for the whole day and can be refunded until noon."
    }.joined(separator: "\n\n")

    static func state(_ name: String) -> PopupState? {
        switch name {
        case "fix":
            return fix("She don't like going to school because the teacher are very strict.",
                       "She doesn't like going to school because the teacher is very strict.")
        case "short":
            return fix("silient", "silent")
        case "short-translation":
            return .result(Translation(text: "im lặng", detectedSource: "en", word: nil))
        case "no-mistakes":
            return fix("This sentence is already correct.", "This sentence is already correct.")
        case "spelling-only":
            return fix("I forgot my bok and I was very sadd.", "I forgot my book and I was very sad.",
                       engine: .spellingOnly, note: .modelUnavailable(.appleIntelligenceNotEnabled))
        case "spelling-only-preparing":
            return fix("I forgot my bok and I was very sadd.", "I forgot my book and I was very sad.",
                       engine: .spellingOnly, note: .modelUnavailable(.modelNotReady))
        case "spelling-only-unsupported":
            return fix("I forgot my bok and I was very sadd.", "I forgot my book and I was very sad.",
                       engine: .spellingOnly, note: .modelUnavailable(.deviceNotEligible))
        case "could-not-fix":
            return fix("what is the capital of france", "what is the capital of france",
                       engine: .spellingOnly, note: .couldNotFix)
        case "vietnamese":
            return fix("Tôi quên sách vỡ ở nhà.", "Tôi quên sách vở ở nhà.")
        case "japanese":
            return fix("私は昨日学校を行きました。", "私は昨日学校に行きました。")
        case "polish", "polish-changes":
            var presentation = PolishPresentation.make(PolishResult(
                input: "I am writing to tell you that the meeting is moved to next week because many people can't come in this day.",
                text: "I'm writing to let you know that the meeting has been moved to next week, as many people can't make it that day."))
            presentation.showsChanges = name == "polish-changes"
            return .rewrite(presentation)
        case "nothing-to-polish":
            return .rewrite(PolishPresentation.make(PolishResult(input: "This reads well.", text: "This reads well.")))
        case "translation":
            return .result(Translation(text: "I will send the report before Friday.", detectedSource: "vi", word: nil))
        case "translation-word":
            let word = WordInfo(source: "report", phonetic: "rɪˈpɔːt",
                                alternatives: [.init(term: "báo cáo", partOfSpeech: "noun", backTranslations: ["report"])],
                                definitions: [])
            return .result(Translation(text: "báo cáo", detectedSource: "en", word: word))
        case "message":
            return .message("Couldn't translate (you're offline).")
        case "checking":
            return .working("Checking grammar…")
        case "polishing":
            return .working("Polishing…")
        case "long":
            let sentence = "Yesterday I go to the market with my mother and we buyed many vegetable. "
            let fixed = "Yesterday I went to the market with my mother and we bought many vegetables. "
            return fix(String(repeating: sentence, count: 30), String(repeating: fixed, count: 30))
        case "medium":
            let sentence = "Yesterday I go to the market with my mother and we buyed many vegetable. "
            let fixed = "Yesterday I went to the market with my mother and we bought many vegetables. "
            return fix(String(repeating: sentence, count: 3), String(repeating: fixed, count: 3))
        default:
            return nil
        }
    }

    private static func fix(_ input: String, _ output: String,
                            engine: GrammarFixResult.Engine = .appleIntelligence,
                            note: GrammarFixResult.Note? = nil) -> PopupState {
        .rewrite(GrammarFixPresentation.make(GrammarFixResult(input: input, text: output, engine: engine, note: note)))
    }
}
#endif
