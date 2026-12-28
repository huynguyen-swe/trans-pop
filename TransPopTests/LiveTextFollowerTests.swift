import AppKit
import Testing
@testable import TransPop

struct LiveBoxContentTests {
    @Test func sentencesStayInTheirOrderAndAreReplacedInPlace() {
        var content = LiveBoxContent()
        content.set(.init(id: 1, text: "one"))
        content.set(.init(id: 3, text: "three"))
        content.set(.init(id: 2, text: "two"))
        content.set(.init(id: 1, text: "one, finished"))
        #expect(content.entries.map(\.text) == ["one, finished", "two", "three"])
    }

    @Test func onlyTheEntriesThatCanBeInViewAreKept() {
        var content = LiveBoxContent()
        for id in 0..<10 { content.set(.init(id: id, text: "\(id)")) }
        #expect(content.entries.map(\.id) == [6, 7, 8, 9])
        // One that has scrolled away doesn't come back.
        content.set(.init(id: 2, text: "late"))
        #expect(content.entries.map(\.id) == [6, 7, 8, 9])
    }

    @Test func theFirstSentenceReplacesTheTextItBeganAs() {
        var content = LiveBoxContent()
        content.show(.init(text: "You might"))
        content.set(.init(id: 5, text: "You might not be"))
        #expect(content.entries.map(\.text) == ["You might not be"])
        content.show(.init(text: "ordinary"))
        #expect(content.entries.map(\.text) == ["ordinary"])
        #expect(!content.isRolling)
    }

    @Test func theSameErrorShowsOnce() {
        var content = LiveBoxContent()
        content.set(.init(id: 0, text: "one"))
        for id in 1...3 { content.set(.init(id: id, text: "No internet connection.", isSecondary: true)) }
        #expect(content.entries.map(\.text) == ["one", "No internet connection."])
    }
}

struct LiveBoxScrollTests {
    private func lines(_ counts: [Int]) -> [LiveBoxScroll.Line] {
        counts.enumerated().flatMap { entry, count in (0..<count).map { .init(entry: entry, number: $0) } }
    }

    @Test func linesMoveUpOnlyWhenThereIsNoRoom() {
        var scroll = LiveBoxScroll()
        #expect(scroll.view(of: lines([1]), limit: 4) == 0..<1)
        #expect(scroll.height == 1)
        #expect(scroll.view(of: lines([2, 1]), limit: 4) == 0..<3)
        #expect(scroll.view(of: lines([2, 1, 2]), limit: 4) == 1..<5)
        #expect(scroll.height == 4)
    }

    @Test func aShorterTranslationDoesntBringLinesBack() {
        var scroll = LiveBoxScroll()
        #expect(scroll.view(of: lines([2, 3]), limit: 4) == 1..<5)
        #expect(scroll.view(of: lines([2, 2]), limit: 4) == 1..<4)
        #expect(scroll.height == 4) // the box keeps its height
    }

    @Test func droppedEntriesDontMoveTheView() {
        var scroll = LiveBoxScroll()
        _ = scroll.view(of: lines([1, 2, 3]), limit: 4)
        // The first entry is no longer kept: the rest stay where they are.
        #expect(scroll.view(of: Array(lines([1, 2, 3]).dropFirst()), limit: 4) == 1..<5)
    }
}

@MainActor
struct LiveTextFollowerTests {
    /// Translates into capitals; texts holding "slow" take longer than the others.
    private func follower(display: LiveDisplay = .translationOnly, lingering: Duration = .seconds(3),
                          uncached: @escaping @MainActor (String) -> Void = { _ in }, google: Bool = false) -> LiveTextFollower {
        LiveTextFollower(translator: LiveTranslator(
            translate: { text in
                try await Task.sleep(for: .milliseconds(text.contains("slow") ? 60 : 1))
                if text.contains("fail") { throw CocoaError(.fileReadUnknown) }
                return text.uppercased()
            },
            translateUncached: { uncached($0); return $0.uppercased() }, sendsOffMac: { google }, checksSensitiveText: { google }
        ), display: { display }, lingering: lingering)
    }

    /// The frames' own clock, 1/3 s a frame, however long the test really takes.
    private final class FrameClock {
        private var next = ContinuousClock.now
        func tick() -> ContinuousClock.Instant {
            defer { next += .milliseconds(333) }
            return next
        }
    }
    private let clock = FrameClock()

    /// Feeds each read for two frames. The last one isn't left standing still: that is timed with the
    /// real clock, so on a busy machine it would end the sentence as a pause.
    private func feed(_ reads: [[String]], to follower: LiveTextFollower) {
        for read in reads.flatMap({ [$0, $0] }) {
            follower.observe(read.map { TextRecognizer.Line(text: $0, height: 0.3) }, areaHeight: 100, at: clock.tick())
        }
        follower.frameArrived()
    }

    @Test func anOrdinarySubtitleReplacesTheLast() async {
        let follower = follower()
        feed([["Where were you?"]], to: follower)
        await follower.waitUntilDone()
        #expect(follower.content == { var content = LiveBoxContent(); content.show(.init(text: "WHERE WERE YOU?")); return content }())
        feed([["a slow one"], ["At home."]], to: follower)
        await follower.waitUntilDone()
        #expect(follower.content.entries.map(\.text) == ["AT HOME."])
        feed([[]], to: follower)
        #expect(follower.content.isEmpty)
    }

    @Test func finishedSentencesShowInTheirOrder() async {
        let follower = follower()
        feed([["This is"], ["This is a slow one."], ["This is a slow one. Quick."], ["This is a slow one. Quick. And then"]], to: follower)
        await follower.waitUntilDone()
        #expect(follower.content.entries.map(\.text) == ["THIS IS A SLOW ONE.", "QUICK."])
        #expect(follower.content.entries.allSatisfy { $0.original == nil })
    }

    @Test func aSentenceIsTranslatedWhileItGrows() async {
        var drafts: [String] = []
        let follower = follower(uncached: { drafts.append($0) })
        feed([["one"], ["one two"], ["one two three four"]], to: follower)
        await follower.waitUntilDone()
        #expect(drafts == ["one two three four"])
        #expect(follower.content.entries.map(\.text) == ["ONE TWO"]) // the last two words are held back
        // Fewer than four new words: nothing new.
        feed([["one two three four five six"]], to: follower)
        await follower.waitUntilDone()
        #expect(drafts.count == 1)
        feed([["one two three four five six seven eight"]], to: follower)
        await follower.waitUntilDone()
        #expect(follower.content.entries.map(\.text) == ["ONE TWO THREE FOUR FIVE SIX"])
        feed([["one two three four five six seven eight nine."]], to: follower)
        await follower.waitUntilDone()
        #expect(follower.content.entries.map(\.text) == ["ONE TWO THREE FOUR FIVE SIX SEVEN EIGHT NINE."])
    }

    @Test func aNumberStillBeingWrittenIsNotSent() async {
        var sent: [String] = []
        let follower = follower(uncached: { sent.append($0) }, google: true)
        feed([["my card"], ["my card number is"], ["my card number is 4111 1111 1111"], ["my card number is 4111 1111 1111 1111 okay so"]], to: follower)
        await follower.waitUntilDone()
        #expect(!sent.isEmpty)
        #expect(sent.allSatisfy { !$0.contains("1111") })
    }

    @Test func eachSentenceHasItsOriginalAlsoWhileItGrows() async {
        let follower = follower(display: .translationAndOriginal)
        feed([["One"], ["One two."], ["One two. Three"], ["One two. Three four"]], to: follower)
        await follower.waitUntilDone()
        #expect(follower.content.entries.map(\.original) == ["One two.", "Three four"])
        #expect(follower.content.entries.map(\.text) == ["ONE TWO.", ""])
    }

    @Test func theLastSentencesStayALittleOnceTheCaptionsGo() async throws {
        let follower = follower(lingering: .milliseconds(100))
        feed([["One"], ["One slow"], ["One slow two"], []], to: follower)
        await follower.waitUntilDone()
        #expect(follower.content.entries.map(\.text) == ["ONE SLOW TWO"])
        try await Task.sleep(for: .milliseconds(400))
        #expect(follower.content.isEmpty)
    }

    @Test func captionsThatComeBackKeepTheLastSentences() async throws {
        let follower = follower(lingering: .milliseconds(100))
        feed([["One"], ["One two"], ["One two three."], [], ["Four five six seven"]], to: follower)
        await follower.waitUntilDone()
        try await Task.sleep(for: .milliseconds(300))
        #expect(follower.content.entries.map(\.text) == ["ONE TWO THREE.", "FOUR FIVE"])
    }

    @Test func anErrorShowsInGray() async {
        let follower = follower()
        feed([["This will"], ["This will fail."]], to: follower)
        await follower.waitUntilDone()
        #expect(follower.content.entries.map(\.isSecondary) == [true])
    }

    @Test func aStillScreenIsReadOn() async throws {
        // One frame with a new text, then none: the picture stands still.
        let follower = follower()
        follower.observe([TextRecognizer.Line(text: "Where were you?", height: 0.3)], areaHeight: 100, at: .now)
        #expect(follower.content.isEmpty)
        // It comes after about 0.7 s, later when other tests keep the main thread busy.
        let deadline = ContinuousClock.now + .seconds(10)
        while follower.content.isEmpty, .now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(follower.content.entries.map(\.text) == ["WHERE WERE YOU?"])
        follower.stop()
    }
}

struct LiveTextFollowerDraftTests {
    @Test func theLastTwoWordsAreHeldBack() {
        #expect(LiveTextFollower.withoutLastWords("Bạn có thể không") == "Bạn có")
        #expect(LiveTextFollower.withoutLastWords("Đó là") == nil)
        #expect(LiveTextFollower.withoutLastWords("") == nil)
        // Written without spaces.
        let japanese = LiveTextFollower.withoutLastWords("私は毎朝公園を歩きます")
        #expect(japanese?.hasPrefix("私は毎朝") == true)
        #expect(japanese != "私は毎朝公園を歩きます")
    }

    @Test func numbersAtTheEndAreHeldBack() {
        #expect(LiveTextFollower.withoutLastNumbers("my card is 4111 1111") == "my card is")
        #expect(LiveTextFollower.withoutLastNumbers("about 3.5 inches") == "about 3.5 inches")
        #expect(LiveTextFollower.withoutLastNumbers("4111 1111") == "")
    }
}

@MainActor
struct LiveTranslationBoxTests {
    @Test func rollingTextIsWrappedByWords() {
        let font = NSFont.systemFont(ofSize: 20)
        func lines(_ text: String, width: CGFloat) -> [String] {
            LiveTranslationBox.lines(of: NSAttributedString(string: text, attributes: [.font: font]), width: width).map(\.string)
        }
        let width = NSAttributedString(string: "he put the uh", attributes: [.font: font]).size().width + 2
        #expect(lines("he put the uh", width: width) == ["he put the uh"])
        #expect(lines("he put the uh bullhorns", width: width) == ["he put the uh", "bullhorns"])
        #expect(lines("", width: width).isEmpty)
    }
}
