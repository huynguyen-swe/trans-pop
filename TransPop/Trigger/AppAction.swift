import Foundation

/// Everything TransPop can do, as offered in the action menu (⌥E), the menu bar menu and the
/// read text view of "Select text in screen area".
nonisolated enum AppAction: CaseIterable, Sendable {
    case translateSelection
    /// Translate into a language picked from a list (action menu and read text view only).
    case translateTo
    case fixGrammar
    case polish
    case translateArea
    /// Draw an area, read it, and show the read text with the text actions (`readTextActions`).
    case selectArea
    /// Copy the read text (read text view only).
    case copyText

    /// The action menu (⌥E): the selection items, then the screen area items.
    static let actionMenu: [AppAction] = [.translateSelection, .translateTo, .fixGrammar, .polish, .translateArea, .selectArea]
    /// The list under the text read from a screen area: Copy, then the actions that work on text.
    static let readTextActions: [AppAction] = [.copyText, .translateSelection, .translateTo, .fixGrammar, .polish]

    /// The menu bar title. The action menu names "Translate selection" after its target language.
    var title: String {
        switch self {
        case .translateSelection: "Translate selection"
        case .translateTo: "Translate to…"
        case .fixGrammar: "Fix grammar"
        case .polish: "Polish"
        case .translateArea: "Translate screen area"
        case .selectArea: "Select text in screen area"
        case .copyText: "Copy"
        }
    }

    /// The SF Symbol before the title in the menu bar menu.
    var symbol: String {
        switch self {
        case .translateSelection, .translateTo: "translate"
        case .fixGrammar: "text.badge.checkmark"
        case .polish: "wand.and.sparkles"
        case .translateArea: "text.viewfinder"
        case .selectArea: "selection.pin.in.out"
        case .copyText: "document.on.document"
        }
    }

    /// Works on text (selected, or read from a screen area) as opposed to a screen area the user draws.
    var needsSelection: Bool {
        switch self {
        case .translateSelection, .translateTo, .fixGrammar, .polish, .copyText: true
        case .translateArea, .selectArea: false
        }
    }

    /// The key that runs it in the action menu: the letter of the matching hotkey (⌥D → D),
    /// with Shift for screen areas, as for ⌥⇧D.
    var menuKey: (character: Character, shift: Bool) {
        switch self {
        case .translateSelection: ("d", false)
        case .translateTo: ("l", false)
        case .fixGrammar: ("g", false)
        case .polish: ("p", false)
        case .translateArea: ("d", true)
        case .selectArea: ("s", true)
        case .copyText: ("c", false)
        }
    }

    var menuKeyLabel: String {
        (menuKey.shift ? "⇧" : "") + String(menuKey.character).uppercased()
    }
}
