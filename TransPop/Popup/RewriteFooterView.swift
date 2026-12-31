import SwiftUI

/// The row under a rewrite result: Back (results reached from text read in a screen area), Copy and
/// Replace on the left; the change count or "Show changes" on the right; then the note, if any,
/// with its link.
struct RewriteFooterView: View {
    var presentation: RewritePresentation
    /// Fixed width; nil to measure the ideal width.
    var width: CGFloat?
    /// Replace is offered for selected text only (not for screen areas, not for ⌥D).
    var canReplace: Bool
    var onCopy: () -> Void
    var onReplace: () -> Void
    var onToggleChanges: () -> Void
    var onNoteLink: (RewritePresentation.NoteLink) -> Void
    /// Back to the read text view; nil when the result wasn't reached from it.
    var onBack: (() -> Void)? = nil
    /// Where flagged text was processed ("Processed by Apple Intelligence on this Mac"); nil otherwise.
    var processedBy: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if presentation.hasChanges || onBack != nil {
                HStack(spacing: 12) {
                    if let onBack {
                        Button(action: onBack) { KeyHintLabel(title: "‹ Back", key: KeyHintLabel.back) }
                            .buttonStyle(.link)
                            .accessibilityLabel("Back to the text read from the screen area")
                            .accessibilityHint("Delete")
                    }
                    if presentation.hasChanges {
                        Button(action: onCopy) { KeyHintLabel(title: "Copy", key: KeyHintLabel.copy) }
                            .buttonStyle(.link)
                            .accessibilityLabel("Copy the corrected text")
                            .accessibilityHint("Command-C")
                    }
                    if canReplace, presentation.hasChanges {
                        Button(action: onReplace) { KeyHintLabel(title: "Replace", key: KeyHintLabel.replace) }
                            .buttonStyle(.link)
                            .accessibilityLabel("Replace the selection with the corrected text")
                            .accessibilityHint("Command-R")
                    }
                    Spacer(minLength: 16)
                    if !presentation.hasChanges {
                        EmptyView()
                    } else if presentation.canToggleChanges {
                        Button(action: onToggleChanges) {
                            KeyHintLabel(title: presentation.toggleTitle, key: KeyHintLabel.toggleChanges)
                        }
                        .buttonStyle(.link)
                        .accessibilityLabel(presentation.toggleTitle)
                        .accessibilityHint("Tab")
                    } else {
                        Text(presentation.changeCountLabel)
                            .foregroundStyle(PopupGray.secondary)
                            .fixedSize()
                    }
                }
            }
            if let note = presentation.note {
                if presentation.hasChanges || onBack != nil { Divider() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.text)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let link = note.link {
                        Button { onNoteLink(link) } label: {
                            HStack(spacing: 3) {
                                Text(Self.title(for: link))
                                Image(systemName: Self.symbol(for: link)).font(.system(size: 9, weight: .semibold))
                            }
                        }
                        .buttonStyle(.link)
                    }
                }
            }
            if let processedBy { ProcessedByLabelView(text: processedBy) }
        }
        .font(.system(size: 12))
        .frame(width: width, alignment: .leading)
    }

    static func title(for link: RewritePresentation.NoteLink) -> String {
        switch link {
        case .appleIntelligenceSettings: "Open System Settings"
        case .transPopSettings: "Open Settings"
        }
    }

    /// An arrow out of the app, or a chevron for TransPop's own window.
    static func symbol(for link: RewritePresentation.NoteLink) -> String {
        switch link {
        case .appleIntelligenceSettings: "arrow.up.forward"
        case .transPopSettings: "chevron.right"
        }
    }

    /// Whether there is anything to show.
    var isEmpty: Bool {
        !presentation.hasChanges && presentation.note == nil && onBack == nil && processedBy == nil
    }
}
