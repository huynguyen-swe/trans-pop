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
struct LiveTextFollowerPartsTests {
    @Test func theTextSizeIsTheTypicalLineHeightInPoints() {
        let lines = [TextRecognizer.Line(text: "a", height: 0.5), TextRecognizer.Line(text: "b", height: 0.25),
                     TextRecognizer.Line(text: "c", height: 0.75)]
        #expect(LiveTextFollower.fontSize(for: lines, areaHeight: 100) == 50)
        #expect(LiveTextFollower.fontSize(for: [], areaHeight: 100) == 0)
    }

    // A test card number: 16 digits that pass the Luhn check.
    static let card = "4111 1111 1111 1111"

    @Test func ordinaryTextGoesAsItIs() {
        #expect(LiveTextFollower.outgoing(for: "Where were you?", checksSensitiveText: true, sendsOffMac: true) == .plain("Where were you?"))
    }

    @Test func withTheCheckOffEverythingGoesAsItIs() {
        let text = "My card is \(Self.card) okay"
        #expect(LiveTextFollower.outgoing(for: text, checksSensitiveText: false, sendsOffMac: true) == .plain(text))
    }

    @Test func flaggedTextForGoogleIsHiddenAndSent() {
        let outgoing = LiveTextFollower.outgoing(for: "My card is \(Self.card) okay", checksSensitiveText: true, sendsOffMac: true)
        guard case .hidden(let masked) = outgoing else {
            Issue.record("expected hidden, got \(outgoing)")
            return
        }
        #expect(masked.text == "My card is [[1]] okay")
        #expect(SensitiveTextMask.restore("Thẻ của tôi là [[1]] nhé", from: masked) == "Thẻ của tôi là \(Self.card) nhé")
    }

    @Test func flaggedTextForAnEngineOnTheMacNeedsNoHiding() {
        let text = "My card is \(Self.card) okay"
        #expect(LiveTextFollower.outgoing(for: text, checksSensitiveText: true, sendsOffMac: false) == .flaggedOnMac(text))
    }

    @Test func onlySensitiveTextSendsNothing() {
        #expect(LiveTextFollower.outgoing(for: Self.card, checksSensitiveText: true, sendsOffMac: true) == .nothing)
    }
}

struct MemoryReliefTests {
    @Test func reportsTheFootprintAroundTheRelief() {
        #expect(MemoryRelief.footprint() > 0)
        let (before, after) = MemoryRelief.returnFreedMemory()
        #expect(before > 0 && after > 0)
    }
}
