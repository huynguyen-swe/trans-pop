import Foundation
import Testing
@testable import TransPop

struct SelectionPeekTests {
    @Test func textFromAccessibilityMeansSelected() {
        #expect(SelectionPeek.decide(selectedText: "hello", copyItem: .missing) == .selected)
        #expect(SelectionPeek.decide(selectedText: "hello", copyItem: .disabled) == .selected)
    }

    @Test func aDisabledCopyItemMeansNothingSelected() {
        #expect(SelectionPeek.decide(selectedText: nil, copyItem: .disabled) == .nothingSelected)
        #expect(SelectionPeek.decide(selectedText: "  \n", copyItem: .disabled) == .nothingSelected)
    }

    @Test func otherwiseTheAppDoesntSay() {
        // An enabled Copy item may copy a selection Accessibility can't see (e.g. text in a message
        // while focus stays in the input box), so the items stay enabled.
        #expect(SelectionPeek.decide(selectedText: nil, copyItem: .enabled) == .unknown)
        #expect(SelectionPeek.decide(selectedText: "", copyItem: .missing) == .unknown)
    }

    @Test func onlyNothingSelectedAndNoAccessDimTheItems() {
        #expect(SelectionPeek.selected.allowsSelectionActions)
        #expect(SelectionPeek.unknown.allowsSelectionActions)
        #expect(!SelectionPeek.nothingSelected.allowsSelectionActions)
        #expect(!SelectionPeek.accessibilityNeeded.allowsSelectionActions)
    }
}

struct SelectionPeekLimitTests {
    @Test func aSlowCheckGivesUnknownWithinTheLimit() {
        let clock = ContinuousClock()
        let started = clock.now
        let peek = SelectedTextGrabber.peek(pid: 1, within: .milliseconds(150)) { _ in
            Thread.sleep(forTimeInterval: 1)
            return .nothingSelected
        }
        #expect(peek == .unknown)
        #expect(clock.now - started < .milliseconds(400))
    }

    @Test func aQuickCheckGivesItsAnswer() {
        let peek = SelectedTextGrabber.peek(pid: 1, within: .milliseconds(150)) { _ in .nothingSelected }
        #expect(peek == .nothingSelected)
    }
}
