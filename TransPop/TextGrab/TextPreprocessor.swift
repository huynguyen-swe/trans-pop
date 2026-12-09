import Foundation

/// Cleans grabbed text before translation.
nonisolated enum TextPreprocessor {
    /// Longer selections are cut; up to this length they are translated in pieces (see `TextChunker`).
    static let maxLength = 20_000

    /// Returns nil when nothing translatable is left.
    static func prepare(_ raw: String) -> String? {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            // Unicode's own separators, which some apps put in text: a paragraph separator is a
            // paragraph break, a line separator a line break. translate-pa turns both into spaces.
            .replacingOccurrences(of: "\u{2029}", with: "\n\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        let text = unwrapLines(normalized)
        guard text.count > maxLength else { return text }
        return String(text.prefix(maxLength))
    }

    /// Joins hard-wrapped lines (common when copying from PDFs) while keeping paragraph breaks and list items.
    static func unwrapLines(_ text: String) -> String {
        let paragraphs = text.split(separator: blankLinePattern)
        return paragraphs
            .map { unwrapParagraph(String($0)) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    private static var blankLinePattern: Regex<AnyRegexOutput> { try! Regex(#"\n[ \t]*\n\s*"#) }

    private static func unwrapParagraph(_ paragraph: String) -> String {
        let lines = paragraph
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var result = ""
        for line in lines {
            if result.isEmpty {
                result = line
            } else if isListItem(line) {
                result += "\n" + line
            } else if result.hasSuffix("-"), let first = line.first, first.isLowercase,
                      let beforeHyphen = result.dropLast().last, beforeHyphen.isLetter {
                // "inter-\nnational" → "international"
                result.removeLast()
                result += line
            } else {
                result += " " + line
            }
        }
        return result.replacing(try! Regex(#" {2,}"#), with: " ")
    }

    private static var listItemPattern: Regex<AnyRegexOutput> { try! Regex(#"^([•▪◦\-–*]|\d{1,3}[.)])\s+"#) }

    private static func isListItem(_ line: String) -> Bool {
        line.firstMatch(of: listItemPattern) != nil
    }
}
