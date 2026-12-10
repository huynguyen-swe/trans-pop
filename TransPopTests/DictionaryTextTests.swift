import AppKit
import Testing
@testable import TransPop

/// The expanded dictionary's content (plan 8).
@MainActor
struct DictionaryTextTests {
    private let attachmentCharacter = "\u{FFFC}"

    private func word(phonetic: String? = "rən", alternatives: [WordInfo.Alternative] = [], definitions: [WordInfo.Definition] = []) -> WordInfo {
        WordInfo(source: "run", phonetic: phonetic, alternatives: alternatives, definitions: definitions)
    }

    private let alternatives = [
        WordInfo.Alternative(term: "chạy", partOfSpeech: "động từ", backTranslations: ["run", "operate", "go", "work"]),
        WordInfo.Alternative(term: "đường chạy", partOfSpeech: "danh từ", backTranslations: ["run"]),
    ]

    private let definitions = [
        WordInfo.Definition(partOfSpeech: "động từ", gloss: "move at a speed faster than a walk.", example: "the dog ran across the road"),
        WordInfo.Definition(partOfSpeech: "danh từ", gloss: "an act or spell of running.", example: nil),
    ]

    private func build(_ word: WordInfo) -> NSAttributedString {
        DictionaryText.attributedString(translation: "chạy", word: word, width: DictionaryTextView.textWidth,
                                        collapse: NSTextAttachment(), speak: NSTextAttachment())
    }

    private func paragraphs(_ text: NSAttributedString) -> [String] {
        text.string.components(separatedBy: "\n")
    }

    private func ranges(of key: NSAttributedString.Key, in text: NSAttributedString) -> [String] {
        var found: [String] = []
        text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil { found.append(text.attributedSubstring(from: range).string) }
        }
        return found
    }

    @Test func sectionsInOrder() {
        let text = build(word(alternatives: alternatives, definitions: definitions))
        #expect(paragraphs(text) == [
            "chạy",
            attachmentCharacter,
            "",
            "run rən \(attachmentCharacter)",
            "",
            "Other translations",
            "chạy\tđộng từ\trun operate go",
            "đường chạy\tdanh từ\trun",
            "",
            "Definitions",
            "động từ",
            "•\tmove at a speed faster than a walk.",
            "“the dog ran across the road”",
            "danh từ",
            "•\tan act or spell of running.",
        ])
    }

    @Test func backTranslationsAreChipsAndBreaksAreNot() {
        let text = build(word(alternatives: alternatives))
        // At most three per row; the gaps and line breaks between them aren't chips.
        #expect(ranges(of: DictionaryTextAttribute.chip, in: text) == ["run", "operate", "go", "run"])
    }

    @Test func dividersAreTheirOwnEmptyParagraphs() {
        let text = build(word(alternatives: alternatives, definitions: definitions))
        #expect(ranges(of: DictionaryTextAttribute.divider, in: text) == ["\n", "\n", "\n"])
        #expect(ranges(of: DictionaryTextAttribute.divider, in: build(word())) == ["\n"])
    }

    @Test func leavesOutWhatTheWordDoesNotHave() {
        let text = build(word(phonetic: nil))
        #expect(paragraphs(text) == ["chạy", attachmentCharacter, "", "run \(attachmentCharacter)"])
    }

    @Test func alternativeColumnsLineUp() throws {
        let text = build(word(alternatives: alternatives))
        let rows = paragraphs(text).enumerated().filter { $0.element.contains("\t") }.map(\.offset)
        let styles = try rows.map { row in
            let offset = paragraphs(text).prefix(row).reduce(0) { $0 + ($1 as NSString).length + 1 }
            return try #require(text.attribute(.paragraphStyle, at: offset, effectiveRange: nil) as? NSParagraphStyle)
        }
        #expect(styles.count == 2)
        #expect(styles[0].tabStops.map(\.location) == styles[1].tabStops.map(\.location))
        // A row that wraps continues under the chips.
        #expect(styles[0].headIndent == styles[0].tabStops.last?.location)
        // Wrapped chips get the chip gap between their lines; TextKit 2 puts line spacing above the
        // first line too, so it comes out of the space between rows (7 pt from row to row).
        #expect(styles[1].lineSpacing == DictionaryText.chipGap + DictionaryText.chipVerticalPadding * 2)
        #expect(styles[1].paragraphSpacingBefore + styles[1].lineSpacing == 7)
    }

    @Test func limitsPerPartOfSpeech() {
        let many = (1...6).map { WordInfo.Alternative(term: "t\($0)", partOfSpeech: $0 <= 5 ? "a" : "b", backTranslations: []) }
        let groups = DictionaryText.grouped(many, by: \.partOfSpeech, limit: DictionaryText.maxAlternativesPerPartOfSpeech)
        #expect(groups.map(\.partOfSpeech) == ["a", "b"])
        #expect(groups.map(\.items.count) == [4, 1])

        let parts = (1...5).map { WordInfo.Definition(partOfSpeech: "p\($0)", gloss: "g", example: nil) }
        #expect(DictionaryText.grouped(parts, by: \.partOfSpeech, limit: 2).count == DictionaryText.maxPartsOfSpeech)
    }

    // MARK: - Copying

    @Test func plainTextCleansAttachmentsTabsAndEmptyLines() {
        let text = build(word(alternatives: alternatives, definitions: definitions)).string
        #expect(DictionaryText.plainText(text) == """
        chạy

        run rən

        Other translations
        chạy động từ run operate go
        đường chạy danh từ run

        Definitions
        động từ
        • move at a speed faster than a walk.
        “the dog ran across the road”
        danh từ
        • an act or spell of running.
        """)
    }

    @Test func plainTextDropsTrailingSpacesAndExtraBlankLines() {
        #expect(DictionaryText.plainText("a  \n\n\n\nb \t\n\n") == "a\n\nb")
        #expect(DictionaryText.plainText("\n\n\u{FFFC}") == "")
    }

    @Test func gapsBetweenChipsMakeThePaddingAndTheGap() throws {
        let text = build(word(alternatives: alternatives))
        let string = text.string as NSString
        // The space between "run" and "operate" is kerned to padding + gap + padding.
        let gap = string.range(of: "run operate").location + 3
        let font = try #require(text.attribute(.font, at: gap, effectiveRange: nil) as? NSFont)
        let kern = try #require(text.attribute(.kern, at: gap, effectiveRange: nil) as? CGFloat)
        let space = NSAttributedString(string: " ", attributes: [.font: font]).size().width
        #expect(abs(space + kern - (DictionaryText.chipPadding * 2 + DictionaryText.chipGap)) < 0.01)
        #expect(text.attribute(DictionaryTextAttribute.chip, at: gap, effectiveRange: nil) == nil)
    }

    @Test func buttonSpacesKeepTheButtonsSizeAndDrawNothing() {
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        let space = ButtonSpace(for: button, baselineOffset: -8)
        #expect(space.bounds == CGRect(x: 0, y: -8, width: 24, height: 24))
        // An empty image of its own: without one, an attachment draws a document icon.
        #expect(space.image?.size == NSSize(width: 24, height: 24))
        #expect(space.image?.representations.isEmpty == true)
    }

    @Test func plainTextOfPartOfALine() {
        #expect(DictionaryText.plainText("danh từ\trun operate") == "danh từ run operate")
        #expect(DictionaryText.plainText("\u{FFFC}\n\nrun") == "run")
    }

    @Test func selectionCopiesItsPlainText() throws {
        let view = DictionaryTextView()
        _ = view.show(translation: "chạy", word: word(alternatives: alternatives, definitions: definitions))
        #expect(view.selectedPlainText == nil)

        let string = view.string as NSString
        let row = string.range(of: "đường chạy\tdanh từ\trun")
        view.setSelectedRange(row)
        #expect(view.selectedPlainText == "đường chạy danh từ run")

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("TransPopTests-\(UUID().uuidString)"))
        #expect(view.writeSelection(to: pasteboard, types: [.string]))
        #expect(pasteboard.string(forType: .string) == "đường chạy danh từ run")
        // Plain text only: no fonts or colors (the pasteboard adds its own names for plain text).
        #expect(pasteboard.types?.contains(.rtf) == false)
        #expect(pasteboard.types?.contains(.rtfd) == false)

        view.setSelectedRange(NSRange(location: 0, length: string.length))
        #expect(view.selectedPlainText?.hasPrefix("chạy\n\nrun rən\n\nOther translations") == true)
    }
}
