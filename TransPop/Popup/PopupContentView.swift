import AppKit
import SwiftUI

/// What the popup shows.
enum PopupState: Equatable {
    /// Reading the text in a screen area (⌥⇧D).
    case reading
    /// Reading is taking long, which happens when macOS prepares text recognition (the first time).
    case readingSlowly
    case loading
    /// Waiting for a feature other than translation, e.g. "Checking grammar…".
    case working(String)
    case result(Translation)
    /// A rewrite result (fix grammar, polish): marked or clean text with its footer.
    case rewrite(RewritePresentation)
    /// The action menu (⌥E).
    case actionMenu(ActionMenuModel)
    /// The action menu's "Translate to…" language list.
    case languageList(LanguageChooser)
    /// "Select text in screen area": the text read from the area, with the actions to run on it.
    case readText(String, ActionMenuModel)
    /// Text that looks sensitive, held back: what was found and the choices (plan 6).
    case sensitive(SensitivePrompt)
    /// Live translation's engine can't translate the pair here: what is missing and the choices (plan 13).
    case liveEngine(LiveEnginePrompt)
    /// A problem fixed in TransPop's Settings (a custom LLM setting, no Apple Intelligence on this Mac, a "Translate from" language
    /// that can't be read from the screen), shown with an "Open Settings" link that opens that tab.
    case settingsProblem(String, tab: SettingsTab)
    /// Apple Intelligence is turned off and the action can't do without it (Polish), shown with a link
    /// that opens System Settings.
    case appleIntelligenceOff(String)
    case message(String)
    /// Selected text can't be read without Accessibility access; shown with a button that opens System Settings.
    case accessibilityNeeded
    /// A screen area can't be read without Screen Recording access; same kind of button.
    case screenRecordingNeeded

    var text: String {
        switch self {
        case .reading: "Reading text…"
        case .readingSlowly:
            "Reading text…\nThe first time can take up to 30 seconds while macOS prepares text recognition. You can close this; the preparation continues briefly in the background. After that it's quick."
        case .loading: "Translating…"
        case .working(let text): text
        case .result(let translation): translation.text
        case .rewrite(let presentation): presentation.output
        case .actionMenu, .languageList: ""
        case .sensitive(let prompt): prompt.title
        case .liveEngine(let prompt): prompt.title
        case .readText(let text, _): text
        case .settingsProblem(let text, _): text
        case .appleIntelligenceOff(let text): text
        case .message(let text): text
        case .accessibilityNeeded: "TransPop needs \(AccessibilityPermission.accessPhrase()) to read the selected text."
        case .screenRecordingNeeded:
            "TransPop needs Screen Recording access to read text in a screen area. If you just turned it on, quit and reopen TransPop."
        }
    }

    /// Why Fix grammar or Polish failed, with a link to where the user can fix it, if there is one.
    static func rewriteFailure(_ error: Error) -> PopupState {
        let text = error.localizedDescription
        if case .service? = error as? GrammarFixError { return .settingsProblem(text, tab: .grammar) }
        return switch error as? PolishError {
        case .service, .unavailable(.deviceNotEligible): .settingsProblem(text, tab: .grammar)
        case .unavailable(.appleIntelligenceNotEnabled): .appleIntelligenceOff(text)
        default: .message(text)
        }
    }

    /// Dictionary data, when this is a translation that has some.
    var word: WordInfo? {
        if case .result(let translation) = self { return translation.word }
        return nil
    }

    /// Loading and messages use the secondary text color; results use the primary one.
    var isSecondary: Bool {
        switch self {
        case .result, .rewrite, .actionMenu, .languageList, .readText, .sensitive, .liveEngine: false
        default: true
        }
    }
}

/// A small text button under the popup text ("Dictionary ⌄", "Open System Settings ↗").
struct PopupLink {
    var title: String
    var symbol: String
    var accessibilityLabel: String
    var action: () -> Void
}

/// Material background with rounded corners and a hairline border. Two layouts:
/// - collapsed: a selectable, non-editable text view (scrolls once taller than allowed), plus a
///   "Dictionary" button under it when it has dictionary data;
/// - expanded: the SwiftUI dictionary view.
final class PopupContentView: NSView {
    static let maxWidth: CGFloat = 320
    static let padding = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
    static let cornerRadius: CGFloat = 10
    static let fontSize: CGFloat = 14
    /// Gap between the translation and the "Dictionary" button.
    static let buttonGap: CGFloat = 2

    let textView: NSTextView
    private let scrollView = NSScrollView()
    private let background = NSVisualEffectView()
    private let dictionaryButton = NSButton()
    /// SwiftUI content that fills the popup (action menu, language list, sensitive text warning).
    private let dictionaryHost = NSHostingView(rootView: AnyView(EmptyView()))
    /// The expanded dictionary view; shares the scroll view with `dictionaryHost`.
    private let dictionaryText = DictionaryTextView()
    /// AppKit scroll view around the dictionary: a SwiftUI ScrollView shifted and clipped the content.
    private let dictionaryScroll = NSScrollView()
    /// Footer of a rewrite result (Copy, change count or "Show changes", note).
    private let rewriteFooter = NSHostingView(rootView: AnyView(EmptyView()))
    /// The action list under text read from a screen area. Its own view: sharing the footer's showed
    /// it 0 pt tall after Back from a result (the list then covered the text).
    private let readTextMenu = NSHostingView(rootView: AnyView(EmptyView()))
    /// Gap between a rewrite result's text and its footer.
    static let footerGap: CGFloat = 6
    private var linkAction: (() -> Void)?

    override init(frame frameRect: NSRect) {
        textView = NSTextView(frame: .zero)
        super.init(frame: frameRect)
        configureBackground()
        configureTextView()
        configureDictionaryButton()
        dictionaryScroll.documentView = dictionaryHost
        dictionaryScroll.drawsBackground = false
        dictionaryScroll.borderType = .noBorder
        dictionaryScroll.hasHorizontalScroller = false
        dictionaryScroll.autohidesScrollers = true
        dictionaryScroll.scrollerStyle = .overlay
        dictionaryScroll.isHidden = true
        background.addSubview(dictionaryScroll)
        rewriteFooter.isHidden = true
        background.addSubview(rewriteFooter)
        readTextMenu.isHidden = true
        background.addSubview(readTextMenu)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// Shows the collapsed layout for `state` and returns the size the popup needs, capped at `maxHeight`.
    /// - Parameter link: When non-nil, a small text button is shown under the text.
    func apply(_ state: PopupState, maxHeight: CGFloat, link: PopupLink? = nil) -> CGSize {
        linkAction = link?.action
        if let link { configureLink(link) }
        rewriteFooter.isHidden = true
        readTextMenu.isHidden = true
        dictionaryScroll.isHidden = true
        clearFilledContent()
        scrollView.isHidden = false
        textView.setAccessibilityLabel("Translation")

        let color: NSColor = state.isSecondary ? .secondaryLabelColor : .labelColor
        textView.textStorage?.setAttributedString(NSAttributedString(string: state.text, attributes: Self.attributes(color: color)))
        textView.setSelectedRange(NSRange(location: 0, length: 0))

        let showsButton = link != nil
        dictionaryButton.isHidden = !showsButton
        let buttonSize = showsButton ? dictionaryButton.fittingSize : .zero
        let buttonBlock = showsButton ? buttonSize.height + Self.buttonGap : 0

        let textSize = measuredTextSize()
        let padding = Self.padding
        let contentHeight = min(textSize.height, maxHeight - padding.top - padding.bottom - buttonBlock)
        let contentWidth = max(ceil(textSize.width), ceil(buttonSize.width))
        let size = CGSize(
            width: contentWidth + padding.left + padding.right,
            height: ceil(contentHeight) + buttonBlock + padding.top + padding.bottom
        )

        if showsButton {
            dictionaryButton.frame = NSRect(x: padding.left, y: padding.bottom, width: ceil(buttonSize.width), height: ceil(buttonSize.height))
        }
        scrollView.hasVerticalScroller = textSize.height > contentHeight
        // A legacy scroller (mouse attached, or "Show scroll bars: Always") would take its width from the
        // text and clip the end of lines; keep it overlaid on the text.
        scrollView.scrollerStyle = .overlay
        scrollView.frame = NSRect(x: padding.left, y: padding.bottom + buttonBlock, width: ceil(textSize.width), height: ceil(contentHeight))
        textView.frame = NSRect(x: 0, y: 0, width: ceil(textSize.width), height: ceil(textSize.height))
        textView.scroll(.zero)
        return size
    }

    /// Shows a rewrite result (marked or clean text, then the footer) and returns the size the popup
    /// needs, capped at `maxHeight` (the text scrolls beyond that; the footer stays visible).
    /// - Parameter marking: Parts of the text to mark as not sent (restored secrets, plan 6).
    func applyRewrite(_ presentation: RewritePresentation, maxHeight: CGFloat, marking: [String] = [],
                      footer: @escaping (CGFloat?) -> RewriteFooterView) -> CGSize {
        let base = Self.attributes(color: .labelColor)
        let showsFooter = !footer(nil).isEmpty
        return applyText(Self.marking(marking, in: MarkedText.attributed(presentation, base: base)), maxHeight: maxHeight,
                         footer: showsFooter ? { AnyView(footer($0)) } : nil)
    }

    /// Shows a translation with a footer of actions (Copy, Replace, Dictionary) instead of the
    /// single link, and returns its size.
    /// - Parameter marking: Parts of the text to mark as not sent (restored secrets, plan 6).
    func applyTranslation(_ text: String, maxHeight: CGFloat, marking: [String] = [],
                          footer: @escaping (CGFloat?) -> TranslationFooterView) -> CGSize {
        let attributed = NSAttributedString(string: text, attributes: Self.attributes(color: .labelColor))
        return applyText(Self.marking(marking, in: attributed), maxHeight: maxHeight, footer: { AnyView(footer($0)) })
    }

    /// A light gray background behind every occurrence of each of `parts`.
    static func marking(_ parts: [String], in text: NSAttributedString) -> NSAttributedString {
        guard !parts.isEmpty else { return text }
        let marked = NSMutableAttributedString(attributedString: text)
        let string = text.string as NSString
        for part in parts where !part.isEmpty {
            var searchRange = NSRange(location: 0, length: string.length)
            while true {
                let found = string.range(of: part, options: [], range: searchRange)
                guard found.location != NSNotFound else { break }
                marked.addAttribute(.backgroundColor, value: NSColor.quaternaryLabelColor, range: found)
                let next = found.location + found.length
                searchRange = NSRange(location: next, length: string.length - next)
            }
        }
        return marked
    }

    /// Text (scrolling beyond `maxHeight`) with an optional SwiftUI footer under it.
    private func applyText(_ text: NSAttributedString, maxHeight: CGFloat,
                           footer: ((CGFloat?) -> AnyView)?) -> CGSize {
        linkAction = nil
        dictionaryButton.isHidden = true
        dictionaryScroll.isHidden = true
        clearFilledContent()
        readTextMenu.isHidden = true
        scrollView.isHidden = false
        textView.setAccessibilityLabel("Translation")

        textView.textStorage?.setAttributedString(text)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        let textSize = measuredTextSize()

        let maxTextWidth = Self.maxWidth - Self.padding.left - Self.padding.right
        var contentWidth = ceil(textSize.width)
        var footerHeight: CGFloat = 0
        if let footer {
            rewriteFooter.rootView = footer(nil)
            contentWidth = min(maxTextWidth, max(contentWidth, ceil(rewriteFooter.fittingSize.width)))
            rewriteFooter.rootView = footer(contentWidth)
            footerHeight = ceil(rewriteFooter.fittingSize.height)
        }
        let showsFooter = footer != nil
        rewriteFooter.isHidden = !showsFooter
        let footerBlock = showsFooter ? footerHeight + Self.footerGap : 0

        let padding = Self.padding
        let contentHeight = min(textSize.height, maxHeight - padding.top - padding.bottom - footerBlock)
        let size = CGSize(
            width: contentWidth + padding.left + padding.right,
            height: ceil(contentHeight) + footerBlock + padding.top + padding.bottom
        )
        if showsFooter {
            rewriteFooter.frame = NSRect(x: padding.left, y: padding.bottom, width: contentWidth, height: footerHeight)
        }
        scrollView.hasVerticalScroller = textSize.height > contentHeight
        // A legacy scroller (mouse attached, or "Show scroll bars: Always") would take its width from the
        // text and clip the end of lines; keep it overlaid on the text.
        scrollView.scrollerStyle = .overlay
        scrollView.frame = NSRect(x: padding.left, y: padding.bottom + footerBlock, width: ceil(textSize.width), height: ceil(contentHeight))
        textView.frame = NSRect(x: 0, y: 0, width: ceil(textSize.width), height: ceil(textSize.height))
        textView.scroll(.zero)
        return size
    }

    /// Shows text read from a screen area (scrolling beyond `maxTextHeight`) with the action list under
    /// it, and returns the popup's size. The list spans the whole popup, as in the action menu, and
    /// always stays visible.
    /// - Parameter menu: The list for a given popup width.
    func applyReadText(_ text: String, maxTextHeight: CGFloat, menu: (CGFloat) -> AnyView) -> CGSize {
        linkAction = nil
        dictionaryButton.isHidden = true
        dictionaryScroll.isHidden = true
        clearFilledContent()
        // The same text is laid out again when the highlight moves in the list (the pointer passing over
        // it): its selection and scroll position stay.
        let isShown = !scrollView.isHidden && !readTextMenu.isHidden && textView.string == text
        scrollView.isHidden = false
        textView.setAccessibilityLabel("Text read from the screen area")

        if !isShown {
            textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: Self.attributes(color: .labelColor)))
            textView.setSelectedRange(NSRange(location: 0, length: 0))
        }
        let textSize = measuredTextSize()

        let padding = Self.padding
        let width = max(ActionMenuView.width, ceil(textSize.width) + padding.left + padding.right)
        rewriteFooter.isHidden = true
        let list = menu(width)
        // Measured in a view of its own, so the size never depends on what the shown view was
        // displaying or doing (it can be in the middle of a hover update).
        let menuHeight = ceil(NSHostingView(rootView: list).fittingSize.height)
        readTextMenu.rootView = list
        readTextMenu.isHidden = false
        readTextMenu.frame = NSRect(x: 0, y: 0, width: width, height: menuHeight)

        let textHeight = ceil(min(textSize.height, maxTextHeight))
        scrollView.hasVerticalScroller = textSize.height > textHeight
        scrollView.scrollerStyle = .overlay
        scrollView.frame = NSRect(x: padding.left, y: menuHeight + Self.footerGap, width: ceil(textSize.width), height: textHeight)
        textView.frame = NSRect(x: 0, y: 0, width: ceil(textSize.width), height: ceil(textSize.height))
        if !isShown { textView.scroll(.zero) }
        return CGSize(width: width, height: padding.top + textHeight + Self.footerGap + menuHeight)
    }

    /// Shows the action menu and returns its size.
    func applyMenu(_ view: ActionMenuView) -> CGSize {
        applyHosted(AnyView(view), maxHeight: .greatestFiniteMagnitude)
    }

    /// Shows the sensitive text warning and returns its size.
    func applySensitivePrompt(_ view: SensitivePromptView) -> CGSize {
        applyHosted(AnyView(view), maxHeight: .greatestFiniteMagnitude)
    }

    /// Shows live translation's engine prompt and returns its size.
    func applyLiveEnginePrompt(_ view: LiveEnginePromptView) -> CGSize {
        applyHosted(AnyView(view), maxHeight: .greatestFiniteMagnitude)
    }

    /// Shows the "Translate to…" list and returns its size.
    func applyLanguageList(_ view: LanguageListView) -> CGSize {
        applyHosted(AnyView(view), maxHeight: .greatestFiniteMagnitude)
    }

    /// Shows the expanded dictionary layout and returns its size, capped at `maxHeight` (then it scrolls).
    func applyDictionary(translation: String, word: WordInfo, maxHeight: CGFloat,
                         onCollapse: @escaping () -> Void, onSpeak: @escaping () -> Void) -> CGSize {
        dictionaryHost.rootView = AnyView(EmptyView())
        // The text view sits on the material, which gives it a vibrant appearance, but a text view
        // doesn't draw vibrant: the system grays came out faint and the chips and dividers light.
        // It takes the popup's plain appearance, as the popup's other gray text does (`PopupGray`).
        dictionaryText.appearance = effectiveAppearance
        dictionaryText.onCollapse = onCollapse
        dictionaryText.onSpeak = onSpeak
        let height = dictionaryText.show(translation: translation, word: word)
        return fill(with: dictionaryText, size: CGSize(width: DictionaryTextView.width, height: height), maxHeight: maxHeight)
    }

    /// The text selected in the expanded dictionary, as it is copied; nil when nothing is selected
    /// or the dictionary isn't shown.
    var dictionarySelectedText: String? {
        dictionaryScroll.isHidden || dictionaryScroll.documentView !== dictionaryText ? nil : dictionaryText.selectedPlainText
    }

    /// The text selected in the collapsed layout, without the words a rewrite removed; nil when
    /// nothing is selected or that layout isn't shown.
    var selectedText: String? {
        let range = textView.selectedRange()
        guard !scrollView.isHidden, range.length > 0, let storage = textView.textStorage,
              NSMaxRange(range) <= storage.length else { return nil }
        return MarkedText.resultText(storage.attributedSubstring(from: range))
    }

    /// How far the content on screen is scrolled down, to show it again as it was (Back).
    var scrollOffset: CGFloat {
        get { shownScrollView.contentView.bounds.origin.y }
        set {
            let clip = shownScrollView.contentView
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: NSPoint(x: 0, y: newValue), size: clip.bounds.size)).origin)
            shownScrollView.reflectScrolledClipView(clip)
        }
    }

    private var shownScrollView: NSScrollView { scrollView.isHidden ? dictionaryScroll : scrollView }

    #if DEBUG
    /// Selects the first occurrence of `text` on screen, as a drag over it would (self-tests).
    func debugSelect(_ text: String) -> Bool {
        let view: NSTextView = scrollView.isHidden ? dictionaryText : textView
        let range = (view.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return false }
        view.setSelectedRange(range)
        return true
    }
    #endif

    /// A SwiftUI view filling the popup, scrolling beyond `maxHeight`.
    private func applyHosted(_ view: AnyView, maxHeight: CGFloat) -> CGSize {
        dictionaryText.clear()
        dictionaryHost.rootView = view
        let content = dictionaryHost.fittingSize
        return fill(with: dictionaryHost, size: CGSize(width: ceil(content.width), height: ceil(content.height)), maxHeight: maxHeight)
    }

    /// Shows `document` filling the popup, scrolled to the top, and returns the popup's size.
    private func fill(with document: NSView, size contentSize: CGSize, maxHeight: CGFloat) -> CGSize {
        linkAction = nil
        rewriteFooter.isHidden = true
        readTextMenu.isHidden = true
        scrollView.isHidden = true
        dictionaryButton.isHidden = true
        dictionaryScroll.isHidden = false
        if dictionaryScroll.documentView !== document { dictionaryScroll.documentView = document }

        let visibleHeight = min(contentSize.height, floor(maxHeight))
        document.frame = NSRect(origin: .zero, size: contentSize)
        dictionaryScroll.frame = NSRect(x: 0, y: 0, width: contentSize.width, height: visibleHeight)
        dictionaryScroll.hasVerticalScroller = contentSize.height > visibleHeight
        // A legacy scroller would take its width from the content; keep it overlaid (as for the text).
        dictionaryScroll.scrollerStyle = .overlay
        // Start at the top.
        let top = document.isFlipped ? 0 : contentSize.height - visibleHeight
        dictionaryScroll.contentView.scroll(to: NSPoint(x: 0, y: top))
        dictionaryScroll.reflectScrolledClipView(dictionaryScroll.contentView)
        return CGSize(width: contentSize.width, height: visibleHeight)
    }

    /// Empties what fills the popup (SwiftUI content, the dictionary) when the text is shown instead.
    private func clearFilledContent() {
        dictionaryHost.rootView = AnyView(EmptyView())
        dictionaryText.clear()
    }

    #if DEBUG
    /// Snapshots can't capture the blurred material; draw a solid fill (light or dark) instead while one is taken.
    func useSolidBackgroundForSnapshot(_ solid: Bool) {
        background.state = solid ? .inactive : .active
        background.material = solid ? .windowBackground : .popover
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        background.layer?.backgroundColor = solid ? NSColor(calibratedWhite: isDark ? 0.18 : 0.975, alpha: 1).cgColor : nil
        background.display()
    }
    #endif

    override func layout() {
        super.layout()
        background.frame = bounds
        background.maskImage = Self.roundedMask(cornerRadius: Self.cornerRadius)
    }

    /// Layer colors don't follow light/dark mode on their own.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            background.layer?.borderColor = NSColor.separatorColor.cgColor
        }
        usePlainAppearance()
    }

    /// The first time: no change is reported for the appearance the popup starts with.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        usePlainAppearance()
    }

    /// Text views on the material get a vibrant appearance but don't draw vibrant: gray text came out
    /// unreadable over windows of the opposite shade (reported 2026-12-31). See DESIGN.md → "Colors on the material".
    private func usePlainAppearance() {
        dictionaryText.appearance = effectiveAppearance
        textView.appearance = effectiveAppearance
    }

    // MARK: - Private

    private func configureBackground() {
        wantsLayer = true
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = Self.cornerRadius
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor.separatorColor.cgColor
        addSubview(background)
    }

    private func configureTextView() {
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.setAccessibilityLabel("Translation")

        scrollView.documentView = textView
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        background.addSubview(scrollView)
    }

    private func configureDictionaryButton() {
        dictionaryButton.isBordered = false
        dictionaryButton.setButtonType(.momentaryChange)
        dictionaryButton.imagePosition = .imageTrailing
        dictionaryButton.contentTintColor = .linkColor
        dictionaryButton.target = self
        dictionaryButton.action = #selector(showDictionary)
        dictionaryButton.isHidden = true
        background.addSubview(dictionaryButton)
    }

    private func configureLink(_ link: PopupLink) {
        dictionaryButton.attributedTitle = NSAttributedString(string: link.title, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.linkColor,
        ])
        dictionaryButton.image = NSImage(systemSymbolName: link.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        dictionaryButton.setAccessibilityLabel(link.accessibilityLabel)
    }

    @objc private func showDictionary() {
        linkAction?()
    }

    private func measuredTextSize() -> CGSize {
        guard let container = textView.textContainer, let layoutManager = textView.layoutManager else { return .zero }
        let maxTextWidth = Self.maxWidth - Self.padding.left - Self.padding.right
        container.containerSize = NSSize(width: maxTextWidth, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container)
        container.containerSize = NSSize(width: ceil(used.width), height: .greatestFiniteMagnitude)
        return CGSize(width: max(used.width, 1), height: max(used.height, 1))
    }

    private static func attributes(color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        return [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
    }

    /// Stretchable rounded-rect mask, the standard way to round an `NSVisualEffectView`.
    private static func roundedMask(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}

extension PopupState {
    /// The list of actions the popup shows: the action menu, or the list under read text.
    var menuModel: ActionMenuModel? {
        switch self {
        case .actionMenu(let model), .readText(_, let model): model
        default: nil
        }
    }

    /// The same state with its list changed (highlight moved).
    func replacingMenuModel(_ model: ActionMenuModel) -> PopupState {
        switch self {
        case .actionMenu: .actionMenu(model)
        case .readText(let text, _): .readText(text, model)
        default: self
        }
    }
}
