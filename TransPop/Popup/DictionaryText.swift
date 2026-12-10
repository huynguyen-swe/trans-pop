import AppKit

/// Attributes the dictionary text view draws itself (plan 8). Nonisolated: TextKit reads them while
/// laying out.
nonisolated enum DictionaryTextAttribute {
    /// A back-translation, drawn as a chip (rounded background behind the text).
    static let chip = NSAttributedString.Key("TransPopDictionaryChip")
    /// An empty paragraph drawn as a divider line across the view.
    static let divider = NSAttributedString.Key("TransPopDictionaryDivider")
}

/// The expanded dictionary view's content as one attributed string, for `DictionaryTextView`:
/// translation, "Show less", the word with its phonetics and speaker, other translations and
/// definitions. The two buttons come in as attachments, so this stays a plain function of the data.
enum DictionaryText {
    static let maxAlternativesPerPartOfSpeech = 4
    static let maxDefinitionsPerPartOfSpeech = 2
    static let maxPartsOfSpeech = 3

    /// Space between blocks (translation, word, each section) and the dividers between them.
    static let blockGap: CGFloat = 12
    /// Horizontal padding inside a chip; chips sit this far from their text on both sides.
    nonisolated static let chipPadding: CGFloat = 6
    /// Space above and below a chip's text; the chip's fill reaches this far past the line's text.
    nonisolated static let chipVerticalPadding: CGFloat = 1
    /// Gap between two chips.
    static let chipGap: CGFloat = 4
    /// Space between the columns of "Other translations".
    static let columnGap: CGFloat = 10
    /// The term column is never wider than this share of the text width, so a long term can't push
    /// the chips off the view.
    static let maxTermColumnShare: CGFloat = 0.45

    /// - Parameters:
    ///   - width: The width the text is laid out in (the view's width without its padding).
    ///   - collapse: The "Show less" button, under the translation.
    ///   - speak: The speaker button, after the word and its phonetics.
    static func attributedString(translation: String, word: WordInfo, width: CGFloat,
                                 collapse: NSTextAttachment, speak: NSTextAttachment) -> NSAttributedString {
        var builder = Builder()

        builder.paragraph(spacingBefore: 0, lineSpacing: 3) {
            NSAttributedString(string: translation, attributes: [.font: Fonts.translation, .foregroundColor: NSColor.labelColor])
        }
        builder.paragraph(spacingBefore: 2) {
            attachment(collapse, font: Fonts.small)
        }

        builder.divider()
        builder.paragraph(spacingBefore: blockGap) {
            let line = NSMutableAttributedString(string: word.source, attributes: [.font: Fonts.word, .foregroundColor: NSColor.labelColor])
            if let phonetic = word.phonetic {
                line.append(gap(8, font: Fonts.phonetic))
                line.append(NSAttributedString(string: phonetic, attributes: [.font: Fonts.phonetic, .foregroundColor: NSColor.secondaryLabelColor]))
            }
            line.append(gap(8, font: Fonts.phonetic))
            line.append(attachment(speak, font: Fonts.phonetic))
            return line
        }

        let alternatives = grouped(word.alternatives, by: \.partOfSpeech, limit: maxAlternativesPerPartOfSpeech).flatMap(\.items)
        if !alternatives.isEmpty {
            builder.divider()
            builder.header("Other translations")
            appendAlternatives(alternatives, width: width, to: &builder)
        }

        let definitions = grouped(word.definitions, by: \.partOfSpeech, limit: maxDefinitionsPerPartOfSpeech)
        if !definitions.isEmpty {
            builder.divider()
            builder.header("Definitions")
            appendDefinitions(definitions, to: &builder)
        }
        return builder.result
    }

    /// The text a selection copies: as shown, without the buttons' attachment characters, the
    /// columns of a row and a bullet's gap as one space (decision 3), no spaces at line ends, and
    /// the empty lines left by "Show less" and the dividers made one blank line between blocks.
    nonisolated static func plainText(_ text: String) -> String {
        let lines = text
            .replacingOccurrences(of: "\u{FFFC}", with: "")
            .replacingOccurrences(of: "\t", with: " ")
            .components(separatedBy: "\n")
            .map { $0.replacing(/\s+$/, with: "") }
        var result: [String] = []
        for line in lines {
            if line.isEmpty, result.last?.isEmpty ?? true { continue }
            result.append(line)
        }
        while result.last?.isEmpty == true { result.removeLast() }
        return result.joined(separator: "\n")
    }

    // MARK: - Sections

    /// One paragraph per row: term, tab, part of speech, tab, chips. Two tab stops line the columns
    /// up like a grid; a row that wraps continues under the chips.
    private static func appendAlternatives(_ items: [WordInfo.Alternative], width: CGFloat, to builder: inout Builder) {
        let termWidth = min(width * maxTermColumnShare, items.map { textWidth($0.term, font: Fonts.term) }.max() ?? 0)
        let partWidth = items.map { textWidth($0.partOfSpeech, font: Fonts.partOfSpeech) }.max() ?? 0
        let partColumn = ceil(termWidth + columnGap)
        let chipColumn = ceil(partColumn + partWidth + columnGap) + chipPadding
        let tabs = [NSTextTab(textAlignment: .left, location: partColumn), NSTextTab(textAlignment: .left, location: chipColumn)]

        for (index, item) in items.enumerated() {
            // Chips that wrap keep at least the gap they have side by side: their fills reach past the
            // lines' text by their padding, so that is added to the line spacing. (Without line spacing
            // the lines' chips touched; with the gap alone they were 2.9 pt apart.)
            builder.paragraph(spacingBefore: index == 0 ? 8 : 7, lineSpacing: chipGap + chipVerticalPadding * 2,
                              tabStops: tabs, headIndent: chipColumn) {
                let row = NSMutableAttributedString(string: item.term, attributes: [.font: Fonts.term, .foregroundColor: NSColor.labelColor])
                row.append(NSAttributedString(string: "\t" + item.partOfSpeech + "\t", attributes: [.font: Fonts.partOfSpeech, .foregroundColor: NSColor.secondaryLabelColor]))
                for (chipIndex, chip) in item.backTranslations.prefix(3).enumerated() {
                    if chipIndex > 0 { row.append(gap(chipPadding * 2 + chipGap, font: Fonts.chip)) }
                    row.append(NSAttributedString(string: chip, attributes: [
                        .font: Fonts.chip,
                        .foregroundColor: NSColor.secondaryLabelColor,
                        DictionaryTextAttribute.chip: true,
                    ]))
                }
                return row
            }
        }
    }

    /// Per part of speech: its label, then each meaning as a bullet with the example hanging under
    /// the gloss.
    private static func appendDefinitions(_ groups: [PartGroup<WordInfo.Definition>], to builder: inout Builder) {
        let indent = ceil(textWidth("•", font: Fonts.bullet) + 6)
        let tabs = [NSTextTab(textAlignment: .left, location: indent)]
        for (groupIndex, group) in groups.enumerated() {
            builder.paragraph(spacingBefore: groupIndex == 0 ? 8 : 10) {
                NSAttributedString(string: group.partOfSpeech, attributes: [.font: Fonts.partLabel, .foregroundColor: NSColor.linkColor])
            }
            for definition in group.items {
                builder.paragraph(spacingBefore: 5, tabStops: tabs, headIndent: indent) {
                    let line = NSMutableAttributedString(string: "•\t", attributes: [.font: Fonts.bullet, .foregroundColor: NSColor.secondaryLabelColor])
                    line.append(NSAttributedString(string: definition.gloss, attributes: [.font: Fonts.gloss, .foregroundColor: NSColor.labelColor]))
                    return line
                }
                if let example = definition.example {
                    builder.paragraph(spacingBefore: 2, headIndent: indent, firstLineHeadIndent: indent) {
                        NSAttributedString(string: "“\(example)”", attributes: [.font: Fonts.example, .foregroundColor: NSColor.secondaryLabelColor])
                    }
                }
            }
        }
    }

    // MARK: - Pieces

    private enum Fonts {
        static let translation = NSFont.systemFont(ofSize: 14)
        static let small = NSFont.systemFont(ofSize: 12)
        static let word = NSFont.systemFont(ofSize: 17, weight: .semibold)
        static let phonetic = NSFont.systemFont(ofSize: 13)
        static let header = NSFont.systemFont(ofSize: 11, weight: .semibold)
        static let term = NSFont.systemFont(ofSize: 14)
        static let partOfSpeech = NSFont.systemFont(ofSize: 12)
        static let chip = NSFont.systemFont(ofSize: 12)
        static let partLabel = NSFont.systemFont(ofSize: 12, weight: .semibold)
        static let bullet = NSFont.systemFont(ofSize: 13)
        static let gloss = NSFont.systemFont(ofSize: 13)
        static let example: NSFont = {
            let base = NSFont.systemFont(ofSize: 12)
            return NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(.italic), size: 12) ?? base
        }()
    }

    /// A space whose advance is `width` (kerning makes up the difference).
    private static func gap(_ width: CGFloat, font: NSFont) -> NSAttributedString {
        // The space's exact width (rounded up, the chips were 3.4 pt apart instead of 4).
        let space = NSAttributedString(string: " ", attributes: [.font: font]).size().width
        return NSAttributedString(string: " ", attributes: [.font: font, .kern: width - space])
    }

    private static func attachment(_ attachment: NSTextAttachment, font: NSFont) -> NSAttributedString {
        let string = NSMutableAttributedString(attachment: attachment)
        string.addAttribute(.font, value: font, range: NSRange(location: 0, length: string.length))
        return string
    }

    private static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width)
    }

    /// Paragraphs joined by line breaks. A paragraph's style also goes on the break that ends it,
    /// with its font but none of its marks (a chip mark on the break would draw a chip after the row).
    private struct Builder {
        let result = NSMutableAttributedString()
        /// The attributes of the break that ends the last paragraph, added with the next one.
        private var pendingBreak: [NSAttributedString.Key: Any]?

        mutating func paragraph(spacingBefore: CGFloat, lineSpacing: CGFloat = 0, tabStops: [NSTextTab] = [],
                                headIndent: CGFloat = 0, firstLineHeadIndent: CGFloat = 0,
                                _ content: () -> NSAttributedString) {
            let style = NSMutableParagraphStyle()
            // TextKit 2 puts a paragraph's line spacing above each of its lines, the first one too (except
            // the text's very first line), so it is taken out of the space before the paragraph: the gap
            // to the paragraph above stays `spacingBefore`, and only wrapped lines get the line spacing.
            style.paragraphSpacingBefore = pendingBreak == nil ? 0 : max(0, spacingBefore - lineSpacing)
            style.lineSpacing = lineSpacing
            style.tabStops = tabStops
            style.headIndent = headIndent
            style.firstLineHeadIndent = firstLineHeadIndent
            let text = content()
            let font = text.length > 0 ? text.attribute(.font, at: text.length - 1, effectiveRange: nil) : nil
            append(text, breakAttributes: [.paragraphStyle: style, .font: font ?? NSFont.systemFont(ofSize: 13)])
        }

        /// An empty paragraph one point tall, `blockGap` from the blocks around it. Its only
        /// character is the line break that ends it.
        mutating func divider() {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacingBefore = DictionaryText.blockGap
            style.minimumLineHeight = 1
            style.maximumLineHeight = 1
            append(NSAttributedString(), breakAttributes: [
                .paragraphStyle: style,
                .font: NSFont.systemFont(ofSize: 1),
                DictionaryTextAttribute.divider: true,
            ])
        }

        mutating func header(_ title: String) {
            paragraph(spacingBefore: DictionaryText.blockGap) {
                NSAttributedString(string: title, attributes: [.font: Fonts.header, .foregroundColor: NSColor.secondaryLabelColor])
            }
        }

        private mutating func append(_ content: NSAttributedString, breakAttributes: [NSAttributedString.Key: Any]) {
            if let pendingBreak {
                result.append(NSAttributedString(string: "\n", attributes: pendingBreak))
            }
            let start = result.length
            result.append(content)
            if let style = breakAttributes[.paragraphStyle] {
                result.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: result.length - start))
            }
            pendingBreak = breakAttributes
        }
    }

    // MARK: - Grouping

    struct PartGroup<Item> {
        let partOfSpeech: String
        let items: [Item]
    }

    /// Groups by part of speech in first-seen order, keeping at most `limit` items per group and
    /// `maxPartsOfSpeech` groups.
    static func grouped<Item>(_ items: [Item], by key: KeyPath<Item, String>, limit: Int) -> [PartGroup<Item>] {
        var order: [String] = []
        var buckets: [String: [Item]] = [:]
        for item in items {
            let partOfSpeech = item[keyPath: key]
            if buckets[partOfSpeech] == nil { order.append(partOfSpeech) }
            if buckets[partOfSpeech, default: []].count < limit {
                buckets[partOfSpeech, default: []].append(item)
            }
        }
        return order.prefix(maxPartsOfSpeech).map { PartGroup(partOfSpeech: $0, items: buckets[$0] ?? []) }
    }
}
