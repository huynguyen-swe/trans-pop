#if DEBUG
import AVFAudio
import CoreMedia
import Foundation
import Speech

/// `--selftest-live-captions <locale>` (plan 12, M0): taps the sound the Mac plays, recognizes it on
/// the Mac and translates each final result, with no UI. Prints every volatile and final result with
/// its timing, each translation, the sound level once a second, then a summary.
///
/// Options: `--seconds N` (default 30), `--app <bundle id>` (one app, matched by Core Audio),
/// `--app-processes <bundle id prefix>` (the process objects whose bundle ID starts with it),
/// `--recognizer speech|dictation` (default: speech when it supports the locale), `--fast`
/// (`SpeechTranscriber`'s fast results), `--frequent` (`DictationTranscriber`'s frequent
/// finalization), `--no-translate`, `--list-processes` (prints Core Audio's processes and exits),
/// `--download` (only after the user agreed: downloads the language's model when it isn't on the Mac;
/// without it the run stops),
/// `--pid <pid>` (that process only, muted so nothing is heard: for a known test source such as
/// `afplay <file>`, without capturing anything else the Mac plays), `--io-frames N` (the tap's I/O
/// buffer in frames at its rate; default Core Audio's ~10 ms), `--detector low|medium|high` (adds
/// `SpeechDetector`, which lets the recognizer skip stretches without speech), `--split-after S`
/// (when the text being spoken has gone S seconds past the last final result, finalizes it through
/// the end of the audio it covers, so long speech without pauses still comes in pieces).
/// TransPop can't tap its own sound
/// (its I/O block never ran, M0), so the test source has to be another process.
/// Lines carry Unix times in seconds, so they can be matched with the test source's own log.
@MainActor
enum LiveCaptionsSelfTest {
    typealias Translate = @MainActor @Sendable (String) async throws -> (text: String, engine: String)

    static func run(locale requested: Locale, translate: Translate?) {
        if CommandLine.arguments.contains("--list-processes") {
            for process in SystemAudioTap.processes() {
                log("process \(process.object): pid \(process.pid) \(process.bundleID.isEmpty ? "-" : process.bundleID)\(process.playing ? " (playing)" : "")")
            }
            exit(0)
        }
        let seconds = argument("--seconds").flatMap(Double.init) ?? 30
        let source: SystemAudioTap.Source
        if let pid = argument("--pid").flatMap(Int32.init) {
            let objects = SystemAudioTap.processes().filter { $0.pid == pid }.map(\.object)
            log("process objects for pid \(pid): \(objects)")
            source = .processes(objects)
        } else if let id = argument("--app") {
            source = .apps(bundleIDs: [id])
        } else if let prefix = argument("--app-processes") {
            let objects = SystemAudioTap.processes().filter { $0.bundleID.hasPrefix(prefix) }.map(\.object)
            log("process objects for \(prefix): \(objects)")
            source = .processes(objects)
        } else {
            source = .allSound
        }

        Task {
            let state = State()
            do {
                try await run(locale: requested, source: source, seconds: seconds, translate: translate, state: state)
            } catch {
                log("failed: \(error)")
                exit(1)
            }
            exit(0)
        }
    }

    private static func run(locale requested: Locale, source: SystemAudioTap.Source, seconds: Double,
                            translate: Translate?, state: State) async throws {
        let usage = Usage()
        let speechLocale = await SpeechTranscriber.supportedLocale(equivalentTo: requested)
        let dictationLocale = await DictationTranscriber.supportedLocale(equivalentTo: requested)
        let choice = argument("--recognizer") ?? (speechLocale != nil ? "speech" : "dictation")
        let module: any SpeechModule
        let results: AsyncThrowingStream<RecognizedText, Error>
        switch choice {
        case "speech":
            guard let locale = speechLocale else { throw Failure("SpeechTranscriber doesn't support \(requested.identifier)") }
            var reporting: Set<SpeechTranscriber.ReportingOption> = [.volatileResults]
            if CommandLine.arguments.contains("--fast") { reporting.insert(.fastResults) }
            let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: reporting,
                                                attributeOptions: [.audioTimeRange])
            module = transcriber
            results = stream(transcriber.results) { RecognizedText(text: String($0.text.characters), isFinal: $0.isFinal, range: $0.range, wordEnds: wordEnds($0.text)) }
            log("recognizer SpeechTranscriber \(locale.identifier), reporting \(reporting.map { "\($0)" }.sorted())")
        default:
            guard let locale = dictationLocale else { throw Failure("DictationTranscriber doesn't support \(requested.identifier)") }
            var reporting: Set<DictationTranscriber.ReportingOption> = [.volatileResults]
            if CommandLine.arguments.contains("--frequent") { reporting.insert(.frequentFinalization) }
            let transcriber = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
                                                   reportingOptions: reporting, attributeOptions: [.audioTimeRange])
            module = transcriber
            results = stream(transcriber.results) { RecognizedText(text: String($0.text.characters), isFinal: $0.isFinal, range: $0.range, wordEnds: wordEnds($0.text)) }
            log("recognizer DictationTranscriber \(locale.identifier), reporting \(reporting.map { "\($0)" }.sorted())")
        }

        // The language's model. Never downloaded without asking (decided 2026-12-17): the self-test
        // stops unless `--download` says the user agreed to this download.
        let status = await AssetInventory.status(forModules: [module])
        log("assets \(status)")
        if status != .installed, let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            guard CommandLine.arguments.contains("--download") else {
                throw Failure("the model for \(requested.identifier) isn't on this Mac (\(status)); nothing was downloaded. "
                              + "Ask the user, then pass --download.")
            }
            let started = ContinuousClock.now
            let progress = request.progress
            let reporter = Task {
                while !Task.isCancelled {
                    log(String(format: "download %.0f%% (%lld of %lld bytes)", progress.fractionCompleted * 100,
                               progress.completedUnitCount, progress.totalUnitCount))
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            try await request.downloadAndInstall()
            reporter.cancel()
            log("download done in \(ms(ContinuousClock.now - started)), \(progress.totalUnitCount) units")
        }

        var modules: [any SpeechModule] = [module]
        if let level = argument("--detector") {
            let sensitivity: SpeechDetector.SensitivityLevel = level == "low" ? .low : level == "high" ? .high : .medium
            let detector = SpeechDetector(detectionOptions: .init(sensitivityLevel: sensitivity), reportResults: true)
            modules.append(detector)
            log("speech detector \(sensitivity)")
            Task {
                var lastSpeech: Bool?
                do {
                    for try await result in detector.results where result.speechDetected != lastSpeech {
                        lastSpeech = result.speechDetected
                        log(String(format: "detector: %@ from %.2f s", result.speechDetected ? "speech" : "no speech", result.range.start.seconds))
                    }
                } catch {
                    log("detector failed: \(error)")
                }
            }
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else {
            throw Failure("no audio format for the recognizer")
        }
        log("analyzer format \(format)")
        let analyzer = SpeechAnalyzer(modules: modules)
        let prepareStart = ContinuousClock.now
        try await analyzer.prepareToAnalyze(in: format)
        log("prepared in \(ms(ContinuousClock.now - prepareStart)); footprint \(MemoryRelief.footprint() / 1_048_576) MB")

        let (inputs, builder) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: inputs)

        let tap = SystemAudioTap()
        let level = state.level
        let muted = argument("--pid") != nil
        let ioFrames = argument("--io-frames").flatMap(UInt32.init)
        try tap.start(source: source, muted: muted, ioBufferFrames: ioFrames, outputFormat: format) { buffer in
            level.add(buffer)
            builder.yield(AnalyzerInput(buffer: buffer))
        }
        log("tap started (\(source)); I/O buffer \(tap.ioBufferFrameSize) frames; tap UID \(tap.tapUID); tap format \(tap.tapFormat.map { "\($0)" } ?? "-")")
        let meter = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                let (frames, peak, firstBuffer) = level.takeSecond()
                if state.firstBufferWall == nil, let firstBuffer { state.firstBufferWall = firstBuffer }
                log(String(format: "level: %d frames, peak %.3f%@", frames, peak, peak < 0.0005 ? " (silent)" : ""))
            }
        }

        var translation: Task<Void, Never>?
        let splitAfter = argument("--split-after").flatMap(Double.init)
        let splitBack = argument("--split-back").flatMap(Double.init) ?? 0
        var lastFinalEnd = 0.0
        var splitPending = false
        let reader = Task {
            do {
                for try await result in results {
                    let wall = Date().timeIntervalSince1970
                    let audioEnd = result.range.end.seconds
                    let lag = state.firstBufferWall.map { wall - ($0 + audioEnd) }
                    let lagText = lag.map { String(format: "%.2f s after the audio", $0) } ?? "-"
                    let rangeText = String(format: "audio %.2f–%.2f s", result.range.start.seconds, audioEnd)
                    if result.isFinal {
                        lastFinalEnd = max(lastFinalEnd, audioEnd)
                        splitPending = false
                        state.finalLags.append(lag ?? 0)
                        log("FINAL (\(rangeText), \(lagText), \(result.wordEnds.count) timed words): \(result.text)")
                        guard let translate, !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                        let previous = translation
                        let text = result.text
                        translation = Task {
                            await previous?.value  // in order
                            let started = ContinuousClock.now
                            do {
                                let outcome = try await translate(text)
                                let time = ContinuousClock.now - started
                                state.translateTimes.append(time)
                                log("translated in \(ms(time)) [\(outcome.engine)]: \(outcome.text)")
                            } catch {
                                state.failures += 1
                                log("translate failed: \(error)")
                            }
                        }
                    } else {
                        state.volatileCount += 1
                        if state.firstVolatileWall == nil { state.firstVolatileWall = wall }
                        log("volatile (\(rangeText), \(lagText), \(result.wordEnds.count) timed words): \(result.text)")
                        // Long speech without pauses: finalize at the end of the second-to-last word
                        // (the last one can still change), so the sentence comes in pieces.
                        // Volatile results carry one time range for the whole text (finals carry one per
                        // word, M0 2026-12-19), so without word times the cut is the end of the audio
                        // the text covers.
                        if let splitAfter, !splitPending, audioEnd - lastFinalEnd > splitAfter {
                            let cut = result.wordEnds.count >= 2 && result.wordEnds[result.wordEnds.count - 2].seconds > lastFinalEnd
                                ? result.wordEnds[result.wordEnds.count - 2]
                                : CMTimeSubtract(result.range.end, CMTime(seconds: splitBack, preferredTimescale: 600))
                            splitPending = true
                            state.splits += 1
                            log(String(format: "split: finalizing through %.2f s", cut.seconds))
                            Task {
                                do { try await analyzer.finalize(through: cut) } catch { log("split failed: \(error)") }
                            }
                        }
                    }
                }
            } catch {
                state.failures += 1
                log("results failed: \(error)")
            }
        }

        try await Task.sleep(for: .seconds(seconds))
        let beforeStop = MemoryRelief.footprint()
        tap.stop()
        builder.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        await reader.value
        await translation?.value
        meter.cancel()
        log("tap: \(tap.counters.summary)")
        let cpu = usage.cpuPercent()
        log("""
            summary: \(Int(seconds)) s, volatile \(state.volatileCount), final \(state.finalLags.count) \
            (lag after the audio \(stats(state.finalLags))), translated \(state.translateTimes.count) (\(stats(state.translateTimes))), \
            failures \(state.failures), splits \(state.splits); TransPop CPU \(String(format: "%.1f", cpu))% of one core, \
            footprint \(beforeStop / 1_048_576) MB before stopping
            """)
    }

    /// `--selftest-speech-assets [--release [codes]]`: the languages whose speech models TransPop holds
    /// (`AssetInventory.reservedLocales`); `--release` lets go of all of them (or of the listed codes,
    /// such as `vi_VN,ja_JP`), so macOS can remove
    /// models nothing else uses (it decides when).
    static func assets() {
        Task {
            let reserved = await AssetInventory.reservedLocales
            log("reserved (\(reserved.count) of at most \(AssetInventory.maximumReservedLocales)): \(reserved.map(\.identifier).sorted())")
            for locale in [Locale(identifier: "en_US"), Locale(identifier: "vi_VN"), Locale(identifier: "ja_JP")] {
                let modules: [any SpeechModule] = [DictationTranscriber(locale: locale, preset: .progressiveLongDictation)]
                    + (await SpeechTranscriber.supportedLocale(equivalentTo: locale) != nil ? [SpeechTranscriber(locale: locale, preset: .progressiveTranscription)] : [])
                for module in modules {
                    log("\(locale.identifier) \(type(of: module)): \(await AssetInventory.status(forModules: [module]))")
                }
            }
            if CommandLine.arguments.contains("--release") {
                // `--release` alone: all of them; followed by codes ("vi_VN,ja_JP"): only those.
                let named = argument("--release").map { Set($0.split(separator: ",").map(String.init)) }
                for locale in reserved where named?.contains(locale.identifier) ?? true {
                    log("release \(locale.identifier): \(await AssetInventory.release(reservedLocale: locale))")
                }
                log("reserved now: \(await AssetInventory.reservedLocales.map(\.identifier).sorted())")
            }
            exit(0)
        }
    }

    // MARK: - Pieces

    private struct RecognizedText: Sendable {
        let text: String
        let isFinal: Bool
        let range: CMTimeRange
        /// Where each word ends in the audio (from the `audioTimeRange` attribute).
        let wordEnds: [CMTime]
    }

    nonisolated private static func wordEnds(_ text: AttributedString) -> [CMTime] {
        text.runs[\.audioTimeRange].compactMap { range, _ in range?.end }
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    @MainActor
    private final class State {
        let level = LevelMeter()
        var firstBufferWall: Double?
        var firstVolatileWall: Double?
        var volatileCount = 0
        var finalLags: [Double] = []
        var translateTimes: [Duration] = []
        var failures = 0
        var splits = 0
    }

    /// Frames and peak level of the tapped sound, collected on the tap's queue.
    nonisolated final class LevelMeter: @unchecked Sendable {
        private let lock = NSLock()
        private var frames = 0
        private var peak: Float = 0
        private var firstBuffer: Double?

        func add(_ buffer: AVAudioPCMBuffer) {
            var bufferPeak: Float = 0
            if let channels = buffer.floatChannelData {
                for channel in 0..<Int(buffer.format.channelCount) {
                    for frame in 0..<Int(buffer.frameLength) { bufferPeak = max(bufferPeak, abs(channels[channel][frame])) }
                }
            } else if let channels = buffer.int16ChannelData {
                for channel in 0..<Int(buffer.format.channelCount) {
                    for frame in 0..<Int(buffer.frameLength) { bufferPeak = max(bufferPeak, abs(Float(channels[channel][frame]) / 32768)) }
                }
            }
            let now = Date().timeIntervalSince1970
            lock.withLock {
                if firstBuffer == nil { firstBuffer = now - Double(buffer.frameLength) / buffer.format.sampleRate }
                frames += Int(buffer.frameLength)
                peak = max(peak, bufferPeak)
            }
        }

        func takeSecond() -> (frames: Int, peak: Float, firstBuffer: Double?) {
            lock.withLock {
                defer { frames = 0; peak = 0 }
                return (frames, peak, firstBuffer)
            }
        }
    }

    /// TransPop's own CPU time over the run (the recognizer may also work in a system process).
    private final class Usage {
        private let start = Date()
        private let startCPU = Usage.cpuSeconds()

        func cpuPercent() -> Double {
            (Usage.cpuSeconds() - startCPU) / Date().timeIntervalSince(start) * 100
        }

        private static func cpuSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
                + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        }
    }

    private static func stream<S: AsyncSequence & Sendable>(_ sequence: S, _ transform: @escaping @Sendable (S.Element) -> RecognizedText)
        -> AsyncThrowingStream<RecognizedText, Error> where S.Element: Sendable {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await element in sequence { continuation.yield(transform(element)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func argument(_ name: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: name), CommandLine.arguments.indices.contains(index + 1) else { return nil }
        return CommandLine.arguments[index + 1]
    }

    nonisolated private static func log(_ message: String) {
        AppLog.print(String(format: "[captions] %.3f ", Date().timeIntervalSince1970) + message)
    }

    private static func ms(_ duration: Duration) -> String {
        "\(Int((Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000).rounded())) ms"
    }

    private static func stats(_ times: [Duration]) -> String {
        stats(times.map { Double($0.components.seconds) + Double($0.components.attoseconds) / 1e18 })
    }

    private static func stats(_ values: [Double]) -> String {
        guard !values.isEmpty else { return "-" }
        let sorted = values.sorted()
        let average = sorted.reduce(0, +) / Double(sorted.count)
        return String(format: "avg %.2f s, p50 %.2f s, max %.2f s", average, sorted[sorted.count / 2], sorted.last!)
    }
}
#endif
