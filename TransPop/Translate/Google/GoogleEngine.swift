import Foundation
import Synchronization

/// The Google translation engine as the rest of the app sees it: translations, and dictionary
/// data for text that has some.
protocol GoogleTranslating: Translator {
    /// Dictionary data for a single word (other translations, definitions, phonetics), or nil
    /// when Google has none.
    func dictionary(for word: String, from: String, to: String) async throws -> WordInfo?
}

extension GoogleTranslating {
    func dictionary(for word: String, from: String, to: String) async throws -> WordInfo? {
        try await translate(word, from: from, to: to).word
    }
}

/// One of Google's endpoints behind the engine.
protocol GoogleEndpoint: Translator {
    var kind: GoogleEndpointKind { get }
    /// The phonetics of `word` alone; nil when there are none or the request failed.
    func phonetic(of word: String, from: String, to: String) async -> String?
}

nonisolated enum GoogleEndpointKind: String, Sendable {
    case translatePa = "translate-pa"
    case gtx
}

/// Google translations: `translate-pa` (newer model) first, gtx when it fails. Both are one engine,
/// "Google": the rest of the app doesn't know which endpoint answered, and when both fail the
/// engine has failed (the engine fallback to Apple then applies as for any Google failure).
/// See DESIGN.md → "Google `translate-pa` endpoint".
struct GoogleEngine: GoogleTranslating {
    /// Longest text treated as one dictionary word.
    nonisolated static let maxWordLength = 40

    private let translatePa: GoogleEndpoint
    private let gtx: GoogleEndpoint
    private let state: GoogleEndpointState
    private let now: @Sendable () -> Date
    /// Called once when Google rejects the bundled key (not again during the gtx week that follows).
    /// The app checks for updates then, since the fix is a release with a new key; this module doesn't
    /// know about updates.
    private let onKeyRejected: @Sendable () -> Void

    init(client: HTTPClient = URLSessionHTTPClient(), timeout: TimeInterval = 6,
         onKeyRejected: @escaping @Sendable () -> Void = {}) {
        self.init(translatePa: TranslatePaEndpoint(client: client, timeout: timeout),
                  gtx: GtxEndpoint(client: client, timeout: timeout), onKeyRejected: onKeyRejected)
    }

    init(translatePa: GoogleEndpoint, gtx: GoogleEndpoint,
         state: GoogleEndpointState = GoogleEndpointState(), now: @escaping @Sendable () -> Date = Date.init,
         onKeyRejected: @escaping @Sendable () -> Void = {}) {
        self.translatePa = translatePa
        self.gtx = gtx
        self.state = state
        self.now = now
        self.onKeyRejected = onKeyRejected
    }

    func translate(_ text: String, from: String, to: String, dictionary: Bool) async throws -> Translation {
        try await translateReportingEndpoint(text, from: from, to: to, dictionary: dictionary).translation
    }

    /// The translation and the endpoint that gave it (for debug output).
    func translateReportingEndpoint(_ text: String, from: String, to: String, dictionary: Bool = true) async throws
        -> (translation: Translation, endpoint: GoogleEndpointKind) {
        if state.usesTranslatePa(at: now()) {
            do {
                let translation = try await translate(text, from: from, to: to, dictionary: dictionary, with: translatePa)
                return (translation, .translatePa)
            } catch {
                try fallBackOrThrow(error)
                AppLog.print("[google] translate-pa failed (\(error)), asking gtx")
            }
        }
        // When gtx fails too, its error is the one shown: it was the last attempt.
        return (try await translate(text, from: from, to: to, dictionary: dictionary, with: gtx), .gtx)
    }

    /// gtx answers when `translate-pa` refused or failed at Google's end, not when the network
    /// itself failed or the request timed out (gtx would wait as long and fail the same way).
    private func fallBackOrThrow(_ error: Error) throws {
        switch error {
        case is CancellationError, TranslationError.offline, TranslationError.timedOut:
            throw error
        case TranslatePaError.keyRejected:
            // Requests in flight together may all be rejected; only the first one reports it.
            if state.keyRejected(at: now()) { onKeyRejected() }
        default:
            break
        }
    }

    /// One endpoint's translation. Google only returns phonetics for lowercase words ("floor" has
    /// them, "Floor" doesn't): for a capitalized word, the same endpoint is asked once more for the
    /// lowercase form's phonetics. Not for phrases, which often have none: they stay at one request
    /// (plan 17).
    private func translate(_ text: String, from: String, to: String, dictionary: Bool,
                           with endpoint: GoogleEndpoint) async throws -> Translation {
        var translation = try await endpoint.translate(text, from: from, to: to, dictionary: dictionary)
        let lowercased = text.lowercased()
        if var word = translation.word, word.phonetic == nil, lowercased != text, Self.isSingleWord(text) {
            word.phonetic = await endpoint.phonetic(of: lowercased, from: from, to: to)
            translation.word = word
        }
        return translation
    }

    /// One token of letters, short enough to be a dictionary word. Used where a request of its own is
    /// worth it only for a word: the dictionary next to an Apple translation, and phonetics. A Google
    /// translation asks for dictionary data whatever the text (plan 17).
    nonisolated static func isSingleWord(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxWordLength else { return false }
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return false }
        return trimmed.unicodeScalars.contains { CharacterSet.letters.contains($0) }
    }
}

/// After Google rejects the `translate-pa` key, the engine uses gtx alone for a week, or until
/// TransPop restarts (in memory only), so each translation doesn't spend a request on a key that
/// no longer works. The week covers a Mac where TransPop runs for weeks without a restart
/// (decided with the user, 2026-12-10).
nonisolated final class GoogleEndpointState: Sendable {
    static let gtxOnlyAfterRejectedKey: TimeInterval = 7 * 24 * 60 * 60

    private let rejectedAt = Mutex<Date?>(nil)

    func usesTranslatePa(at date: Date) -> Bool {
        rejectedAt.withLock { rejectedAt in
            guard let rejected = rejectedAt else { return true }
            guard date.timeIntervalSince(rejected) >= Self.gtxOnlyAfterRejectedKey else { return false }
            rejectedAt = nil
            return true
        }
    }

    /// Starts the gtx week. True when this rejection started it, false when one already had.
    @discardableResult
    func keyRejected(at date: Date) -> Bool {
        rejectedAt.withLock { rejectedAt in
            guard rejectedAt == nil else { return false }
            rejectedAt = date
            return true
        }
    }
}
