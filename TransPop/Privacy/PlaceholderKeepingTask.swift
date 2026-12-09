import Foundation

/// A rewrite task for text whose sensitive parts were replaced by `SensitiveTextMask` placeholders:
/// the model is told to keep them, and answers that drop or repeat one are rejected.
nonisolated struct PlaceholderKeepingTask: RewriteTask {
    let base: RewriteTask

    var instructions: String {
        base.instructions + " " + SensitiveTextMask.keepPlaceholdersInstruction
    }

    func task(tag: String) -> String { base.task(tag: tag) }

    func pieces(of text: String, maxLength: Int) -> [String] {
        base.pieces(of: text, maxLength: maxLength)
    }

    var rules: [OutputRule] { [PlaceholdersKeptRule()] + base.rules }
}

/// Every placeholder in the input appears exactly once in the answer.
nonisolated struct PlaceholdersKeptRule: OutputRule {
    func failure(input: String, output: String) -> OutputFailure? {
        for placeholder in SensitiveTextMask.placeholders(in: input)
        where output.components(separatedBy: placeholder).count != 2 {
            return .placeholdersChanged
        }
        return nil
    }
}
