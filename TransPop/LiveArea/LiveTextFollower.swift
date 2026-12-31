import Foundation
import NaturalLanguage

/// How live translation translates, with the user's settings (given by the app).
struct LiveTranslator {
    /// The usual path: the live engine alone (live features never fall back) and the cache.
    var translate: @MainActor (String) async throws -> String
    /// The live engine alone, no cache (`TranslationService.translateFlagged`): for text the sensitive
    /// text check flagged, and for unfinished sentences, which would only push other texts out.
    var translateUncached: @MainActor (String) async throws -> String
    /// Whether that engine sends text off the Mac (Google). Apple doesn't, so its text needs no hiding.
    var sendsOffMac: @MainActor () async -> Bool
    /// Settings → General → Privacy → Ask before translating sensitive text online.
    var checksSensitiveText: @MainActor () -> Bool
}

/// Follows the text read in a live area and decides what the translation box shows: which texts are
/// translated, in what order they appear, and when they go (plans 10 and 14). It has no window of its
/// own: `onChange` is given what to show.
@MainActor
final class LiveTextFollower {
    private let translator: LiveTranslator
    private let display: () -> LiveDisplay
    private let lingering: Duration
    private var rolling = RollingText()
    private(set) var content = LiveBoxContent()
    private var fontSize: CGFloat = 0
    /// The translation of the last ordinary text.
    private var translation: Task<Void, Never>?
    /// The translations of finished sentences of rolling text still running, by sentence.
    private var sentences: [Int: Task<Void, Never>] = [:]
    /// The number of the sentence being written; the finished ones have lower numbers.
    private var current = 0
    /// The translation of the sentence being written, while it runs, and how many of its words the
    /// last one had.
    private var draft: Task<Void, Never>?
    private var draftWords = 0
    /// Counts the texts that replaced everything: a sentence from before the last one isn't shown.
    private var textCount = 0
    /// Gives the last lines to `rolling` again while the screen stands still.
    private var stillness: Task<Void, Never>?
    /// Hides the box some time after rolling text went.
    private var hiding: Task<Void, Never>?
    private var hasStopped = false
    private let started = ContinuousClock.now
    private let log = AppLog(category: "live")

    /// The sentence being written is translated again each time it has this many more words.
    static let draftStep = 4
    /// How many words at the end of its translation are left out until it has ended: they change the
    /// most when more words come (plan 14: 83 % of the shown words stay in place, 77 % without this).
    static let heldBackWords = 2

    /// Called with what the box should show (empty: hide it) and its text size.
    var onChange: ((LiveBoxContent, CGFloat) -> Void)?

    /// - Parameters:
    ///   - translator: Translates one text with the user's settings.
    ///   - display: The "Text to show" setting, read for each new text.
    ///   - lingering: How long the last sentences of rolling text stay once the captions are gone: a
    ///     sentence is only translated when it has ended, which is often just before they go.
    init(translator: LiveTranslator, display: @escaping () -> LiveDisplay, lingering: Duration = .seconds(3)) {
        self.translator = translator
        self.display = display
        self.lingering = lingering
    }

    /// Forgets the text followed so far, as after the area moved.
    func reset() {
        stillness?.cancel()
        rolling.reset()
        startSentence()
    }

    func stop() {
        hasStopped = true
        translation?.cancel()
        draft?.cancel()
        sentences.values.forEach { $0.cancel() }
        stillness?.cancel()
        hiding?.cancel()
    }

    /// Returns once the translations still running have finished.
    func waitUntilDone() async {
        await translation?.value
        await draft?.value
        for sentence in sentences.values { await sentence.value }
    }

    // MARK: - Reading

    /// Feeds the lines read from one frame.
    func observe(_ lines: [TextRecognizer.Line], areaHeight: CGFloat, at instant: ContinuousClock.Instant) {
        stillness?.cancel()
        follow(lines, areaHeight: areaHeight, at: instant)
        keepReading(lines, areaHeight: areaHeight)
    }

    /// A new frame came: the screen isn't still.
    func frameArrived() {
        stillness?.cancel()
    }

    private func follow(_ lines: [TextRecognizer.Line], areaHeight: CGFloat, at instant: ContinuousClock.Instant) {
        let wasRolling = rolling.isRolling
        let events = rolling.observe(lines.map(\.text), at: (instant - started) / .seconds(1))
        // The size stays while text rolls: the heights read differ a little from frame to frame.
        let isNew = content.isEmpty || events.contains { if case .text = $0 { true } else { false } }
        if isNew, !lines.isEmpty { fontSize = Self.fontSize(for: lines, areaHeight: areaHeight) }
        for event in events {
            log.info("live event: \(event)")
            switch event {
            case .text(let text): show(text)
            case .sentence(let sentence): finish(sentence.text)
            case .clear: clear(wasRolling: wasRolling)
            }
        }
        guard rolling.isRolling, rolling.hasText else { return }
        showOriginal()
        translateDraft()
    }

    /// ScreenCaptureKit delivers no frame while the picture stands still, so nothing would confirm the
    /// last words or notice a pause. Its text is still there: the same lines are taken again, without
    /// reading them, until they can't change anything.
    private func keepReading(_ lines: [TextRecognizer.Line], areaHeight: CGFloat) {
        guard rolling.isWaiting else { return }
        let interval = Duration.seconds(1) / LiveAreaStream.Options().framesPerSecond
        stillness = Task { [weak self] in
            // A frame that is only late comes within the next interval.
            try? await Task.sleep(for: interval * 2)
            while !Task.isCancelled, let self, !self.hasStopped, self.rolling.isWaiting {
                self.follow(lines, areaHeight: areaHeight, at: .now)
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// The translation's text size: the original's typical line height in points (the box keeps it
    /// within its limits).
    static func fontSize(for lines: [TextRecognizer.Line], areaHeight: CGFloat) -> CGFloat {
        let heights = lines.map(\.height).sorted()
        guard !heights.isEmpty else { return 0 }
        return heights[heights.count / 2] * areaHeight
    }

    // MARK: - Translating

    /// An ordinary text: its translation replaces what the box shows. Only the newest one counts.
    private func show(_ text: String) {
        translation?.cancel()
        hiding?.cancel()
        textCount += 1
        startSentence()
        translation = Task { [weak self] in
            let entry = await self?.entry(for: text)
            guard !Task.isCancelled, let self, !self.hasStopped else { return }
            if let entry {
                self.content.show(entry)
                self.render()
            } else {
                self.hide()
            }
        }
    }

    /// A finished sentence of rolling text: its last translation, which replaces the unfinished one.
    private func finish(_ text: String) {
        translation?.cancel()
        hiding?.cancel()
        let id = current, count = textCount
        startSentence()
        if var entry = content.entry(id), entry.original != nil {
            entry.original = text
            content.set(entry)
        }
        sentences[id] = Task { [weak self] in
            let entry = await self?.entry(for: text)
            guard let self else { return }
            self.sentences[id] = nil
            guard !self.hasStopped, self.textCount == count, var entry else { return }
            entry.id = id
            self.content.set(entry)
            self.render()
        }
    }

    /// What is written from now on is another sentence.
    private func startSentence() {
        draft?.cancel()
        draft = nil
        draftWords = 0
        current += 1
    }

    /// Translates the sentence being written when it has enough new words; one translation at a time.
    private func translateDraft() {
        let unfinished = rolling.settledUnfinished
        guard draft == nil, unfinished.words - draftWords >= Self.draftStep else { return }
        translation?.cancel()
        hiding?.cancel()
        draftWords = unfinished.words
        let id = current
        draft = Task { [weak self] in
            let translated = await self?.draftTranslation(of: unfinished.text)
            guard !Task.isCancelled, let self else { return }
            self.draft = nil
            guard !self.hasStopped, let translated else { return }
            self.content.set(.init(id: id, text: translated, original: self.content.entry(id)?.original))
            self.render()
        }
    }

    /// With "Translation and original": the sentence being written, as it is read.
    private func showOriginal() {
        let unfinished = rolling.unfinished
        guard display() == .translationAndOriginal, !unfinished.isEmpty else { return }
        var entry = content.entry(current) ?? .init(id: current, text: "")
        guard entry.original != unfinished else { return }
        hiding?.cancel()
        entry.original = unfinished
        content.set(entry)
        render()
    }

    /// The text went. Rolling text's last sentences stay a little, to be read.
    private func clear(wasRolling: Bool) {
        translation?.cancel()
        hiding?.cancel()
        guard wasRolling || content.isRolling else { return hide() }
        hiding = Task { [weak self, sentences, lingering] in
            for sentence in sentences.values { await sentence.value }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: lingering)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func hide() {
        content = LiveBoxContent()
        render()
    }

    private func render() {
        guard !hasStopped else { return }
        onChange?(content, fontSize)
    }

    /// Translates one text for the box. Nil when there is nothing to show (nothing but sensitive
    /// parts, or cancelled).
    private func entry(for text: String) async -> LiveBoxContent.Entry? {
        let original = display() == .translationAndOriginal ? text : nil
        let began = ContinuousClock.now
        let outgoing = Self.outgoing(for: text, checksSensitiveText: translator.checksSensitiveText(),
                                     sendsOffMac: await translator.sendsOffMac())
        do {
            let translated: String
            switch outgoing {
            case .plain(let text): translated = try await translator.translate(text)
            case .flaggedOnMac(let text): translated = try await translator.translateUncached(text)
            case .hidden(let masked):
                // A placeholder the engine dropped or repeated can't be put back: show the original then.
                translated = SensitiveTextMask.restore(try await translator.translateUncached(masked.text), from: masked) ?? text
            case .nothing: return nil
            }
            log.info("live translated in \(ContinuousClock.now - began), cancelled \(Task.isCancelled): \(translated)")
            return .init(text: translated, original: original)
        } catch {
            log.error("live translate failed after \(ContinuousClock.now - began), cancelled \(Task.isCancelled): \(error)")
            guard !Task.isCancelled, !(error is CancellationError) else { return nil }
            return .init(text: error.localizedDescription, original: original, isSecondary: true)
        }
    }

    /// Translates the beginning of a sentence. Nil when there is nothing to show yet; errors too, since
    /// the finished sentence is translated anyway and says what is wrong.
    private func draftTranslation(of text: String) async -> String? {
        let checks = translator.checksSensitiveText(), sendsOffMac = await translator.sendsOffMac()
        let text = checks && sendsOffMac ? Self.withoutLastNumbers(text) : text
        guard !text.isEmpty else { return nil }
        let translated: String?
        switch Self.outgoing(for: text, checksSensitiveText: checks, sendsOffMac: sendsOffMac) {
        case .plain(let text), .flaggedOnMac(let text): translated = try? await translator.translateUncached(text)
        case .hidden(let masked):
            translated = (try? await translator.translateUncached(masked.text)).flatMap { SensitiveTextMask.restore($0, from: masked) }
        case .nothing: translated = nil
        }
        return translated.flatMap(Self.withoutLastWords)
    }

    /// A number at the end may still go on: the first groups of a card number aren't recognized as one,
    /// so they are kept back until the words after them, or the end of the sentence, have come.
    static func withoutLastNumbers(_ text: String) -> String {
        let words = text.split(separator: " ")
        let count = words.lastIndex { !$0.contains(where: \.isNumber) }.map { $0 + 1 } ?? 0
        return words.prefix(count).joined(separator: " ")
    }

    /// The translation of an unfinished sentence without its last words. Nil when nothing is left.
    static func withoutLastWords(_ text: String) -> String? {
        let words = text.split(whereSeparator: \.isWhitespace)
        let end: String.Index
        if words.count > 1 {
            guard words.count > heldBackWords else { return nil }
            end = words[words.count - heldBackWords - 1].endIndex
        } else {
            // Written without spaces: the system's word tokenizer finds the words.
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = text
            let tokens = tokenizer.tokens(for: text.startIndex..<text.endIndex)
            guard tokens.count > heldBackWords else { return nil }
            end = tokens[tokens.count - heldBackWords - 1].upperBound
        }
        return String(text[..<end])
    }

    /// What goes to the engine for a new text.
    enum Outgoing: Equatable {
        /// The text as it is, the usual way.
        case plain(String)
        /// Flagged text for an engine on this Mac: as it is, but no cache and no fallback to Google.
        case flaggedOnMac(String)
        /// Flagged text for Google: the sensitive parts replaced by placeholders and put back in the
        /// answer ("Hide it and send", chosen without asking: nobody watches a prompt during a video).
        case hidden(MaskedText)
        /// Nothing but sensitive parts: nothing to send.
        case nothing
    }

    static func outgoing(for text: String, checksSensitiveText: Bool, sendsOffMac: Bool) -> Outgoing {
        guard checksSensitiveText else { return .plain(text) }
        let findings = SensitiveTextDetector.findings(in: text)
        guard !findings.isEmpty else { return .plain(text) }
        guard sendsOffMac else { return .flaggedOnMac(text) }
        let masked = SensitiveTextMask.hide(text, findings: findings)
        return masked.isOnlyPlaceholders ? .nothing : .hidden(masked)
    }
}

extension LiveTranslator {
    /// - Parameter preferences: The live settings, read for each text.
    init(service: TranslationService, preferences: @escaping @MainActor () -> TranslationPreferences,
         checksSensitiveText: @escaping @MainActor () -> Bool) {
        self.init(
            translate: { text in
                guard let prepared = TextPreprocessor.prepare(text) else { return "" }
                return try await service.translate(prepared, preferences: preferences(), dictionary: false).translation.text
            },
            translateUncached: { text in
                guard let prepared = TextPreprocessor.prepare(text) else { return "" }
                let live = preferences()
                return try await service.translateFlagged(prepared, engine: live.engine, preferences: live).translation.text
            },
            sendsOffMac: { preferences().engine == .google },
            checksSensitiveText: checksSensitiveText
        )
    }
}
