import ApplicationServices

/// Finds and presses one of the frontmost app's own Edit menu items (Copy, Paste) through
/// Accessibility.
///
/// Pressing the menu item avoids the held-modifier problem of a synthesized ⌘C or ⌘V:
/// while the user still holds the hotkey's modifiers, a fake ⌘C can arrive as ⌥⌘C,
/// which some apps bind to other commands.
nonisolated struct EditMenuAction {
    enum Lookup {
        /// An enabled item.
        case found(AXUIElement)
        /// The item exists but is disabled (Copy: nothing is selected).
        case disabled
        /// The app has no recognizable item.
        case notFound
    }

    static let copy = EditMenuAction(selector: "copy:", key: "C")
    static let paste = EditMenuAction(selector: "paste:", key: "V")

    /// Edit is usually the 4th menu bar item (Apple, App, File, Edit).
    private static let preferredMenuIndex = 3

    /// The item's action selector (locale-independent), e.g. "copy:".
    let selector: String
    /// Its plain ⌘ shortcut, used when the selector isn't exposed.
    let key: String

    private let log = AppLog(category: "textgrab")

    /// - Parameter gate: For a background check: stops it and keeps each call short (see `AXCallGate`);
    ///   a stopped lookup reports `.notFound`.
    func lookup(in appElement: AXUIElement, gate: AXCallGate? = nil) -> Lookup {
        guard gate.admit(appElement), let menuBar = try? appElement.element(kAXMenuBarAttribute) else {
            return .notFound
        }
        guard gate.admit(menuBar) else { return .notFound }
        let topItems = (try? menuBar.elements(kAXChildrenAttribute)) ?? []
        guard !topItems.isEmpty else { return .notFound }

        for index in Self.searchOrder(count: topItems.count) {
            guard gate?.isCancelled != true else { return .notFound }
            if let item = menuItem(under: topItems[index], gate: gate) {
                guard gate.admit(item) else { return .notFound }
                let enabled = (try? item.bool(kAXEnabledAttribute)) ?? true
                log.info("\(selector) item found in menu \(index), enabled: \(enabled)")
                return enabled ? .found(item) : .disabled
            }
        }
        return .notFound
    }

    func press(_ item: AXUIElement) throws {
        try item.perform(kAXPressAction)
    }

    /// Indices to check: the preferred index first, then its neighbors alternating left and right.
    static func searchOrder(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let start = min(preferredMenuIndex, count - 1)
        var order = [start]
        var offset = 1
        while order.count < count {
            if start - offset >= 0 { order.append(start - offset) }
            if start + offset < count { order.append(start + offset) }
            offset += 1
        }
        return order
    }

    /// Looks only at the direct items of a top-level menu, not at nested submenus.
    private func menuItem(under menuBarItem: AXUIElement, gate: AXCallGate?) -> AXUIElement? {
        guard gate.admit(menuBarItem) else { return nil }
        let menus = (try? menuBarItem.elements(kAXChildrenAttribute)) ?? []
        var shortcutMatch: AXUIElement?
        for menu in menus {
            guard gate.admit(menu) else { return nil }
            let items = (try? menu.elements(kAXChildrenAttribute)) ?? []
            for item in items {
                guard gate.admit(item) else { return nil }
                // The action selector is locale-independent and the most reliable signal.
                if (try? item.string("AXIdentifier")) == selector {
                    return item
                }
                if shortcutMatch == nil, hasPlainShortcut(item, gate: gate) {
                    shortcutMatch = item
                }
            }
        }
        return shortcutMatch
    }

    /// True when the item's shortcut is exactly ⌘ plus `key`.
    private func hasPlainShortcut(_ item: AXUIElement, gate: AXCallGate?) -> Bool {
        guard gate.admit(item), let character = try? item.string(kAXMenuItemCmdCharAttribute),
              character.uppercased() == key, gate.admit(item) else { return false }
        // kAXMenuItemModifierNone (0) means ⌘ alone.
        let modifiers = (try? item.int(kAXMenuItemCmdModifiersAttribute)) ?? 0
        return modifiers == 0
    }
}
