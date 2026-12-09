import Foundation

/// One sensitive part of a text: what it is and where.
nonisolated struct SensitiveFinding: Equatable, Sendable {
    nonisolated enum Kind: String, CaseIterable, Sendable {
        case privateKey
        case awsKey
        case githubToken
        case slackToken
        case stripeKey
        case googleAPIKey
        case apiKey
        case webToken
        case cardNumber
        case bankAccount
        /// The whole text came from a copy a password manager marked as concealed.
        case password

        /// How the popup names it: "This text looks like it contains ‹description›."
        var description: String {
            switch self {
            case .privateKey: "a private key"
            case .awsKey: "an AWS key"
            case .githubToken: "a GitHub token"
            case .slackToken: "a Slack token"
            case .stripeKey: "a Stripe key"
            case .googleAPIKey: "a Google API key"
            case .apiKey: "an API key"
            case .webToken: "a web token"
            case .cardNumber: "a card number"
            case .bankAccount: "a bank account number"
            case .password: "a password"
            }
        }

        /// Short form for the source label: "Processed by Google · ‹label› hidden".
        var label: String {
            switch self {
            case .privateKey: "private key"
            case .awsKey: "AWS key"
            case .githubToken: "GitHub token"
            case .slackToken: "Slack token"
            case .stripeKey: "Stripe key"
            case .googleAPIKey: "Google API key"
            case .apiKey: "API key"
            case .webToken: "web token"
            case .cardNumber: "card number"
            case .bankAccount: "bank account number"
            case .password: "password"
            }
        }
    }

    var kind: Kind
    var range: Range<String.Index>
}

/// Finds passwords, keys and card numbers in a text before it leaves the Mac (plan 6).
///
/// Plain patterns and checksums, no model: a few milliseconds, the same answer every time.
/// This is the only place in the app that decides what is sensitive.
nonisolated enum SensitiveTextDetector {
    /// Published token formats. Fixed data: a service that adds a format needs a new row here
    /// (and a test in `SensitiveTextDetectorTests`).
    static let tokenFormats: [(kind: SensitiveFinding.Kind, pattern: String)] = [
        // AWS access key IDs (long-term and temporary).
        (.awsKey, #"\b(?:AKIA|ASIA|ABIA|ACCA)[0-9A-Z]{16}\b"#),
        // GitHub personal, OAuth, user-to-server, server-to-server and refresh tokens; fine-grained tokens.
        (.githubToken, #"\bgh[pousr]_[A-Za-z0-9]{36,255}\b"#),
        (.githubToken, #"\bgithub_pat_[A-Za-z0-9_]{22,255}\b"#),
        // Slack bot, user, app-level, refresh and configuration tokens.
        (.slackToken, #"\bxox[abprse]-[A-Za-z0-9-]{10,250}"#),
        // Stripe secret and restricted keys.
        (.stripeKey, #"\b[sr]k_(?:live|test)_[A-Za-z0-9]{16,247}\b"#),
        // Google API keys.
        (.googleAPIKey, #"\bAIza[0-9A-Za-z_-]{35}(?![0-9A-Za-z_-])"#),
        // `sk-` secret keys (OpenAI project, service account and legacy keys; Anthropic keys; others using the same form).
        (.apiKey, #"\bsk-(?:[A-Za-z0-9]+-)*[A-Za-z0-9_-]{20,}"#),
        // JSON Web Tokens: base64url header and payload that both start with `{"`, and a signature.
        (.webToken, #"\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#),
    ]

    private static let tokenExpressions: [(SensitiveFinding.Kind, NSRegularExpression)] =
        tokenFormats.map { ($0.kind, compile($0.pattern)) }

    /// PEM and OpenSSH private keys, PGP private key blocks; up to the END line, or to the end of
    /// the text when only the start was selected.
    private static let privateKey = compile(
        #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----|\z)"#
    )

    /// 13–19 digits, single spaces or dashes allowed between them, not part of a longer number.
    private static let cardCandidate = compile(#"(?<![0-9][ -]?)[0-9](?:[ -]?[0-9]){12,18}(?![ -]?[0-9])"#)

    /// Country code, check digits, then 11–30 letters or digits, single spaces allowed between them.
    private static let ibanCandidate = compile(#"\b[A-Z]{2}[0-9]{2}(?: ?[A-Z0-9]){11,30}\b"#)

    /// - Parameters:
    ///   - concealed: The text came from a copy marked `org.nspasteboard.ConcealedType`: the whole
    ///     text is a password, whatever it looks like.
    /// - Returns: Findings in text order, without overlaps (the earlier, then longer one wins).
    static func findings(in text: String, concealed: Bool = false) -> [SensitiveFinding] {
        if concealed, !text.isEmpty {
            return [SensitiveFinding(kind: .password, range: text.startIndex..<text.endIndex)]
        }
        let whole = NSRange(text.startIndex..., in: text)
        var found: [SensitiveFinding] = []

        func add(_ kind: SensitiveFinding.Kind, _ expression: NSRegularExpression, check: (String) -> Bool = { _ in true }) {
            for match in expression.matches(in: text, range: whole) {
                guard let range = Range(match.range, in: text), check(String(text[range])) else { continue }
                found.append(SensitiveFinding(kind: kind, range: range))
            }
        }

        add(.privateKey, privateKey)
        for (kind, expression) in tokenExpressions {
            add(kind, expression)
        }
        add(.cardNumber, cardCandidate, check: isCardNumber)
        add(.bankAccount, ibanCandidate, check: isIBAN)
        return withoutOverlaps(found)
    }

    // MARK: - Checks

    /// Card numbers start with 2–6 (Mastercard 2-series, Amex, Visa, Mastercard, Discover and
    /// UnionPay; JCB and Diners also start with 3) and pass the Luhn check.
    static func isCardNumber(_ candidate: String) -> Bool {
        let digits = candidate.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count), let first = digits.first, (2...6).contains(first) else { return false }
        if hasMixedSeparators(candidate) { return false }
        return luhn(digits)
    }

    static func luhn(_ digits: [Int]) -> Bool {
        var sum = 0
        for (offset, digit) in digits.reversed().enumerated() {
            if offset % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    /// "4111 1111-1111 1111" is not how a card number is written; "4111 1111 1111 1111" is.
    private static func hasMixedSeparators(_ candidate: String) -> Bool {
        candidate.contains(" ") && candidate.contains("-")
    }

    /// ISO 13616: 15–34 characters, check digits valid under ISO 7064 mod 97-10.
    static func isIBAN(_ candidate: String) -> Bool {
        let compact = candidate.filter { $0 != " " }
        guard (15...34).contains(compact.count) else { return false }
        let rearranged = compact.dropFirst(4) + compact.prefix(4)
        var remainder = 0
        for character in rearranged {
            guard let value = character.isNumber ? character.wholeNumberValue : character.asciiValue.map({ Int($0) - 55 }),
                  (0...35).contains(value) else { return false }
            remainder = (value > 9 ? remainder * 100 + value : remainder * 10 + value) % 97
        }
        return remainder == 1
    }

    // MARK: - Helpers

    private static func withoutOverlaps(_ findings: [SensitiveFinding]) -> [SensitiveFinding] {
        let sorted = findings.sorted {
            $0.range.lowerBound != $1.range.lowerBound
                ? $0.range.lowerBound < $1.range.lowerBound
                : $0.range.upperBound > $1.range.upperBound
        }
        var kept: [SensitiveFinding] = []
        for finding in sorted {
            if let last = kept.last, finding.range.lowerBound < last.range.upperBound { continue }
            kept.append(finding)
        }
        return kept
    }

    private static func compile(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants checked by the tests; a typo must fail at once.
        try! NSRegularExpression(pattern: pattern)
    }
}
