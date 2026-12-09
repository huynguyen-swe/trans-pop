import SwiftUI

/// The popup shown instead of sending text that looks sensitive (plan 6): what was found, a short
/// excerpt with the secret hidden, and the choices. ↑ ↓ and the pointer move the highlight; Return
/// runs the highlighted choice ("on this Mac" at first), so ↩ is shown on that row. ⌘↩ and ⇧⌘↩ run
/// their choices directly and are shown on them otherwise.
///
/// Gray text uses `PopupGray` rather than SwiftUI's `.secondary` / `.tertiary`: on the popup's
/// material those are drawn vibrant, blended with what is behind the popup, and over a dark window
/// they came out nearly black (seen live 2026-12-09; snapshots draw a solid background and didn't
/// show it).
struct SensitivePromptView: View {
    var prompt: SensitivePrompt
    var onChoose: (SensitiveChoice) -> Void
    /// The pointer moved over a choice.
    var onHover: (SensitiveChoice) -> Void = { _ in }
    /// Back to the text read from a screen area; nil when not offered.
    var onBack: (() -> Void)?

    static let width = PopupContentView.maxWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                badge
                VStack(alignment: .leading, spacing: 2) {
                    Text(prompt.title)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let detail = prompt.detail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(PopupGray.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let excerpt = prompt.excerpt, !prompt.isProblem {
                        // The user's own text, set apart from the app's words.
                        Text(excerpt)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(PopupGray.secondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary.opacity(0.6)))
                            .padding(.top, 4)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.top, 6)
            .padding(.bottom, 8)

            // Sets the choices apart from the warning: on the popup's material the two had the same
            // weight and color.
            Divider().padding(.horizontal, 8)
            Text("Choose what to do")
                .font(.system(size: 11))
                .foregroundStyle(PopupGray.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 3)

            ForEach(Array(prompt.options.enumerated()), id: \.offset) { _, option in
                row(option)
                if let note = option.note, !option.isEnabled {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(PopupGray.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 3)
                }
            }

            HStack(spacing: 12) {
                if let onBack {
                    Button(action: onBack) { KeyHintLabel(title: "‹ Back", key: KeyHintLabel.back) }
                        .buttonStyle(.link)
                        .accessibilityLabel("Back to the text read from the screen area")
                }
                Spacer(minLength: 0)
                Text("↑↓ to move · Esc to close")
                    .foregroundStyle(PopupGray.tertiary)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 10)
            .padding(.top, 6)
        }
        .padding(5)
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// A lock on a light orange circle; a warning sign on a light red one after a choice failed.
    private var badge: some View {
        let tint: Color = prompt.isProblem ? .red : .orange
        return Image(systemName: prompt.isProblem ? "exclamationmark.triangle" : "lock")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 28, height: 28)
            .background(Circle().fill(tint.opacity(0.15)))
            .accessibilityHidden(true)
    }

    /// What Return runs (see `SensitivePrompt.highlighted`).
    private var highlightedChoice: SensitiveChoice? {
        prompt.highlighted
    }

    private func row(_ option: SensitivePrompt.Option) -> some View {
        let highlighted = option.isEnabled && option.choice == highlightedChoice
        return HStack {
            // One line: a long LLM host is shortened in the middle.
            Text(option.title)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 12)
            Text(highlighted ? SensitiveChoice.returnKeyLabel : option.choice.directKeyLabel ?? "")
                .font(.system(size: 12))
                .foregroundStyle(highlighted ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(PopupGray.tertiary))
        }
        .font(.system(size: 13))
        .foregroundStyle(option.isEnabled ? (highlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary)) : AnyShapeStyle(PopupGray.tertiary))
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 5).fill(highlighted ? Color.accentColor : .clear))
        .contentShape(Rectangle())
        .onHover { inside in if inside, option.isEnabled { onHover(option.choice) } }
        .onTapGesture { if option.isEnabled { onChoose(option.choice) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(.isButton)
        .disabled(!option.isEnabled)
    }
}

/// The system's secondary and tertiary label grays for the current appearance, as plain colors.
/// SwiftUI's `.secondary` / `.tertiary` (and the system label colors themselves) are drawn vibrant on
/// a visual effect material, so their shade follows the windows behind the popup.
enum PopupGray {
    static let secondary = Color(nsColor: plain(.secondaryLabelColor))
    static let tertiary = Color(nsColor: plain(.tertiaryLabelColor))

    /// `color` resolved for each appearance into ordinary RGB, which AppKit doesn't draw vibrant.
    private static func plain(_ color: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            var resolved = color
            appearance.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.sRGB) ?? color
            }
            return resolved
        }
    }
}
