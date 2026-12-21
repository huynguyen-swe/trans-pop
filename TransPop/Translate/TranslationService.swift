import Foundation

/// What a translation produced, and which engine produced it.
struct TranslationOutcome {
    var translation: Translation
    var engine: TranslationEngineKind
    /// True when the primary engine failed and the other one answered.
    var usedFallback: Bool
}

/// Translates From → Into with the chosen engine, falls back to the other one on failure, and
/// adds dictionary data for single words (see DESIGN.md, "Engines" and "Direction rules").
struct TranslationService {
    let google: GoogleTranslating
    let apple: AppleTranslating
    let detector: LanguageDetecting
    let cache: TranslationCache?

    init(
        google: GoogleTranslating = GoogleEngine(),
        apple: AppleTranslating = AppleTranslator(),
        detector: LanguageDetecting = LanguageDetector(),
        cache: TranslationCache? = TranslationCache()
    ) {
        self.google = google
        self.apple = apple
        self.detector = detector
        self.cache = cache
    }

    /// Returns a cached result for the same text and settings when there is one.
    /// - Parameter dictionary: Whether an Apple translation of a single word also asks Google for
    ///   dictionary data. Live translation shows only the translation, so it doesn't.
    func translate(_ text: String, preferences: TranslationPreferences, dictionary: Bool = true) async throws -> TranslationOutcome {
        let key = TranslationCache.Key(text: text, preferences: preferences)
        if let cached = cache?.value(for: key) {
            return cached
        }
        let outcome = try await translateInPieces(text, preferences: preferences, dictionary: dictionary)
        if Self.isCacheable(outcome, text: text) {
            cache?.insert(outcome, for: key)
        }
        return outcome
    }

    /// Text the sensitive text check flagged (plan 6), with the engine the user picked for it: no
    /// cache (neither the text nor its result is kept), no fallback to the other engine, and no
    /// dictionary (for Apple, no Google dictionary request next to it).
    func translateFlagged(_ text: String, engine: TranslationEngineKind,
                          preferences: TranslationPreferences) async throws -> TranslationOutcome {
        var preferences = preferences
        preferences.engine = engine
        preferences.fallbackEnabled = false
        var outcome = try await translateInPieces(text, preferences: preferences, dictionary: false)
        outcome.translation.word = nil
        return outcome
    }

    /// Whether Apple can translate `text` with these settings on this Mac (an installed pair for
    /// the detected or chosen source). Detection and the check take ~10–25 ms.
    func appleCanTranslate(_ text: String, preferences: TranslationPreferences) async -> Bool {
        (try? await appleDirection(for: text, preferences)) != nil
    }

    /// Fallback answers aren't cached, so the primary engine is tried again next time; neither are
    /// single words whose dictionary data didn't arrive (it may have been a temporary failure).
    static func isCacheable(_ outcome: TranslationOutcome, text: String) -> Bool {
        if outcome.usedFallback { return false }
        if GoogleEngine.isSingleWord(text), outcome.translation.word == nil { return false }
        return true
    }

    /// Long text is translated piece by piece (one request at a time, to stay below rate limits)
    /// and joined; short text goes through in one request.
    /// - Parameter dictionary: Whether an Apple translation of a single word also asks Google for
    ///   dictionary data.
    private func translateInPieces(_ text: String, preferences: TranslationPreferences,
                                   dictionary: Bool) async throws -> TranslationOutcome {
        let pieces = TextChunker.chunks(text)
        guard pieces.count > 1 else { return try await translateUncached(text, preferences: preferences, dictionary: dictionary) }

        var translated: [String] = []
        var engines: Set<TranslationEngineKind> = []
        var usedFallback = false
        var detectedSource: String?
        for piece in pieces {
            try Task.checkCancellation()
            let outcome = try await translateUncached(piece, preferences: preferences, dictionary: dictionary)
            translated.append(Self.joinable(outcome.translation.text, after: piece))
            engines.insert(outcome.engine)
            usedFallback = usedFallback || outcome.usedFallback
            detectedSource = detectedSource ?? outcome.translation.detectedSource
        }
        let engine = engines.count == 1 ? engines.first! : preferences.engine.other
        return TranslationOutcome(
            translation: Translation(text: translated.joined().trimmingCharacters(in: .whitespacesAndNewlines), detectedSource: detectedSource, word: nil),
            engine: engine,
            usedFallback: usedFallback
        )
    }

    /// Engines trim trailing whitespace; put back the piece's paragraph break or space so the
    /// joined translation keeps its paragraphs.
    static func joinable(_ translation: String, after piece: String) -> String {
        let trimmed = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        if piece.hasSuffix("\n\n") { return trimmed + "\n\n" }
        if piece.hasSuffix("\n") { return trimmed + "\n" }
        return trimmed + " "
    }

    private func translateUncached(_ text: String, preferences: TranslationPreferences,
                                   dictionary: Bool) async throws -> TranslationOutcome {
        let primary = preferences.engine
        do {
            return TranslationOutcome(translation: try await run(primary, text, preferences, dictionary: dictionary),
                                      engine: primary, usedFallback: false)
        } catch is CancellationError {
            throw CancellationError()
        } catch let primaryError {
            guard preferences.fallbackEnabled else { throw primaryError }
            do {
                let translation = try await run(primary.other, text, preferences, dictionary: dictionary)
                return TranslationOutcome(translation: translation, engine: primary.other, usedFallback: true)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw primaryError
            }
        }
    }

    private func run(_ engine: TranslationEngineKind, _ text: String, _ preferences: TranslationPreferences,
                     dictionary: Bool) async throws -> Translation {
        switch engine {
        case .google: try await translateWithGoogle(text, preferences)
        case .apple: try await translateWithApple(text, preferences, dictionary: dictionary)
        }
    }

    // MARK: - Google

    /// The Google engine with the settings as they are; for a word its answer carries the
    /// dictionary data too.
    private func translateWithGoogle(_ text: String, _ preferences: TranslationPreferences) async throws -> Translation {
        try await google.translate(text, from: preferences.source.googleCode, to: preferences.target.googleCode)
    }

    // MARK: - Apple

    private func translateWithApple(_ text: String, _ preferences: TranslationPreferences,
                                    dictionary: Bool) async throws -> Translation {
        let (source, target) = try await appleDirection(for: text, preferences)
        if source == target {
            // Already in the target language; there is nothing to translate.
            return Translation(text: text, detectedSource: source.googleCode, word: nil)
        }

        // Dictionary data comes from the dictionary engine, in parallel with the Apple translation.
        let dictionaryTask: Task<WordInfo?, Never>? = dictionary && GoogleEngine.isSingleWord(text)
            ? Task { [google] in
                try? await google.dictionary(for: text, from: source.googleCode, to: target.googleCode)
            }
            : nil

        do {
            var translation = try await apple.translate(text, from: source, to: target)
            translation.word = await dictionaryTask?.value
            return translation
        } catch {
            dictionaryTask?.cancel()
            throw error
        }
    }

    /// Apple needs a concrete source language with an installed pack.
    private func appleDirection(for text: String, _ preferences: TranslationPreferences) async throws -> (Language, Language) {
        let into = preferences.target
        if let from = preferences.source.language {
            return (from, into)
        }

        // Detect first and check only that pair; scan every installed source only when unsure.
        if let detected = detector.detect(text) {
            if detected == into { return (into, into) }
            guard await apple.availability(from: detected, to: into) == .installed else {
                throw TranslationError.appleUnavailable(from: detected, to: into)
            }
            return (detected, into)
        }
        let installed = await apple.installedSources(into: into)
        guard let guess = detector.bestGuess(text, among: installed) else {
            throw TranslationError.engineUnavailable
        }
        return (guess, into)
    }
}
