import AppKit
import SwiftUI

/// Owns the single Settings window. TransPop has no Dock icon, so the app is activated
/// when the window opens to bring it in front.
///
/// The window has one size for every tab, but is never taller than the screen it opens on; a tab
/// that needs more scrolls.
final class SettingsWindowController {
    private var window: NSWindow?
    private var titleTask: Task<Void, Never>?
    private let toolbarItems = SettingsToolbar()

    /// Tall enough for General, the longest tab, and wide enough for its permission rows to stay on one line.
    private static let size = NSSize(width: 780, height: 640)
    private static let sidebarWidth: CGFloat = 200
    /// Left free on a small screen.
    private static let screenMargin: CGFloat = 80

    func show<Content: View>(_ content: Content, navigation: SettingsNavigation) {
        if window == nil {
            let window = NSWindow(contentViewController: Self.columns(sidebar: SettingsSidebar(navigation: navigation), content: content))
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            // Its separator puts the title above the settings instead of the sidebar.
            let toolbar = NSToolbar()
            toolbar.delegate = toolbarItems
            toolbar.allowsUserCustomization = false
            window.toolbar = toolbar
            window.toolbarStyle = .unifiedCompact
            window.isReleasedWhenClosed = false
            // Opens on the Space the user is on. Without it the window stayed on the Space where it
            // was first opened, and opening Settings from another Space switched back to that one.
            window.collectionBehavior.insert(.moveToActiveSpace)
            window.setContentSize(Self.size)
            window.center()
            self.window = window
            // The title is the open tab's. Set here: left to SwiftUI (`navigationTitle`), the window sometimes
            // opened as "Untitled".
            window.title = navigation.tab.title
            titleTask = Task { [weak window] in
                for await title in Observations({ navigation.tab.title }) {
                    window?.title = title
                }
            }
        }
        fitScreen()
        // Since macOS 14 `activate()` is a request the system may refuse; the window is then ordered
        // front only among TransPop's own windows, behind the app in front. (0.6.1 forced it in front
        // with `orderFrontRegardless()`, but the other app stayed active and the window then stayed
        // on top of it even after a click there; removed.)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The sidebar and the settings side by side. AppKit's split view, because SwiftUI's lets the user drag the
    /// sidebar away and has no way to forbid it; this window has no button to bring it back.
    static func columns(sidebar: SettingsSidebar, content: some View) -> NSSplitViewController {
        let sidebarHosting = NSHostingController(rootView: sidebar)
        let contentHosting = NSHostingController(rootView: content)
        // The window's size is set in `show`, not by the content.
        sidebarHosting.sizingOptions = []
        contentHosting.sizingOptions = []
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarHosting)
        sidebarItem.canCollapse = false
        sidebarItem.minimumThickness = sidebarWidth
        sidebarItem.maximumThickness = sidebarWidth
        let columns = NSSplitViewController()
        columns.addSplitViewItem(sidebarItem)
        columns.addSplitViewItem(NSSplitViewItem(viewController: contentHosting))
        return columns
    }

    /// The screen may have changed since the window was last open.
    private func fitScreen() {
        guard let window, let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        let height = min(Self.size.height, visible.height - Self.screenMargin)
        frame.origin.y += frame.height - height
        frame.size.height = height
        frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - height)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    #if DEBUG
    /// Writes the whole window to a PNG. The sidebar is drawn by the window server, so a view can't picture
    /// it; this function can, and needs no Screen Recording permission for the app's own windows. The SDK no
    /// longer declares it, hence the lookup by name (debug builds only).
    func writeSnapshot(to url: URL) {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let window, let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let createImage = unsafeBitCast(symbol, to: CreateImage.self)
        let options: CGWindowImageOption = [.boundsIgnoreFraming]
        guard let image = createImage(.null, CGWindowListOption.optionIncludingWindow.rawValue,
                                      UInt32(window.windowNumber), options.rawValue)?.takeRetainedValue() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// The app owning the first ordinary window on screen, front to back ("TransPop" when Settings is in front).
    static func frontmostWindowOwner() -> String {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let front = windows.first { ($0[kCGWindowLayer as String] as? Int) == 0 }
        return front?[kCGWindowOwnerName as String] as? String ?? "none"
    }
    #endif
}

private final class SettingsToolbar: NSObject, NSToolbarDelegate {
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.sidebarTrackingSeparator] }
}
