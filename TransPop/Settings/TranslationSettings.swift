import AppKit
import SwiftUI

/// Settings → Translation: the languages, and the engines for translating and for the dictionary.
struct TranslationSettings: View {
    let settings: AppSettings
    let appleAvailability: AppleAvailability

    private var preferences: TranslationPreferences { settings.preferences }

    var body: some View {
        Form {
            Section("Languages") {
                LanguagePicker(title: "Translate from", selection: preferences.source, includesDetect: true) { choice in
                    settings.setSource(choice)
                }
                LanguagePicker(title: "Translate into", selection: .language(preferences.target), includesDetect: false) { choice in
                    if let language = choice.language { settings.setTarget(language) }
                }
            }

            Section("Engines") {
                Picker(selection: Binding(get: { preferences.engine }, set: settings.setEngine)) {
                    Text(TranslationEngineKind.google.displayName).tag(TranslationEngineKind.google)
                    switch appleAvailability {
                    case .installed:
                        Text(TranslationEngineKind.apple.displayName).tag(TranslationEngineKind.apple)
                    case .needsDownload:
                        Text("\(TranslationEngineKind.apple.displayName) · needs download")
                            .tag(TranslationEngineKind.apple)
                            .selectionDisabled()
                    case .unsupported:
                        EmptyView()
                    }
                } label: {
                    Text("Translation engine")
                    if let note = engineHint {
                        Text(note)
                    }
                }
                if appleAvailability == .needsDownload {
                    Button("Open Translation Languages…") {
                        NSWorkspace.shared.open(AppleTranslator.languagesSettingsURL)
                    }
                }
                Toggle(isOn: Binding(get: { preferences.fallbackEnabled }, set: settings.setFallbackEnabled)) {
                    Text("Use the other translation engine when one fails")
                    Text("One-off translations only, e.g. when Google is rate-limited or you are offline. Live translation, Fix grammar and Polish never switch engines.")
                }
                Picker(selection: Binding(get: { preferences.dictionaryEngine }, set: settings.setDictionaryEngine)) {
                    ForEach(DictionaryEngineKind.allCases, id: \.self) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                } label: {
                    Text("Dictionary engine")
                    Text("For words and phrases that have a dictionary entry.")
                }
            }
        }
    }

    private var engineHint: String? {
        if let note = settings.engineNote { return note }
        if appleAvailability == .needsDownload {
            return "To use Apple, download the languages in System Settings → General → Language & Region → Translation Languages."
        }
        return nil
    }
}
