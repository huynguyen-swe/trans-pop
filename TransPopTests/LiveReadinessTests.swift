import Foundation
import Testing
@testable import TransPop

/// Apple stand-in with a status per pair; `afterInvalidation` replaces the statuses once Settings
/// or the start check forgets the remembered ones (the user added the languages meanwhile).
final class StatusApple: AppleTranslating {
    var statuses: [String: AppleAvailability]
    var afterInvalidation: [String: AppleAvailability]?
    private(set) var invalidations = 0

    init(_ statuses: [(Language, Language, AppleAvailability)], afterInvalidation: [(Language, Language, AppleAvailability)]? = nil) {
        self.statuses = Dictionary(uniqueKeysWithValues: statuses.map { ("\($0.0.rawValue)>\($0.1.rawValue)", $0.2) })
        self.afterInvalidation = afterInvalidation.map { Dictionary(uniqueKeysWithValues: $0.map { ("\($0.0.rawValue)>\($0.1.rawValue)", $0.2) }) }
    }

    func availability(from source: Language, to target: Language) async -> AppleAvailability {
        statuses["\(source.rawValue)>\(target.rawValue)"] ?? .unsupported
    }

    func translate(_ text: String, from source: Language, to target: Language) async throws -> Translation {
        Translation(text: text, detectedSource: source.googleCode, word: nil)
    }

    func invalidateAvailability() {
        invalidations += 1
        if let afterInvalidation { statuses = afterInvalidation }
    }
}

@MainActor
struct LiveReadinessTests {
    private func preferences(_ source: SourceLanguage, _ target: Language, engine: TranslationEngineKind = .apple) -> TranslationPreferences {
        TranslationPreferences(source: source, target: target, engine: engine)
    }

    @Test func googleNeedsNothing() async {
        let apple = StatusApple([])
        #expect(await LiveReadiness.check(preferences(.language(.japanese), .vietnamese, engine: .google), apple: apple) == .ready)
        #expect(apple.invalidations == 0)
    }

    @Test func installedPairIsReadyWithoutRechecking() async {
        let apple = StatusApple([(.japanese, .vietnamese, .installed)])
        #expect(await LiveReadiness.check(preferences(.language(.japanese), .vietnamese), apple: apple) == .ready)
        #expect(apple.invalidations == 0)
    }

    @Test func missingLanguagesOfferTheDownload() async {
        let apple = StatusApple([(.japanese, .vietnamese, .needsDownload)])
        #expect(await LiveReadiness.check(preferences(.language(.japanese), .vietnamese), apple: apple)
            == .appleMissing(source: .japanese, target: .vietnamese, canDownload: true))
    }

    @Test func unsupportedPairOffersOnlyGoogle() async {
        let apple = StatusApple([])
        #expect(await LiveReadiness.check(preferences(.language(.khmer), .vietnamese), apple: apple)
            == .appleMissing(source: .khmer, target: .vietnamese, canDownload: false))
    }

    /// A remembered "needs download" is checked again: the user may have just added the languages.
    @Test func languagesAddedSinceAreFound() async {
        let apple = StatusApple([(.japanese, .vietnamese, .needsDownload)],
                                afterInvalidation: [(.japanese, .vietnamese, .installed)])
        #expect(await LiveReadiness.check(preferences(.language(.japanese), .vietnamese), apple: apple) == .ready)
        #expect(apple.invalidations == 1)
    }

    @Test func detectLanguageNeedsAnyInstalledPairIntoTheTarget() async {
        let ready = StatusApple([(.english, .vietnamese, .installed)])
        #expect(await LiveReadiness.check(preferences(.auto, .vietnamese), apple: ready) == .ready)
        let none = StatusApple([(.english, .vietnamese, .needsDownload)])
        #expect(await LiveReadiness.check(preferences(.auto, .vietnamese), apple: none)
            == .appleMissing(source: nil, target: .vietnamese, canDownload: true))
    }

    @Test func promptSaysWhatIsMissingAndWhatGoogleGets() {
        let download = LiveEnginePrompt(source: .japanese, target: .vietnamese, canDownload: true)
        #expect(download.title == "Apple can't translate Japanese → Vietnamese on this Mac yet.")
        #expect(download.detail.contains("each new subtitle line is sent to Google"))
        let unsupported = LiveEnginePrompt(source: .khmer, target: .vietnamese, canDownload: false)
        #expect(unsupported.title == "Apple can't translate Khmer → Vietnamese.")
        #expect(!unsupported.detail.contains("Get the languages"))
        #expect(LiveEnginePrompt(source: nil, target: .vietnamese, canDownload: true).title
            == "Apple can't translate into Vietnamese on this Mac yet.")
    }
}
