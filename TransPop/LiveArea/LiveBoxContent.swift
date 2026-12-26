/// What the live translation box shows (plans 10 and 14): one ordinary subtitle's translation, or the
/// last sentences of rolling text, the last of which may still be being written.
nonisolated struct LiveBoxContent: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        /// Which sentence of rolling text it is; later ones have higher numbers.
        var id = 0
        /// Empty while a sentence has no translation yet (then it has an original).
        var text: String
        /// Shown above the text, in gray ("Translation and original").
        var original: String?
        /// Status or error text, in gray.
        var isSecondary = false
    }

    /// How many lines of translations of rolling text the box shows. Older lines go only when a new
    /// one needs the room. With originals there are twice as many lines.
    static let lineLimit = 4

    private(set) var entries: [Entry] = []
    /// Whether the entries are sentences of rolling text.
    private(set) var isRolling = false

    var isEmpty: Bool { entries.isEmpty }

    /// Replaces everything with an ordinary subtitle.
    mutating func show(_ entry: Entry) {
        self = LiveBoxContent()
        entries = [entry]
    }

    /// Shows a sentence of rolling text, or what is new about it. The first one replaces an ordinary
    /// text: that was the beginning of the same text, translated before it was known to roll.
    mutating func set(_ entry: Entry) {
        if !isRolling { entries = [] }
        isRolling = true
        if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.insert(entry, at: entries.firstIndex { $0.id > entry.id } ?? entries.count)
        }
        // The same error again says nothing new.
        if entry.isSecondary {
            entries.removeAll { $0.id < entry.id && $0.isSecondary && $0.text == entry.text }
        }
        // Every entry has a line at least, so older ones can't be in view.
        entries = entries.suffix(Self.lineLimit)
    }

    func entry(_ id: Int) -> Entry? {
        isRolling ? entries.first { $0.id == id } : nil
    }
}

/// Which lines of rolling text are in view: the last ones that fit, never going back to a line that
/// has scrolled away, even when the last sentence's translation gets shorter.
nonisolated struct LiveBoxScroll: Equatable, Sendable {
    struct Line: Comparable, Sendable {
        var entry: Int
        /// Counted within its entry.
        var number: Int

        static func < (lhs: Line, rhs: Line) -> Bool { (lhs.entry, lhs.number) < (rhs.entry, rhs.number) }
    }

    private(set) var top: Line?
    /// How many lines high the box is: it grows up to the limit and doesn't shrink while text rolls.
    private(set) var height = 0

    /// The range of `lines` (in order) to show.
    mutating func view(of lines: [Line], limit: Int) -> Range<Int> {
        guard !lines.isEmpty else { return 0..<0 }
        let kept = top.flatMap { top in lines.firstIndex { $0 >= top } } ?? 0
        let start = max(kept, lines.count - limit)
        top = lines[start]
        height = min(limit, max(height, lines.count - start))
        return start..<lines.count
    }
}
