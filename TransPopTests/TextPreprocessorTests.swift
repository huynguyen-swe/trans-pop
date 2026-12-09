import Foundation
import Testing
@testable import TransPop

struct TextPreprocessorTests {
    @Test func trimsAndRejectsEmpty() {
        #expect(TextPreprocessor.prepare("  \n\t ") == nil)
        #expect(TextPreprocessor.prepare("  hello \n") == "hello")
    }

    @Test func joinsHardWrappedLines() {
        let input = "The cache is invalidated whenever\nthe upstream schema changes."
        #expect(TextPreprocessor.prepare(input) == "The cache is invalidated whenever the upstream schema changes.")
    }

    @Test func keepsParagraphBreaks() {
        let input = "First paragraph\ncontinues here.\n\n  \nSecond paragraph."
        #expect(TextPreprocessor.prepare(input) == "First paragraph continues here.\n\nSecond paragraph.")
    }

    @Test func rejoinsHyphenatedWords() {
        #expect(TextPreprocessor.prepare("inter-\nnational trade") == "international trade")
    }

    @Test func keepsHyphenBeforeCapitalizedLine() {
        #expect(TextPreprocessor.prepare("Covid-\n19 Report") == "Covid- 19 Report")
    }

    @Test func keepsListItemsOnTheirOwnLines() {
        let input = "Steps:\n1. Open the app\n2. Press the hotkey\n• Done"
        #expect(TextPreprocessor.prepare(input) == "Steps:\n1. Open the app\n2. Press the hotkey\n• Done")
    }

    @Test func normalizesWindowsLineEndings() {
        #expect(TextPreprocessor.prepare("one\r\ntwo") == "one two")
    }

    @Test func readsUnicodeSeparatorsAsLineBreaks() {
        #expect(TextPreprocessor.prepare("Steps:\u{2028}1. Open the app.\u{2028}2. Press the key.\u{2029}Then wait.")
                == "Steps:\n1. Open the app.\n2. Press the key.\n\nThen wait.")
        #expect(TextPreprocessor.prepare("A wrapped\u{2028}line.") == "A wrapped line.")
    }

    @Test func collapsesRepeatedSpaces() {
        #expect(TextPreprocessor.prepare("a   b") == "a b")
    }

    @Test func truncatesVeryLongText() {
        let input = String(repeating: "a", count: TextPreprocessor.maxLength + 100)
        #expect(TextPreprocessor.prepare(input)?.count == TextPreprocessor.maxLength)
    }
}

struct MenuCopySearchOrderTests {
    @Test func startsAtEditMenuThenAlternates() {
        #expect(EditMenuAction.searchOrder(count: 7) == [3, 2, 4, 1, 5, 0, 6])
    }

    @Test func handlesShortMenuBars() {
        #expect(EditMenuAction.searchOrder(count: 2) == [1, 0])
        #expect(EditMenuAction.searchOrder(count: 0) == [])
    }
}

struct ShortcutTests {
    @Test func defaultIsOptionD() {
        #expect(Shortcut.default.displayString.hasPrefix("⌥"))
        #expect(Shortcut.default.isValid)
    }

    @Test func rejectsShiftOnlyAndNoModifier() {
        #expect(!Shortcut(keyCode: 2, modifiers: [.shift]).isValid)
        #expect(!Shortcut(keyCode: 2, modifiers: []).isValid)
        #expect(Shortcut(keyCode: 2, modifiers: [.option, .shift]).isValid)
    }

    @Test func roundTripsThroughJSON() throws {
        let shortcut = Shortcut(keyCode: 2, modifiers: [.control, .option, .command])
        let data = try JSONEncoder().encode(shortcut)
        #expect(try JSONDecoder().decode(Shortcut.self, from: data) == shortcut)
    }
}
