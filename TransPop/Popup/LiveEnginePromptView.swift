import SwiftUI

/// The popup shown when live translation starts with Apple as its engine and Apple can't translate
/// the pair on this Mac (plan 13, mockup board 4): what is missing, and the choices. Live
/// translation never switches to Google on its own, so the user picks here; nothing is drawn or
/// sent until they do. Gray text uses `PopupGray` (see `SensitivePromptView`).
struct LiveEnginePromptView: View {
    var prompt: LiveEnginePrompt
    var onChoose: (LiveEnginePromptChoice) -> Void

    static let width = PopupContentView.maxWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(.orange))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(prompt.title)
                        .font(.system(size: 13, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(prompt.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(PopupGray.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // One row when the buttons fit the popup's width; stacked full width otherwise (as macOS
            // alerts do with three buttons), the main one on top, so no label is cut.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    ForEach(choices.reversed(), id: \.self) { button($0).fixedSize() }
                }
                VStack(spacing: 6) {
                    ForEach(choices, id: \.self) { button($0, fillsWidth: true) }
                }
            }
            .controlSize(.regular)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// The main choice first (top when stacked, right in a row).
    private var choices: [LiveEnginePromptChoice] {
        (prompt.canDownload ? [.getLanguages] : []) + [.useGoogleThisTime, .cancel]
    }

    @ViewBuilder private func button(_ choice: LiveEnginePromptChoice, fillsWidth: Bool = false) -> some View {
        let label = Text(Self.title(choice)).frame(maxWidth: fillsWidth ? .infinity : nil)
        if choice == .getLanguages {
            Button { onChoose(choice) } label: { label }
                .buttonStyle(.borderedProminent)
                .accessibilityHint("Opens Translation Languages in System Settings")
        } else {
            Button { onChoose(choice) } label: { label }
        }
    }

    private static func title(_ choice: LiveEnginePromptChoice) -> String {
        switch choice {
        case .cancel: "Cancel"
        case .useGoogleThisTime: "Use Google This Time"
        case .getLanguages: "Get Languages…"
        }
    }
}
