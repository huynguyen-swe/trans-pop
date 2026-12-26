import Testing
@testable import TransPop

struct RollingTextTests {
    /// Feeds each read for two frames, as captions that hold still that long, at 3 frames a second.
    private func events(_ reads: [[String]], cuts: RollingText.Cuts = .init(), frames: Int = 2) -> [RollingText.Event] {
        var rolling = RollingText(cuts: cuts)
        return feed(reads.flatMap { Array(repeating: $0, count: frames) }, to: &rolling)
    }

    private func feed(_ frames: [[String]], to rolling: inout RollingText, from start: Double = 0) -> [RollingText.Event] {
        frames.enumerated().flatMap { rolling.observe($0.element, at: start + Double($0.offset) / 3) }
    }

    private func sentences(_ events: [RollingText.Event]) -> [String] {
        events.compactMap { if case .sentence(let sentence) = $0 { sentence.text } else { nil } }
    }

    // MARK: - Ordinary subtitles

    @Test func ordinarySubtitlesAreReportedWholeAsTheTrackerDoes() {
        let subtitles = [["Where are you going?"], ["Where are we going?"], ["- To the station.", "- Why?"], ["- Why?"],
                         [], ["♪"], ["What?"], ["I told you, I was at the station", "waiting for the last train."]]
        var tracker = LiveTextTracker()
        var rolling = RollingText()
        for (index, lines) in subtitles.flatMap({ [$0, $0, $0] }).enumerated() {
            let expected: [RollingText.Event] = switch tracker.observe(lines.joined(separator: "\n")) {
            case .show(let text): [.text(text)]
            case .clear: [.clear]
            case nil: []
            }
            #expect(rolling.observe(lines, at: Double(index) / 3) == expected)
            #expect(!rolling.isRolling)
        }
    }

    @Test func oneMisreadFrameChangesNothing() {
        var rolling = RollingText()
        _ = rolling.observe(["Then we wait."], at: 0)
        #expect(rolling.observe(["Then we wait."], at: 0) == [.text("Then we wait.")])
        #expect(rolling.observe(["Then we wa1t."], at: 0).isEmpty)
        #expect(rolling.observe([], at: 0).isEmpty)
        #expect(rolling.observe(["Then we wait."], at: 0).isEmpty)
    }

    // MARK: - Rolling subtitles

    @Test func eachSentenceIsReportedOnceAcrossRollUps() {
        let events = events([
            ["You might not be"],
            ["You might not be the only person with"],
            ["You might not be the only person with", "weirder taste than me. Chrysler"],
            ["You might not be the only person with", "weirder taste than me. Chrysler Baron."],
            ["weirder taste than me. Chrysler Baron.", "All praise"],
            ["weirder taste than me. Chrysler Baron.", "All praise be to Chrysler."],
        ])
        #expect(events.first == .text("You might not be"))
        #expect(sentences(events) == ["You might not be the only person with weirder taste than me.",
                                      "Chrysler Baron.", "All praise be to Chrysler."])
    }

    @Test func aWordAddedOnEveryFrameStillCounts() {
        let line = "All praise be to Chrysler. That is the end".split(separator: " ")
        let events = events((1...line.count).map { [line.prefix($0).joined(separator: " ")] }, frames: 1)
        #expect(events.count == 1)
        #expect(sentences(events) == ["All praise be to Chrysler."])
    }

    @Test func misreadsWhileTheBoxRollsUpDontRepeatAnything() {
        // As Vision read them in the recording: the top line is cut off while it moves.
        var rolling = RollingText()
        let all = feed([
            ["the best car that's ever been made.", ">> It's Dude, it's got"],
            ["the best car that's ever been made.", ">> It's Dude, it's got My"],
            ["the best car that's ever been made.", "»> It's Dude, it's got My father-in-law put"],
            ["ine best car that s ever been made.", ">> It's Dude, it's got My father-in-law put"],
            ["»> It's Dude, it's got My father-in-law put", "uh"],
            [">> It's Dude, it's got My father-in-law put", "uh he put it on."],
            [">> It's Dude, it's got My father-in-law put", "uh he put it on."],
        ], to: &rolling)
        #expect(sentences(all) == ["the best car that's ever been made.",
                                   "It's Dude, it's got My father-in-law put uh he put it on."])
    }

    @Test func aLineMissedForAWhileDoesntRepeatAnything() {
        let events = events([
            ["One two three four", "five six."],
            ["One two three four", "five six. Seven"],
            ["One two three four"],
            ["five six. Seven"],
            ["One two three four", "five six. Seven eight."],
        ])
        #expect(sentences(events) == ["One two three four five six.", "Seven eight."])
    }

    @Test func aLineReadOnceBeforeTheBoxRollsUpIsntRepeated() {
        var rolling = RollingText()
        let all = feed([["he put it on"], ["he put it on the front"], ["he put it on the front"], ["he put it on the front", "of it."],
                   ["of it.", ">> Oh, perfect."], ["of it.", ">> Oh, perfect."]], to: &rolling)
        #expect(sentences(all) == ["he put it on the front of it.", "Oh, perfect."])
    }

    @Test func aNewSpeakerEndsTheSentence() {
        let events = events([[">> So I said"], [">> So I said well"], [">> So I said well", ">> Oh, perfect."]])
        #expect(sentences(events) == ["So I said well", "Oh, perfect."])
    }

    @Test func theUnfinishedSentenceIsKnown() {
        var rolling = RollingText()
        _ = feed([["That is it."], ["That is it."], ["That is it. But"], ["That is it. But why"]], to: &rolling)
        #expect(rolling.unfinished == "But why")
    }

    @Test func whatIsLeftIsReportedWhenTheTextGoes() {
        #expect(sentences(events([["and then"], ["and then he left"], []])) == ["and then he left"])
        // Even words read only once.
        var rolling = RollingText()
        let all = feed([["and then"], ["and then he"], ["and then he left"], [], []], to: &rolling)
        #expect(sentences(all) == ["and then he left"])
    }

    @Test func inABoxOfOneLineTheSentenceGoesOnInTheNextLine() {
        var rolling = RollingText()
        let all = feed([["So the first thing"], ["So the first thing I want to"], ["So the first thing I want to show"],
                   ["you is"], ["you is this."], ["you is this."]], to: &rolling)
        #expect(all.count == 1)
        #expect(sentences(all) == ["So the first thing I want to show you is this."])
    }

    @Test func ordinarySubtitlesAfterRollingOnesAreWholeAgain() {
        let events = events([["and then"], ["and then he"], ["and then he left."], ["Where were you?"], ["At home"], ["Nobody saw you."]])
        #expect(sentences(events) == ["and then he left.", "Where were you?"])
        #expect(events.suffix(2) == [.text("At home"), .text("Nobody saw you.")])
    }

    @Test func aSubtitleBuiltUpInTwoStepsDoesntMakeTheNextOnesRoll() {
        #expect(events([["I was"], ["I was wrong."], ["At home"], [], ["Yes"]]).suffix(3) == [.text("At home"), .clear, .text("Yes")])
    }

    @Test func aShortSubtitleDoesntGoOnInALongerOne() {
        #expect(events([["No."], ["No one came."]]) == [.text("No."), .text("No one came.")])
        // Also right after rolling text.
        let events = events([["and then"], ["and then he"], ["and then he left."], ["No."], ["No one came."]])
        #expect(sentences(events) == ["and then he left.", "No."])
        #expect(events.last == .text("No one came."))
    }

    @Test func captionsThatComeBackAfterASilenceStillRoll() {
        let events = events([["and then"], ["and then he"], ["and then he left."], [], ["So"], ["So we"], ["So we went."]])
        #expect(events.count == 4) // the first text, two sentences and the clear between them
        #expect(sentences(events) == ["and then he left.", "So we went."])
    }

    @Test func aFullStopInAnAbbreviationDoesntEndTheSentence() {
        let events = events([["This is how"], ["This is how Mr."], ["This is how Mr. Lee does it."]])
        #expect(sentences(events) == ["This is how Mr. Lee does it."])
    }

    @Test func textWithoutSpacesRollsToo() {
        let events = events([["今日は"], ["今日はいい天気"], ["今日はいい天気", "です。明日も"]])
        #expect(sentences(events) == ["今日はいい天気です。"])
    }

    // MARK: - Cuts without punctuation

    private let plain = [["so this is"], ["so this is the first"], ["so this is the first", "line of it"], ["line of it", "and more"]]

    @Test func withoutPunctuationNothingEndsWhileWordsKeepComing() {
        #expect(sentences(events(plain)).isEmpty)
    }

    @Test func aPauseOfASecondCuts() {
        var rolling = RollingText()
        // The last word comes at 0.67 s.
        var all = feed([plain[0], plain[0], plain[1], plain[1], plain[1]], to: &rolling)
        #expect(sentences(all).isEmpty)
        #expect(rolling.isWaiting)
        all += rolling.observe(plain[1], at: 1.7)
        #expect(sentences(all) == ["so this is the first"])
        #expect(!rolling.isWaiting)
        // The words after it make the next sentence.
        all += feed([plain[2], plain[2], plain[3], plain[3], []], to: &rolling, from: 2)
        all += rolling.observe([], at: 4)
        #expect(sentences(all) == ["so this is the first", "line of it and more"])
    }

    @Test func withPunctuationAPauseHasToBeTwiceAsLong() {
        var rolling = RollingText()
        var all = feed([["Well, so"], ["Well, so"], ["Well, so this"], ["Well, so this"]], to: &rolling)
        all += rolling.observe(["Well, so this"], at: 2.5)
        #expect(sentences(all).isEmpty)
        all += rolling.observe(["Well, so this"], at: 2.7)
        #expect(sentences(all) == ["Well, so this"])
    }

    @Test func aNumberOfWordsCuts() {
        #expect(sentences(events(plain, cuts: .init(maxWords: 4))) == ["so this is the", "first line of it"])
        // Twice as many with punctuation.
        #expect(sentences(events([["so, this is"], ["so, this is the first line"], ["so, this is the first line of it again"]],
                                 cuts: .init(maxWords: 4))) == ["so, this is the first line of it"])
    }

    @Test func inTextWithoutSpacesWordsAreCountedNotCharacters() {
        let events = events([["私は毎朝"], ["私は毎朝公園を"], ["私は毎朝公園を歩きます"]], cuts: .init(maxWords: 8))
        #expect(sentences(events).isEmpty) // 11 characters, but fewer than 8 words
    }
}
