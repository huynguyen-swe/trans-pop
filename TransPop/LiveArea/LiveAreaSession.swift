import AppKit

/// One run of live translation (plan 10): the area's frame, the translation box, the capture
/// stream, and the loop that reads each frame, notices when the text changes and translates it.
/// An ordinary text replaces the last one, and a translation still on its way then is cancelled;
/// rolling text is translated sentence by sentence (plan 14, `RollingText`).
@MainActor
final class LiveAreaSession {

    private let frame: LiveAreaFrame
    private let box: LiveTranslationBox
    private let languages: [Locale.Language]?
    private let follower: LiveTextFollower
    private let fillOpacity: () -> Double?
    /// Follows the fill's settings, so a change shows at once.
    private var fillUpdates: Task<Void, Never>?
    /// The dark fill over the area (Dark background), while that setting is on.
    private var fill: LiveAreaFill?
    /// Whether the pointer is over the area or its frame, which clears the fill.
    private var pointerIsNear = false
    /// Watches the pointer while it is near and over other apps' windows (the video under the cleared
    /// fill), to notice when it leaves. Only installed while near.
    private var pointerMonitor: Any?
    private var stream: LiveAreaStream?
    private var readLoop: Task<Void, Never>?
    private var hasEnded = false
    private let log = AppLog(category: "live")

    /// Called once when the session ends: nil after `stop()`, the reason when it ended by itself
    /// (the display went away, Screen Recording was turned off).
    var onEnd: ((Error?) -> Void)?

    /// - Parameters:
    ///   - languages: What to read, from "Translate from" (`TextRecognizer.recognitionLanguages`).
    ///   - translator: Translates one text with the user's settings.
    ///   - display: The "Text to show" setting, read for each new text.
    ///   - fillOpacity: How opaque the dark fill is ("Dark background", "Background transparency"), nil for none.
    init(area: CGRect, languages: [Locale.Language]?, translator: LiveTranslator,
         display: @escaping () -> LiveDisplay, fillOpacity: @escaping () -> Double?) {
        frame = LiveAreaFrame(area: area)
        box = LiveTranslationBox(area: area)
        self.languages = languages
        follower = LiveTextFollower(translator: translator, display: display)
        self.fillOpacity = fillOpacity
    }

    var area: CGRect { frame.area }

    /// Shows the frame, then starts capturing. Throws when capturing can't start; nothing stays on screen then.
    func start() async throws {
        follower.onChange = { [weak self] content, fontSize in
            guard let self, !self.hasEnded else { return }
            if content.isEmpty {
                self.box.hide()
            } else {
                self.box.show(content, fontSize: fontSize, below: self.frame.windowNumber)
            }
        }
        frame.onStop = { [weak self] in self?.stop() }
        frame.onAreaChanged = { [weak self] area in self?.areaChanged(to: area) }
        frame.onAreaMoving = { [weak self] area in self?.fill?.setArea(area) }
        frame.onPointerMoved = { [weak self] point in self?.pointerMoved(to: point) }
        box.onPointerMoved = { [weak self] point in self?.pointerMoved(to: point) }
        box.onFrameChanged = { [weak self] rect in self?.frame.coveredRect = rect }
        // The frame has to be on screen before the stream starts, so TransPop's windows are left out.
        await frame.show()
        updateFill()
        let stream = LiveAreaStream()
        do {
            try await stream.start(area: frame.area, options: .init())
        } catch {
            fill?.close()
            frame.close()
            box.close()
            hasEnded = true
            throw error
        }
        self.stream = stream
        fillUpdates = Task { [weak self, fillOpacity] in
            for await _ in Observations({ fillOpacity() }) { self?.updateFill() }
        }
        readLoop = Task { [weak self] in await self?.read(stream) }
    }

    func stop() {
        end(nil)
    }

    // MARK: - Reading

    private func read(_ stream: LiveAreaStream) async {
        // Vision's first use after a launch can take 12–30 s while it prepares its models.
        if await ModelWarmUp.shared.state != .ready {
            var preparing = LiveBoxContent()
            preparing.show(.init(text: "Preparing text recognition…", isSecondary: true))
            box.show(preparing, fontSize: 0, below: frame.windowNumber)
            await ModelWarmUp.shared.waitUntilDone()
            box.hide()
        }
        for await captured in stream.frames {
            follower.frameArrived()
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
            follower.observe(lines, areaHeight: frame.area.height, at: captured.received)
        }
        // The frames end when the stream stops: by `stop()`, or by itself.
        if !hasEnded { end(stream.stopError ?? ScreenCaptureError.failed("The capture stopped.")) }
    }

    // MARK: - Dark fill

    /// Shows, changes or removes the fill to match the settings.
    private func updateFill() {
        guard !hasEnded else { return }
        guard let opacity = fillOpacity() else {
            fill?.close()
            fill = nil
            return
        }
        if let fill {
            fill.opacity = opacity
        } else {
            let fill = LiveAreaFill(area: frame.area, opacity: opacity)
            fill.onPointerMoved = { [weak self] point in self?.pointerMoved(to: point) }
            fill.show(below: frame.windowNumber)
            box.order(below: frame.windowNumber) // the box stays above the fill
            fill.reveal(pointerIsNear)
            self.fill = fill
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
        follower.reset()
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
        fillUpdates?.cancel()
        follower.stop()
        let stream = self.stream
        let readLoop = self.readLoop, follower = self.follower
        Task {
            await stream?.stop()
            // Once the run's last read and translation have finished, give the memory they freed back.
            await readLoop?.value
            await follower.waitUntilDone()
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
