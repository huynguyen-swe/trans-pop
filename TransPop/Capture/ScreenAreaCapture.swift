import AppKit
import ScreenCaptureKit

enum ScreenCaptureError: LocalizedError, Equatable {
    case permissionDenied
    case noDisplay
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied: "TransPop needs Screen Recording access to read text in a screen area."
        case .noDisplay: "The selected area isn't on a screen."
        case .failed(let reason): "Couldn't capture the area: \(reason)"
        }
    }
}

/// Captures one area of the screen with ScreenCaptureKit. The image only lives in memory;
/// nothing is written to disk. TransPop's own windows (the selection overlay, the popup) are left out.
enum ScreenAreaCapture {
    /// - Parameter rect: The area in AppKit screen coordinates (origin bottom-left of the main display).
    static func capture(_ rect: CGRect) async throws -> CGImage {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }),
              let displayID = screen.displayID else { throw ScreenCaptureError.noDisplay }

        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw isPermissionError(error) ? ScreenCaptureError.permissionDenied : ScreenCaptureError.failed(error.localizedDescription)
        }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenCaptureError.noDisplay
        }
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        let area = displayLocalRect(rect.intersection(screen.frame), screenFrame: screen.frame)
        let scale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = area
        configuration.width = max(1, Int((area.width * scale).rounded()))
        configuration.height = max(1, Int((area.height * scale).rounded()))
        configuration.showsCursor = false
        configuration.captureResolution = .best

        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            throw isPermissionError(error) ? ScreenCaptureError.permissionDenied : ScreenCaptureError.failed(error.localizedDescription)
        }
    }

    /// ScreenCaptureKit's `sourceRect` is in points relative to the display, origin top-left.
    nonisolated static func displayLocalRect(_ rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(
            x: rect.minX - screenFrame.minX,
            y: screenFrame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }

    static func isPermissionError(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == SCStreamErrorDomain && error.code == SCStreamError.Code.userDeclined.rawValue
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}
