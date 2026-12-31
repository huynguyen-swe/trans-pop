import AppKit
import SwiftUI
import Testing
@testable import TransPop

struct SettingsTabTests {
    @Test func tabsAreInTheSidebarsOrder() {
        #expect(SettingsTab.allCases.map(\.title) == ["General", "Translation", "Grammar and polish", "Live translation", "About"])
    }

    @Test func everyTabHasAnIconThatExists() {
        for tab in SettingsTab.allCases {
            #expect(NSImage(systemSymbolName: tab.icon, accessibilityDescription: nil) != nil, "\(tab)")
        }
    }

    @Test func settingsOpensAtGeneralAndKeepsTheTabLeftOpen() {
        let navigation = SettingsNavigation()
        #expect(navigation.tab == .general)
        navigation.tab = .live
        #expect(navigation.tab == .live)
    }

    /// Apple chosen but not installed: the engine goes back to Google whichever tab is open, and the
    /// note waits for the Translation tab.
    @Test(arguments: SettingsTab.allCases) func engineGoesBackToGoogleInEveryTab(tab: SettingsTab) async throws {
        let defaults = UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        settings.setEngine(.apple)
        let navigation = SettingsNavigation()
        navigation.tab = tab
        let view = SettingsView(settings: settings, navigation: navigation, updater: UpdateController(defaults: defaults),
                                apple: StatusApple([]), onShortcutChange: { _, _ in nil }, onShortcutRecording: { _ in })
        // Ordered in far off screen: SwiftUI runs a view's tasks only once its window is on screen.
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 780, height: 640),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        defer { window.close() }
        for _ in 0..<200 where settings.preferences.engine == .apple { try await Task.sleep(for: .milliseconds(20)) }
        #expect(settings.preferences.engine == .google)
        #expect(settings.engineNote != nil)
    }

    /// Dragging the sidebar away left no way to bring it back (reported 2026-12-31).
    @Test func theSidebarCantBeDraggedAwayOrResized() throws {
        let columns = SettingsWindowController.columns(sidebar: SettingsSidebar(navigation: SettingsNavigation()), content: Text("Settings"))
        columns.view.frame = NSRect(x: 0, y: 0, width: 780, height: 640)
        columns.view.layoutSubtreeIfNeeded()
        let sidebar = try #require(columns.splitViewItems.first)
        for position: CGFloat in [0, 50, 500] {
            columns.splitView.setPosition(position, ofDividerAt: 0)
            columns.view.layoutSubtreeIfNeeded()
            #expect(!sidebar.isCollapsed)
            #expect(sidebar.viewController.view.frame.width == 200)
        }
    }
}
