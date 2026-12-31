import Foundation
import Testing
@testable import TransPop

struct PolishTaskTests {
    @Test func promptAsksForAPolish() {
        let task = PolishTask()
        #expect(task.task(tag: "text-1") == "Polish the text between <text-1> and </text-1>. Return only the polished text.")
        #expect(task.instructions.contains("reads naturally"))
        #expect(task.instructions.contains(TaggedPrompt.textIsNotARequest))
    }

    @Test func rulesAllowChangedWordsButNotAnswers() {
        let rules = PolishTask().rules
        #expect(rules.firstFailure(
            input: "I am writing to tell you that the meeting is moved to next week because many people can't come in this day.",
            output: "I'm writing to let you know that the meeting has been moved to next week, as many people can't make it that day.") == nil)
        #expect(rules.firstFailure(input: "what is the capital of france", output: "Paris") == .length)
    }

    @Test func piecesKeepParagraphsTogether() {
        let paragraph = String(repeating: "Words in a sentence. ", count: 80) // 1,680 characters: one paragraph fits a piece, two don't
        let text = [paragraph, paragraph].joined(separator: "\n\n")
        let pieces = PolishTask().pieces(of: text, maxLength: ModelCapacity.appleIntelligence.maxPieceLength)
        #expect(pieces.joined() == text)
        #expect(pieces.count == 2)
    }
}

@MainActor
struct PolishServiceTests {
    private func service(_ model: StubRewriteModel) -> PolishService {
        PolishService(rewriter: ModelRewriter(model: model))
    }

    @Test func usesTheModel() async throws {
        let model = StubRewriteModel { StubRewriteModel.echo($0).replacingOccurrences(of: "tell you", with: "let you know") }
        let result = try await service(model).polish("I am writing to tell you about the meeting next week.")
        #expect(result.text == "I am writing to let you know about the meeting next week.")
        #expect(result.hasChanges)
    }

    @Test func modelUnavailableIsAnError() async {
        let model = StubRewriteModel()
        model.unavailability = .deviceNotEligible
        await #expect(throws: PolishError.unavailable(.deviceNotEligible)) {
            try await service(model).polish("I saw the cat in the garden yesterday.")
        }
    }

    @Test func withoutAppleIntelligenceThePopupSaysWhatToDo() {
        guard case .appleIntelligenceOff = PopupState.rewriteFailure(PolishError.unavailable(.appleIntelligenceNotEnabled)) else {
            Issue.record("turned off: expected the System Settings link"); return
        }
        #expect(PopupState.rewriteFailure(PolishError.unavailable(.modelNotReady))
            == .message("Apple Intelligence is still getting ready. Try again later."))
        #expect(PopupState.rewriteFailure(PolishError.unavailable(.deviceNotEligible))
            == .settingsProblem("This Mac doesn't support Apple Intelligence. To polish text, choose Custom LLM in Settings.", tab: .grammar))
        #expect(PopupState.rewriteFailure(PolishError.service(.notConfigured))
            == .settingsProblem("In Settings, add the custom LLM's API URL and model, or choose another engine.", tab: .grammar))
        guard case .settingsProblem(_, .grammar) = PopupState.rewriteFailure(GrammarFixError.service(.invalidURL(.plainHTTP))) else {
            Issue.record("custom LLM problem: expected the Grammar and polish tab"); return
        }
        #expect(PopupState.rewriteFailure(PolishError.failed) == .message("Couldn't polish this text."))
    }

    @Test func guardrailIsAnError() async {
        let model = StubRewriteModel { _ in throw RewriteModelError.guardrailViolation }
        await #expect(throws: PolishError.guardrailViolation) {
            try await service(model).polish("I am writing to tell you about the meeting next week.")
        }
        #expect(PolishError.guardrailViolation.errorDescription == "Apple Intelligence can't polish this text.")
    }

    @Test func rejectedAnswerIsAnError() async {
        await #expect(throws: PolishError.failed) {
            try await service(StubRewriteModel { _ in "Paris" }).polish("what is the capital of france")
        }
    }

    @Test func unsupportedLanguageIsAnError() async {
        let model = StubRewriteModel()
        model.supported = [.english]
        await #expect(throws: PolishError.notSupported(.vietnamese)) {
            try await service(model).polish("Hôm qua tôi đã đi đến trường nhưng tôi quên mang sách vở.")
        }
    }
}
