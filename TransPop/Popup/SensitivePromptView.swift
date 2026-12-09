import SwiftUI

/// The popup shown instead of sending text that looks sensitive (plan 6): what was found, a short
/// excerpt with the secret hidden, and the choices with their keys (↩, ⌘↩, ⇧⌘↩). "On this Mac" is
/// highlighted when offered, since ↩ runs it.
struct SensitivePromptView: View {
    var prompt: SensitivePrompt
    var onChoose: (SensitiveChoice) -> Void
    /// Back to the text read from a screen area; nil when not offered.
    var onBack: (() -> Void)?

    static let width = PopupContentView.maxWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "lock")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(prompt.message)
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let excerpt = prompt.excerpt {
                    Text(excerpt)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 9)
            .padding(.top, 5)
            .padding(.bottom, 6)

            ForEach(Array(prompt.options.enumerated()), id: \.offset) { _, option in
                row(option)
            }

            ForEach(prompt.notes, id: \.self) { note in
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
            }

            HStack(spacing: 12) {
                if let onBack {
                    Button(action: onBack) { KeyHintLabel(title: "‹ Back", key: KeyHintLabel.back) }
                        .buttonStyle(.link)
                        .accessibilityLabel("Back to the text read from the screen area")
                }
                Spacer(minLength: 0)
                Text("Esc to close")
                    .foregroundStyle(.tertiary)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 10)
            .padding(.top, 6)
        }
        .padding(5)
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// Return runs "on this Mac" only; when that isn't offered, nothing is highlighted.
    private var highlightedChoice: SensitiveChoice? {
        prompt.option(.onThisMac)?.choice
    }

    private func row(_ option: SensitivePrompt.Option) -> some View {
        let highlighted = option.isEnabled && option.choice == highlightedChoice
        return HStack {
            Text(option.title)
            Spacer(minLength: 12)
            Text(option.choice.keyLabel)
                .font(.system(size: 12))
                .foregroundStyle(highlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.tertiary))
        }
        .font(.system(size: 13))
        .foregroundStyle(option.isEnabled ? (highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)) : AnyShapeStyle(.tertiary))
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 5).fill(highlighted ? Color.accentColor : .clear))
        .contentShape(Rectangle())
        .onTapGesture { if option.isEnabled { onChoose(option.choice) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(.isButton)
        .disabled(!option.isEnabled)
    }
}
