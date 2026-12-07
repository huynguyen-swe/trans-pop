import Foundation

/// Whether the frontmost app has text selected, found without touching the clipboard (no Copy is
/// pressed, no ⌘C is sent). The menu bar menu uses it to dim the items that need a selection.
nonisolated enum SelectionPeek: Equatable, Sendable {
    /// Accessibility reports selected text.
    case selected
    /// The app's Edit → Copy item is disabled: nothing is selected (the grab would find nothing too).
    case nothingSelected
    /// The app doesn't say: it doesn't expose its selection, and its Copy item is enabled or
    /// missing. The items stay enabled and the grab decides.
    case unknown
    /// Without Accessibility access nothing can be read.
    case accessibilityNeeded

    /// The state of the app's Edit → Copy menu item.
    enum CopyItem: Equatable, Sendable {
        case enabled
        case disabled
        case missing
    }

    /// Text reported by Accessibility wins; else a disabled Copy item means nothing is selected.
    /// An empty selection in the focused element alone isn't enough: apps keep focus in a text
    /// field while text elsewhere is selected with the mouse (a chat app's input box).
    static func decide(selectedText: String?, copyItem: CopyItem) -> SelectionPeek {
        if let selectedText, !selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .selected
        }
        return copyItem == .disabled ? .nothingSelected : .unknown
    }

    /// Whether the items that work on the selection can run.
    var allowsSelectionActions: Bool {
        switch self {
        case .selected, .unknown: true
        case .nothingSelected, .accessibilityNeeded: false
        }
    }
}
