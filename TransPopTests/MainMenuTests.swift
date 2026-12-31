import AppKit
import Testing
@testable import TransPop

struct MainMenuTests {
    /// Without these the app's text fields ignore the shortcuts (reported 2026-12-31: no pasting in Settings).
    @Test func editMenuHasTheStandardShortcuts() throws {
        let edit = try #require(MainMenu.make().items.last?.submenu)
        let shortcuts = Dictionary(uniqueKeysWithValues: edit.items.filter { !$0.isSeparatorItem }.map {
            ($0.keyEquivalent, $0.action.map(NSStringFromSelector))
        })
        #expect(shortcuts == ["z": "undo:", "Z": "redo:", "x": "cut:", "c": "copy:", "v": "paste:", "a": "selectAll:"])
        #expect(edit.items.allSatisfy { $0.isSeparatorItem || $0.keyEquivalentModifierMask == .command })
    }

    @Test func theAppInstallsItAtLaunch() {
        #expect(NSApp.mainMenu?.items.contains { $0.submenu?.title == "Edit" } == true)
    }
}
