import Foundation

/// The action menu's content and keyboard state: which items it shows, which are enabled, which
/// is highlighted, and what a key press does.
nonisolated struct ActionMenuModel: Equatable, Sendable {
    struct Item: Equatable, Sendable {
        var action: AppAction
        var title: String
        var isEnabled: Bool
    }

    /// Selection items, then screen area items (a separator goes between the two groups).
    private(set) var items: [Item]
    private(set) var highlighted: Int
    /// "No text selected" above dimmed selection items.
    var hint: String?

    /// - Parameters:
    ///   - hasSelection: Whether text was grabbed; without it the selection items are dimmed.
    ///   - translateTitle: The label for ⌥D's action, e.g. "Translate to Vietnamese".
    init(hasSelection: Bool, translateTitle: String) {
        self.init(actions: AppAction.actionMenu, hasSelection: hasSelection, translateTitle: translateTitle)
    }

    /// - Parameter actions: The items in order, e.g. `AppAction.readTextActions` under text read
    ///   from a screen area (always with text, so nothing is dimmed).
    init(actions: [AppAction], hasSelection: Bool = true, translateTitle: String) {
        items = actions.map { action in
            Item(action: action,
                 title: action == .translateSelection ? translateTitle : action.title,
                 isEnabled: hasSelection || !action.needsSelection)
        }
        hint = hasSelection ? nil : "No text selected"
        highlighted = items.firstIndex(where: \.isEnabled) ?? 0
    }

    /// Index of the first screen area item, where the separator goes.
    var areaStart: Int { items.firstIndex { !$0.action.needsSelection } ?? items.count }

    func isHighlighted(_ index: Int) -> Bool { index == highlighted }

    mutating func highlight(_ action: AppAction) {
        if let index = items.firstIndex(where: { $0.action == action }) { highlight(index) }
    }

    mutating func highlight(_ index: Int) {
        guard items.indices.contains(index), items[index].isEnabled else { return }
        highlighted = index
    }

    /// Moves the highlight by `step`, skipping dimmed items and stopping at the ends.
    mutating func moveHighlight(by step: Int) {
        var index = highlighted + step
        while items.indices.contains(index) {
            if items[index].isEnabled { highlighted = index; return }
            index += step
        }
    }

    var highlightedAction: AppAction? {
        items.indices.contains(highlighted) && items[highlighted].isEnabled ? items[highlighted].action : nil
    }

    /// The enabled action for a menu key (`character` as typed, Shift as held), if any.
    func action(forKey character: Character, shift: Bool) -> AppAction? {
        let key = Character(character.lowercased())
        return items.first { $0.isEnabled && $0.action.menuKey == (key, shift) }?.action
    }

    /// What a key press means while the menu is open.
    enum KeyCommand: Equatable {
        case run(AppAction)
        case moveUp
        case moveDown
        case runHighlighted
        case ignore
    }

    /// - Parameters:
    ///   - keyCode: The virtual key code (arrows and Return are matched by key).
    ///   - characters: The characters typed, ignoring modifiers other than Shift.
    func command(keyCode: UInt16, characters: String?, shift: Bool) -> KeyCommand {
        switch Int(keyCode) {
        case 126: return .moveUp // ↑
        case 125: return .moveDown // ↓
        case 36, 76: return .runHighlighted // Return, Enter
        default: break
        }
        guard let character = characters?.first else { return .ignore }
        return action(forKey: character, shift: shift).map(KeyCommand.run) ?? .ignore
    }
}
