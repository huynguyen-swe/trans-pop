import SwiftUI

/// The row under a translation: Back (results reached from text read in a screen area), Copy (and
/// Replace for results reached from the action menu), and "Dictionary" on the right for a single
/// word with dictionary data.
struct TranslationFooterView: View {
    /// Fixed width; nil to measure the ideal width.
    var width: CGFloat?
    /// ⌥D and ⌥⇧D are for reading: no Replace.
    var canReplace: Bool
    var hasDictionary: Bool
    var onCopy: () -> Void
    var onReplace: () -> Void
    var onDictionary: () -> Void
    /// Back to the read text view; nil when the result wasn't reached from it.
    var onBack: (() -> Void)?
    /// Where flagged text was processed ("Processed by Google · API key hidden"); nil otherwise.
    var processedBy: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            actions
            if let processedBy { ProcessedByLabelView(text: processedBy) }
        }
        .font(.system(size: 12))
        .frame(width: width, alignment: .leading)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            if let onBack {
                Button(action: onBack) { KeyHintLabel(title: "‹ Back", key: KeyHintLabel.back) }
                    .buttonStyle(.link)
                    .accessibilityLabel("Back to the text read from the screen area")
                    .accessibilityHint("Delete")
            }
            Button(action: onCopy) { KeyHintLabel(title: "Copy", key: KeyHintLabel.copy) }
                .buttonStyle(.link)
                .accessibilityLabel("Copy the translation")
                .accessibilityHint("Command-C")
            if canReplace {
                Button(action: onReplace) { KeyHintLabel(title: "Replace", key: KeyHintLabel.replace) }
                    .buttonStyle(.link)
                    .accessibilityLabel("Replace the selection with the translation")
                    .accessibilityHint("Command-R")
            }
            Spacer(minLength: 16)
            if hasDictionary {
                Button(action: onDictionary) {
                    HStack(spacing: 3) {
                        Text("Dictionary")
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                }
                .buttonStyle(.link)
                .accessibilityLabel("Show dictionary")
            }
        }
    }
}

/// The small gray row under the result of flagged text, lined up with the buttons on the left (plan 6;
/// on the right it looked off-center under a short result).
struct ProcessedByLabelView: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
