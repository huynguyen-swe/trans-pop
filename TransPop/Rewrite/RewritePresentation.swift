import Foundation

/// What the popup shows for a rewrite result (fix grammar, polish, …). Each feature builds one
/// from its own result; the popup draws any of them the same way.
nonisolated struct RewritePresentation: Equatable, Sendable {
    /// A link under a note; the popup decides what it opens.
    enum NoteLink: Equatable, Sendable {
        case appleIntelligenceSettings
        case transPopSettings
    }

    struct Note: Equatable, Sendable {
        var text: String
        var link: NoteLink?
    }

    /// The text that was rewritten (trimmed).
    var input: String
    /// The rewritten text; Copy, ⌘C and Replace always use this, never the marked view.
    var output: String
    var segments: [TextDiff.Segment]
    /// Marked changes (true) or the clean text (false).
    var showsChanges: Bool
    /// Whether the footer offers "Show changes" / "Hide changes" (else it shows the change count).
    var canToggleChanges: Bool
    /// Shown instead of the text when nothing changed, e.g. "No mistakes found.".
    var noChangesMessage: String
    var note: Note?

    init(input: String, output: String, showsChanges: Bool, canToggleChanges: Bool,
         noChangesMessage: String, note: Note? = nil) {
        self.input = input
        self.output = output
        self.segments = TextDiff.segments(from: input, to: output)
        self.showsChanges = showsChanges
        self.canToggleChanges = canToggleChanges
        self.noChangesMessage = noChangesMessage
        self.note = note
    }

    var hasChanges: Bool { input != output }
    var changeCount: Int { TextDiff.changeCount(segments) }

    /// "1 change", "4 changes".
    var changeCountLabel: String {
        changeCount == 1 ? "1 change" : "\(changeCount) changes"
    }

    var toggleTitle: String { showsChanges ? "Hide changes" : "Show changes" }
}
