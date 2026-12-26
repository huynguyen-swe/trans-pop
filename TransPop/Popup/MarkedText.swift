import AppKit

/// Draws a rewrite result as text: the changes marked (removed words struck through in a muted
/// red, added words green on a light green background), the clean text, or the "nothing changed"
/// message with a check mark.
enum MarkedText {
    /// Set on what is drawn but isn't part of the result: removed words, and the space put between
    /// a removed word and its replacement.
    static let notInResult = NSAttributedString.Key("TransPop.notInResult")

    /// The plain text of a piece of a drawn result, without what isn't part of it.
    static func resultText(_ text: NSAttributedString) -> String {
        var result = ""
        text.enumerateAttribute(notInResult, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value == nil { result += (text.string as NSString).substring(with: range) }
        }
        return result
    }

    static let removedColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 1, green: 0.54, blue: 0.5, alpha: 1)
            : NSColor(srgbRed: 0.7, green: 0.15, blue: 0.12, alpha: 0.85)
    }
    static let addedColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.49, green: 0.89, blue: 0.61, alpha: 1)
            : NSColor(srgbRed: 0.08, green: 0.47, blue: 0.18, alpha: 1)
    }
    static let addedBackground = NSColor(name: nil) { appearance in
        NSColor(srgbRed: 0.2, green: 0.78, blue: 0.35,
                alpha: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.22 : 0.16)
    }

    static func attributed(_ presentation: RewritePresentation,
                           base: [NSAttributedString.Key: Any]) -> NSAttributedString {
        guard presentation.hasChanges else { return noChanges(presentation.noChangesMessage, base: base) }
        guard presentation.showsChanges else { return NSAttributedString(string: presentation.output, attributes: base) }

        let result = NSMutableAttributedString()
        var previous: TextDiff.Segment?
        for segment in presentation.segments {
            switch segment {
            case .same(let text):
                result.append(NSAttributedString(string: text, attributes: base))
            case .removed(let text):
                var attributes = base
                attributes[.foregroundColor] = removedColor
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attributes[.strikethroughColor] = removedColor
                attributes[notInResult] = true
                result.append(NSAttributedString(string: text, attributes: attributes))
            case .added(let text):
                // A replacement reads "old new": separate the two unless whitespace already does.
                if case .removed(let removed)? = previous,
                   !(removed.last?.isWhitespace ?? true), !(text.first?.isWhitespace ?? true) {
                    result.append(NSAttributedString(string: " ", attributes: base.merging([notInResult: true]) { $1 }))
                }
                var attributes = base
                attributes[.foregroundColor] = addedColor
                attributes[.backgroundColor] = addedBackground
                result.append(NSAttributedString(string: text, attributes: attributes))
            }
            previous = segment
        }
        return result
    }

    private static func noChanges(_ message: String, base: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(.init(paletteColors: [.white, .systemGreen]))
        if let image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) {
            let attachment = NSTextAttachment()
            attachment.image = image
            attachment.bounds = CGRect(x: 0, y: -2, width: image.size.width, height: image.size.height)
            result.append(NSAttributedString(attachment: attachment))
            result.append(NSAttributedString(string: " ", attributes: base))
        }
        result.append(NSAttributedString(string: message, attributes: base))
        return result
    }
}
