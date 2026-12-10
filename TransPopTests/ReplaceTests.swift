import AppKit
import Testing
@testable import TransPop

@MainActor
struct PasteboardPasteTests {
    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("TransPopTests-\(UUID().uuidString)"))
    }

    @Test func pastesTheTextThenPutsTheClipboardBack() async {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        pasteboard.setString("the user's clipboard", forType: .string)
        var seenByTheApp: String?
        let pasted = await PasteboardGuard(pasteboard: pasteboard).paste("corrected text", settle: .milliseconds(10)) {
            seenByTheApp = pasteboard.string(forType: .string)
        }
        #expect(pasted)
        #expect(seenByTheApp == "corrected text")
        #expect(pasteboard.string(forType: .string) == "the user's clipboard")
    }

    @Test func aFailedPasteRestoresAtOnce() async {
        struct Failure: Error {}
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        pasteboard.setString("keep me", forType: .string)
        let pasted = await PasteboardGuard(pasteboard: pasteboard).paste("x", settle: .milliseconds(10)) { throw Failure() }
        #expect(!pasted)
        #expect(pasteboard.string(forType: .string) == "keep me")
    }

    @Test func somethingWrittenMeanwhileIsLeftAlone() async {
        let pasteboard = makePasteboard()
        pasteboard.clearContents()
        pasteboard.setString("old", forType: .string)
        _ = await PasteboardGuard(pasteboard: pasteboard).paste("x", settle: .milliseconds(10)) {
            pasteboard.clearContents()
            pasteboard.setString("a screenshot tool wrote this", forType: .string)
        }
        #expect(pasteboard.string(forType: .string) == "a screenshot tool wrote this")
    }
}

struct EditMenuActionTests {
    @Test func copyAndPasteLookForTheirSelectorAndKey() {
        #expect(EditMenuAction.copy.selector == "copy:" && EditMenuAction.copy.key == "C")
        #expect(EditMenuAction.paste.selector == "paste:" && EditMenuAction.paste.key == "V")
    }
}

struct SelectionTargetTests {
    @Test func sameSelectionIgnoresSurroundingWhitespaceOnly() {
        #expect(SelectionTarget.sameSelection("She go home.\n", "She go home."))
        #expect(!SelectionTarget.sameSelection("She go home.", "She goes home."))
        #expect(!SelectionTarget.sameSelection(nil, "She go home."))
        // An input box with nothing selected doesn't match text selected elsewhere.
        #expect(!SelectionTarget.sameSelection("", "text selected in a message"))
        #expect(!SelectionTarget.sameSelection("  ", "  "))
    }
}

@MainActor
struct WaitUntilTests {
    @Test func returnsAsSoonAsTheSelectionIsBack() async {
        var calls = 0
        // The timeout is far longer than the 3 checks need, so a busy machine can't make it run out
        // (500 ms did, on a CI runner); `calls == 3` shows it returned as soon as the check passed.
        let matched = await SelectionReplacer.waitUntil(timeout: .seconds(10), interval: .milliseconds(5)) {
            calls += 1
            return calls >= 3
        }
        #expect(matched)
        #expect(calls == 3)
    }

    @Test func givesUpAfterTheTimeout() async {
        let clock = ContinuousClock()
        let started = clock.now
        let matched = await SelectionReplacer.waitUntil(timeout: .milliseconds(50), interval: .milliseconds(5)) { false }
        #expect(!matched)
        #expect(clock.now - started >= .milliseconds(50))
    }
}

@MainActor
struct PopupResultKeyTests {
    private func polish() -> PopupState {
        .rewrite(PolishPresentation.make(PolishResult(input: "I am here today.", text: "I'm here today.")))
    }

    private func key(_ keyCode: UInt16, _ characters: String) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: keyCode)!
    }

    @Test func commandRReplacesOnlyWhenReplaceIsOffered() {
        let popup = PopupController()
        defer { popup.close() }
        var replaced: [String] = []
        popup.onReplace = { replaced.append($0) }
        popup.show(polish(), anchor: .pointer(CGPoint(x: 400, y: 400)))
        #expect(!popup.replaceFromKey())
        popup.replaceEnabled = true
        #expect(popup.replaceFromKey())
        #expect(replaced == ["I'm here today."])
    }

    @Test func tabTogglesChangesOnAPolishResult() {
        let popup = PopupController()
        defer { popup.close() }
        popup.show(polish(), anchor: .pointer(CGPoint(x: 400, y: 400)))
        #expect(popup.handleMenuKey(key(48, "\t")))
        #expect(popup.handleMenuKey(key(48, "\t")))
        // Other keys are left to the popup's views.
        #expect(!popup.handleMenuKey(key(0, "a")))
    }
}
