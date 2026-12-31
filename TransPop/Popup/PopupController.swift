import AppKit

/// What the result of text the sensitive text check flagged shows about it (plan 6).
struct ResultProtection: Equatable {
    /// The small gray row: "Processed by Google · API key hidden".
    var processedBy: String
    /// Parts of the result that were not sent (restored secrets), marked with a light background.
    var notSent: [String] = []
}

/// Shows, updates and dismisses the translation popup next to the selection or pointer.
final class PopupController {
    /// The collapsed popup grows up to this fraction of the screen height, then scrolls.
    static let maxHeightFraction: CGFloat = 0.4
    /// Same for the expanded dictionary view.
    static let dictionaryMaxHeightFraction: CGFloat = 0.6

    private let panel = PopupPanel()
    private let content = PopupContentView()
    private let speech = SpeechPlayer()
    private var anchor: PopupAnchor = .pointer(.zero)
    private var state: PopupState = .loading
    private var isDictionaryExpanded = false
    private var outsideClickMonitor: Any?
    /// Called whenever the popup closes, for any reason (Esc, a click elsewhere, a hotkey, a link),
    /// so the work behind it (capture, text recognition, translation request) can be cancelled.
    var onClose: (() -> Void)?
    /// Called when an action is chosen in the action menu (by key or click).
    var onChooseAction: ((AppAction) -> Void)?
    /// Called when a language is picked in "Translate to…".
    var onChooseLanguage: ((Language) -> Void)?
    /// Called when Esc leaves "Translate to…" (back to the menu).
    var onLeaveLanguageList: (() -> Void)?
    /// Called by "Open Settings" under a settings problem.
    var onOpenSettings: ((SettingsTab) -> Void)?
    /// Called with the text to put in place of the selection (Replace).
    var onReplace: ((String) -> Void)?
    /// Whether results offer Replace: true for selected text from the action menu or the menu
    /// bar's grammar items; false for ⌥D and screen areas. Reset when the popup closes.
    var replaceEnabled = false
    /// Called by Back (⌫ or "‹ Back"), which is offered while there is a page to return to.
    var onBack: (() -> Void)?
    /// Set when the text behind the popup's content was copied as concealed (a password manager), so
    /// text selected in it is treated the same. Reset when the popup closes.
    var isConcealed = false

    /// What Back returns to: a page the user worked on from inside the popup (text read from a screen
    /// area, or a result with text selected in it), as it was. Only text; gone when the popup closes.
    private struct Page {
        var state: PopupState
        var isDictionaryExpanded: Bool
        var scrollOffset: CGFloat
        var protection: ResultProtection?
        var replaceEnabled: Bool
        var isConcealed: Bool
    }
    private var pages: [Page] = []
    var canGoBack: Bool { !pages.isEmpty }
    /// Called with the choice made in the sensitive text warning (click, ↩, ⌘↩, ⇧⌘↩).
    var onSensitiveChoice: ((SensitiveChoice) -> Void)?
    /// Called with the button clicked in live translation's engine prompt (Cancel closes the popup first).
    var onLiveEngineChoice: ((LiveEnginePromptChoice) -> Void)?
    /// Shown with the current result; set together with the state (`update(_:protection:)`).
    private var protection: ResultProtection?
    /// Set when TransPop activated itself for this popup (screen area); gets activation back on close.
    private var focusReturnApp: NSRunningApplication?

    var isVisible: Bool { panel.isVisible }

    var isShowingActionMenu: Bool {
        guard panel.isVisible, case .actionMenu = state else { return false }
        return true
    }

    var isShowingLanguageList: Bool {
        guard panel.isVisible, case .languageList = state else { return false }
        return true
    }

    /// The text read from a screen area, while it is shown with its actions ("Select text in screen area").
    var readText: String? {
        guard panel.isVisible, case .readText(let text, _) = state else { return nil }
        return text
    }

    /// The text selected in the popup, on a page with content (a translation, the dictionary view, a
    /// rewrite result, read text); nil when nothing is.
    var selection: PopupSelection? {
        guard panel.isVisible else { return nil }
        switch state {
        case .result where isDictionaryExpanded:
            return PopupSelection(text: content.dictionarySelectedText, isConcealed: isConcealed)
        case .rewrite(let presentation) where !presentation.hasChanges:
            // "No mistakes found." isn't content.
            return nil
        case .result, .rewrite, .readText:
            let hidden = PopupSelection.hiddenParts(protection?.notSent ?? [], in: content.textView.string,
                                                    range: content.textView.selectedRange())
            return PopupSelection(text: content.selectedText, isConcealed: isConcealed || hidden.cut, hasHiddenPart: hidden.whole)
        default:
            return nil
        }
    }

    /// True when the popup shows a translation that has dictionary data.
    var canToggleDictionary: Bool { panel.isVisible && state.word != nil }

    init() {
        panel.contentView = content
        panel.onCancel = { [weak self] in self?.close() }
        panel.onCopy = { [weak self] in self?.copyText() ?? false }
        panel.onKeyDown = { [weak self] event in self?.handleMenuKey(event) ?? false }
        panel.onReplaceKey = { [weak self] in self?.replaceFromKey() ?? false }
        panel.onKeyEquivalent = { [weak self] event in self?.handleSensitiveKeyEquivalent(event) ?? false }
    }

    /// Opens the popup next to `anchor` (or moves it there if it is already open).
    /// - Parameter focusReturnApp: The app to give activation back to when the popup closes, when
    ///   TransPop is active for this popup (screen area translation).
    func show(_ state: PopupState, anchor: PopupAnchor, focusReturnApp: NSRunningApplication? = nil) {
        self.anchor = anchor
        pages = []
        apply(state)
        guard !panel.isVisible else { return }
        self.focusReturnApp = focusReturnApp

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.1
            panel.animator().alphaValue = 1
        }
        installOutsideClickMonitor()
    }

    /// Changes the content in place, keeping the popup at the same anchor.
    /// - Parameter protection: For the result of flagged text: where it was processed and what wasn't sent.
    func update(_ state: PopupState, protection: ResultProtection? = nil) {
        guard panel.isVisible else { return }
        apply(state, protection: protection)
    }

    /// Adds dictionary data that arrived after its translation was shown (Apple's translation doesn't
    /// wait for it): the Dictionary button appears at the right end of the row, and the text keeps its
    /// selection and scroll position. Nothing happens when the popup shows something else by then.
    func addDictionary(_ word: WordInfo, to translation: Translation) {
        guard panel.isVisible, case .result(var shown) = state, shown == translation else { return }
        shown.word = word
        state = .result(shown)
        let selection = content.textView.selectedRange()
        let scrollOffset = content.scrollOffset
        layout()
        content.textView.setSelectedRange(selection)
        content.scrollOffset = scrollOffset
    }

    /// Keeps the page on screen for Back; what is shown next (`update`) takes its place. That has no
    /// Replace: it comes from the popup's text, not from the selection in the app.
    /// - Parameter action: Highlighted in the page's list when it is shown again (read text).
    func keepPage(highlighting action: AppAction? = nil) {
        guard panel.isVisible else { return }
        var state = state
        if let action, var model = state.menuModel {
            model.highlight(action)
            state = state.replacingMenuModel(model)
        }
        pages.append(Page(state: state, isDictionaryExpanded: isDictionaryExpanded, scrollOffset: content.scrollOffset,
                          protection: protection, replaceEnabled: replaceEnabled, isConcealed: isConcealed))
        replaceEnabled = false
    }

    /// Shows the last kept page again, as it was, with nothing selected.
    func goBack() {
        guard panel.isVisible, let page = pages.popLast() else { return }
        state = page.state
        protection = page.protection
        replaceEnabled = page.replaceEnabled
        isConcealed = page.isConcealed
        isDictionaryExpanded = page.isDictionaryExpanded
        speech.stop()
        layout()
        content.scrollOffset = page.scrollOffset
    }

    /// Expands or collapses the dictionary view of a translation.
    func toggleDictionary() {
        guard canToggleDictionary else { return }
        isDictionaryExpanded.toggle()
        if !isDictionaryExpanded { speech.stop() }
        layout()
    }

    /// Closes the popup and gives activation back to the app the user was in, if TransPop took it.
    /// Returns that app, so a caller about to read its selection can wait until it is active again.
    @discardableResult
    func close() -> NSRunningApplication? {
        guard panel.isVisible else { return nil }
        let app = focusReturnApp
        hide()
        FocusHandOff.giveBack(to: app)
        return app
    }

    private func hide() {
        focusReturnApp = nil
        replaceEnabled = false
        pages = []
        isConcealed = false
        speech.stop()
        panel.orderOut(nil)
        removeOutsideClickMonitor()
        onClose?()
    }

    #if DEBUG
    /// What the popup shows, for self-tests.
    var debugState: PopupState? { panel.isVisible ? state : nil }
    var debugFrame: CGRect { panel.frame }
    var debugProtection: ResultProtection? { protection }
    var debugIsDictionaryExpanded: Bool { isDictionaryExpanded }
    var debugScrollOffset: CGFloat {
        get { content.scrollOffset }
        set { content.scrollOffset = newValue }
    }
    @discardableResult
    func debugSelect(_ text: String) -> Bool { content.debugSelect(text) }

    /// Writes the popup's content to a PNG (layout check without screen recording permission).
    func writeSnapshot(to url: URL) {
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        // The blurred material can't be captured; paint the light tint it shows over a white page.
        content.useSolidBackgroundForSnapshot(true)
        view.cacheDisplay(in: view.bounds, to: rep)
        content.useSolidBackgroundForSnapshot(false)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
    #endif

    // MARK: - Private

    private func apply(_ state: PopupState, protection: ResultProtection? = nil) {
        self.state = state
        self.protection = protection
        isDictionaryExpanded = false
        speech.stop()
        layout()
    }

    /// Set while `layout()` runs. A hover in the list can fire while the panel is being resized
    /// (it grows under a still pointer); its layout then waits until the current one is done.
    private var isLayingOut = false
    private var needsLayoutAgain = false

    private func layout() {
        guard !isLayingOut else {
            needsLayoutAgain = true
            return
        }
        isLayingOut = true
        defer { isLayingOut = false }
        repeat {
            needsLayoutAgain = false
            layOutOnce()
        } while needsLayoutAgain
    }

    /// Where the pointer was at the last layout. A list that appears or grows under a still pointer
    /// gets a hover without the mouse moving; like macOS menus, only a moved pointer changes the
    /// highlight (so Back keeps the action just used highlighted).
    private var pointerAtLayout: CGPoint?

    private func hover(_ index: Int) {
        guard NSEvent.mouseLocation != pointerAtLayout else { return }
        updateMenu { $0.highlight(index) }
    }

    private func layOutOnce() {
        pointerAtLayout = NSEvent.mouseLocation
        let reference = anchor.referencePoint
        let screen = NSScreen.screens.first { NSMouseInRect(reference, $0.frame, false) } ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        let size: CGSize
        if isDictionaryExpanded, case .result(let translation) = state, let word = translation.word {
            size = content.applyDictionary(
                translation: translation.text,
                word: word,
                maxHeight: visibleFrame.height * Self.dictionaryMaxHeightFraction,
                onCollapse: { [weak self] in self?.toggleDictionary() },
                onSpeak: { [weak self] in self?.speech.toggle(word.source, language: translation.detectedSource) }
            )
        } else if case .actionMenu(let model) = state {
            size = content.applyMenu(ActionMenuView(
                model: model,
                onHover: { [weak self] index in self?.hover(index) },
                onChoose: { [weak self] action in self?.choose(action) }
            ))
        } else if case .readText(let text, let model) = state {
            size = content.applyReadText(text, maxTextHeight: visibleFrame.height * Self.maxHeightFraction) { [weak self] width in
                ReadTextActionsView(menu: ActionMenuView(
                    model: model,
                    onHover: { index in self?.hover(index) },
                    onChoose: { action in self?.choose(action) },
                    width: width
                )).erased
            }
        } else if case .sensitive(let prompt) = state {
            size = content.applySensitivePrompt(SensitivePromptView(
                prompt: prompt,
                onChoose: { [weak self] choice in self?.onSensitiveChoice?(choice) },
                onHover: { [weak self] choice in self?.hoverSensitive(choice) },
                onBack: backAction
            ))
        } else if case .liveEngine(let prompt) = state {
            size = content.applyLiveEnginePrompt(LiveEnginePromptView(
                prompt: prompt,
                onChoose: { [weak self] choice in self?.onLiveEngineChoice?(choice) }
            ))
        } else if case .languageList(let chooser) = state {
            size = content.applyLanguageList(LanguageListView(
                chooser: chooser,
                onChoose: { [weak self] language in self?.onChooseLanguage?(language) }
            ))
        } else if case .result(let translation) = state {
            let canReplace = replaceEnabled
            let onBack = backAction
            let protection = protection
            size = content.applyTranslation(translation.text, maxHeight: visibleFrame.height * Self.maxHeightFraction,
                                            marking: protection?.notSent ?? []) { [weak self] width in
                TranslationFooterView(
                    width: width,
                    canReplace: canReplace,
                    hasDictionary: translation.word != nil,
                    onCopy: { self?.copyResult() },
                    onReplace: { self?.onReplace?(translation.text) },
                    onDictionary: { self?.toggleDictionary() },
                    onBack: onBack,
                    processedBy: protection?.processedBy
                )
            }
        } else if case .rewrite(let presentation) = state {
            let canReplace = replaceEnabled
            let onBack = backAction
            let protection = protection
            size = content.applyRewrite(presentation, maxHeight: visibleFrame.height * Self.maxHeightFraction,
                                        marking: protection?.notSent ?? []) { [weak self] width in
                RewriteFooterView(
                    presentation: presentation,
                    width: width,
                    canReplace: canReplace,
                    onCopy: { self?.copyResult() },
                    onReplace: { self?.onReplace?(presentation.output) },
                    onToggleChanges: { self?.toggleChanges() },
                    onNoteLink: { self?.open($0) },
                    onBack: onBack,
                    processedBy: protection?.processedBy
                )
            }
        } else {
            size = content.apply(state, maxHeight: visibleFrame.height * Self.maxHeightFraction, link: link(for: state))
        }

        let frame = PopupPlacement.frame(anchor: anchor, size: size, visibleFrame: visibleFrame)
        panel.setFrame(frame, display: true)
        content.layoutSubtreeIfNeeded()
        panel.invalidateShadow()
    }

    private func link(for state: PopupState) -> PopupLink? {
        if state == .accessibilityNeeded {
            // macOS shows its own dialog for this, with an "Open System Settings" button.
            return PopupLink(title: "Grant access…", symbol: "chevron.right", accessibilityLabel: "Grant \(AccessibilityPermission.accessPhrase())") { [weak self] in
                self?.close()
                AccessibilityPermission.requestAccess()
            }
        }
        if state == .screenRecordingNeeded {
            return PopupLink(title: "Open System Settings", symbol: "arrow.up.forward", accessibilityLabel: "Open \(ScreenRecordingPermission.paneName) settings") { [weak self] in
                self?.close()
                ScreenRecordingPermission.openSystemSettings()
            }
        }
        if canGoBack, case .message = state {
            return PopupLink(title: "‹ Back", symbol: "delete.left", accessibilityLabel: "Back") { [weak self] in
                self?.onBack?()
            }
        }
        if case .appleIntelligenceOff = state {
            return PopupLink(title: "Open System Settings", symbol: "arrow.up.forward", accessibilityLabel: "Open Apple Intelligence settings") { [weak self] in
                self?.close()
                AppleIntelligenceModel.openSystemSettings()
            }
        }
        if case .settingsProblem(_, let tab) = state {
            return PopupLink(title: "Open Settings", symbol: "chevron.right", accessibilityLabel: "Open TransPop Settings") { [weak self] in
                self?.close()
                self?.onOpenSettings?(tab)
            }
        }
        return nil
    }

    /// Back, for the result footers: nil unless Back is offered.
    private var backAction: (() -> Void)? {
        canGoBack ? { [weak self] in self?.onBack?() } : nil
    }

    // MARK: - Action menu

    /// The keys of the action menu and of the list under read text: a letter runs its item, ↑ ↓
    /// move, Return runs the highlighted one. ⌫ is Back when there is a page to return to.
    func handleMenuKey(_ event: NSEvent) -> Bool {
        if case .languageList(let chooser) = state {
            return handleLanguageListKey(event, chooser: chooser)
        }
        if Int(event.keyCode) == Self.deleteKeyCode, canGoBack {
            onBack?()
            return true
        }
        if case .sensitive(var prompt) = state {
            switch Int(event.keyCode) {
            case Self.returnKeyCode, Self.enterKeyCode:
                if event.modifierFlags.intersection([.shift, .option, .control]).isEmpty,
                   let choice = prompt.highlighted, prompt.option(choice) != nil {
                    onSensitiveChoice?(choice)
                }
                return true
            case Self.upArrowKeyCode, Self.downArrowKeyCode:
                prompt.moveHighlight(by: Int(event.keyCode) == Self.upArrowKeyCode ? -1 : 1)
                updateSensitive(prompt)
                return true
            case Self.escapeKeyCode:
                return false
            default:
                // Swallowed, so nothing reaches another view.
                return true
            }
        }
        // Tab: Show changes / Hide changes on a polish result.
        if Int(event.keyCode) == Self.tabKeyCode, !isDictionaryExpanded,
           case .rewrite(let presentation) = state, presentation.canToggleChanges, presentation.hasChanges {
            toggleChanges()
            return true
        }
        guard let model = state.menuModel else { return false }
        let command = model.command(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                                    shift: event.modifierFlags.contains(.shift))
        switch command {
        case .run(let action):
            choose(action)
        case .runHighlighted:
            if let action = model.highlightedAction { choose(action) }
        case .moveUp:
            updateMenu { $0.moveHighlight(by: -1) }
        case .moveDown:
            updateMenu { $0.moveHighlight(by: 1) }
        case .ignore:
            // Esc still closes; anything else is swallowed so it never reaches another view.
            return Int(event.keyCode) != 53
        }
        return true
    }

    /// ↑ ↓ move, Return picks, Esc goes back to the menu; every other key goes to the search field.
    private func handleLanguageListKey(_ event: NSEvent, chooser: LanguageChooser) -> Bool {
        switch Int(event.keyCode) {
        case 126: chooser.moveHighlight(by: -1)
        case 125: chooser.moveHighlight(by: 1)
        case 36, 76: if let language = chooser.highlightedLanguage { onChooseLanguage?(language) }
        case 53: onLeaveLanguageList?()
        default: return false
        }
        return true
    }

    /// Copy is done here (it needs nothing but the text shown); every other action goes to the app.
    private func choose(_ action: AppAction) {
        if action == .copyText {
            copyResult()
        } else {
            onChooseAction?(action)
        }
    }

    private func updateMenu(_ change: (inout ActionMenuModel) -> Void) {
        guard var model = state.menuModel else { return }
        change(&model)
        guard model != state.menuModel else { return }
        state = state.replacingMenuModel(model)
        layout()
    }

    /// ⌘↩: Hide it and send; ⇧⌘↩: send anyway (sensitive text warning).
    private func handleSensitiveKeyEquivalent(_ event: NSEvent) -> Bool {
        guard panel.isVisible, case .sensitive(let prompt) = state,
              [Self.returnKeyCode, Self.enterKeyCode].contains(Int(event.keyCode)) else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let choice: SensitiveChoice
        switch flags {
        case [.command]: choice = .hideAndSend
        case [.command, .shift]: choice = .sendAnyway
        default: return false
        }
        if prompt.runsByShortcut(choice) { onSensitiveChoice?(choice) }
        return true
    }

    /// Like the action menu, only a moved pointer changes the highlight (see `hover(_:)`).
    private func hoverSensitive(_ choice: SensitiveChoice) {
        guard NSEvent.mouseLocation != pointerAtLayout, case .sensitive(var prompt) = state else { return }
        prompt.highlight(choice)
        updateSensitive(prompt)
    }

    private func updateSensitive(_ prompt: SensitivePrompt) {
        guard case .sensitive(let current) = state, current != prompt else { return }
        state = .sensitive(prompt)
        layout()
    }

    static let upArrowKeyCode = 126
    static let downArrowKeyCode = 125
    static let returnKeyCode = 36
    static let enterKeyCode = 76
    static let escapeKeyCode = 53
    /// Switches a rewrite result between the marked and the clean text.
    static let tabKeyCode = 48
    /// ⌫: Back.
    static let deleteKeyCode = 51

    /// ⌘R: Replace, when the result offers it (same as clicking Replace).
    func replaceFromKey() -> Bool {
        guard panel.isVisible, replaceEnabled, !isDictionaryExpanded else { return false }
        switch state {
        case .rewrite(let presentation) where presentation.hasChanges:
            onReplace?(presentation.output)
        case .result(let translation):
            onReplace?(translation.text)
        default:
            return false
        }
        return true
    }

    func toggleChanges() {
        guard panel.isVisible, case .rewrite(var presentation) = state, presentation.canToggleChanges else { return }
        presentation.showsChanges.toggle()
        state = .rewrite(presentation)
        layout()
    }

    /// The Copy button: copies the result (the clean rewritten text, or the translation) or the read
    /// text, and closes the popup.
    private func copyResult() {
        let text: String
        switch state {
        case .rewrite(let presentation): text = presentation.output
        case .result(let translation): text = translation.text
        case .readText(let readText, _): text = readText
        default: return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        close()
    }

    private func open(_ link: RewritePresentation.NoteLink) {
        close()
        switch link {
        case .appleIntelligenceSettings:
            AppleIntelligenceModel.openSystemSettings()
        case .transPopSettings:
            onOpenSettings?(.grammar)
        }
    }

    /// Copies the selection inside the popup (in the expanded dictionary too), or the whole
    /// translation when nothing is selected.
    /// For a rewrite result, the clean text is copied, never the marks: a selection only counts
    /// while the clean text is shown.
    private func copyText() -> Bool {
        // The sensitive text warning has nothing to copy (its excerpt hides the secret on purpose).
        if case .sensitive = state { return false }
        let text: String
        if case .rewrite(let presentation) = state {
            let selection = content.textView.selectedRange()
            text = !presentation.showsChanges && presentation.hasChanges && selection.length > 0
                ? (content.textView.string as NSString).substring(with: selection)
                : presentation.output
        } else if isDictionaryExpanded {
            text = content.dictionarySelectedText ?? state.text
        } else {
            let textView = content.textView
            let selection = textView.selectedRange()
            text = selection.length > 0 ? (textView.string as NSString).substring(with: selection) : textView.string
        }
        guard !text.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return true
    }

    /// Clicks in other apps close the popup. Global monitors only see events outside this app,
    /// so clicks inside the popup (to select text or press buttons) are unaffected. The clicked app
    /// becomes active by itself, so activation isn't handed back.
    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.panel.isVisible else { return }
                self.hide()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
    }
}
