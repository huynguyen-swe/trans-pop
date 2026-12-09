import Foundation

/// A text with its sensitive parts replaced by placeholders, and what to put back.
nonisolated struct MaskedText: Equatable, Sendable {
    /// What is sent: the text with placeholders.
    var text: String
    /// Placeholder → the original it stands for, in text order.
    var hidden: [(placeholder: String, original: String)]

    /// True when nothing but placeholders and white space would be sent.
    var isOnlyPlaceholders: Bool {
        var rest = text
        for item in hidden { rest = rest.replacingOccurrences(of: item.placeholder, with: "") }
        return rest.allSatisfy(\.isWhitespace)
    }

    static func == (lhs: MaskedText, rhs: MaskedText) -> Bool {
        lhs.text == rhs.text && lhs.hidden.elementsEqual(rhs.hidden) { $0 == $1 }
    }
}

/// "Hide it and send" (plan 6): replaces each finding with a placeholder before the text leaves
/// the Mac, and puts the originals back in the answer.
nonisolated enum SensitiveTextMask {
    /// The placeholder for the finding at `index` (1-based).
    static func placeholder(_ index: Int) -> String {
        "[[\(index)]]"
    }

    /// Told to a model that rewrites text with placeholders in it.
    static let keepPlaceholdersInstruction =
        "Parts of the text were replaced by placeholders such as [[1]]. Keep every placeholder exactly as it is, once, where it belongs."

    /// The placeholders in `text`, in order.
    static func placeholders(in text: String) -> [String] {
        let pattern = /\[\[[0-9]+\]\]/
        return text.matches(of: pattern).map { String(text[$0.range]) }
    }

    static func hide(_ text: String, findings: [SensitiveFinding],
                     placeholder: (Int) -> String = placeholder) -> MaskedText {
        var result = ""
        var hidden: [(placeholder: String, original: String)] = []
        var cursor = text.startIndex
        for finding in findings.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            guard finding.range.lowerBound >= cursor else { continue }
            let token = placeholder(hidden.count + 1)
            result += text[cursor..<finding.range.lowerBound]
            result += token
            hidden.append((token, String(text[finding.range])))
            cursor = finding.range.upperBound
        }
        result += text[cursor...]
        return MaskedText(text: result, hidden: hidden)
    }

    /// The answer with the originals put back, or nil when a placeholder is missing or appears
    /// more than once: then nobody can tell where the secret belongs, and it is not guessed.
    static func restore(_ answer: String, from masked: MaskedText) -> String? {
        for item in masked.hidden where answer.components(separatedBy: item.placeholder).count != 2 {
            return nil
        }
        // One pass over the answer, so an original that happens to contain a placeholder's text is
        // never replaced in turn.
        var restored = ""
        var rest = answer[...]
        while let next = masked.hidden
            .compactMap({ item in rest.range(of: item.placeholder).map { (range: $0, original: item.original) } })
            .min(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            restored += rest[..<next.range.lowerBound]
            restored += next.original
            rest = rest[next.range.upperBound...]
        }
        restored += rest
        return restored
    }
}
