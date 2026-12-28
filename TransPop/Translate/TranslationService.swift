import Foundation

/// What a translation produced, and which engine produced it.
struct TranslationOutcome {
    var translation: Translation
    var engine: TranslationEngineKind
    /// True when the primary engine failed and the other one answered.
    var usedFallback: Bool
}

/// Translates From → Into with the chosen engine, falls back to the other one on failure, and
/// adds dictionary data for text that has some (see DESIGN.md, "Engines" and "Direction rules").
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
    /// - Parameters:
    ///   - dictionary: Whether to get dictionary data too: in the same request with Google, whatever
    ///     the text; in a request to Google of its own next to an Apple translation, for single words
    ///     only (plan 17). Live translation shows only the translation, so it doesn't ask.
    ///   - onTranslation: Called with Apple's translation when it is ready before its dictionary data,
    ///     so it can be shown at once. The outcome returned later is the same with the data, if any.
    func translate(_ text: String, preferences: TranslationPreferences, dictionary: Bool = true,
                   onTranslation: ((Translation) -> Void)? = nil) async throws -> TranslationOutcome {
        let key = TranslationCache.Key(text: text, preferences: preferences, dictionary: dictionary)
        if let cached = cache?.value(for: key) {
            return cached
        }
        let outcome = try await translateInPieces(text, preferences: preferences, dictionary: dictionary, onTranslation: onTranslation)
        if Self.isCacheable(outcome, text: text, dictionary: dictionary) {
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
    /// words Apple translated whose dictionary data didn't arrive (its request may have failed for a
    /// moment). A Google translation without dictionary data says there is none.
    static func isCacheable(_ outcome: TranslationOutcome, text: String, dictionary: Bool) -> Bool {
        if outcome.usedFallback { return false }
        if outcome.engine == .apple, asksGoogleForDictionary(text, dictionary), outcome.translation.word == nil { return false }
        return true
    }

    /// Whether an Apple translation of `text` asks Google for dictionary data: single words only.
    /// Most longer selections have none, so the request would be wasted, and their text would leave the
    /// Mac for it (plan 17).
    private static func asksGoogleForDictionary(_ text: String, _ dictionary: Bool) -> Bool {
        dictionary && GoogleEngine.isSingleWord(text)
    }

    /// Long text is translated piece by piece (one request at a time, to stay below rate limits)
    /// and joined, without dictionary data; short text goes through in one request.
    private func translateInPieces(_ text: String, preferences: TranslationPreferences, dictionary: Bool,
                                   onTranslation: ((Translation) -> Void)? = nil) async throws -> TranslationOutcome {
        let pieces = TextChunker.chunks(text)
        guard pieces.count > 1 else {
            return try await translateUncached(text, preferences: preferences, dictionary: dictionary, onTranslation: onTranslation)
        }

        var translated: [String] = []
        var engines: Set<TranslationEngineKind> = []
        var usedFallback = false
        var detectedSource: String?
        for piece in pieces {
            try Task.checkCancellation()
            let outcome = try await translateUncached(piece, preferences: preferences, dictionary: false)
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

    private func translateUncached(_ text: String, preferences: TranslationPreferences, dictionary: Bool,
                                   onTranslation: ((Translation) -> Void)? = nil) async throws -> TranslationOutcome {
        let primary = preferences.engine
        do {
            return TranslationOutcome(translation: try await run(primary, text, preferences, dictionary: dictionary, onTranslation: onTranslation),
                                      engine: primary, usedFallback: false)
        } catch is CancellationError {
            throw CancellationError()
        } catch let primaryError {
            guard preferences.fallbackEnabled else { throw primaryError }
            do {
                let translation = try await run(primary.other, text, preferences, dictionary: dictionary, onTranslation: onTranslation)
                return TranslationOutcome(translation: translation, engine: primary.other, usedFallback: true)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw primaryError
            }
        }
    }

    private func run(_ engine: TranslationEngineKind, _ text: String, _ preferences: TranslationPreferences,
                     dictionary: Bool, onTranslation: ((Translation) -> Void)?) async throws -> Translation {
        switch engine {
        case .google: try await translateWithGoogle(text, preferences, dictionary: dictionary)
        case .apple: try await translateWithApple(text, preferences, dictionary: dictionary, onTranslation: onTranslation)
        }
    }

    // MARK: - Google

    /// The Google engine with the settings as they are; its answer carries the dictionary data too.
    private func translateWithGoogle(_ text: String, _ preferences: TranslationPreferences,
                                     dictionary: Bool) async throws -> Translation {
        try await google.translate(text, from: preferences.source.googleCode, to: preferences.target.googleCode,
                                   dictionary: dictionary)
    }

    // MARK: - Apple

    private func translateWithApple(_ text: String, _ preferences: TranslationPreferences,
                                    dictionary: Bool, onTranslation: ((Translation) -> Void)?) async throws -> Translation {
        let (source, target) = try await appleDirection(for: text, preferences)
        if source == target {
            // Already in the target language; there is nothing to translate.
            return Translation(text: text, detectedSource: source.googleCode, word: nil)
        }

        // Dictionary data comes from the dictionary engine, in parallel with the Apple translation.
        let dictionaryTask: Task<WordInfo?, Never>? = Self.asksGoogleForDictionary(text, dictionary)
            ? Task { [google] in
                try? await google.dictionary(for: text, from: source.googleCode, to: target.googleCode)
            }
            : nil

        do {
            var translation = try await apple.translate(text, from: source, to: target)
            if let dictionaryTask {
                try Task.checkCancellation()
                onTranslation?(translation)
                // Closing the popup meanwhile stops this request too.
                translation.word = await withTaskCancellationHandler {
                    await dictionaryTask.value
                } onCancel: {
                    dictionaryTask.cancel()
                }
            }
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
