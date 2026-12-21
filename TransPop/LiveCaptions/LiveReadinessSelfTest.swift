#if DEBUG
import Foundation
import Speech
import SwiftUI
import Translation

/// `--selftest-live-readiness [--spoken <locale>] [--all-pairs]` (plan 13, M0): what this Mac has for
/// the live features with the saved settings, and how long each check takes. Prints the "Translate
/// from" language Vision can read, Apple's translation status for From → Into, and the speech
/// recognizers' status for the spoken language (default: "Translate from", else English). With
/// `--all-pairs`, Apple's status from every language into "Translate into", to find pairs that need
/// a download. Downloads nothing.
///
/// `--selftest-translation-prompt <from> <into>` (plan 13, M0): opens a small window with SwiftUI's
/// `.translationTask` for that pair and calls `prepareTranslation()`, to see whether macOS shows its
/// own download prompt from a menu bar app. The prompt asks the user; nothing downloads unless they
/// agree there. Run only with the user at the Mac.
@MainActor
enum LiveReadinessSelfTest {
    static func run(preferences: TranslationPreferences, liveEngine: LiveEngineChoice, apple: AppleTranslator) {
        Task {
            log("From \(preferences.source.displayName) → Into \(preferences.target.displayName), live engine \(liveEngine.displayName)")

            var started = ContinuousClock.now
            let supported = TextRecognizer.supportedLanguages
            let vision: String
            if let source = preferences.source.language {
                vision = TextRecognizer.match(source, in: supported).map { "reads \($0.maximalIdentifier)" } ?? "can't read \(source.displayName)"
            } else {
                vision = "detects the language"
            }
            log("vision: \(vision) (\(ms(ContinuousClock.now - started)), \(supported.count) languages)")

            started = ContinuousClock.now
            apple.invalidateAvailability()
            let availability = await apple.availability(from: preferences.source, to: preferences.target)
            log("apple translation \(preferences.source.displayName) → \(preferences.target.displayName): \(availability) (\(ms(ContinuousClock.now - started)))")

            let spoken = argument("--spoken").map(Locale.init(identifier:))
                ?? preferences.source.language.map { Locale(identifier: $0.appleIdentifier) }
                ?? Locale(identifier: "en_US")
            started = ContinuousClock.now
            log("speech: SpeechTranscriber.isAvailable \(SpeechTranscriber.isAvailable)")
            if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: spoken) {
                let status = await AssetInventory.status(forModules: [SpeechTranscriber(locale: locale, preset: .progressiveTranscription)])
                log("speech: SpeechTranscriber \(locale.identifier): \(status) (\(ms(ContinuousClock.now - started)))")
            } else {
                log("speech: SpeechTranscriber doesn't support \(spoken.identifier) (\(ms(ContinuousClock.now - started)))")
            }
            started = ContinuousClock.now
            if let locale = await DictationTranscriber.supportedLocale(equivalentTo: spoken) {
                let status = await AssetInventory.status(forModules: [DictationTranscriber(locale: locale, preset: .progressiveLongDictation)])
                log("speech: DictationTranscriber \(locale.identifier): \(status) (\(ms(ContinuousClock.now - started)))")
            } else {
                log("speech: DictationTranscriber doesn't support \(spoken.identifier) (\(ms(ContinuousClock.now - started)))")
            }

            if CommandLine.arguments.contains("--all-pairs") {
                for source in Language.allCases where source != preferences.target {
                    let status = await apple.availability(from: source, to: preferences.target)
                    log("pair \(source.rawValue) → \(preferences.target.rawValue): \(status)")
                }
            }
            exit(0)
        }
    }

    private static var promptWindow: NSWindow?

    static func prompt(from source: String, to target: String) {
        let view = PromptView(source: Locale.Language(identifier: source), target: Locale.Language(identifier: target))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 120), styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "Translation languages"
        window.contentView = NSHostingView(rootView: view)
        window.center()
        window.isReleasedWhenClosed = false
        promptWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        log("window shown; asking for \(source) → \(target)")
    }

    private struct PromptView: View {
        let source: Locale.Language
        let target: Locale.Language
        @State private var state = "Preparing…"

        var body: some View {
            Text(state)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .translationTask(source: source, target: target) { session in
                    let started = ContinuousClock.now
                    let before = await LanguageAvailability().status(from: source, to: target)
                    LiveReadinessSelfTest.log("status before: \(before)")
                    // The framework hands the session to this main-actor closure; calling it from here is
                    // how Apple's own samples use it, but Swift 6 can't see that it stays here.
                    nonisolated(unsafe) let session = session
                    do {
                        try await session.prepareTranslation()
                        let after = await LanguageAvailability().status(from: source, to: target)
                        LiveReadinessSelfTest.log("prepareTranslation returned after \(LiveReadinessSelfTest.ms(ContinuousClock.now - started)); status after: \(after)")
                        state = "Done: \(after)"
                    } catch {
                        LiveReadinessSelfTest.log("prepareTranslation failed after \(LiveReadinessSelfTest.ms(ContinuousClock.now - started)): \(error)")
                        state = "Failed: \(error.localizedDescription)"
                    }
                }
        }
    }

    private static func argument(_ name: String) -> String? {
        guard let index = CommandLine.arguments.firstIndex(of: name), CommandLine.arguments.indices.contains(index + 1) else { return nil }
        return CommandLine.arguments[index + 1]
    }

    nonisolated static func log(_ message: String) {
        AppLog.print(String(format: "[readiness] %.3f ", Date().timeIntervalSince1970) + message)
    }

    nonisolated static func ms(_ duration: Duration) -> String {
        "\(Int((Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000).rounded())) ms"
    }
}
#endif
