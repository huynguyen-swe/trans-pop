import Foundation

/// What the user can do with text the sensitive text check flagged (plan 6).
nonisolated enum SensitiveChoice: CaseIterable, Sendable {
    /// ↩: Apple Translation / Apple Intelligence; nothing leaves the Mac.
    case onThisMac
    /// ⌘↩: send it with the sensitive parts replaced by placeholders.
    case hideAndSend
    /// ⇧⌘↩: send it as it is.
    case sendAnyway

    /// The key hint shown next to the choice.
    var keyLabel: String {
        switch self {
        case .onThisMac: "↩"
        case .hideAndSend: "⌘↩"
        case .sendAnyway: "⇧⌘↩"
        }
    }
}

/// The work waiting on the user's choice.
nonisolated enum SensitiveWork: Equatable, Sendable {
    case translate
    case fixGrammar
    case polish
}

/// The popup shown instead of sending flagged text: what was found, where, and the three choices.
nonisolated struct SensitivePrompt: Equatable, Sendable {
    struct Option: Equatable, Sendable {
        var choice: SensitiveChoice
        var title: String
        var isEnabled: Bool
    }

    /// In bold: "Looks like an API key", or, after a choice failed, why.
    var title: String
    /// Under the title: "Nothing has been sent yet.", or what happened to the text after a failure.
    var detail: String?
    /// A choice failed: shown with a warning sign instead of the lock.
    var isProblem = false
    /// A short piece of the text around the first finding, the secret itself mostly hidden.
    var excerpt: String?
    var options: [Option]
    /// Why a choice is dimmed, under the list.
    var notes: [String]
    /// "an API key" (see `descriptionPhrase`), for the texts after a failure.
    var found: String
    /// "API key" (see `kindsPhrase`).
    var kinds: String
    /// The choice Return runs, moved with ↑ ↓ and the pointer. Starts on "on this Mac" when it can
    /// run, else on nothing, so Return never sends text unless the user moved there.
    var highlighted: SensitiveChoice?

    func option(_ choice: SensitiveChoice) -> Option? {
        options.first { $0.choice == choice && $0.isEnabled }
    }

    /// Moves the highlight to the next enabled choice up (-1) or down (+1); from nothing, ↓ starts
    /// at the first enabled choice and ↑ at the last. Stops at the ends.
    mutating func moveHighlight(by step: Int) {
        let enabled = options.filter(\.isEnabled).map(\.choice)
        guard !enabled.isEmpty else { return }
        guard let current = highlighted, let index = enabled.firstIndex(of: current) else {
            highlighted = step > 0 ? enabled.first : enabled.last
            return
        }
        highlighted = enabled[min(max(index + step, 0), enabled.count - 1)]
    }

    /// Highlights `choice` when it can run (the pointer moved over it).
    mutating func highlight(_ choice: SensitiveChoice) {
        if option(choice) != nil { highlighted = choice }
    }

    /// - Parameters:
    ///   - destination: Where the text would go: "Google", or the custom LLM's host.
    ///   - onThisMacAvailable: Apple can translate the pair / Apple Intelligence can take the text.
    ///     For Fix grammar it is always offered (spelling only without Apple Intelligence).
    static func make(work: SensitiveWork, text: String, findings: [SensitiveFinding], destination: String,
                     onThisMacAvailable: Bool, languagePair: String? = nil) -> SensitivePrompt {
        let masked = SensitiveTextMask.hide(text, findings: findings)
        let kinds = Self.kindsPhrase(findings)
        var notes: [String] = []

        let onThisMacTitle: String
        var onThisMacEnabled = onThisMacAvailable
        switch work {
        case .translate:
            onThisMacTitle = "Translate on this Mac"
            if !onThisMacAvailable {
                notes.append("Apple can't translate \(languagePair ?? "this text") on this Mac.")
            }
        case .fixGrammar:
            onThisMacTitle = onThisMacAvailable ? "Fix grammar on this Mac" : "Fix spelling only on this Mac"
            onThisMacEnabled = true
        case .polish:
            onThisMacTitle = "Polish on this Mac"
            if !onThisMacAvailable { notes.append("Apple Intelligence isn't available on this Mac.") }
        }
        let hideEnabled = !masked.isOnlyPlaceholders
        if !hideEnabled { notes.append("The whole text is the \(kinds), so there's nothing left to send.") }

        let action = switch work {
        case .translate: "translate with \(destination)"
        case .fixGrammar: "fix grammar with \(destination)"
        case .polish: "polish with \(destination)"
        }
        let anywayTitle = action.prefix(1).uppercased() + action.dropFirst() + " anyway"
        let found = Self.descriptionPhrase(findings)
        return SensitivePrompt(
            title: "Looks like \(found)",
            detail: "Nothing has been sent yet.",
            excerpt: findings.first.map { excerpt(of: text, around: $0) },
            options: [
                Option(choice: .onThisMac, title: onThisMacTitle, isEnabled: onThisMacEnabled),
                Option(choice: .hideAndSend, title: "Hide it and \(action)", isEnabled: hideEnabled),
                Option(choice: .sendAnyway, title: anywayTitle, isEnabled: true),
            ],
            notes: notes,
            found: found,
            kinds: kinds,
            highlighted: onThisMacEnabled ? .onThisMac : nil
        )
    }

    /// The same prompt after `failed` didn't work: says why and what happened to the text, and
    /// leaves that choice out.
    func afterFailure(of failed: SensitiveChoice, reason: String) -> SensitivePrompt {
        var prompt = self
        prompt.title = reason
        prompt.isProblem = true
        prompt.detail = switch failed {
        case .onThisMac: "Nothing was sent. The text still looks like it contains \(found)."
        case .hideAndSend: "The \(kinds) was never sent."
        case .sendAnyway: nil
        }
        prompt.options = options.filter { $0.choice != failed }
        prompt.notes = []
        if prompt.highlighted == failed { prompt.highlighted = nil }
        return prompt
    }

    // MARK: - Wording

    /// "an API key", "an API key and a card number", "an API key, a card number and a password".
    static func descriptionPhrase(_ findings: [SensitiveFinding]) -> String {
        list(unique(findings.map(\.description)))
    }

    /// "API key", "API key and card number", for "Processed by Google · ‹…› hidden".
    static func kindsPhrase(_ findings: [SensitiveFinding]) -> String {
        list(unique(findings.map(\.label)))
    }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    private static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        case 2: "\(items[0]) and \(items[1])"
        default: items.dropLast().joined(separator: ", ") + " and " + items.last!
        }
    }

    // MARK: - Excerpt

    /// How many characters of context the excerpt keeps on each side of the finding: about one
    /// line of the popup's 14 pt text in total, so the excerpt stays short at any popup width.
    static let excerptContext = 24

    /// The line around `finding`, cut to `excerptContext` characters on each side, the finding
    /// shown by `hiddenForm`.
    static func excerpt(of text: String, around finding: SensitiveFinding) -> String {
        let lineStart = text[..<finding.range.lowerBound].lastIndex(of: "\n").map(text.index(after:)) ?? text.startIndex
        let lineEnd = text[finding.range.upperBound...].firstIndex(of: "\n") ?? text.endIndex
        let before = text[lineStart..<finding.range.lowerBound]
        let after = text[finding.range.upperBound..<lineEnd]
        // Cut at a space, so the excerpt doesn't start or end in the middle of a word.
        var head = String(before)
        if before.count > excerptContext {
            let cut = before.suffix(excerptContext)
            head = "…" + (cut.firstIndex(of: " ").map { cut[$0...] } ?? cut)
        }
        var tail = String(after)
        if after.count > excerptContext {
            let cut = after.prefix(excerptContext)
            tail = (cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut) + "…"
        }
        return (head + hiddenForm(of: String(text[finding.range]), kind: finding.kind) + tail)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Enough of the secret to recognize it, never enough to use it: a private key shows its first
    /// line; a password shows nothing (not even its length); anything else shows its first and last
    /// characters, at most a quarter of it on each side and never more than 4.
    static func hiddenForm(of secret: String, kind: SensitiveFinding.Kind) -> String {
        switch kind {
        case .privateKey:
            return (secret.split(separator: "\n").first.map(String.init) ?? "") + " …"
        case .password:
            return "••••••••"
        default:
            let shown = min(4, secret.count / 4)
            return secret.prefix(shown) + "•••••" + secret.suffix(shown)
        }
    }
}

/// What the result of flagged text says about where it was processed (the small gray row).
nonisolated enum ProcessedByLabel {
    static func appleTranslation() -> String { "Processed by Apple Translation on this Mac" }
    static func appleIntelligence() -> String { "Processed by Apple Intelligence on this Mac" }
    static func spellingOnly() -> String { "Spelling checked on this Mac" }

    /// "Processed by Google · API key hidden", or "Processed by Google" when it was sent as it is.
    static func service(_ destination: String, hidden findings: [SensitiveFinding]?) -> String {
        guard let findings, !findings.isEmpty else { return "Processed by \(destination)" }
        return "Processed by \(destination) · \(SensitivePrompt.kindsPhrase(findings)) hidden"
    }
}

/// Why flagged work stopped after the user's choice.
nonisolated enum SensitiveRunError: LocalizedError, Equatable {
    /// A placeholder was missing or repeated in the answer from `destination`.
    case notRestored(String)

    var errorDescription: String? {
        switch self {
        case .notRestored(let destination):
            "\(destination)'s answer lost track of the hidden part, so it can't be put back."
        }
    }
}
