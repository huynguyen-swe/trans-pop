import SwiftUI

/// A popup button's title with its shortcut beside it in a quieter color, e.g. "Copy ⌘C".
struct KeyHintLabel: View {
    var title: String
    var key: String

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            Text(key)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        // Never wrapped: in a popup only as wide as a short result, the row's measured width can come out
        // a fraction short and SwiftUI then broke "Copy" into "Cop / y".
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    static let copy = "⌘C"
    static let replace = "⌘R"
    static let toggleChanges = "⇥"
    static let back = "⌫"
}
