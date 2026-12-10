import AppKit

/// The expanded dictionary view (plan 8): one TextKit 2 text view showing `DictionaryText`, so a
/// selection can run across the whole view and is read with `selectedRange()`. "Show less" and the
/// speaker are buttons placed over attachments that keep their space in the text; chips and
/// dividers are drawn by the view itself, under the selection.
final class DictionaryTextView: NSTextView {
    nonisolated static let width: CGFloat = 400
    /// Padding around the text, as around the rest of the popup's content (more at the bottom).
    nonisolated static let padding = NSEdgeInsets(top: 10, left: 14, bottom: 14, right: 14)
    nonisolated static var textWidth: CGFloat { width - padding.left - padding.right }

    var onCollapse: (() -> Void)?
    var onSpeak: (() -> Void)?

    /// Kept here: the layout manager only holds its content storage weakly.
    private let contentStorage: NSTextContentStorage
    /// Where the text is, in this view: lines with text on them, up to a button on the line. The
    /// I-beam shows there; the gaps and the buttons keep the arrow.
    private var textRects: [NSRect] = []
    private let collapseButton = DictionaryTextView.makeCollapseButton()
    private let speakButton = SpeakerButton()
    private var decorationViews: [DecorationView] = []

    init() {
        let layoutManager = NSTextLayoutManager()
        let container = NSTextContainer(size: CGSize(width: Self.textWidth, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layoutManager.textContainer = container
        let storage = NSTextContentStorage()
        storage.addTextLayoutManager(layoutManager)
        contentStorage = storage
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 1), textContainer: container)
        // NSTextView makes its container follow its width; the text keeps its own width inside the padding.
        container.widthTracksTextView = false

        isEditable = false
        isSelectable = true
        isRichText = false
        drawsBackground = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        // The inset is the same at the top and bottom; the extra bottom padding is added to the height.
        textContainerInset = NSSize(width: Self.padding.left, height: Self.padding.top)
        setAccessibilityLabel("Dictionary")

        collapseButton.target = self
        collapseButton.action = #selector(collapse)
        speakButton.target = self
        speakButton.action = #selector(speak)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Shows `word` under `translation` and returns the height the whole content needs.
    func show(translation: String, word: WordInfo) -> CGFloat {
        // On the cell: it is the element VoiceOver reads (a label on the button view didn't reach it).
        speakButton.cell?.setAccessibilityLabel("Play pronunciation of \(word.source)")
        let collapse = ButtonSpace(for: collapseButton, baselineOffset: NSFont.systemFont(ofSize: 12).descender)
        // Centered 4 pt above the baseline, as the button sat next to the word before.
        let speak = ButtonSpace(for: speakButton, baselineOffset: 4 - SpeakerButton.side / 2)
        let text = DictionaryText.attributedString(translation: translation, word: word, width: Self.textWidth,
                                                   collapse: collapse, speak: speak)
        contentStorage.textStorage?.setAttributedString(text)
        setSelectedRange(NSRange(location: 0, length: 0))

        guard let layoutManager = textLayoutManager else { return 1 }
        // Laid out from the top, in order: each fragment's position then follows from the ones above
        // it. Starting from the end (or reading `usageBoundsForTextContainer`) gave estimated positions,
        // 80 pt short for "run".
        var textHeight: CGFloat = 0
        layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.location, options: [.ensuresLayout]) { fragment in
            textHeight = max(textHeight, fragment.layoutFragmentFrame.maxY)
            return true
        }
        let height = ceil(textHeight) + Self.padding.top + Self.padding.bottom
        frame = NSRect(x: 0, y: 0, width: Self.width, height: height)
        place(collapseButton, over: collapse)
        place(speakButton, over: speak)
        textRects = measuredTextRects()
        window?.invalidateCursorRects(for: self)
        show(measuredDecorations())
        return height
    }

    // MARK: - Copying

    /// The selected text as it is copied (`DictionaryText.plainText`), or nil when nothing is selected.
    var selectedPlainText: String? {
        let range = selectedRange()
        guard range.length > 0, let storage = contentStorage.textStorage,
              NSMaxRange(range) <= storage.length else { return nil }
        let text = DictionaryText.plainText(storage.attributedSubstring(from: range).string)
        return text.isEmpty ? nil : text
    }

    /// The text view's own Copy (right-click → Copy) and drags write the same plain text as ⌘C.
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let text = selectedPlainText else { return false }
        pboard.clearContents()
        return pboard.setString(text, forType: .string)
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    // MARK: - Accessibility

    /// The buttons are subviews of the text, which a text view doesn't list to accessibility on its
    /// own (VoiceOver found neither "Show less" nor the speaker).
    override func accessibilityChildren() -> [Any]? {
        let buttons: [Any] = [collapseButton, speakButton].filter { $0.superview === self }
        // A button view is ignored by accessibility; its cell is the element VoiceOver reads.
        return (super.accessibilityChildren() ?? []) + NSAccessibility.unignoredChildren(from: buttons)
    }

    // MARK: - Chips and dividers

    /// Chips and dividers are small layer-backed views at the bottom of this view's subviews, under
    /// the selection view, so a selected chip shows the selection, as other selected text does.
    /// They draw nothing: each is a layer with a background color (and corners). Tried first:
    /// drawn with the text by layout fragments, chips covered the selection; drawn in a `draw(_:)`
    /// (this view's or a view under it), expanding a shown popup took about 50 MB of graphics memory
    /// for a second.
    private func measuredDecorations() -> [Decoration] {
        guard let layoutManager = textLayoutManager else { return [] }
        let origin = textContainerOrigin
        var found: [Decoration] = []
        layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.location, options: []) { fragment in
            guard let paragraph = (fragment.textElement as? NSTextParagraph)?.attributedString, paragraph.length > 0 else { return true }
            let fragmentOrigin = fragment.layoutFragmentFrame.origin.applying(CGAffineTransform(translationX: origin.x, y: origin.y))
            found += Self.decorations(of: fragment, paragraph: paragraph, at: fragmentOrigin)
            return true
        }
        return found
    }

    private static func decorations(of fragment: NSTextLayoutFragment, paragraph: NSAttributedString, at origin: CGPoint) -> [Decoration] {
        if paragraph.attribute(DictionaryTextAttribute.divider, at: 0, effectiveRange: nil) != nil,
           let line = fragment.textLineFragments.first {
            let y = (origin.y + line.typographicBounds.midY - 0.5).rounded(.down)
            return [Decoration(kind: .divider, frame: NSRect(x: origin.x, y: y, width: textWidth, height: 1))]
        }
        var found: [Decoration] = []
        for line in fragment.textLineFragments {
            let string = line.attributedString
            let baseline = origin.y + line.typographicBounds.minY + line.glyphOrigin.y
            string.enumerateAttribute(DictionaryTextAttribute.chip, in: line.characterRange) { value, range, _ in
                guard value != nil, range.length > 0,
                      let font = string.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
                // The caret position before a chip sits in the middle of the kerned gap in front of it,
                // so the chip is measured back from its end (the gap's kerning comes after the gap).
                let end = line.locationForCharacter(at: NSMaxRange(range)).x
                let start = end - string.attributedSubstring(from: range).size().width
                found.append(Decoration(kind: .chip, frame: NSRect(
                    x: origin.x + line.typographicBounds.minX + start - DictionaryText.chipPadding,
                    y: baseline - font.ascender - chipVerticalPadding,
                    width: end - start + DictionaryText.chipPadding * 2,
                    height: font.ascender - font.descender + chipVerticalPadding * 2
                )))
            }
        }
        return found
    }

    /// Replaces the chip and divider views with `decorations`, under every other subview.
    private func show(_ decorations: [Decoration]) {
        decorationViews.forEach { $0.removeFromSuperview() }
        decorationViews = decorations.map { DecorationView($0) }
        let bottom = subviews.first
        for view in decorationViews.reversed() {
            addSubview(view, positioned: .below, relativeTo: bottom)
        }
    }

    static let chipCornerRadius: CGFloat = 4
    /// Space above and below a chip's text.
    static let chipVerticalPadding: CGFloat = 1

    // MARK: - Pointer

    /// NSTextView shows the I-beam over all of itself, padding and buttons included; here it shows
    /// only over text.
    override func resetCursorRects() {
        for rect in textRects { addCursorRect(rect, cursor: .iBeam) }
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(for: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateCursor(for: event)
    }

    private func updateCursor(for event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        (textRects.contains { $0.contains(point) } ? NSCursor.iBeam : NSCursor.arrow).set()
    }

    /// Each line's text, in this view's coordinates, cut where a button on the line starts.
    private func measuredTextRects() -> [NSRect] {
        guard let layoutManager = textLayoutManager else { return [] }
        let origin = textContainerOrigin
        let buttons = [collapseButton, speakButton].filter { $0.superview === self }.map(\.frame)
        var rects: [NSRect] = []
        layoutManager.enumerateTextLayoutFragments(from: layoutManager.documentRange.location, options: []) { fragment in
            let fragmentOrigin = fragment.layoutFragmentFrame.origin
            for line in fragment.textLineFragments {
                var rect = line.typographicBounds.offsetBy(dx: origin.x + fragmentOrigin.x, dy: origin.y + fragmentOrigin.y)
                for button in buttons where button.minY < rect.maxY && button.maxY > rect.minY {
                    rect.size.width = max(0, min(rect.maxX, button.minX) - rect.minX)
                }
                if rect.width > 1 && rect.height > 1 { rects.append(rect) }
            }
            return true
        }
        return rects
    }

    /// Puts `button` where the text laid out its space. The text is laid out again only by `show`
    /// (the width never changes), so the button stays in place.
    private func place(_ button: NSButton, over space: ButtonSpace) {
        guard let layoutManager = textLayoutManager, let storage = contentStorage.textStorage else { return }
        var offset: Int?
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            if value as? ButtonSpace === space { offset = range.location; stop.pointee = true }
        }
        guard let offset,
              let location = contentStorage.location(contentStorage.documentRange.location, offsetBy: offset),
              let fragment = layoutManager.textLayoutFragment(for: location) else {
            button.removeFromSuperview()
            return
        }
        let inFragment = fragment.frameForTextAttachment(at: location)
        let origin = textContainerOrigin
        button.frame = NSRect(
            x: origin.x + fragment.layoutFragmentFrame.minX + inFragment.minX,
            y: origin.y + fragment.layoutFragmentFrame.minY + inFragment.minY,
            width: button.frame.width,
            height: button.frame.height
        )
        if button.superview !== self { addSubview(button) }
    }

    /// Drops the content and its buttons when another popup state is shown.
    func clear() {
        contentStorage.textStorage?.setAttributedString(NSAttributedString())
        collapseButton.removeFromSuperview()
        speakButton.removeFromSuperview()
        show([])
        textRects = []
    }

    @objc private func collapse() { onCollapse?() }
    @objc private func speak() { onSpeak?() }

    private static func makeCollapseButton() -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.imagePosition = .imageTrailing
        // Centered, the title sat 2 pt right of the text above: the cell's title area is wider than the title.
        button.alignment = .left
        button.contentTintColor = .linkColor
        button.attributedTitle = NSAttributedString(string: "Show less", attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.linkColor,
        ])
        button.image = NSImage(systemSymbolName: "chevron.up", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        button.cell?.setAccessibilityLabel("Hide dictionary")
        button.sizeToFit()
        // The chevron 4 pt after the title, as in the collapsed popup's "Dictionary" link; sized to fit,
        // the button put it at its right edge, further away.
        let titleWidth = ceil(button.attributedTitle.size().width)
        let imageWidth = button.image?.size.width ?? 0
        button.setFrameSize(NSSize(width: titleWidth + 4 + imageWidth, height: button.frame.height))
        return button
    }
}

/// The speaker: a small square button with a rounded fill that follows light and dark mode.
private final class SpeakerButton: NSButton {
    static let side: CGFloat = 24

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        isBordered = false
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: "speaker.wave.2", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        contentTintColor = .labelColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        super.draw(dirtyRect)
    }
}

/// Keeps a button's space in the text: as big as the button, drawing nothing; the button itself is
/// placed over it. (AppKit's text view asked attachment view providers for a view but never showed
/// it: it drew a picture of the button that couldn't be clicked.) `baselineOffset` moves the space
/// up (positive) or down from the line's baseline.
nonisolated final class ButtonSpace: NSTextAttachment {
    @MainActor init(for button: NSView, baselineOffset: CGFloat) {
        super.init(data: nil, ofType: nil)
        let size = button.frame.size
        bounds = CGRect(origin: CGPoint(x: 0, y: baselineOffset), size: size)
        // Without an image of its own, an attachment draws a document icon.
        image = NSImage(size: size)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

private struct Decoration {
    enum Kind { case chip, divider }
    let kind: Kind
    let frame: NSRect
}

/// One chip or divider: a layer with a background color, no drawing. The color is set again when
/// light or dark mode changes (layer colors don't follow it on their own).
private final class DecorationView: NSView {
    private let kind: Decoration.Kind

    init(_ decoration: Decoration) {
        kind = decoration.kind
        super.init(frame: decoration.frame)
        wantsLayer = true
        if kind == .chip {
            layer?.cornerRadius = DictionaryTextView.chipCornerRadius
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let color: NSColor = kind == .chip ? .quaternaryLabelColor : .separatorColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = color.cgColor
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
