import Foundation
import Translation

/// Availability of Apple's translation for a language pair.
nonisolated enum AppleAvailability: Equatable, Sendable {
    case installed
    case needsDownload
    case unsupported
}

protocol AppleTranslating {
    func availability(from source: Language, to target: Language) async -> AppleAvailability
    func translate(_ text: String, from source: Language, to target: Language) async throws -> Translation
    /// Forget remembered availability, e.g. when Settings opens (packs may have changed).
    func invalidateAvailability()
}

extension AppleTranslating {
    /// For "Detect language": the best status of any pair translating into `target`.
    func availability(from source: SourceLanguage, to target: Language) async -> AppleAvailability {
        if let language = source.language {
            return await availability(from: language, to: target)
        }
        var best = AppleAvailability.unsupported
        for language in Language.allCases where language != target {
            switch await availability(from: language, to: target) {
            case .installed: return .installed
            case .needsDownload: best = .needsDownload
            case .unsupported: break
            }
        }
        return best
    }

    /// Source languages that have an installed pack into `target`.
    func installedSources(into target: Language) async -> [Language] {
        var result: [Language] = []
        for language in Language.allCases where language != target {
            if await availability(from: language, to: target) == .installed {
                result.append(language)
            }
        }
        return result
    }
}

/// Apple's Translation framework with the language models macOS reports as installed.
/// `LanguageAvailability` can report a pair as installed even when System Settings → Translation
/// Languages lists those languages as downloadable, and such pairs do translate with the network
/// off (observed 2026-11-30); trust `LanguageAvailability`, not that list.
///
/// Each status check costs ~10–25 ms, so results are remembered for the session (packs rarely
/// change) and forgotten when Settings opens or a translation fails.
struct AppleTranslator: AppleTranslating {
    private let store = AvailabilityStore()

    func availability(from source: Language, to target: Language) async -> AppleAvailability {
        if let known = store.value(source, target) {
            return known
        }
        let availability: AppleAvailability =
            switch await LanguageAvailability().status(from: source.localeLanguage, to: target.localeLanguage) {
            case .installed: .installed
            case .supported: .needsDownload
            case .unsupported: .unsupported
            @unknown default: .unsupported
            }
        store.set(availability, source, target)
        return availability
    }

    func invalidateAvailability() {
        store.removeAll()
    }

    func translate(_ text: String, from source: Language, to target: Language) async throws -> Translation {
        guard await availability(from: source, to: target) == .installed else {
            throw TranslationError.appleUnavailable(from: source, to: target)
        }
        let session = TranslationSession(installedSource: source.localeLanguage, target: target.localeLanguage)
        do {
            let response = try await session.translate(text)
            return Translation(text: response.targetText, detectedSource: source.googleCode, word: nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The remembered status may be stale (pack removed); check again next time.
            store.removeAll()
            throw TranslationError.engineFailed
        }
    }
}

extension AppleTranslator {
    /// System Settings → General → Language & Region → Translation Languages, where the user gets
    /// Apple's languages (TransPop never downloads them itself).
    static let languagesSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension")!
}

/// Remembered availability per pair, for the session.
private final class AvailabilityStore {
    private var values: [String: AppleAvailability] = [:]

    func value(_ source: Language, _ target: Language) -> AppleAvailability? {
        values[key(source, target)]
    }

    func set(_ availability: AppleAvailability, _ source: Language, _ target: Language) {
        values[key(source, target)] = availability
    }

    func removeAll() {
        values.removeAll()
    }

    private func key(_ source: Language, _ target: Language) -> String {
        "\(source.rawValue)>\(target.rawValue)"
    }
}
