import SwiftUI

/// Settings → Live translation: its engine, and how the translation looks over the screen area.
struct LiveTranslationSettings: View {
    @Bindable var settings: AppSettings
    let appleAvailability: AppleAvailability

    private var preferences: TranslationPreferences { settings.preferences }

    var body: some View {
        Form {
            Section("Engine") {
                Picker(selection: $settings.liveEngine) {
                    ForEach(LiveEngineChoice.allCases, id: \.self) { choice in
                        if choice == .apple, appleAvailability != .installed {
                            Text(choice.displayName + (appleAvailability == .needsDownload ? " · needs download" : " · not available"))
                                .tag(choice)
                                .selectionDisabled()
                        } else {
                            Text(choice.displayName).tag(choice)
                        }
                    }
                } label: {
                    Text("Live translation engine")
                    let usesGoogle = settings.liveUsesGoogle
                    if settings.livePreferences.engine == .apple, appleAvailability != .installed {
                        Text("Apple can't translate \(preferences.source.displayName) → \(preferences.target.displayName) on this Mac yet. Live translation asks what to do when it starts.")
                    } else if !usesGoogle {
                        Text("Apple translates on this Mac; Google gets one request per subtitle line, and several per sentence of automatic captions.")
                    }
                    if usesGoogle {
                        Text("\(Image(systemName: "exclamationmark.triangle.fill")) Live translation asks Google for every new subtitle line, and several times per sentence of automatic captions, so Google may limit TransPop for a while during a long video. Apple has no limit.")
                            .foregroundStyle(SettingsView.warningColor)
                    }
                }
            }

            Section("Appearance") {
                Picker(selection: $settings.liveDisplay) {
                    ForEach(LiveDisplay.allCases, id: \.self) { display in
                        Text(display.displayName).tag(display)
                    }
                } label: {
                    Text("Text to show")
                    Text("Choose whether the original text also appears above the translation.")
                }
                Toggle(isOn: $settings.liveDarkensArea) {
                    Text("Dark background")
                    Text("Covers the area you selected, so the original text doesn't show behind the translation. It clears while the pointer is over the area, so you can adjust it and use the video's controls.")
                }
                LabeledContent {
                    HStack {
                        // Whole steps of 5 %, without the marks a stepped slider draws.
                        Slider(value: Binding(get: { settings.liveFillTransparency },
                                              set: { settings.liveFillTransparency = ($0 * 20).rounded() / 20 }),
                               in: AppSettings.liveFillTransparencyRange) { Text("Background transparency") }
                            .labelsHidden()
                            .frame(width: 140)
                        Text(settings.liveFillTransparency, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                } label: {
                    Text("Background transparency")
                    Text("0% is solid black. Higher values let more of the video show through.")
                }
                .disabled(!settings.liveDarkensArea)
            }
        }
    }
}
