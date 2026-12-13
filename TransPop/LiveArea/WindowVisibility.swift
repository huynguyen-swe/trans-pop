import AppKit

extension NSWindow {
    /// Waits until the window server reports this window as visible (its occlusion state). Ordering a
    /// window front only asks for it; until the window server has shown it, other services such as
    /// ScreenCaptureKit don't list it (measured 2026-12-13: right after `orderFrontRegardless()`,
    /// TransPop wasn't among the capturable applications yet).
    func waitUntilVisible() async {
        guard !occlusionState.contains(.visible) else { return }
        for await _ in NotificationCenter.default.notifications(named: NSWindow.didChangeOcclusionStateNotification, object: self) {
            if occlusionState.contains(.visible) { return }
        }
    }
}
