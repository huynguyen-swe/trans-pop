import ApplicationServices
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

/// Off the main actor: `peek(pid:within:)` blocks its caller up to the limit, which would hold up
/// the other tests running on the main actor.
nonisolated struct SelectionPeekLimitTests {
    @Test func aSlowCheckGivesUnknownWithinTheLimit() {
        let clock = ContinuousClock()
        let started = clock.now
        let stoppedGate = GateBox()
        let peek = SelectedTextGrabber.peek(pid: 1, within: .milliseconds(150)) { _, gate in
            stoppedGate.gate = gate
            Thread.sleep(forTimeInterval: 0.5)
            return .nothingSelected
        }
        #expect(peek == .unknown)
        #expect(clock.now - started < .milliseconds(400))
        // Past the limit the check is told to stop: it makes no further Accessibility call.
        #expect(stoppedGate.gate?.isCancelled == true)
        #expect(stoppedGate.gate?.admit(AXUIElementCreateApplication(1)) == false)
    }

    @Test func aGateLetsCallsThroughUntilCancelled() {
        let gate = AXCallGate(callTimeout: 0.15)
        let element = AXUIElementCreateApplication(1)
        #expect(gate.admit(element))
        gate.cancel()
        #expect(!gate.admit(element))
        let noGate: AXCallGate? = nil
        #expect(noGate.admit(element))
    }

    @Test func aQuickCheckGivesItsAnswer() {
        let peek = SelectedTextGrabber.peek(pid: 1, within: .milliseconds(150)) { _, _ in .nothingSelected }
        #expect(peek == .nothingSelected)
    }
}

private nonisolated final class GateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: AXCallGate?
    var gate: AXCallGate? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
