import AppKit
import CoreMedia
import ScreenCaptureKit

/// One captured frame of a live area. The pixel buffer comes from ScreenCaptureKit's pool and goes
/// back to it when released, so a frame should be read and dropped, never kept.
nonisolated struct LiveFrame: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
    /// When ScreenCaptureKit delivered it.
    let received: ContinuousClock.Instant
}

/// Captures one screen area continuously at a low frame rate (plan 10). TransPop's own windows are
/// left out, so a translation shown over the area is never read back.
///
/// Frames come out of `frames`, which keeps only the newest one: while the reader is busy with a
/// frame, older ones are dropped instead of piling up. Frames ScreenCaptureKit marks as unchanged
/// (a paused video) aren't delivered at all.
nonisolated final class LiveAreaStream: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Options: Sendable {
        /// 3 reads every subtitle with the translation about 0.8 s after it appears, for about 21% of
        /// one core on an M4; 1 misses short subtitles (plan 10 → "M0 results").
        var framesPerSecond = 3
        /// Pixels per point of the frames: the display's scale (2 on Retina) or 1 for half the pixels.
        var pixelScale: CGFloat? = nil
    }

    let frames: AsyncStream<LiveFrame>
    private let continuation: AsyncStream<LiveFrame>.Continuation
    private let queue = DispatchQueue(label: "local.transpop.live-area.frames")
    private var stream: SCStream?
    private var configuration = SCStreamConfiguration()
    private var screenFrame = CGRect.zero
    private var scale: CGFloat = 1
    /// Why the stream stopped on its own (display gone, Screen Recording turned off), if it did.
    private(set) var stopError: (any Error)?

    /// Counted on `queue`; read when the stream has stopped.
    private(set) var deliveredFrames = 0
    private(set) var unchangedFrames = 0

    override init() {
        (frames, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        super.init()
    }

    /// - Parameter area: AppKit screen coordinates (origin bottom-left of the main display).
    /// - Important: A TransPop window (the area's frame) must be on screen when this is called.
    @MainActor
    func start(area: CGRect, options: Options) async throws {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(area) }),
              let displayID = screen.displayID else {
            throw ScreenCaptureError.noDisplay
        }
        screenFrame = screen.frame
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ScreenAreaCapture.isPermissionError(error) ? ScreenCaptureError.permissionDenied : error
        }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureError.noDisplay
        }
        // Excluding the application leaves out its windows that open later too (the translation box).
        // TransPop is only listed while it has a window on screen (measured 2026-12-13): the area's
        // frame has to be showing before this, or nothing would be left out and the translation
        // would be read back.
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        guard !ownApps.isEmpty else {
            throw ScreenCaptureError.failed("TransPop's own windows can't be left out of the capture.")
        }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        scale = options.pixelScale ?? CGFloat(filter.pointPixelScale)
        setSourceRect(for: area)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.framesPerSecond))
        configuration.queueDepth = 3
        configuration.showsCursor = false
        configuration.pixelFormat = kCVPixelFormatType_32BGRA

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    /// Reads `area` from now on. It must stay on the same display (the frame keeps it there).
    @MainActor
    func update(area: CGRect) async throws {
        guard let stream else { return }
        setSourceRect(for: area)
        try await stream.updateConfiguration(configuration)
    }

    private func setSourceRect(for area: CGRect) {
        let local = ScreenAreaCapture.displayLocalRect(area.intersection(screenFrame), screenFrame: screenFrame)
        configuration.sourceRect = local
        configuration.width = max(1, Int((local.width * scale).rounded()))
        configuration.height = max(1, Int((local.height * scale).rounded()))
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
        continuation.finish()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        let status = Self.status(of: sampleBuffer)
        guard status == .complete else {
            if status == .idle { unchangedFrames += 1 }
            return
        }
        guard let pixelBuffer = sampleBuffer.imageBuffer else { return }
        deliveredFrames += 1
        continuation.yield(LiveFrame(pixelBuffer: pixelBuffer, received: .now))
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        stopError = error
        continuation.finish()
    }

    private static func status(of sampleBuffer: CMSampleBuffer) -> SCFrameStatus? {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int else { return nil }
        return SCFrameStatus(rawValue: raw)
    }
}
