import AppKit

/// The app's main menu. TransPop only lives in the menu bar, so this menu is never seen, but macOS sends
/// the standard editing shortcuts (⌘V, ⌘C, ⌘X, ⌘A, ⌘Z) through its Edit menu: without one they do
/// nothing in the app's text fields.
enum MainMenu {
    static func make() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        // AppKit has no declared method for these two; every text view answers them.
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let menu = NSMenu()
        // The first item is always the app's own menu.
        menu.addItem(withTitle: "TransPop", action: nil, keyEquivalent: "").submenu = NSMenu(title: "TransPop")
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return menu
    }
}
