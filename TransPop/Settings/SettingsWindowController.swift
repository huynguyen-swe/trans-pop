import AppKit
import SwiftUI

/// Owns the single Settings window. TransPop has no Dock icon, so the app is activated
/// when the window opens to bring it in front.
///
/// The window is as tall as the form but never taller than the screen (see `SettingsView`); the
/// height is only known once the form has measured itself, so the window is centered after that
/// first resize and kept fully on screen whenever its height changes.
final class SettingsWindowController {
    private var window: NSWindow?
    private var resizeObserver: NSObjectProtocol?
    private var centersOnNextResize = false

    func show<Content: View>(_ content: Content) {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: content))
            window.title = "TransPop Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            // Opens on the Space the user is on. Without it the window stayed on the Space where it
            // was first opened, and opening Settings from another Space switched back to that one.
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.center()
            self.window = window
            centersOnNextResize = true
            resizeObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowDidResize() }
            }
        }
        // Since macOS 14 `activate()` is a request the system may refuse; the window is then ordered
        // front only among TransPop's own windows, behind the app in front. (0.6.1 forced it in front
        // with `orderFrontRegardless()`, but the other app stayed active and the window then stayed
        // on top of it even after a click there; removed.)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func windowDidResize() {
        guard let window else { return }
        if centersOnNextResize {
            centersOnNextResize = false
            window.center()
        }
        guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var origin = window.frame.origin
        origin.y = min(max(origin.y, visible.minY), visible.maxY - window.frame.height)
        if origin != window.frame.origin {
            window.setFrameOrigin(origin)
        }
    }

    #if DEBUG
    /// Writes the whole form to a PNG, also the part scrolled out of view (layout check without
    /// screen recording permission).
    func writeSnapshot(to url: URL) {
        guard let window, let content = window.contentView else { return }
        let view = Self.firstScrollView(in: content)?.documentView ?? content
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // The window draws the background, not the form: without it the picture is see-through, and
        // its black text can't be read on a dark page.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            window.backgroundColor.setFill()
            NSRect(origin: .zero, size: rep.size).fill(using: .destinationOver)
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// The app owning the first ordinary window on screen, front to back ("TransPop" when Settings is in front).
    static func frontmostWindowOwner() -> String {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let front = windows.first { ($0[kCGWindowLayer as String] as? Int) == 0 }
        return front?[kCGWindowOwnerName as String] as? String ?? "none"
    }

    private static func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView { return scrollView }
        for subview in view.subviews {
            if let found = firstScrollView(in: subview) { return found }
        }
        return nil
    }
    #endif
}
