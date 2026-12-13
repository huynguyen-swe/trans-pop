import AppKit

/// One run of live translation (plan 10): the area's frame, the translation box, the capture
/// stream, and the loop that reads each frame, notices when the text changes and translates it.
/// Only the newest text counts: a translation still on its way when the text changes is cancelled.
@MainActor
final class LiveAreaSession {
    typealias Translate = @MainActor (String) async throws -> String

    private let frame: LiveAreaFrame
    private let box: LiveTranslationBox
    private let languages: [Locale.Language]?
    private let translate: Translate
    private let display: () -> LiveDisplay
    private let checksSensitiveText: () -> Bool
    private var stream: LiveAreaStream?
    private var tracker = LiveTextTracker()
    private var readLoop: Task<Void, Never>?
    private var translation: Task<Void, Never>?
    private var hasEnded = false
    private let log = AppLog(category: "live")

    /// Called once when the session ends: nil after `stop()`, the reason when it ended by itself
    /// (the display went away, Screen Recording was turned off).
    var onEnd: ((Error?) -> Void)?

    /// - Parameters:
    ///   - languages: What to read, from "Translate from" (`TextRecognizer.recognitionLanguages`).
    ///   - translate: Translates one text with the user's settings.
    ///   - display: The "Show" setting, read for each new text.
    ///   - checksSensitiveText: The Privacy setting, read for each new text.
    init(area: CGRect, languages: [Locale.Language]?, translate: @escaping Translate,
         display: @escaping () -> LiveDisplay, checksSensitiveText: @escaping () -> Bool) {
        frame = LiveAreaFrame(area: area)
        box = LiveTranslationBox(area: area)
        self.languages = languages
        self.translate = translate
        self.display = display
        self.checksSensitiveText = checksSensitiveText
    }

    var area: CGRect { frame.area }

    /// Shows the frame, then starts capturing. Throws when capturing can't start; nothing stays on screen then.
    func start() async throws {
        frame.onStop = { [weak self] in self?.stop() }
        frame.onAreaChanged = { [weak self] area in self?.areaChanged(to: area) }
        // The frame has to be on screen before the stream starts, so TransPop's windows are left out.
        await frame.show()
        let stream = LiveAreaStream()
        do {
            try await stream.start(area: frame.area, options: .init())
        } catch {
            frame.close()
            box.close()
            hasEnded = true
            throw error
        }
        self.stream = stream
        readLoop = Task { [weak self] in await self?.read(stream) }
    }

    func stop() {
        end(nil)
    }

    // MARK: - Reading

    private func read(_ stream: LiveAreaStream) async {
        // Vision's first use after a launch can take 12–30 s while it prepares its models.
        if await ModelWarmUp.shared.state != .ready {
            box.show("Preparing text recognition…", fontSize: 0, secondary: true, below: frame.windowNumber)
            await ModelWarmUp.shared.waitUntilDone()
            box.hide()
        }
        for await captured in stream.frames {
            let lines: [TextRecognizer.Line]
            do {
                lines = try await TextRecognizer.readLines(captured.pixelBuffer, languages: languages)
            } catch {
                log.error("live read failed: \(error)")
                continue
            }
            guard !hasEnded else { return }
            guard let change = tracker.observe(lines.map(\.text).joined(separator: "\n")) else { continue }
            switch change {
            case .clear:
                translation?.cancel()
                box.hide()
            case .show(let text):
                show(text, fontSize: Self.fontSize(for: lines, areaHeight: frame.area.height))
            }
        }
        // The frames end when the stream stops: by `stop()`, or by itself.
        if !hasEnded { end(stream.stopError ?? ScreenCaptureError.failed("The capture stopped.")) }
    }

    /// The translation's text size: the original's typical line height in points (the box keeps it
    /// within its limits).
    static func fontSize(for lines: [TextRecognizer.Line], areaHeight: CGFloat) -> CGFloat {
        let heights = lines.map(\.height).sorted()
        guard !heights.isEmpty else { return 0 }
        return heights[heights.count / 2] * areaHeight
    }

    private func show(_ text: String, fontSize: CGFloat) {
        translation?.cancel()
        // Text that looks like a password, key or card number is never sent; the original stays visible.
        guard !checksSensitiveText() || SensitiveTextDetector.findings(in: text).isEmpty else {
            log.info("live: sensitive text not translated")
            box.hide()
            return
        }
        let frameWindow = frame.windowNumber
        let original = display() == .translationAndOriginal ? text : nil
        translation = Task { [weak self, translate] in
            do {
                let translated = try await translate(text)
                guard !Task.isCancelled, let self, !self.hasEnded else { return }
                self.box.show(translated, original: original, fontSize: fontSize, below: frameWindow)
            } catch {
                guard !Task.isCancelled, let self, !self.hasEnded, !(error is CancellationError) else { return }
                self.box.show(error.localizedDescription, original: original, fontSize: fontSize, secondary: true, below: frameWindow)
            }
        }
    }

    private func areaChanged(to area: CGRect) {
        tracker.reset()
        Task { [weak self, stream] in
            do {
                try await stream?.update(area: area)
            } catch {
                self?.end(error)
            }
        }
    }

    private func end(_ error: Error?) {
        guard !hasEnded else { return }
        hasEnded = true
        readLoop?.cancel()
        translation?.cancel()
        let stream = self.stream
        Task { await stream?.stop() }
        frame.close()
        box.close()
        onEnd?(error)
    }
}
