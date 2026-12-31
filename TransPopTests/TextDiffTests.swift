import Foundation
import Testing
@testable import TransPop

struct TextDiffTests {
    /// Both texts come back from the segments.
    private func rebuilt(_ segments: [TextDiff.Segment]) -> (old: String, new: String) {
        var old = "", new = ""
        for segment in segments {
            switch segment {
            case .same(let text): old += text; new += text
            case .removed(let text): old += text
            case .added(let text): new += text
            }
        }
        return (old, new)
    }

    @Test func marksReplacedWords() {
        let old = "She don't like school because the teacher are strict."
        let new = "She doesn't like school because the teacher is strict."
        let segments = TextDiff.segments(from: old, to: new)
        #expect(segments == [
            .same("She "), .removed("don't"), .added("doesn't"),
            .same(" like school because the teacher "), .removed("are"), .added("is"), .same(" strict."),
        ])
        #expect(TextDiff.changeCount(segments) == 2)
        #expect(rebuilt(segments) == (old, new))
    }

    @Test func mergesNeighbouringChangesAcrossSpaces() {
        let segments = TextDiff.segments(from: "people can't come in this day", to: "people can't make it that day")
        #expect(segments == [.same("people can't "), .removed("come in this"), .added("make it that"), .same(" day")])
        #expect(TextDiff.changeCount(segments) == 1)
    }

    @Test func keepsSharedWhitespaceOutOfAReplacement() {
        let segments = TextDiff.segments(from: "the meeting is moved", to: "the meeting has been moved")
        #expect(segments == [.same("the meeting "), .removed("is"), .added("has been"), .same(" moved")])
    }

    @Test func comparesJapanesePerCharacter() {
        let segments = TextDiff.segments(from: "私は学校を行きました。", to: "私は学校に行きました。")
        #expect(segments == [.same("私は学校"), .removed("を"), .added("に"), .same("行きました。")])
    }

    @Test func accentFixIsOneWord() {
        let segments = TextDiff.segments(from: "sách vỡ", to: "sách vở")
        #expect(segments == [.same("sách "), .removed("vỡ"), .added("vở")])
    }

    @Test func unchangedTextHasNoChanges() {
        let segments = TextDiff.segments(from: "Already fine.", to: "Already fine.")
        #expect(segments == [.same("Already fine.")])
        #expect(TextDiff.changeCount(segments) == 0)
    }

    @Test func longTextRebuildsExactly() {
        let old = String(repeating: "Yesterday I go to the market and buyed many vegetable.\n\n", count: 20)
        let new = String(repeating: "Yesterday I went to the market and bought many vegetables.\n\n", count: 20)
        let segments = TextDiff.segments(from: old, to: new)
        #expect(rebuilt(segments) == (old, new))
        #expect(TextDiff.changeCount(segments) == 60)
    }

    @Test func tokensKeepApostrophesInsideWords() {
        #expect(TextDiff.tokens("I'm here, don't go") == ["I'm", " ", "here", ",", " ", "don't", " ", "go"])
    }
}

struct RewritePresentationTests {
    @Test func grammarFixShowsMarksAndCount() {
        let presentation = GrammarFixPresentation.make(GrammarFixResult(
            input: "She go home.", text: "She goes home.", engine: .appleIntelligence))
        #expect(presentation.showsChanges && !presentation.canToggleChanges)
        #expect(presentation.changeCountLabel == "1 change")
        #expect(presentation.note == nil)
    }

    @Test func spellingOnlyHasANoteWithALinkWhenAppleIntelligenceIsOff() {
        let presentation = GrammarFixPresentation.make(GrammarFixResult(
            input: "bok", text: "book", engine: .spellingOnly, note: .modelUnavailable(.appleIntelligenceNotEnabled)))
        #expect(presentation.note?.link == .appleIntelligenceSettings)
        #expect(GrammarFixPresentation.note(.modelUnavailable(.modelNotReady)).link == nil)
        #expect(GrammarFixPresentation.note(.modelUnavailable(.modelNotReady)).text.hasSuffix("Try again later."))
        #expect(GrammarFixPresentation.make(GrammarFixResult(input: "ok", text: "ok", engine: .spellingOnly, note: .couldNotFix))
            .noChangesMessage == "No spelling mistakes found.")
    }

    @Test func aMacWithoutAppleIntelligenceIsPointedToTheCustomLLM() {
        let note = GrammarFixPresentation.note(.modelUnavailable(.deviceNotEligible))
        #expect(note.text.contains("choose Custom LLM") && note.link == .transPopSettings)
        // Sensitive text kept on the Mac while the custom LLM is the engine: nothing to choose.
        let kept = GrammarFixPresentation.note(.modelUnavailable(.deviceNotEligible), customLLMChosen: true)
        #expect(!kept.text.contains("Custom LLM") && kept.link == nil)
    }

    @Test func polishStartsCleanAndToggles() {
        var presentation = PolishPresentation.make(PolishResult(input: "I am here.", text: "I'm here."))
        #expect(!presentation.showsChanges && presentation.canToggleChanges)
        #expect(presentation.toggleTitle == "Show changes")
        presentation.showsChanges = true
        #expect(presentation.toggleTitle == "Hide changes")
    }

    @Test func markedTextUsesTheCleanTextWhenChangesAreHidden() {
        let base: [NSAttributedString.Key: Any] = [:]
        var presentation = PolishPresentation.make(PolishResult(input: "I am here.", text: "I'm here."))
        #expect(MarkedText.attributed(presentation, base: base).string == "I'm here.")
        presentation.showsChanges = true
        #expect(MarkedText.attributed(presentation, base: base).string == "I am I'm here.")
    }
}
