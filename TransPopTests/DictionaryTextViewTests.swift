import AppKit
import Testing
@testable import TransPop

/// The expanded dictionary's text view (plan 8): layout, buttons, chips and dividers, the I-beam,
/// accessibility and clearing.
@MainActor
struct DictionaryTextViewTests {
    private let alternatives = [
        WordInfo.Alternative(term: "chạy", partOfSpeech: "động từ", backTranslations: ["run", "operate", "go"]),
        WordInfo.Alternative(term: "đường chạy", partOfSpeech: "danh từ", backTranslations: ["run"]),
    ]

    private let definitions = [
        WordInfo.Definition(partOfSpeech: "động từ", gloss: "move at a speed faster than a walk.", example: "the dog ran across the road"),
    ]

    private func word(alternatives: [WordInfo.Alternative]? = nil, definitions: [WordInfo.Definition]? = nil) -> WordInfo {
        WordInfo(source: "run", phonetic: "rən", alternatives: alternatives ?? self.alternatives,
                 definitions: definitions ?? self.definitions)
    }

    private func shown(_ word: WordInfo) -> (view: DictionaryTextView, height: CGFloat) {
        let view = DictionaryTextView()
        let height = view.show(translation: "chạy", word: word)
        return (view, height)
    }

    private func buttons(in view: NSView) -> [NSButton] {
        view.subviews.compactMap { $0 as? NSButton }
    }

    private func chips(in view: DictionaryTextView) -> [NSRect] {
        view.decorationViews.filter { $0.kind == .chip }.map(\.frame)
    }

    /// Where `text` is laid out, from the text rects the I-beam uses.
    private func lineRect(containing point: NSPoint, in view: DictionaryTextView) -> NSRect? {
        view.textRects.first { $0.minY <= point.y && $0.maxY >= point.y }
    }

    // MARK: - Layout

    @Test func heightHoldsAllTheTextAndThePadding() throws {
        let (view, height) = shown(word())
        #expect(view.frame.height == height)
        #expect(view.frame.width == DictionaryTextView.width)
        let lastLine = try #require(view.textRects.map(\.maxY).max())
        // The last line ends inside the view, with the bottom padding under it (rounded up).
        #expect(lastLine + DictionaryTextView.padding.bottom <= height)
        #expect(height - lastLine - DictionaryTextView.padding.bottom < 1)
    }

    @Test func moreContentIsTaller() {
        let short = shown(word(alternatives: [], definitions: [])).height
        let long = shown(word()).height
        #expect(long > short)
    }

    @Test func textStaysInsideThePadding() {
        let (view, _) = shown(word())
        for rect in view.textRects {
            #expect(rect.minX >= DictionaryTextView.padding.left - 0.5)
            #expect(rect.maxX <= DictionaryTextView.width - DictionaryTextView.padding.right + 0.5)
        }
    }

    // MARK: - Buttons

    @Test func buttonsSitWhereTheTextKeptTheirSpace() throws {
        let (view, _) = shown(word())
        let all = buttons(in: view)
        #expect(all.count == 2)
        let collapse = try #require(all.first { $0.title == "Show less" })
        let speak = try #require(all.first { $0.title != "Show less" })

        // "Show less" starts where the text starts, under the translation.
        #expect(collapse.frame.minX == DictionaryTextView.padding.left)
        let translation = try #require(view.textRects.first)
        #expect(collapse.frame.minY >= translation.maxY - 0.5)

        // The speaker follows the word on its line.
        let wordLine = try #require(lineRect(containing: NSPoint(x: 0, y: speak.frame.midY), in: view))
        #expect(speak.frame.minX >= wordLine.maxX)
        #expect(speak.frame.maxX <= DictionaryTextView.width - DictionaryTextView.padding.right)
    }

    @Test func buttonsCallTheirActions() throws {
        let (view, _) = shown(word())
        var collapsed = 0, spoken = 0
        view.onCollapse = { collapsed += 1 }
        view.onSpeak = { spoken += 1 }
        try #require(buttons(in: view).first { $0.title == "Show less" }).performClick(nil)
        try #require(buttons(in: view).first { $0.title != "Show less" }).performClick(nil)
        #expect(collapsed == 1)
        #expect(spoken == 1)
    }

    @Test func showingAgainKeepsOnePairOfButtons() {
        let view = DictionaryTextView()
        _ = view.show(translation: "chạy", word: word())
        _ = view.show(translation: "chạy", word: word(alternatives: [], definitions: []))
        #expect(buttons(in: view).count == 2)
        #expect(chips(in: view).isEmpty)
        #expect(view.decorationViews.count == 1)
    }

    // MARK: - Pointer

    @Test func iBeamOnlyOverTextNotTheButtons() {
        let (view, _) = shown(word())
        #expect(!view.textRects.isEmpty)
        for button in buttons(in: view) {
            let center = NSPoint(x: button.frame.midX, y: button.frame.midY)
            #expect(!view.textRects.contains { $0.contains(center) })
        }
        // The padding keeps the arrow.
        #expect(!view.textRects.contains { $0.contains(NSPoint(x: 2, y: 2)) })
    }

    // MARK: - Chips and dividers

    @Test func oneViewPerChipAndDividerUnderEverythingElse() {
        let (view, _) = shown(word())
        #expect(chips(in: view).count == 4)
        #expect(view.decorationViews.filter { $0.kind == .divider }.count == 3)
        // At the bottom of the subviews, so the selection and the text are drawn over them.
        let bottom = view.subviews.prefix(view.decorationViews.count)
        #expect(Set(bottom.map(ObjectIdentifier.init)) == Set(view.decorationViews.map(ObjectIdentifier.init)))
        // They never take a click or a drag.
        #expect(view.decorationViews.allSatisfy { $0.hitTest(NSPoint(x: $0.frame.midX, y: $0.frame.midY)) == nil })
    }

    @Test func chipsOnALineAreTheChipGapApart() throws {
        let (view, _) = shown(word())
        let row = chips(in: view).filter { abs($0.minY - chips(in: view)[0].minY) < 0.5 }.sorted { $0.minX < $1.minX }
        #expect(row.count == 3)
        for (left, right) in zip(row, row.dropFirst()) {
            #expect(abs(right.minX - left.maxX - DictionaryText.chipGap) < 0.5)
        }
    }

    /// Chip frames come from measured TextKit 2 behavior (the caret before a chip sits inside the
    /// kerned gap, so a chip is measured back from its end). This pins them to what doesn't depend
    /// on it: a row's first chip text starts at the chips' tab stop (a wrapped line at the head
    /// indent, the same place), each chip is its text plus the padding on both sides, and the next
    /// chip's text starts one kerned gap (padding + gap + padding) after the previous one's ends.
    @Test func chipsSitOnTheirTextFromTheChipColumn() throws {
        let rows = [
            WordInfo.Alternative(term: "chạy", partOfSpeech: "động từ", backTranslations: ["run", "operate", "go"]),
            WordInfo.Alternative(term: "sự đo lường", partOfSpeech: "danh từ", backTranslations: ["measurement", "measure", "mensuration"]),
        ]
        let (view, _) = shown(word(alternatives: rows, definitions: []))
        let storage = try #require(view.textStorage)
        var ranges: [NSRange] = []
        storage.enumerateAttribute(DictionaryTextAttribute.chip, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if value != nil { ranges.append(range) }
        }
        let frames = chips(in: view)
        try #require(frames.count == 6 && ranges.count == 6)

        let padding = DictionaryText.chipPadding
        let origin = view.textContainerOrigin
        var wrapped = 0
        for (index, (range, frame)) in zip(ranges, frames).enumerated() {
            let text = storage.attributedSubstring(from: range)
            #expect(abs(frame.width - (text.size().width + padding * 2)) < 0.5, "chip \(text.string)")

            let style = try #require(storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)
            let column = try #require(style.tabStops.last?.location)
            let previous = index > 0 ? frames[index - 1] : nil
            let startsLine = previous.map { abs($0.minY - frame.minY) > 0.5 } ?? true
            if startsLine {
                #expect(abs(frame.minX - (origin.x + column - padding)) < 1, "chip \(text.string) at the chip column")
                // A line start that isn't the row's first chip is a wrapped chip.
                let paragraph = (storage.string as NSString).paragraphRange(for: range)
                if index > 0, NSLocationInRange(ranges[index - 1].location, paragraph) { wrapped += 1 }
            } else if let previous {
                #expect(abs(frame.minX - (previous.maxX + DictionaryText.chipGap)) < 1, "chip \(text.string) after the one before")
                #expect(frame.minX >= previous.maxX, "chip \(text.string) overlaps the one before")
            }
        }
        #expect(wrapped == 1, "one chip should wrap at this width")
    }

    @Test func wrappedChipsDoNotTouch() throws {
        let long = [WordInfo.Alternative(term: "sự đo lường", partOfSpeech: "danh từ",
                                         backTranslations: ["measurement", "measure", "mensuration"])]
        let (view, _) = shown(word(alternatives: long, definitions: []))
        let lines = Dictionary(grouping: chips(in: view)) { ($0.minY * 2).rounded() }.keys.sorted()
        try #require(lines.count == 2, "the third chip should wrap at this width")
        let upper = chips(in: view).filter { ($0.minY * 2).rounded() == lines[0] }
        let lower = chips(in: view).filter { ($0.minY * 2).rounded() == lines[1] }
        let gap = try #require(lower.map(\.minY).min()) - (try #require(upper.map(\.maxY).max()))
        #expect(gap >= DictionaryText.chipGap - 0.5)
        // At most the gap plus the fill's padding above and below.
        #expect(gap <= DictionaryText.chipGap + DictionaryText.chipVerticalPadding * 2 + 0.5)
    }

    @Test func dividersSpanTheTextWidth() {
        let (view, _) = shown(word())
        for divider in view.decorationViews where divider.kind == .divider {
            #expect(divider.frame.minX == DictionaryTextView.padding.left)
            #expect(divider.frame.width == DictionaryTextView.textWidth)
            #expect(divider.frame.height == 1)
        }
    }

    // MARK: - Clearing, copying, accessibility

    @Test func clearRemovesTheContent() {
        let (view, _) = shown(word())
        view.clear()
        #expect(view.string.isEmpty)
        #expect(buttons(in: view).isEmpty)
        #expect(view.decorationViews.isEmpty)
        #expect(view.textRects.isEmpty)
    }

    @Test func nothingSelectedWritesNothing() {
        let (view, _) = shown(word())
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("TransPopTests-\(UUID().uuidString)"))
        #expect(view.selectedPlainText == nil)
        #expect(!view.writeSelection(to: pasteboard, types: [.string]))
        #expect(pasteboard.string(forType: .string) == nil)
    }

    @Test func voiceOverFindsBothButtons() throws {
        let (view, _) = shown(word())
        #expect(view.accessibilityLabel() == "Dictionary")
        let elements = (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityProtocol }
        let buttons = elements.filter { $0.accessibilityRole() == .button }
        #expect(buttons.compactMap { $0.accessibilityLabel() }.sorted() == ["Hide dictionary", "Play pronunciation of run"])
    }

    @Test func popupHasNoDictionarySelectionWhenCollapsed() throws {
        let content = PopupContentView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        _ = content.apply(.message("chạy"), maxHeight: 400)
        #expect(content.dictionarySelectedText == nil)

        _ = content.applyDictionary(translation: "chạy", word: word(), maxHeight: 800, onCollapse: {}, onSpeak: {})
        #expect(content.dictionarySelectedText == nil)
        let view = try #require(Self.dictionaryView(in: content))
        view.setSelectedRange((view.string as NSString).range(of: "đường chạy"))
        #expect(content.dictionarySelectedText == "đường chạy")

        _ = content.apply(.message("chạy"), maxHeight: 400)
        #expect(content.dictionarySelectedText == nil)
    }

    private static func dictionaryView(in view: NSView) -> DictionaryTextView? {
        if let found = view as? DictionaryTextView { return found }
        for subview in view.subviews {
            if let found = dictionaryView(in: subview) { return found }
        }
        return nil
    }
}
