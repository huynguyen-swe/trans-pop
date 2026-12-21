import Foundation

/// Whether the live engine can translate From → Into on this Mac, checked when live translation
/// starts and before an area is drawn (plan 13). Only Apple can be missing something: its
/// languages for the pair. Live translation never switches to Google on its own; the popup asks.
nonisolated enum LiveReadiness: Equatable, Sendable {
    case ready
    /// Apple is the live engine but can't translate the pair here. `source` is nil for "Detect
    /// language" (no installed pair translates into `target`). `canDownload` when Apple supports
    /// the pair and only its languages are missing.
    case appleMissing(source: Language?, target: Language, canDownload: Bool)

    /// Costs one status check (~12 ms, remembered for the session). A remembered answer other than
    /// installed is checked again, since the user may have added the languages since.
    @MainActor static func check(_ preferences: TranslationPreferences, apple: AppleTranslating) async -> LiveReadiness {
        guard preferences.engine == .apple else { return .ready }
        var status = await apple.availability(from: preferences.source, to: preferences.target)
        if status != .installed {
            apple.invalidateAvailability()
            status = await apple.availability(from: preferences.source, to: preferences.target)
        }
        switch status {
        case .installed: return .ready
        case .needsDownload: return .appleMissing(source: preferences.source.language, target: preferences.target, canDownload: true)
        case .unsupported: return .appleMissing(source: preferences.source.language, target: preferences.target, canDownload: false)
        }
    }
}

/// What the popup asks when Apple can't translate for live translation (mockup board 4).
nonisolated struct LiveEnginePrompt: Equatable, Sendable {
    var title: String
    var detail: String
    /// "Get Languages…" is offered: Apple supports the pair, its languages aren't downloaded.
    var canDownload: Bool

    init(source: Language?, target: Language, canDownload: Bool) {
        let pair = source.map { "\($0.displayName) → \(target.displayName)" } ?? "into \(target.displayName)"
        title = canDownload ? "Apple can't translate \(pair) on this Mac yet." : "Apple can't translate \(pair)."
        detail = canDownload
            ? "Get the languages from Apple, or use Google for this run: each new subtitle line is sent to Google."
            : "Use Google for this run: each new subtitle line is sent to Google."
        self.canDownload = canDownload
    }
}

/// The buttons of `LiveEnginePrompt`.
nonisolated enum LiveEnginePromptChoice: Hashable, Sendable {
    case cancel
    /// Google for this run only; not remembered, the next run checks again.
    case useGoogleThisTime
    /// Opens System Settings → General → Language & Region → Translation Languages.
    case getLanguages
}
