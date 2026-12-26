import Foundation

/// Decides when the text read in a live area has really changed (plan 10). Since plan 14 the app uses
/// `RollingText`, which does the same for ordinary subtitles; this is what its tests compare it with.
///
/// In a video every frame differs, so a changed image is no signal. Instead each frame's text is
/// compared with the text on screen: a new text, or no text, has to read the same on two frames
/// in a row before it counts. That skips subtitles caught while fading in or out and a single
/// frame that OCR misread.
nonisolated struct LiveTextTracker: Sendable {
    enum Change: Equatable, Sendable {
        /// A new text to translate and show (as read, trimmed).
        case show(String)
        /// The area has no text any more: hide the translation.
        case clear
    }

    /// The comparison key of the text that is showing (nil: nothing showing).
    private var shownKey: String?
    /// A text seen once that differs from the one showing, waiting for a second read.
    private var candidate: (key: String?, text: String)?

    /// Feeds the text read from one frame. Returns a change when it is confirmed, otherwise nil.
    mutating func observe(_ text: String) -> Change? {
        let trimmed = Self.collapsingWhitespace(text)
        let key = Self.key(for: trimmed)

        guard key != shownKey else {
            candidate = nil
            return nil
        }
        guard let waiting = candidate, waiting.key == key else {
            candidate = (key, trimmed)
            return nil
        }
        candidate = nil
        shownKey = key
        return key == nil ? .clear : .show(trimmed)
    }

    /// Forgets everything, as after the area moved.
    mutating func reset() {
        shownKey = nil
        candidate = nil
    }

    /// Runs of whitespace (OCR line breaks included) become one space.
    static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Two reads of the same subtitle can differ in case and in the punctuation OCR picks up at
    /// the edges; neither changes the meaning enough to translate again. Nil when nothing is left
    /// (no text, or only punctuation such as "...").
    static func key(for text: String) -> String? {
        let key = text.lowercased().filter { !$0.isPunctuation && !$0.isWhitespace }
        return key.isEmpty ? nil : key
    }
}
