import CoreGraphics
import CoreVideo
import Foundation
import Vision

enum TextRecognitionError: LocalizedError, Equatable {
    case unsupportedLanguage(Language)

    var errorDescription: String? {
        switch self {
        case .unsupportedLanguage(let language):
            "Text in \(language.displayName) can't be read from the screen. Set “Translate from” to Detect language or another language."
        }
    }
}

/// Reads text in an image on the Mac with Vision's document recognizer, which returns paragraphs in
/// reading order with their lines already joined (with spaces, or without for Chinese and Japanese).
nonisolated enum TextRecognizer {
    /// Returns the paragraphs separated by blank lines, or an empty string when there is no text.
    /// Waits for `ModelWarmUp` first; cancelling stops the wait and this request, not the warm-up.
    static func recognize(_ image: CGImage, preferences: TranslationPreferences) async throws -> String {
        await ModelWarmUp.shared.waitUntilDone()
        try Task.checkCancellation()

        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.useLanguageCorrection = true
        if let languages = try recognitionLanguages(for: preferences, supported: supportedLanguages) {
            request.textRecognitionOptions.recognitionLanguages = languages
            request.textRecognitionOptions.automaticallyDetectLanguage = false
        } else {
            request.textRecognitionOptions.automaticallyDetectLanguage = true
        }

        let documents = try await request.perform(on: image)
        return documents
            .flatMap { observation in
                let paragraphs = observation.document.paragraphs.map(\.transcript)
                return paragraphs.isEmpty ? [observation.document.text.transcript] : paragraphs
            }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    /// One line read from a live area frame (plan 10).
    struct Line: Equatable, Sendable {
        var text: String
        /// The line's height as a fraction of the frame's height.
        var height: CGFloat
    }

    /// Reads the lines in a live area frame, top to bottom, with Vision's line recognizer: as exact
    /// as the document recognizer on subtitles at the same cost, and it gives each line's height
    /// (measured 2026-12-13, plan 10 → "M0 results"). `languages` come from `recognitionLanguages`.
    static func readLines(_ frame: sending CVPixelBuffer, languages: [Locale.Language]?) async throws -> [Line] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if let languages {
            request.recognitionLanguages = languages
        } else {
            request.automaticallyDetectsLanguage = true
        }
        return try await request.perform(on: frame)
            .sorted { $0.boundingBox.origin.y > $1.boundingBox.origin.y }
            .compactMap { observation in
                guard let text = observation.topCandidates(1).first?.string else { return nil }
                return Line(text: text, height: observation.boundingBox.height)
            }
    }

    static var supportedLanguages: [Locale.Language] {
        RecognizeTextRequest().supportedRecognitionLanguages
    }

    /// The languages to read, or nil to let Vision detect them ("Translate from" is Detect language).
    static func recognitionLanguages(for preferences: TranslationPreferences, supported: [Locale.Language]) throws -> [Locale.Language]? {
        guard let source = preferences.source.language else { return nil }
        guard let sourceLanguage = match(source, in: supported) else {
            throw TextRecognitionError.unsupportedLanguage(source)
        }
        return [sourceLanguage]
    }

    /// Vision's entry for `language`, compared by language code and script (regions differ, e.g. "vi-VT").
    static func match(_ language: Language, in supported: [Locale.Language]) -> Locale.Language? {
        let wanted = Locale.Language(identifier: language.appleIdentifier)
        return supported.first {
            $0.languageCode == wanted.languageCode && script(of: $0) == script(of: wanted)
        }
    }

    /// The script, filled in when the identifier leaves it out ("zh-Hans" → Hans, "vi" → Latn).
    private static func script(of language: Locale.Language) -> Locale.Script? {
        Locale.Language(identifier: language.maximalIdentifier).script
    }
}
