import Foundation

/// One sensitive part of a text: what it is and where.
nonisolated struct SensitiveFinding: Equatable, Sendable {
    nonisolated enum Kind: String, CaseIterable, Sendable {
        case privateKey
        /// A token or key in a format a service publishes ("AKIA…" for AWS).
        case token
        case cardNumber
        case bankAccount
        /// A password: after a password keyword, in a URL, or a copy marked concealed.
        case password
        /// A value after a secret, key or token keyword, or in an authorization header.
        case secret
    }

    var kind: Kind
    /// How the popup names it: "This text looks like it contains ‹description›" ("an AWS key").
    var description: String
    /// Short form for the source label: "Processed by Google · ‹label› hidden" ("AWS key").
    var label: String
    var range: Range<String.Index>

    init(kind: Kind, description: String? = nil, label: String? = nil, range: Range<String.Index>) {
        self.kind = kind
        self.label = label ?? kind.defaultLabel
        self.description = description ?? kind.defaultDescription
        self.range = range
    }
}

nonisolated extension SensitiveFinding.Kind {
    var defaultDescription: String {
        switch self {
        case .privateKey: "a private key"
        case .token: "an API key"
        case .cardNumber: "a card number"
        case .bankAccount: "a bank account number"
        case .password: "a password"
        case .secret: "a secret"
        }
    }

    var defaultLabel: String {
        switch self {
        case .privateKey: "private key"
        case .token: "API key"
        case .cardNumber: "card number"
        case .bankAccount: "bank account number"
        case .password: "password"
        case .secret: "secret"
        }
    }
}

/// A token format a service publishes, as one row of `SensitiveTextDetector.tokenFormats`.
nonisolated struct TokenFormat: Sendable {
    /// "AWS key"
    var label: String
    /// "an AWS key"
    var description: String
    var pattern: String
    /// A fixed part the text must contain for the pattern to be worth running, for a pattern that
    /// doesn't start with one (the regex engine then can't skip ahead on its own).
    var hint: String?

    init(_ label: String, article: String = "a", _ pattern: String, hint: String? = nil) {
        self.label = label
        self.description = "\(article) \(label)"
        self.pattern = pattern
        self.hint = hint
    }
}

/// Finds passwords, keys and card numbers in a text before it leaves the Mac (plan 6).
///
/// Plain patterns and checksums, no model: a few milliseconds, the same answer every time.
/// This is the only place in the app that decides what is sensitive. Three ways:
/// - **Shape**: published token formats, private key blocks, card numbers (Luhn), IBANs (mod 97).
/// - **Context**: a value after a password, secret, key or token keyword and `:` / `=`, in an
///   authorization header, or as the password in a URL. A random-looking string with no context
///   is not flagged: it can't be told from a commit hash (measured, see plan 6).
/// - **Concealed copies**: text a password manager marked as concealed is a password.
nonisolated enum SensitiveTextDetector {
    /// Published token formats. Fixed data: a service that adds a format needs a new row here
    /// (and a test in `SensitiveTextDetectorTests`). Only formats with a distinctive prefix or shape.
    static let tokenFormats: [TokenFormat] = [
        // AWS access key IDs (long-term and temporary).
        TokenFormat("AWS key", article: "an", #"\b(?:AKIA|ASIA|ABIA|ACCA)[0-9A-Z]{16}\b"#),
        // GitHub personal, OAuth, user-to-server, server-to-server and refresh tokens; fine-grained tokens.
        TokenFormat("GitHub token", #"\bgh[pousr]_[A-Za-z0-9]{36,255}\b"#),
        TokenFormat("GitHub token", #"\bgithub_pat_[A-Za-z0-9_]{22,255}\b"#),
        TokenFormat("GitLab token", #"\bglpat-[A-Za-z0-9_-]{20,}"#),
        // Slack bot, user, app-level, refresh and configuration tokens.
        TokenFormat("Slack token", #"\bxox[abprse]-[A-Za-z0-9-]{10,250}"#),
        // Stripe secret and restricted keys; webhook signing secrets.
        TokenFormat("Stripe key", #"\b[sr]k_(?:live|test)_[A-Za-z0-9]{16,247}\b"#),
        TokenFormat("Stripe webhook secret", #"\bwhsec_[A-Za-z0-9]{24,}\b"#),
        TokenFormat("Google API key", #"\bAIza[0-9A-Za-z_-]{35}(?![0-9A-Za-z_-])"#),
        TokenFormat("Google OAuth secret", #"\bGOCSPX-[A-Za-z0-9_-]{28}(?![A-Za-z0-9_-])"#),
        TokenFormat("Google OAuth token", #"\bya29\.[A-Za-z0-9_-]{20,}"#),
        TokenFormat("npm token", article: "an", #"\bnpm_[A-Za-z0-9]{36}\b"#),
        // PyPI API tokens are macaroons whose header always encodes "pypi.org".
        TokenFormat("PyPI token", #"\bpypi-AgEIcHlwaS5vcmc[A-Za-z0-9_-]{50,}"#),
        TokenFormat("Hugging Face token", #"\bhf_[A-Za-z]{34}\b"#),
        TokenFormat("Docker token", #"\bdckr_pat_[A-Za-z0-9_-]{27,}"#),
        TokenFormat("SendGrid key", #"\bSG\.[A-Za-z0-9_-]{22}\.[A-Za-z0-9_-]{43}(?![A-Za-z0-9_-])"#),
        TokenFormat("Shopify token", #"\bshp(?:at|ca|pa|ss)_[a-fA-F0-9]{32}\b"#),
        TokenFormat("Notion token", #"\b(?:ntn_[A-Za-z0-9]{40,}|secret_[A-Za-z0-9]{43})\b"#),
        TokenFormat("Groq key", #"\bgsk_[A-Za-z0-9]{48,}\b"#),
        TokenFormat("Twilio key", #"\bSK[0-9a-fA-F]{32}\b"#),
        TokenFormat("DigitalOcean token", #"\bdo[opr]_v1_[a-f0-9]{64}\b"#),
        TokenFormat("Atlassian token", article: "an", #"\bATATT[A-Za-z0-9_=-]{50,}"#),
        TokenFormat("Linear key", #"\blin_api_[A-Za-z0-9]{40}\b"#),
        TokenFormat("Postman key", #"\bPMAK-[a-f0-9]{24}-[a-f0-9]{34}\b"#),
        TokenFormat("Mailgun key", #"\bkey-[a-f0-9]{32}\b"#),
        TokenFormat("Square token", #"\b(?:EAAA[A-Za-z0-9_-]{60}|sq0(?:atp|csp)-[A-Za-z0-9_-]{22,43})"#),
        TokenFormat("Databricks token", #"\bdapi[a-f0-9]{32}(?:-[0-9])?\b"#),
        TokenFormat("Supabase token", #"\bsbp_[a-f0-9]{40}\b"#),
        // Telegram bot tokens: the bot's number, a colon, then 35 characters starting with "AA".
        TokenFormat("Telegram bot token", #"\b[0-9]{8,10}:AA[A-Za-z0-9_-]{33}(?![A-Za-z0-9_-])"#),
        TokenFormat("Replicate token", #"\br8_[A-Za-z0-9]{37}\b"#),
        TokenFormat("Mapbox token", #"\bsk\.eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}"#),
        TokenFormat("Doppler token", #"\bdp\.(?:pt|st|ct|sa|scim|audit)\.[A-Za-z0-9]{40,}"#),
        TokenFormat("Vault token", #"\bhv[sbr]\.[A-Za-z0-9_-]{24,}"#),
        TokenFormat("Terraform Cloud token", #"\b[A-Za-z0-9]{14}\.atlasv1\.[A-Za-z0-9_=-]{60,}"#, hint: ".atlasv1."),
        TokenFormat("Pulumi token", #"\bpul-[a-f0-9]{40}\b"#),
        TokenFormat("New Relic key", #"\bNRAK-[A-Z0-9]{27}\b"#),
        TokenFormat("Sentry token", #"\bsntry[su]_[A-Za-z0-9_=+/-]{40,}"#),
        TokenFormat("age key", article: "an", #"\bAGE-SECRET-KEY-1[0-9A-Z]{58}\b"#),
        // `sk-` secret keys (OpenAI, Anthropic, OpenRouter and others use the same form). Real keys
        // mix upper case and digits; names such as `sk-ecdsa-sha2-nistp256-cert-v01` (an SSH key type) don't.
        TokenFormat("API key", article: "an", #"\bsk-(?=[A-Za-z0-9_-]*[A-Z])(?=[A-Za-z0-9_-]*[0-9])(?:[A-Za-z0-9]+-)*[A-Za-z0-9_-]{20,}"#),
        // JSON Web Tokens: base64url header and payload that both start with `{"`, and a signature.
        TokenFormat("web token", #"\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}"#),
    ]

    private static let tokenExpressions: [(TokenFormat, NSRegularExpression)] =
        tokenFormats.map { ($0, compile($0.pattern)) }

    /// PEM and OpenSSH private keys, PGP private key blocks; up to the END line, or to the end of
    /// the text when only the start was selected.
    private static let privateKey = compile(
        #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----|\z)"#
    )

    /// 13–19 digits, single spaces or dashes allowed between them, not part of a longer number.
    private static let cardCandidate = compile(#"(?<![0-9][ -]?)[0-9](?:[ -]?[0-9]){12,18}(?![ -]?[0-9])"#)

    /// Country code, check digits, then 11–30 letters or digits, single spaces allowed between them.
    private static let ibanCandidate = compile(#"\b[A-Z]{2}[0-9]{2}(?: ?[A-Z0-9]){11,30}\b"#)

    // MARK: Context

    /// Keywords whose value is a password. Fixed data, like `tokenFormats`.
    static let passwordKeywords = #"pass(?:word|wd)?|pwd|mật khẩu|mat khau"#
    /// Keywords whose value is a secret key or token.
    static let secretKeywords =
        #"secret|(?:api|access|secret|account|private)[ _-]?key|apikey|client[ _-]?secret|(?:auth|access|refresh|api|bearer)?[ _-]?token"#

    /// Where a value may follow a keyword: `:`, `=`, `:=`, `=>`, or a sentence's "is", "was", "là".
    /// Found first because they are rare; matching the keyword list across the whole text was the
    /// slow part (4.5 ms of ~12 ms for 20,000 characters, measured 2026-12-09).
    private static let separator = compile(#"(?::=|=>|[:=])|\s(?:is|was|là)\s"#, caseInsensitive: true)

    /// A keyword ending right before a separator, as the last word of a name (`password`,
    /// `DB_PASSWORD`, `stripeSecretKey`, `"api_key"`; not `passport`, `bypass` or `password_hash`),
    /// with an optional quote and spaces after it.
    private static let keywordBefore = compile(
        #"(?:(?<![\p{L}0-9])|(?-i:(?<=[a-z])(?=[A-Z])))(?:("# + passwordKeywords + #")|("# + secretKeywords + #"))["']?\s*\z"#,
        caseInsensitive: true
    )

    /// How far before a separator the keyword is looked for: the longest keyword with its quote and spaces.
    private static let keywordWindow = 32

    /// The value right after a separator, with an optional opening quote.
    private static let valueAfter = compile(#"\s*["'`]?([^\s"'`,;<>(){}\[\]]+)"#)

    /// `Authorization: Bearer …`, `Basic …`, `Token …`.
    private static let authorizationHeader = compile(
        #"\bauthorization\s*:\s*(?:bearer|basic|token)\s+([^\s"'`,;<>(){}\[\]]+)"#, caseInsensitive: true
    )

    /// `scheme://user:password@host`: the password. Starts at `://` (the scheme isn't needed, and
    /// matching it first made this scan 20 times slower). Brackets are syntax
    /// (`[user[:password]@]host` in manuals), not a credential.
    private static let urlPassword = compile(#"://[^\s:/@\[\]<>]+:([^\s/@\[\]<>]+)@[^\s/@]+"#)

    /// The shortest value after a keyword that counts as a secret. Measured, see plan 6 (P1b).
    static let minimumValueLength = 6

    // MARK: - Finding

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

        func add(_ expression: NSRegularExpression, check: (String) -> Bool = { _ in true },
                 make: (Range<String.Index>) -> SensitiveFinding) {
            for match in expression.matches(in: text, range: whole) {
                guard let range = Range(match.range, in: text), check(String(text[range])) else { continue }
                found.append(make(range))
            }
        }

        add(privateKey) { SensitiveFinding(kind: .privateKey, range: $0) }
        let nsText = text as NSString
        for (format, expression) in tokenExpressions where format.hint.map({ nsText.range(of: $0).location != NSNotFound }) ?? true {
            add(expression) { SensitiveFinding(kind: .token, description: format.description, label: format.label, range: $0) }
        }
        add(cardCandidate, check: isCardNumber) { SensitiveFinding(kind: .cardNumber, range: $0) }
        add(ibanCandidate, check: isIBAN) { SensitiveFinding(kind: .bankAccount, range: $0) }
        found += contextFindings(in: text, range: whole)
        return withoutOverlaps(found)
    }

    /// Values a keyword, an authorization header or a URL says are secret.
    private static func contextFindings(in text: String, range whole: NSRange) -> [SensitiveFinding] {
        var found: [SensitiveFinding] = []
        let length = whole.length
        for separator in separator.matches(in: text, range: whole) {
            let windowStart = max(0, separator.range.location - keywordWindow)
            let window = NSRange(location: windowStart, length: separator.range.location - windowStart)
            // Transparent bounds: the boundary check before the keyword sees the text before the window.
            guard let keyword = keywordBefore.firstMatch(in: text, options: [.withTransparentBounds], range: window) else { continue }
            let after = separator.range.location + separator.range.length
            guard let match = valueAfter.firstMatch(in: text, options: [.anchored],
                                                    range: NSRange(location: after, length: length - after)),
                  let value = valueRange(match, group: 1, in: text) else { continue }
            let isPassword = keyword.range(at: 1).location != NSNotFound
            found.append(SensitiveFinding(kind: isPassword ? .password : .secret, range: value))
        }
        for match in authorizationHeader.matches(in: text, range: whole) {
            guard let value = valueRange(match, group: 1, in: text) else { continue }
            found.append(SensitiveFinding(kind: .secret, description: "a sign-in token", label: "sign-in token", range: value))
        }
        for match in urlPassword.matches(in: text, range: whole) {
            guard let value = valueRange(match, group: 1, in: text) else { continue }
            found.append(SensitiveFinding(kind: .password, range: value))
        }
        return found
    }

    /// The value in `group`, without sentence punctuation at its end, when it looks like a real secret.
    private static func valueRange(_ match: NSTextCheckingResult, group: Int, in text: String) -> Range<String.Index>? {
        guard let range = Range(match.range(at: group), in: text) else { return nil }
        var end = range.upperBound
        while end > range.lowerBound, ".!?".contains(text[text.index(before: end)]) {
            end = text.index(before: end)
        }
        let value = text[range.lowerBound..<end]
        return isLikelySecretValue(String(value)) ? range.lowerBound..<end : nil
    }

    /// A value that looks like a real password or key rather than code, a placeholder or a word:
    /// at least `minimumValueLength` characters of at least two kinds (lower, upper, digit, symbol),
    /// not a template or a mask, not a dotted name or a bare identifier.
    static func isLikelySecretValue(_ value: String) -> Bool {
        guard value.count >= minimumValueLength else { return false }
        // Templates and variables (`${API_KEY}`, `$TOKEN`, `{{token}}`, `%s`, `<your-password>`), not
        // a password that happens to start with `$` or `%`.
        if value.wholeMatch(of: /\$\{.*\}|\$[A-Za-z_][A-Za-z0-9_]*|\{\{.*|%[0-9]*[a-z@(].*|<.*|\[.*/) != nil { return false }
        // A member reference in code (`.password`, `.secret`).
        if value.hasPrefix(".") { return false }
        // Already hidden or shortened: an example, not a value (`sk-proj-•••3f9a`, `***`).
        if value.contains(where: { "•…".contains($0) }) || value.contains("***") { return false }
        if value.allSatisfy({ "*xX._-".contains($0) }) { return false }
        if value.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)+/) != nil { return false }
        // `String`, `NewPassword`, `newPassword`, `DEFAULT_PASSWORD`: names, not values.
        if value.wholeMatch(of: /[A-Z][a-z]+(?:[A-Z][a-z]+)*/) != nil { return false }
        if value.wholeMatch(of: /[a-z]+(?:[A-Z][a-z]+)+/) != nil { return false }
        if value.wholeMatch(of: /[A-Z][A-Z_]*[A-Z]/) != nil { return false }
        return characterKinds(value) >= 2
    }

    private static func characterKinds(_ value: String) -> Int {
        [value.contains(where: \.isLowercase), value.contains(where: \.isUppercase),
         value.contains(where: \.isNumber), value.contains { !$0.isLetter && !$0.isNumber }]
            .filter { $0 }.count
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

    /// On the same start, the longer finding wins; on the same range, the one found first (shapes
    /// before context, so "an AWS key" beats "a secret").
    private static func withoutOverlaps(_ findings: [SensitiveFinding]) -> [SensitiveFinding] {
        let sorted = findings.enumerated().sorted { a, b in
            if a.element.range.lowerBound != b.element.range.lowerBound {
                return a.element.range.lowerBound < b.element.range.lowerBound
            }
            if a.element.range.upperBound != b.element.range.upperBound {
                return a.element.range.upperBound > b.element.range.upperBound
            }
            return a.offset < b.offset
        }.map(\.element)
        var kept: [SensitiveFinding] = []
        for finding in sorted {
            if let last = kept.last, finding.range.lowerBound < last.range.upperBound { continue }
            kept.append(finding)
        }
        return kept
    }

    private static func compile(_ pattern: String, caseInsensitive: Bool = false) -> NSRegularExpression {
        // The patterns are constants checked by the tests; a typo must fail at once.
        try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : [])
    }
}
