#if DEBUG
import AVFoundation
import CoreVideo

/// `--selftest-live-video <file>` (plan 14, M0): reads a recording of subtitles as live translation
/// would read them from the screen, offline and faster than it plays, and prints what plan 10's
/// tracker and the rolling text each report, frame by frame, then a summary.
///
/// The file is read once; then the rule for cutting captions without punctuation, and others near it, run on the same
/// reads, with the punctuation taken out of them.
///
/// Options: `--fps N` (3), `--from <code>`, `--translate` (each sentence with the saved live engine, of
/// the text as read and of each rule), `--reads` (only what was read in each frame), `--phases N`
/// (reads N times as many frames, then runs N times, each starting one frame later: which moments
/// are read must not change the result; prints one summary each), `--follow` (instead: gives the reads to
/// `LiveTextFollower` at the video's own speed, translates with the saved live engine, and prints the
/// lines of the box each time they change, then how calm they were; `--width N` (620) and `--original`
/// (as with "Translation and original")).
@MainActor
enum LiveVideoSelfTest {
    struct Frame {
        var time: Double
        var lines: [String]
    }

    static func run(file: URL, service: TranslationService, preferences savedPreferences: TranslationPreferences) {
        let fps = argument("--fps").flatMap(Double.init) ?? Double(LiveAreaStream.Options().framesPerSecond)
        let phases = max(1, argument("--phases").flatMap(Int.init) ?? 1)
        var preferences = savedPreferences
        if let code = argument("--from"), let language = Language(code: code) { preferences.source = .language(language) }
        let languages = try? TextRecognizer.recognitionLanguages(for: preferences, supported: TextRecognizer.supportedLanguages)

        Task {
            await ModelWarmUp.shared.waitUntilDone()
            let all: [Frame]
            do {
                let started = ContinuousClock.now
                all = try await read(file, fps: fps * Double(phases), languages: languages)
                print("read \(all.count) frames in \(ContinuousClock.now - started); \(fps) a second are used")
            } catch {
                print("failed: \(error)")
                exit(1)
            }
            if CommandLine.arguments.contains("--reads") {
                for frame in all { print(stamp(frame.time) + frame.lines.joined(separator: " | ")) }
                exit(0)
            }
            if CommandLine.arguments.contains("--follow") {
                await follow(all, service: service, preferences: preferences)
                exit(0)
            }
            for phase in 0..<phases {
                let frames = stride(from: phase, to: all.count, by: phases).map { all[$0] }
                await run(frames, prints: phases == 1, service: service, preferences: preferences)
            }
            exit(0)
        }
    }

    private static func run(_ frames: [Frame], prints: Bool,
                            service: TranslationService, preferences: TranslationPreferences) async {
        let translates = CommandLine.arguments.contains("--translate")
        let changes = trackerChanges(frames)
        if prints { print("\n== Plan 10's tracker\n" + changes.joined(separator: "\n")) }
        print("\n[plan 10's tracker] \(changes.count) changes")

        let sentences = report("as read", frames, cuts: .init(), prints: true)
        if translates { await translate(sentences, service: service, preferences: preferences) }

        let plain = frames.map { Frame(time: $0.time, lines: $0.lines.map(withoutPunctuation)) }
        var rules: [(String, RollingText.Cuts)] = []
        rules.append(("a 1 s pause or 16 words (used)", .init()))
        rules.append(("a 0.7 s pause or 16 words", .init(pause: 0.6)))
        rules.append(("a 1.3 s pause or 16 words", .init(pause: 1.3)))
        rules.append(("a 1 s pause or 12 words", .init(maxWords: 12)))
        rules.append(("a 1 s pause", .init(maxWords: nil)))
        rules.append(("16 words", .init(pause: nil)))
        for (name, cuts) in rules {
            let sentences = report("no punctuation, " + name, plain, cuts: cuts, prints: prints)
            if translates { await translate(sentences, service: service, preferences: preferences) }
        }
    }

    /// What the box shows while the video plays, in real time.
    private static func follow(_ frames: [Frame], service: TranslationService, preferences: TranslationPreferences) async {
        let width = argument("--width").flatMap(Double.init) ?? 620
        let showsOriginal = CommandLine.arguments.contains("--original")
        let box = LiveTranslationBox(area: CGRect(x: 100, y: 400, width: width, height: 120))
        let follower = LiveTextFollower(
            translator: LiveTranslator(service: service, preferences: { preferences }, checksSensitiveText: { true }),
            display: { showsOriginal ? .translationAndOriginal : .translationOnly })
        // The first translation loads the engine; it isn't what is measured.
        _ = try? await service.translate("Hello there.", preferences: preferences, dictionary: false)

        let start = ContinuousClock.now
        var last: [String] = [], changes = 0, shownWords = 0, keptWords = 0
        var firstSeen: [String: Double] = [:], stays: [Double] = []
        follower.onChange = { content, _ in
            let time = (ContinuousClock.now - start) / .seconds(1)
            let lines = content.isRolling ? box.visibleLines(of: content, fontSize: 24) : content.entries.map(\.text)
            guard lines != last else { return }
            changes += 1
            // A word stays in place when its line, or the same line one or more rows up, still begins the same.
            let old = last.map { $0.split(separator: " ") }, new = lines.map { $0.split(separator: " ") }
            let moved = (0...max(0, old.count)).max { a, b in same(old, new, up: a) < same(old, new, up: b) } ?? 0
            shownWords += old.dropFirst(moved).reduce(0) { $0 + $1.count }
            keptWords += same(old, new, up: moved)
            for line in lines where firstSeen[line] == nil { firstSeen[line] = time }
            // The lines that scrolled away, not those of an unfinished translation that changed.
            stays += last.prefix(moved).compactMap { firstSeen[$0] }.map { time - $0 }
            last = lines
            print(stamp(time) + (lines.isEmpty ? "(hidden)" : lines.joined(separator: "\n       ")))
        }
        for frame in frames {
            try? await Task.sleep(until: start + .seconds(frame.time), clock: .continuous)
            follower.observe(frame.lines.map { TextRecognizer.Line(text: $0, height: 0.25) }, areaHeight: 100, at: .now)
        }
        await follower.waitUntilDone()
        print("[follow] \(changes) changes; \(shownWords == 0 ? 100 : keptWords * 100 / shownWords)% of the words shown stayed in place at each change"
            + "; lines that scrolled away had been there \(stays.sorted().first.map { String(format: "%.1f", $0) } ?? "-") s at least")
        follower.stop()
    }

    /// How many words of the old lines are still where they were, or `up` rows higher.
    private static func same(_ old: [[Substring]], _ new: [[Substring]], up: Int) -> Int {
        zip(old.dropFirst(up), new).reduce(0) { $0 + zip($1.0, $1.1).prefix { $0.0 == $0.1 }.count }
    }

    private static func translate(_ sentences: [String], service: TranslationService, preferences: TranslationPreferences) async {
        for sentence in sentences {
            guard let prepared = TextPreprocessor.prepare(sentence) else { continue }
            let started = ContinuousClock.now
            do {
                let outcome = try await service.translate(prepared, preferences: preferences, dictionary: false)
                print("   \(sentence)\n   → \(outcome.translation.text) [\(outcome.engine), \(ContinuousClock.now - started)]")
            } catch {
                print("   \(sentence)\n   failed: \(error)")
            }
        }
    }

    // MARK: - Reading the file

    private static func read(_ file: URL, fps: Double, languages: [Locale.Language]?) async throws -> [Frame] {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }

        var frames: [Frame] = []
        // A screen recording has no frame while nothing changes: the last one is still on screen then,
        // and its text is taken again without reading it again.
        while let sample = output.copyNextSampleBuffer() {
            let time = sample.presentationTimeStamp.seconds
            guard time.isFinite, let buffer = sample.imageBuffer else { continue }
            while let last = frames.last, Double(frames.count + 1) / fps <= time {
                frames.append(Frame(time: Double(frames.count) / fps, lines: last.lines))
            }
            guard time >= Double(frames.count) / fps else { continue }
            nonisolated(unsafe) let pixels = buffer
            let lines = try await TextRecognizer.readLines(pixels, languages: languages).map(\.text)
            frames.append(Frame(time: Double(frames.count) / fps, lines: lines))
        }
        if let error = reader.error { throw error }
        return frames
    }

    // MARK: - Reports

    private static func trackerChanges(_ frames: [Frame]) -> [String] {
        var tracker = LiveTextTracker()
        return frames.compactMap { frame in
            switch tracker.observe(frame.lines.joined(separator: "\n")) {
            case .show(let text): stamp(frame.time) + text
            case .clear: stamp(frame.time) + "(clear)"
            case nil: nil
            }
        }
    }

    /// Runs the rolling text over the frames; returns what would be translated.
    private static func report(_ name: String, _ frames: [Frame], cuts: RollingText.Cuts, prints: Bool) -> [String] {
        var rolling = RollingText(cuts: cuts)
        if prints { print("\n== \(name)") }
        var texts: [String] = []
        var waits: [Double] = []
        var lengths: [Int] = []
        var work = Duration.zero
        for frame in frames {
            let began = ContinuousClock.now
            let events = rolling.observe(frame.lines, at: frame.time)
            work += ContinuousClock.now - began
            for event in events {
                switch event {
                case .text(let text):
                    texts.append(text)
                    if prints { print(stamp(frame.time) + "text: \(text)") }
                case .sentence(let sentence):
                    texts.append(sentence.text)
                    let wait = frame.time - sentence.lastWord
                    waits.append(wait)
                    lengths.append(sentence.text.split(separator: " ").count)
                    if prints {
                        print(stamp(frame.time) + String(format: "sentence (%.1f s long, reported %.1f s after its last word): ",
                                                         sentence.lastWord - sentence.firstWord, wait) + sentence.text)
                    }
                case .clear:
                    if prints { print(stamp(frame.time) + "(clear)") }
                }
            }
        }
        let average = waits.isEmpty ? 0 : waits.reduce(0, +) / Double(waits.count)
        print("[\(name)] \(texts.count) to translate; \(waits.count) sentences of \(lengths.min() ?? 0)–\(lengths.max() ?? 0) words, "
            + String(format: "reported %.1f s after the last word on average, %.1f s at most; largest accepted difference %.0f%%",
                     average, waits.max() ?? 0, rolling.largestDifference * 100)
            + "; \(work / max(1, frames.count)) a frame"
            + "; unfinished: \(rolling.unfinished)")
        return texts
    }

    /// As captions without punctuation: lowercase words, apostrophes and hyphens inside them kept.
    static func withoutPunctuation(_ line: String) -> String {
        line.lowercased().split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func argument(_ name: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: name), CommandLine.arguments.indices.contains(index + 1) else { return nil }
        return CommandLine.arguments[index + 1]
    }

    private static func stamp(_ time: Double) -> String { String(format: "%6.2f ", time) }

    private static func print(_ message: String) { AppLog.print(message) }
}
#endif
