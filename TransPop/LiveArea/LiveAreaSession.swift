import AppKit

/// One run of live translation (plan 10): the area's frame, the translation box, the capture
/// stream, and the loop that reads each frame, notices when the text changes and translates it.
/// Only the newest text counts: a translation still on its way when the text changes is cancelled.
/// How live translation translates, with the user's settings (given by the app).
struct LiveTranslator {
    /// The usual path: the live engine, its fallback, the cache.
    var translate: @MainActor (String) async throws -> String
    /// Text the sensitive text check flagged: the live engine alone, no cache
    /// (`TranslationService.translateFlagged`).
    var translateFlagged: @MainActor (String) async throws -> String
    /// Whether that engine sends text off the Mac (Google). Apple doesn't, so its text needs no hiding.
    var sendsOffMac: @MainActor () async -> Bool
    /// Settings → Privacy → Check for sensitive text before sending.
    var checksSensitiveText: @MainActor () -> Bool
}

@MainActor
final class LiveAreaSession {

    private let frame: LiveAreaFrame
    private let box: LiveTranslationBox
    private let languages: [Locale.Language]?
    private let translator: LiveTranslator
    private let display: () -> LiveDisplay
    private let darkensArea: () -> Bool
    /// The dark fill over the area (Darken the area), while that setting is on.
    private var fill: LiveAreaFill?
    /// Whether the pointer is over the area or its frame, which clears the fill.
    private var pointerIsNear = false
    /// Watches the pointer while it is near and over other apps' windows (the video under the cleared
    /// fill), to notice when it leaves. Only installed while near.
    private var pointerMonitor: Any?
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
    ///   - translator: Translates one text with the user's settings.
    ///   - display: The "Show" setting, read for each new text.
    ///   - darkensArea: The "Darken the area" setting, read at the start and for each new text.
    init(area: CGRect, languages: [Locale.Language]?, translator: LiveTranslator,
         display: @escaping () -> LiveDisplay, darkensArea: @escaping () -> Bool) {
        frame = LiveAreaFrame(area: area)
        box = LiveTranslationBox(area: area)
        self.languages = languages
        self.translator = translator
        self.display = display
        self.darkensArea = darkensArea
    }

    var area: CGRect { frame.area }

    /// Shows the frame, then starts capturing. Throws when capturing can't start; nothing stays on screen then.
    func start() async throws {
        frame.onStop = { [weak self] in self?.stop() }
        frame.onAreaChanged = { [weak self] area in self?.areaChanged(to: area) }
        frame.onAreaMoving = { [weak self] area in self?.fill?.setArea(area) }
        frame.onPointerMoved = { [weak self] point in self?.pointerMoved(to: point) }
        box.onPointerMoved = { [weak self] point in self?.pointerMoved(to: point) }
        // The frame has to be on screen before the stream starts, so TransPop's windows are left out.
        await frame.show()
        updateFill()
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
            let read = lines.map(\.text).joined(separator: "\n")
            log.info("live read: \(read.replacingOccurrences(of: "\n", with: " | "))")
            guard let change = tracker.observe(read) else { continue }
            log.info("live change: \(change)")
            updateFill()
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

    private func show(_ text: String, fontSize: CGFloat) {
        translation?.cancel()
        let frameWindow = frame.windowNumber
        let original = display() == .translationAndOriginal ? text : nil
        let checks = translator.checksSensitiveText()
        let log = self.log
        translation = Task { [weak self, translator] in
            let started = ContinuousClock.now
            let outgoing = Self.outgoing(for: text, checksSensitiveText: checks, sendsOffMac: await translator.sendsOffMac())
            guard outgoing != .nothing else {
                if !Task.isCancelled { self?.box.hide() }
                return
            }
            do {
                let translated: String
                switch outgoing {
                case .plain(let text): translated = try await translator.translate(text)
                case .flaggedOnMac(let text): translated = try await translator.translateFlagged(text)
                case .hidden(let masked):
                    // A placeholder the engine dropped or repeated can't be put back: show the original then.
                    translated = SensitiveTextMask.restore(try await translator.translateFlagged(masked.text), from: masked) ?? text
                case .nothing: return
                }
                log.info("live translated in \(ContinuousClock.now - started), cancelled \(Task.isCancelled): \(translated)")
                guard !Task.isCancelled, let self, !self.hasEnded else { return }
                self.box.show(translated, original: original, fontSize: fontSize, below: frameWindow)
            } catch {
                log.error("live translate failed after \(ContinuousClock.now - started), cancelled \(Task.isCancelled): \(error)")
                guard !Task.isCancelled, let self, !self.hasEnded, !(error is CancellationError) else { return }
                self.box.show(error.localizedDescription, original: original, fontSize: fontSize, secondary: true, below: frameWindow)
            }
        }
    }

    // MARK: - Dark fill

    /// Shows or removes the fill to match the setting.
    private func updateFill() {
        guard !hasEnded else { return }
        if darkensArea(), fill == nil {
            let fill = LiveAreaFill(area: frame.area)
            fill.onPointerMoved = { [weak self] point in self?.pointerMoved(to: point) }
            fill.show(below: frame.windowNumber)
            box.order(below: frame.windowNumber) // the box stays above the fill
            fill.reveal(pointerIsNear)
            self.fill = fill
        } else if !darkensArea(), let fill {
            fill.close()
            self.fill = nil
        }
    }

    /// Clears the fill while the pointer is over the area or its frame, and darkens it again once the
    /// pointer has left. Over TransPop's windows their own mouse events report the pointer; over the
    /// cleared fill the video's app gets them, so a global monitor watches the pointer while it is
    /// near (mouse events only, no permission needed; nothing runs while the pointer is elsewhere).
    private func pointerMoved(to point: CGPoint) {
        guard !hasEnded else { return }
        let near = LiveAreaGeometry.bandRect(around: frame.area).contains(point)
        guard near != pointerIsNear else { return }
        pointerIsNear = near
        fill?.reveal(near)
        if near, pointerMonitor == nil {
            pointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
                MainActor.assumeIsolated { self?.pointerMoved(to: NSEvent.mouseLocation) }
            }
        } else if !near {
            removePointerMonitor()
        }
    }

    private func removePointerMonitor() {
        if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor) }
        pointerMonitor = nil
    }

    private func areaChanged(to area: CGRect) {
        fill?.setArea(area)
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
        let readLoop = self.readLoop, translation = self.translation
        Task {
            await stream?.stop()
            // Once the run's last read and translation have finished, give the memory they freed back.
            await readLoop?.value
            await translation?.value
            let (before, after) = MemoryRelief.returnFreedMemory()
            AppLog.print("[live] stopped; memory \(before / 1_048_576) MB → \(after / 1_048_576) MB")
        }
        removePointerMonitor()
        fill?.close()
        frame.close()
        box.close()
        onEnd?(error)
    }
}
