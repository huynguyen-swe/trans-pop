import Foundation
import NaturalLanguage

/// Follows the text read in a live area frame by frame, and tells rolling subtitles (automatic
/// captions: words added one by one at the end, the top line going as the box rolls up) from
/// ordinary ones, where a whole text replaces the last (plan 14).
///
/// An ordinary text is reported whole, as `LiveTextTracker` does. Rolling reads are stitched into one
/// running text, which is cut into sentences; each sentence is reported once, when it has ended.
///
/// As in `LiveTextTracker`, nothing counts until it was read on two frames in a row; here that holds
/// for each word, since in rolling subtitles the end of the text changes on almost every frame.
nonisolated struct RollingText: Sendable {
    enum Event: Equatable, Sendable {
        /// A whole new text that doesn't continue the last one.
        case text(String)
        /// A finished sentence of rolling text.
        case sentence(Sentence)
        /// The area has no text any more.
        case clear
    }

    struct Sentence: Equatable, Sendable {
        var text: String
        /// When its first and last words were first read.
        var firstWord: Double
        var lastWord: Double
    }

    /// Where to cut text that shows no sentence punctuation (many automatic captions have none).
    /// Text with punctuation gets twice as much: it is cut at its sentences, but a sentence that
    /// never ends, or a subtitle built up without a full stop, still gets translated.
    struct Cuts: Equatable, Sendable {
        /// Cut when no word was added for this many seconds.
        var pause: Double? = 1
        /// Cut when the unfinished sentence has this many words.
        var maxWords: Int? = 16
    }

    struct Word: Equatable, Sendable {
        var text: String
        /// Its `LiveTextTracker.key`: what is compared.
        var key: [Character]
        var spaceBefore: Bool
        var startsLine: Bool
        /// A speaker mark (">>") came before it.
        var startsSpeaker: Bool
        /// When it was first read.
        var time = 0.0
    }

    /// How different the overlap of two reads of rolling text may be, as a share of its characters.
    /// While the box rolls up, the top line is cut off and misread ("the" → "ine").
    static let maxDifference = 0.2

    let cuts: Cuts
    /// Whether the text on screen is known to roll.
    private(set) var isRolling = false
    /// The largest difference an accepted overlap had so far (for the self-test).
    private(set) var largestDifference = 0.0

    /// The words read twice, the last few lines of them: what the next read is matched against.
    private var settled: [Word] = []
    /// The words after `settled` in the last read, seen once.
    private var tail: [Word] = []
    /// The settled words not reported in a sentence yet.
    private var pending: [Word] = []
    /// A read that doesn't continue `settled`, waiting for a second one.
    private var candidate: [Word]?
    /// How many times words were added since a text last replaced another.
    private var growths = 0
    /// Words were added more than once, so the next text that doesn't continue this one is taken as
    /// rolling too. Once isn't enough: ordinary subtitles are sometimes built up in two steps.
    private var staysRolling = false
    private var emptyReads = 0
    private var lastGrowth = 0.0
    /// Whether the text shows punctuation, so its sentences can be expected to end by themselves.
    private var hasPunctuation = false

    init(cuts: Cuts = Cuts()) {
        self.cuts = cuts
    }

    /// The sentence still being written, as far as it was read (empty for ordinary text).
    var unfinished: String {
        isRolling ? Self.join(pending + tail) : ""
    }

    /// The part of the unfinished sentence that was read twice, and how many words it has.
    var settledUnfinished: (text: String, words: Int) {
        isRolling && !pending.isEmpty ? (Self.join(pending), Self.wordEnds(in: pending).count) : ("", 0)
    }

    /// Whether there is text in the area (read twice).
    var hasText: Bool { !settled.isEmpty }

    /// Whether reading the same lines again could still change something. While the screen stands
    /// still no frames come, so the last lines have to be given again until this is false.
    var isWaiting: Bool {
        candidate != nil || emptyReads == 1 || !tail.isEmpty || isRolling && !pending.isEmpty
    }

    /// Feeds the lines read from one frame, top to bottom. `time` is in seconds, from any start.
    mutating func observe(_ lines: [String], at time: Double) -> [Event] {
        var read = Self.words(in: lines)
        for index in read.indices { read[index].time = time }

        guard !read.isEmpty else { return observeNothing() }
        emptyReads = 0

        var overlap = overlap(with: read)
        if overlap == nil, isRolling, tail.contains(where: \.startsLine) {
            // The box rolled up right after a new line came: that line was read only once so far, and
            // this is its second time.
            let known = settled
            settled += tail
            overlap = self.overlap(with: read)
            if overlap == nil {
                settled = known
            } else {
                pending += tail
                tail = []
            }
        }
        guard let overlap else { return observeOther(read, lines: lines, at: time) }
        candidate = nil
        guard case .continues(let end) = overlap else { return pauseCut(at: time) }

        let newTail = Array(read[end...])
        let agreed = zip(tail, newTail).prefix { $0.key == $1.key }.count
        var added = Array(newTail.prefix(agreed))
        for index in added.indices { added[index].time = tail[index].time }
        if newTail.count > tail.count { lastGrowth = time }
        tail = Array(newTail.dropFirst(agreed))

        if !added.isEmpty {
            isRolling = true
            growths += 1
            if growths > 1 { staysRolling = true }
            settled += added
            pending += added
        }
        guard isRolling else { return [] }
        let events = cutSentences()
        keepLastLines(readLines: read.count(where: \.startsLine))
        return events + pauseCut(at: time)
    }

    /// Forgets everything, as after the area moved.
    mutating func reset() {
        self = RollingText(cuts: cuts)
    }

    // MARK: - New and missing text

    private mutating func observeNothing() -> [Event] {
        candidate = nil
        emptyReads += 1
        guard emptyReads == 2, !settled.isEmpty else { return [] }
        let events = flush()
        settled = []
        // Captions also go away while nobody speaks: what comes next is taken as rolling again.
        isRolling = staysRolling
        growths = 0
        return events + [.clear]
    }

    /// A read that doesn't continue the settled text: counts once the next read is the same, or
    /// already goes on from it.
    private mutating func observeOther(_ read: [Word], lines: [String], at time: Double) -> [Event] {
        guard let waiting = candidate, read.count >= waiting.count,
              zip(waiting, read).allSatisfy({ $0.key == $1.key }) else {
            candidate = read
            return []
        }
        candidate = nil
        // A box of one line starts over when the line is full: the sentence goes on in the next text.
        // A text that was replaced without having grown is an ordinary subtitle again.
        let goesOn = staysRolling && (growths > 0 || settled.isEmpty)
        let unfinished = goesOn ? pending + tail : []
        let events = goesOn ? [] : flush()
        settled = Array(read.prefix(waiting.count))
        for index in settled.indices { settled[index].time = waiting[index].time }
        tail = Array(read.dropFirst(waiting.count))
        pending = unfinished + settled
        lastGrowth = settled.last?.time ?? time
        growths = tail.isEmpty ? 0 : 1
        staysRolling = goesOn
        isRolling = goesOn || growths > 0
        return events + (isRolling ? cutSentences() : [.text(LiveTextTracker.collapsingWhitespace(lines.joined(separator: "\n")))])
    }

    // MARK: - Stitching

    private enum Overlap {
        /// The read holds the last settled words; its words from `end` on are new.
        case continues(end: Int)
        /// The read is only a part of the settled words (a line the reader missed).
        case partial
    }

    /// Matches the read with the settled text. The box rolls by whole lines, so the read can only
    /// start where a settled line starts. Ordinary text must match exactly: "Where are you going?"
    /// and "Where are we going?" are two subtitles, not one misread.
    private mutating func overlap(with read: [Word]) -> Overlap? {
        let characters = read.flatMap(\.key)
        var ends: [Int] = []
        for word in read { ends.append((ends.last ?? 0) + word.key.count) }

        // Until a text has grown, it may as well be an ordinary subtitle after rolling ones.
        let isLoose = isRolling && growths > 0
        var best: (difference: Double, end: Int)?
        var isPart = false
        for offset in settled.indices where settled[offset].startsLine || offset == 0 {
            let expected = settled[offset...].flatMap(\.key)
            let costs = Self.editCosts(from: expected, to: characters)
            let limit = isLoose ? Self.maxDifference : 0
            // The settled words, all of them, against the read's first words.
            let match = ends.indices.min { lhs, rhs in
                let (left, right) = (costs.whole[ends[lhs]], costs.whole[ends[rhs]])
                return left != right ? left < right
                    : abs(ends[lhs] - expected.count) < abs(ends[rhs] - expected.count)
            }
            if let match {
                let difference = Double(costs.whole[ends[match]]) / Double(expected.count)
                // One word in common isn't enough to call two ordinary subtitles one text.
                // Nor is ordinary text whose first line went rolling, unless words were added.
                let isEnough = isLoose || offset == 0
                    || settled.count - offset > 1 && match + 1 < read.count
                // "No." doesn't go on in "No one came.".
                let keepsItsEnd = isLoose || !Self.hasEndMark(settled[settled.count - 1].text)
                    || Self.hasEndMark(read[match].text)
                if difference <= limit, isEnough, keepsItsEnd, difference < best?.difference ?? .infinity {
                    best = (difference, match + 1)
                }
            }
            if isLoose, Double(costs.part) / Double(characters.count) <= limit { isPart = true }
        }
        if let best {
            largestDifference = max(largestDifference, best.difference)
            return .continues(end: best.end)
        }
        return isPart ? .partial : nil
    }

    /// Edit distances between `source` and `target`: `whole[j]` is from all of `source` to the first
    /// `j` characters of `target`; `part` is from the best beginning of `source` to all of `target`.
    static func editCosts(from source: [Character], to target: [Character]) -> (whole: [Int], part: Int) {
        var row = Array(0...target.count)
        var part = target.count
        for (index, character) in source.enumerated() {
            var diagonal = row[0]
            row[0] = index + 1
            for column in target.indices {
                let substitution = diagonal + (target[column] == character ? 0 : 1)
                diagonal = row[column + 1]
                row[column + 1] = min(substitution, diagonal + 1, row[column] + 1)
            }
            part = min(part, row[target.count])
        }
        return (row, part)
    }

    /// Keeps twice the lines on screen, so a line the reader missed for a frame is still known.
    private mutating func keepLastLines(readLines: Int) {
        let starts = settled.indices.filter { settled[$0].startsLine }
        let extra = starts.count - 2 * max(1, readLines)
        if extra > 0 { settled.removeFirst(starts[extra]) }
    }

    // MARK: - Cutting

    private mutating func cutSentences() -> [Event] {
        if pending.contains(where: { Self.hasPunctuation($0.text) }) { hasPunctuation = true }
        var events: [Event] = []
        var start = 0
        for index in pending.indices {
            if pending[index].startsSpeaker, index > start {
                events += report(pending[start..<index])
                start = index
            }
            if Self.endsSentence(pending[start...index]) {
                events += report(pending[start...index])
                start = index + 1
            }
        }
        pending.removeFirst(start)
        return events + cutLongSentence()
    }

    private mutating func cutLongSentence() -> [Event] {
        guard let maxWords = cuts.maxWords else { return [] }
        var events: [Event] = []
        while case let limit = hasPunctuation ? 2 * maxWords : maxWords, pending.count >= limit {
            let ends = Self.wordEnds(in: pending)
            guard ends.count >= limit else { break }
            events += report(pending[..<ends[limit - 1]])
            pending.removeFirst(ends[limit - 1])
            hasPunctuation = pending.contains { Self.hasPunctuation($0.text) }
        }
        return events
    }

    private mutating func pauseCut(at time: Double) -> [Event] {
        guard let pause = cuts.pause, isRolling, !(pending.isEmpty && tail.isEmpty),
              time - lastGrowth >= (hasPunctuation ? 2 * pause : pause) else { return [] }
        return flush()
    }

    /// Reports what is left of a rolling text. An ordinary text was reported whole already.
    private mutating func flush() -> [Event] {
        defer { (pending, tail) = ([], []) }
        // The last words may have been read only once before the text went.
        return isRolling ? report((pending + tail)[...]) : []
    }

    private func report(_ words: ArraySlice<Word>) -> [Event] {
        guard let first = words.first, let last = words.last else { return [] }
        return [.sentence(Sentence(text: Self.join(Array(words)), firstWord: first.time, lastWord: last.time))]
    }

    // MARK: - Words

    /// The words of the lines. Text written without spaces is split into characters, so that it can
    /// be matched and grow piece by piece like other text. Speaker marks are taken out.
    static func words(in lines: [String]) -> [Word] {
        var words: [Word] = []
        var speaker = false
        for line in lines {
            var startsLine = true
            for part in line.split(whereSeparator: \.isWhitespace) {
                let text = part.drop { speakerMarks.contains($0) }
                if text.count < part.count { speaker = true }
                // A line break inside text written without spaces isn't a space.
                var spaceBefore = !(startsLine && text.first.map(isWrittenWithoutSpaces) == true
                    && words.last?.text.last.map { isWrittenWithoutSpaces($0) || $0.isPunctuation } == true)
                for piece in pieces(of: text) {
                    guard let key = LiveTextTracker.key(for: String(piece)) else {
                        // Punctuation on its own belongs to the word before it.
                        if let last = words.indices.last {
                            words[last].text += (spaceBefore ? " " : "") + piece
                        }
                        continue
                    }
                    words.append(Word(text: String(piece), key: Array(key), spaceBefore: spaceBefore,
                                      startsLine: startsLine, startsSpeaker: speaker))
                    (startsLine, speaker, spaceBefore) = (false, false, false)
                }
            }
        }
        return words
    }

    /// Where each word ends, counted in `words`. Text written without spaces was split into
    /// characters; the system's word tokenizer finds its words.
    private static func wordEnds(in words: [Word]) -> [Int] {
        guard words.contains(where: { $0.text.contains(where: isWrittenWithoutSpaces) }) else { return Array(1...words.count) }
        let text = join(words)
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        let ends = tokenizer.tokens(for: text.startIndex..<text.endIndex).map { text.distance(from: text.startIndex, to: $0.upperBound) }
        var result: [Int] = [], length = 0, next = 0
        for (index, word) in words.enumerated() {
            length += (index > 0 && word.spaceBefore ? 1 : 0) + word.text.count
            while next < ends.count, ends[next] <= length {
                if result.last != index + 1 { result.append(index + 1) }
                next += 1
            }
        }
        return result
    }

    /// ">>" is also read as "»", "»>" and the like.
    private static let speakerMarks: Set<Character> = [">", "»", "›", "＞"]

    private static func pieces(of text: Substring) -> [Substring] {
        guard text.contains(where: isWrittenWithoutSpaces) else { return text.isEmpty ? [] : [text] }
        return text.indices.map { text[$0...$0] }
    }

    /// Chinese, Japanese, Thai, Lao, Burmese and Khmer.
    private static func isWrittenWithoutSpaces(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return switch scalar {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF: true
        default: false
        }
    }

    static func join(_ words: [Word]) -> String {
        words.enumerated().map { ($0.offset > 0 && $0.element.spaceBefore ? " " : "") + $0.element.text }.joined()
    }

    /// Whether the words end a sentence. A full stop may also belong to an abbreviation ("Mr."); the
    /// system's sentence tokenizer knows those, but only says where sentences end between two words,
    /// so it is asked with a word added after them (~0.2 ms, only at full stops).
    static func endsSentence(_ words: ArraySlice<Word>) -> Bool {
        guard let last = words.last, hasEndMark(last.text) else { return false }
        guard last.text.hasSuffix(".") else { return true }
        let text = join(Array(words)) + " "
        let probed = text + "The"
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = probed
        let next = probed.index(probed.startIndex, offsetBy: text.count)
        return tokenizer.tokenRange(at: next).lowerBound == next
    }

    private static let closingMarks: Set<Character> = ["\"", "'", "”", "’", ")", "]", "»", "」", "』", "）"]

    private static func hasEndMark(_ word: String) -> Bool {
        word.last { !closingMarks.contains($0) }.map { ".?!…。？！｡؟।".contains($0) } ?? false
    }

    private static func hasPunctuation(_ word: String) -> Bool {
        hasEndMark(word) || word.last.map { ",;:，、；：،".contains($0) } == true
    }
}
