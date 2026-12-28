#if DEBUG
import AppKit
import CoreVideo
import Vision

/// `--selftest-live-area x,y,w,h` (plan 10, M0): runs live capture, reading and translation on that
/// area (AppKit coordinates) with no UI and prints each change with its timings, then a summary.
///
/// Options: `--seconds N` (default 30), `--fps N` (3), `--scale 1|2` (default: the display's),
/// `--reader documents|accurate|fast` (documents), `--from <code>`, `--no-ocr` (capture only),
/// `--no-translate`, `--overlay` (shows a TransPop window with its own text over the area after
/// one second: that text must never be read).
/// Lines carry Unix times in seconds, so they can be matched with a test source's own log.
@MainActor
enum LiveAreaSelfTest {
    enum Reader: String {
        case documents, accurate, fast
    }

    static let overlayMarker = "OVERLAY TEXT MUST NOT BE READ"

    static func run(area: CGRect, service: TranslationService, preferences savedPreferences: TranslationPreferences) {
        let seconds = argument("--seconds").flatMap(Double.init) ?? 30
        var options = LiveAreaStream.Options()
        options.framesPerSecond = argument("--fps").flatMap(Int.init) ?? options.framesPerSecond
        options.pixelScale = argument("--scale").flatMap(Double.init).map { CGFloat($0) }
        let reader = argument("--reader").flatMap(Reader.init) ?? .documents
        let reads = !CommandLine.arguments.contains("--no-ocr")
        let translates = !CommandLine.arguments.contains("--no-translate")
        var preferences = savedPreferences
        if let code = argument("--from"), let language = Language(code: code) { preferences.source = .language(language) }
        let languages = try? TextRecognizer.recognitionLanguages(for: preferences, supported: TextRecognizer.supportedLanguages)

        Task {
            let warmUpStart = ContinuousClock.now
            await ModelWarmUp.shared.waitUntilDone()
            log("warm-up \(ms(ContinuousClock.now - warmUpStart)); area \(Int(area.width))×\(Int(area.height)) pt, \(options.framesPerSecond) fps, scale \(options.pixelScale.map { "\($0)" } ?? "display"), reader \(reader.rawValue), ocr \(reads), translate \(translates), from \(preferences.source.googleCode)")

            // An outline around the area, as M1's area frame: TransPop needs a window on screen
            // before the stream starts (see LiveAreaStream.start).
            let frame = showFrame(around: area)
            let shown = ContinuousClock.now
            await frame.waitUntilVisible()
            log("frame visible after \(ms(ContinuousClock.now - shown))")
            let stream = LiveAreaStream()
            do {
                try await stream.start(area: area, options: options)
            } catch {
                log("start failed: \(error)")
                exit(1)
            }
            var overlay: NSPanel?
            if CommandLine.arguments.contains("--overlay") {
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    overlay = showOverlay(over: area)
                    log("overlay shown")
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                await stream.stop()
            }

            var tracker = LiveTextTracker()
            var readTimes: [Duration] = []
            var translateTimes: [Duration] = []
            var overlayReads = 0
            var failures = 0
            var pixelSize = ""
            var translation: Task<Void, Never>?
            for await frame in stream.frames {
                if pixelSize.isEmpty {
                    pixelSize = "\(CVPixelBufferGetWidth(frame.pixelBuffer))×\(CVPixelBufferGetHeight(frame.pixelBuffer)) px"
                }
                guard reads else { continue }
                let started = ContinuousClock.now
                let text: String
                do {
                    text = try await read(frame.pixelBuffer, reader: reader, languages: languages)
                } catch {
                    failures += 1
                    log("read failed: \(error)")
                    continue
                }
                let readTime = ContinuousClock.now - started
                readTimes.append(readTime)
                if text.contains("OVERLAY") || text.contains("MUST NOT") {
                    overlayReads += 1
                    log("OVERLAY READ: \(text)")
                }
                guard let change = tracker.observe(text) else { continue }
                switch change {
                case .clear:
                    translation?.cancel()
                    log("clear")
                case .show(let shown):
                    let waited = ContinuousClock.now - frame.received
                    log("show (read \(ms(readTime)), \(ms(waited)) after capture): \(shown)")
                    translation?.cancel()
                    guard translates, let prepared = TextPreprocessor.prepare(shown) else { continue }
                    translation = Task {
                        let started = ContinuousClock.now
                        do {
                            let outcome = try await service.translate(prepared, preferences: preferences, dictionary: false)
                            guard !Task.isCancelled else { return log("dropped late translation of: \(shown)") }
                            let time = ContinuousClock.now - started
                            translateTimes.append(time)
                            log("translated in \(ms(time)) [\(outcome.engine)]: \(outcome.translation.text)")
                        } catch {
                            guard !Task.isCancelled else { return }
                            failures += 1
                            log("translate failed: \(error)")
                        }
                    }
                }
            }
            overlay?.close()
            frame.close()
            log("""
                summary: \(pixelSize); frames delivered \(stream.deliveredFrames), unchanged (skipped) \(stream.unchangedFrames), \
                read \(readTimes.count) (\(stats(readTimes))), translated \(translateTimes.count) (\(stats(translateTimes))), \
                overlay reads \(overlayReads), failures \(failures)
                """)
            exit(0)
        }
    }

    /// The text in a frame, lines in reading order joined with line breaks.
    nonisolated static func read(_ buffer: sending CVPixelBuffer, reader: Reader, languages: [Locale.Language]?) async throws -> String {
        switch reader {
        case .documents:
            var request = RecognizeDocumentsRequest()
            request.textRecognitionOptions.useLanguageCorrection = true
            if let languages {
                request.textRecognitionOptions.recognitionLanguages = languages
                request.textRecognitionOptions.automaticallyDetectLanguage = false
            } else {
                request.textRecognitionOptions.automaticallyDetectLanguage = true
            }
            return try await request.perform(on: buffer)
                .map { $0.document.text.transcript }
                .joined(separator: "\n")
        case .accurate, .fast:
            var request = RecognizeTextRequest()
            request.recognitionLevel = reader == .accurate ? .accurate : .fast
            request.usesLanguageCorrection = true
            if let languages {
                request.recognitionLanguages = languages
            } else {
                request.automaticallyDetectsLanguage = true
            }
            return try await request.perform(on: buffer)
                .sorted { $0.boundingBox.origin.y > $1.boundingBox.origin.y }
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "\n")
        }
    }

    private static func showFrame(around area: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: area.insetBy(dx: -4, dy: -4), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        let outline = NSView(frame: NSRect(origin: .zero, size: panel.frame.size))
        outline.wantsLayer = true
        outline.layer?.borderColor = NSColor.black.cgColor
        outline.layer?.borderWidth = 3
        panel.contentView = outline
        panel.orderFrontRegardless()
        return panel
    }

    private static func showOverlay(over area: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.backgroundColor = .black
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let label = NSTextField(labelWithString: overlayMarker)
        label.font = .boldSystemFont(ofSize: min(36, area.height * 0.4))
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 0, y: (area.height - label.intrinsicContentSize.height) / 2,
                             width: area.width, height: label.intrinsicContentSize.height)
        panel.contentView?.addSubview(label)
        panel.orderFrontRegardless()
        return panel
    }

    private static func argument(_ name: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: name), CommandLine.arguments.indices.contains(index + 1) else { return nil }
        return CommandLine.arguments[index + 1]
    }

    private static func log(_ message: String) {
        AppLog.print(String(format: "[live] %.3f ", Date().timeIntervalSince1970) + message)
    }

    private static func ms(_ duration: Duration) -> String {
        "\(Int((Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000).rounded())) ms"
    }

    private static func stats(_ times: [Duration]) -> String {
        guard !times.isEmpty else { return "-" }
        let sorted = times.sorted()
        let total = sorted.reduce(Duration.zero, +)
        return "avg \(ms(total / sorted.count)), p50 \(ms(sorted[sorted.count / 2])), p95 \(ms(sorted[min(sorted.count - 1, sorted.count * 95 / 100)])), max \(ms(sorted.last!))"
    }
}
#endif
