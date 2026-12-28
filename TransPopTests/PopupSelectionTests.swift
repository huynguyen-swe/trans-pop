import AppKit
import Testing
@testable import TransPop

/// Text selected in the popup and the pages Back returns to (plan 16).
@MainActor
struct PopupSelectionTests {
    private let gloss = "a feeling of worry, nervousness, or unease"

    private var word: PopupState {
        .result(Translation(text: "sự lo lắng", detectedSource: "en", word: WordInfo(
            source: "anxiety", phonetic: nil,
            alternatives: [.init(term: "lo ngại", partOfSpeech: "danh từ", backTranslations: ["fear", "fret"])],
            definitions: [.init(partOfSpeech: "danh từ", gloss: gloss, example: "a surge of anxiety")])))
    }

    private func plain(_ text: String) -> PopupState { .result(Translation(text: text)) }

    private func polish(_ input: String, _ output: String, showsChanges: Bool) -> PopupState {
        .rewrite(RewritePresentation(input: input, output: output, showsChanges: showsChanges, canToggleChanges: true,
                                     noChangesMessage: "Already reads well."))
    }

    private func readText(_ text: String) -> PopupState {
        .readText(text, ActionMenuModel(actions: AppAction.readTextActions, translateTitle: "x"))
    }

    private func open(_ state: PopupState) -> PopupController {
        let popup = PopupController()
        popup.show(state, anchor: .pointer(CGPoint(x: 400, y: 400)))
        return popup
    }

    private func deleteKey() -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                         characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51)!
    }

    // MARK: - A dictionary that arrives later (plan 17)

    private var addedWord: WordInfo {
        WordInfo(source: "traffic light", phonetic: nil, alternatives: [.init(term: "đèn đường", partOfSpeech: "danh từ", backTranslations: [])],
                 definitions: [])
    }

    @Test func aLateDictionaryAddsItsButtonAndKeepsTheSelection() {
        let translation = Translation(text: "đèn giao thông", detectedSource: "en", word: nil)
        let popup = open(.result(translation))
        defer { popup.close() }
        popup.debugSelect("giao thông")
        let height = popup.debugFrame.height
        #expect(!popup.canToggleDictionary)

        popup.addDictionary(addedWord, to: translation)
        #expect(popup.canToggleDictionary)
        #expect(!popup.debugIsDictionaryExpanded)
        #expect(popup.selection?.text == "giao thông")
        #expect(popup.debugFrame.height == height)
    }

    @Test func aLateDictionaryIsDroppedWhenThePopupMovedOn() {
        let translation = Translation(text: "đèn giao thông", detectedSource: "en", word: nil)
        let popup = open(.result(translation))
        popup.update(.loading)
        popup.addDictionary(addedWord, to: translation)
        #expect(popup.debugState?.word == nil)

        popup.update(.result(Translation(text: "khác", detectedSource: "en", word: nil)))
        popup.addDictionary(addedWord, to: translation)
        #expect(!popup.canToggleDictionary)

        popup.close()
        popup.addDictionary(addedWord, to: translation)
        #expect(!popup.isVisible)
    }

    // MARK: - What counts as selected

    @Test func readsTheSelectionOfEachPageWithContent() {
        let popup = open(word)
        defer { popup.close() }
        #expect(popup.selection == nil)
        popup.debugSelect("lo lắng")
        #expect(popup.selection?.text == "lo lắng")

        popup.toggleDictionary()
        #expect(popup.selection == nil) // the other view's selection doesn't count
        popup.debugSelect(gloss)
        #expect(popup.selection?.text == gloss)

        popup.update(readText("Hello there"))
        #expect(popup.selection == nil)
        popup.debugSelect("there")
        #expect(popup.selection?.text == "there")
    }

    @Test func spacesAndLineBreaksAloneAreNoSelection() {
        let popup = open(plain("one \n two"))
        defer { popup.close() }
        popup.debugSelect(" \n ")
        #expect(popup.selection == nil)
        popup.debugSelect(" two")
        #expect(popup.selection?.text == "two")
    }

    @Test func messagesAndWaitingPagesHaveNoSelection() {
        let popup = open(.message("No connection."))
        defer { popup.close() }
        for state: PopupState in [.message("Translating"), .loading, .working("Translating"),
                                  polish("Translating", "Translating", showsChanges: true)] {
            popup.update(state)
            popup.debugSelect("a")
            #expect(popup.selection == nil, "\(state)")
        }
    }

    @Test func removedWordsAreLeftOut() {
        let popup = open(polish("I am here at today.", "I'm here today, finally.", showsChanges: true))
        defer { popup.close() }
        let shown = MarkedText.attributed(RewritePresentation(input: "I am here at today.", output: "I'm here today, finally.",
                                                              showsChanges: true, canToggleChanges: true, noChangesMessage: ""), base: [:])
        #expect(shown.string != "I'm here today, finally.")
        popup.debugSelect(shown.string)
        #expect(popup.selection?.text == "I'm here today, finally.")
    }

    @Test func movingTheHighlightKeepsTheSelectionInReadText() {
        let popup = open(readText("Hello there"))
        defer { popup.close() }
        popup.debugSelect("there")
        let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                    characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 125)!
        #expect(popup.handleMenuKey(down))
        #expect(popup.selection?.text == "there")
    }

    // MARK: - Sensitive text

    @Test func aPieceOfAPartThatWasNotSentCountsAsConcealed() {
        let popup = open(.loading)
        defer { popup.close() }
        popup.update(plain("Khóa là KEY-12345 nhé"), protection: ResultProtection(processedBy: "Google", notSent: ["KEY-12345"]))
        popup.debugSelect("nhé")
        #expect(popup.selection == PopupSelection(text: "nhé"))
        popup.debugSelect("KEY-12345 nhé")
        #expect(popup.selection == PopupSelection(text: "KEY-12345 nhé", hasHiddenPart: true))
        popup.debugSelect("là KEY-1")
        #expect(popup.selection == PopupSelection(text: "là KEY-1", isConcealed: true))
    }

    @Test func aPartThatCannotBeFoundCountsAsCut() {
        let hidden = PopupSelection.hiddenParts(["KEY-12345"], in: "KEY-1 2345", range: NSRange(location: 0, length: 3))
        #expect(hidden.cut)
    }

    @Test func textOnAConcealedPageIsConcealed() {
        let popup = open(plain("mật khẩu"))
        defer { popup.close() }
        popup.isConcealed = true
        popup.debugSelect("mật")
        #expect(popup.selection?.isConcealed == true)
        popup.keepPage()
        popup.isConcealed = false
        popup.update(plain("other"))
        popup.goBack()
        #expect(popup.isConcealed)
        popup.close()
        #expect(!popup.isConcealed)
    }

    // MARK: - Back

    @Test func backReturnsToEachPageAsItWas() {
        let popup = open(word)
        defer { popup.close() }
        popup.replaceEnabled = true
        popup.toggleDictionary()
        popup.debugSelect(gloss)
        popup.keepPage()
        #expect(!popup.replaceEnabled)
        popup.update(plain("second"))
        popup.debugSelect("second")
        popup.keepPage()
        popup.update(plain("third"))

        popup.goBack()
        #expect(popup.debugState == plain("second"))
        #expect(popup.canGoBack)
        #expect(popup.selection == nil)
        popup.goBack()
        #expect(popup.debugState == word)
        #expect(popup.debugIsDictionaryExpanded)
        #expect(popup.replaceEnabled)
        #expect(popup.selection == nil)
        #expect(!popup.canGoBack)
        popup.goBack() // nothing left: stays
        #expect(popup.debugState == word)
    }

    @Test func backKeepsTheScrollPositionProtectionAndChanges() {
        let long = Array(repeating: "A line of text that is long enough.", count: 200).joined(separator: "\n")
        let popup = open(.loading)
        defer { popup.close() }
        let protection = ResultProtection(processedBy: "Processed by Google", notSent: [])
        popup.update(plain(long), protection: protection)
        popup.debugScrollOffset = 120
        #expect(popup.debugScrollOffset == 120)
        popup.keepPage()
        popup.update(polish("I am here.", "I'm here.", showsChanges: false))
        #expect(popup.debugScrollOffset == 0)
        popup.toggleChanges()
        let toggled = popup.debugState
        popup.keepPage()
        popup.update(.loading)
        popup.goBack()
        #expect(popup.debugState == toggled)
        popup.goBack()
        #expect(popup.debugProtection == protection)
        #expect(popup.debugScrollOffset == 120)
    }

    @Test func backHighlightsTheActionUsedOnReadText() {
        let popup = open(readText("Hello"))
        defer { popup.close() }
        popup.keepPage(highlighting: .polish)
        popup.update(plain("Xin chào"))
        popup.goBack()
        #expect(popup.debugState?.menuModel?.highlightedAction == .polish)
        #expect(popup.readText == "Hello")
    }

    @Test func deleteIsBackOnlyWithAPageToReturnTo() {
        let popup = open(plain("first"))
        defer { popup.close() }
        var backs = 0
        popup.onBack = { backs += 1 }
        #expect(!popup.handleMenuKey(deleteKey()))
        popup.keepPage()
        // Also in the action menu opened for text selected in the popup.
        for state: PopupState in [plain("second"), .loading, .actionMenu(ActionMenuModel(hasSelection: true, translateTitle: "x"))] {
            popup.update(state)
            #expect(popup.handleMenuKey(deleteKey()))
        }
        #expect(backs == 3)
    }

    @Test func closingOrANewPopupForgetsThePages() {
        let popup = open(plain("first"))
        popup.keepPage()
        popup.show(plain("new request"), anchor: .pointer(CGPoint(x: 300, y: 300)))
        #expect(!popup.canGoBack)
        popup.keepPage()
        popup.close()
        #expect(!popup.canGoBack)
    }
}
