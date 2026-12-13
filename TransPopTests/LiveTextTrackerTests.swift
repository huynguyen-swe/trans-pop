import Testing
@testable import TransPop

struct LiveTextTrackerTests {
    @Test func aNewTextCountsAfterTwoFramesInARow() {
        var tracker = LiveTextTracker()
        #expect(tracker.observe("Where were you?") == nil)
        #expect(tracker.observe("Where were you?") == .show("Where were you?"))
        #expect(tracker.observe("Where were you?") == nil)
    }

    @Test func aTextReadOnceIsIgnored() {
        var tracker = LiveTextTracker()
        _ = tracker.observe("Yes.")
        _ = tracker.observe("Yes.")
        // A fading subtitle read half-way, then the next one.
        #expect(tracker.observe("Ye") == nil)
        #expect(tracker.observe("Nobody saw you.") == nil)
        #expect(tracker.observe("Nobody saw you.") == .show("Nobody saw you."))
    }

    @Test func oneMisreadFrameDoesntTranslateAgain() {
        var tracker = LiveTextTracker()
        _ = tracker.observe("Then we wait.")
        _ = tracker.observe("Then we wait.")
        #expect(tracker.observe("Then we wa1t.") == nil)
        #expect(tracker.observe("Then we wait.") == nil)
        #expect(tracker.observe("Then we wa1t.") == nil)
    }

    @Test func caseSpacingAndPunctuationDontCountAsChanges() {
        var tracker = LiveTextTracker()
        _ = tracker.observe("I told you, I was at the station\nwaiting for the last train.")
        _ = tracker.observe("I told you, I was at the station\nwaiting for the last train.")
        #expect(tracker.observe("I told you I was at the station waiting for the last train") == nil)
        #expect(tracker.observe("i told you, i was at the station  waiting for the last train.") == nil)
    }

    @Test func theShownTextHasLineBreaksJoined() {
        var tracker = LiveTextTracker()
        _ = tracker.observe(" Keep your voice down,\nthey can hear us. ")
        #expect(tracker.observe("Keep your voice down,\nthey can hear us.") == .show("Keep your voice down, they can hear us."))
    }

    @Test func noTextClearsAfterTwoEmptyFrames() {
        var tracker = LiveTextTracker()
        _ = tracker.observe("What?")
        _ = tracker.observe("What?")
        #expect(tracker.observe("") == nil)
        #expect(tracker.observe("  ") == .clear)
        #expect(tracker.observe("") == nil)
    }

    @Test func punctuationAloneIsNoText() {
        var tracker = LiveTextTracker()
        _ = tracker.observe("Yes.")
        _ = tracker.observe("Yes.")
        _ = tracker.observe("...")
        #expect(tracker.observe("") == .clear)
    }

    @Test func emptyFramesAtTheStartChangeNothing() {
        var tracker = LiveTextTracker()
        #expect(tracker.observe("") == nil)
        #expect(tracker.observe("") == nil)
    }

    @Test func theSameTextComesBackAfterAGap() {
        var tracker = LiveTextTracker()
        _ = tracker.observe("Yes.")
        _ = tracker.observe("Yes.")
        _ = tracker.observe("")
        _ = tracker.observe("")
        _ = tracker.observe("Yes.")
        #expect(tracker.observe("Yes.") == .show("Yes."))
    }

    @Test func resetForgetsTheShownText() {
        var tracker = LiveTextTracker()
        _ = tracker.observe("Trust me.")
        _ = tracker.observe("Trust me.")
        tracker.reset()
        _ = tracker.observe("Trust me.")
        #expect(tracker.observe("Trust me.") == .show("Trust me."))
    }
}

@MainActor
struct LiveAreaSessionTests {
    @Test func theTextSizeIsTheTypicalLineHeightInPoints() {
        let lines = [TextRecognizer.Line(text: "a", height: 0.5), TextRecognizer.Line(text: "b", height: 0.25),
                     TextRecognizer.Line(text: "c", height: 0.75)]
        #expect(LiveAreaSession.fontSize(for: lines, areaHeight: 100) == 50)
        #expect(LiveAreaSession.fontSize(for: [], areaHeight: 100) == 0)
    }
}
