import Foundation
import Testing
@testable import TransPop

/// Kinds found in `text`, in order.
nonisolated private func kinds(_ text: String, concealed: Bool = false) -> [SensitiveFinding.Kind] {
    SensitiveTextDetector.findings(in: text, concealed: concealed).map(\.kind)
}

/// Labels of the findings in `text`, in order ("AWS key").
nonisolated private func labels(_ text: String) -> [String] {
    SensitiveTextDetector.findings(in: text).map(\.label)
}

/// A made-up token: a service's prefix and a filler body of `count` characters from `alphabet`.
/// Built when the test runs, so the source holds no token-shaped literal for secret scanners to report.
nonisolated private func fake(_ prefix: String, _ count: Int, _ alphabet: String = "aB3dE5gH7jK9mN1pQ") -> String {
    let characters = Array(alphabet)
    return prefix + String((0..<count).map { characters[$0 % characters.count] })
}

/// Texts of the findings, in order.
nonisolated private func matches(_ text: String) -> [String] {
    SensitiveTextDetector.findings(in: text).map { String(text[$0.range]) }
}

nonisolated struct SensitiveTextDetectorTests {
    // MARK: Token formats

    /// One sample per row of `tokenFormats`, with the label it must get.
    static let tokenSamples: [(label: String, sample: String)] = [
        ("AWS key", fake("AKIA", 16, "ABCDEFGHIJKLMNOP0123456789")),
        ("GitHub token", fake("ghp_", 36)),
        ("GitHub token", fake("github_pat_", 82, "aB3_dE5")),
        ("GitLab token", fake("glpat-", 20)),
        ("Slack token", fake("xoxb-", 40, "0123456789-aBcD")),
        ("Stripe key", fake("sk_live_", 24)),
        ("Stripe webhook secret", fake("whsec_", 32)),
        ("Google API key", fake("AIza", 35, "aB3-dE5_")),
        ("Google OAuth secret", fake("GOCSPX-", 28)),
        ("Google OAuth token", fake("ya29.", 40, "aB3_dE5-")),
        ("npm token", fake("npm_", 36)),
        ("PyPI token", fake("pypi-AgEIcHlwaS5vcmc", 60)),
        ("Hugging Face token", fake("hf_", 34, "aBcDeFgH")),
        ("Docker token", fake("dckr_pat_", 27)),
        ("SendGrid key", fake("SG.", 22) + fake(".", 43)),
        ("Shopify token", fake("shpat_", 32, "0123456789abcdef")),
        ("Notion token", fake("ntn_", 46)),
        ("Groq key", fake("gsk_", 52)),
        ("Twilio key", fake("SK", 32, "0123456789abcdef")),
        ("DigitalOcean token", fake("dop_v1_", 64, "0123456789abcdef")),
        ("Atlassian token", fake("ATATT", 60)),
        ("Linear key", fake("lin_api_", 40)),
        ("Postman key", fake("PMAK-", 24, "0123456789abcdef") + fake("-", 34, "0123456789abcdef")),
        ("Mailgun key", fake("key-", 32, "0123456789abcdef")),
        ("Square token", fake("EAAA", 60)),
        ("Databricks token", fake("dapi", 32, "0123456789abcdef")),
        ("Supabase token", fake("sbp_", 40, "0123456789abcdef")),
        ("Telegram bot token", fake("123456789:AA", 33)),
        ("Replicate token", fake("r8_", 37)),
        ("Mapbox token", fake("sk.eyJ", 30) + fake(".", 22)),
        ("Doppler token", fake("dp.pt.", 43)),
        ("Vault token", fake("hvs.", 30)),
        ("Terraform Cloud token", fake("", 14) + fake(".atlasv1.", 70)),
        ("Pulumi token", fake("pul-", 40, "0123456789abcdef")),
        ("New Relic key", fake("NRAK-", 27, "ABCDEFGHIJ0123456789")),
        ("Sentry token", fake("sntrys_", 60)),
        ("age key", fake("AGE-SECRET-KEY-1", 58, "QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L")),
        ("API key", fake("sk-proj-", 40)),
        ("web token", fake("eyJ", 20) + fake(".eyJ", 20) + fake(".", 30)),
    ]

    @Test func everyTokenFormatHasASampleThatGetsItsLabel() {
        #expect(Set(Self.tokenSamples.map(\.label)) == Set(SensitiveTextDetector.tokenFormats.map(\.label)))
        #expect(Self.tokenSamples.count == SensitiveTextDetector.tokenFormats.count)
        for (label, sample) in Self.tokenSamples {
            let text = "Here it is: \(sample) (keep it safe)"
            #expect(labels(text) == [label], "\(label)")
            #expect(SensitiveTextDetector.findings(in: text).first.map { String(text[$0.range]) } == sample, "\(label)")
        }
    }

    @Test func tokensTooShortOrWithoutTheirShapeAreNot() {
        #expect(labels(fake("AKIA", 15, "ABCDEFGHIJKLMNOP0123456789")) == [])
        #expect(labels("ghp_short and xoxp-12345 and AIzaSyA-123") == [])
        #expect(labels(fake("pk_live_", 24)) == [])  // publishable keys are public
        #expect(labels("the sk-learn package and task-oriented work") == [])
        // SSH key type names, not keys.
        #expect(labels("sk-ecdsa-sha2-nistp256-cert-v01@openssh.com and sk-ssh-ed25519@openssh.com") == [])
        #expect(labels("eyJhbGciOiJIUzI1NiJ9 alone") == [])
    }

    @Test func descriptionsUseTheRightArticle() {
        let findings = SensitiveTextDetector.findings(in: fake("AKIA", 16, "ABCDEFGHIJKLMNOP0123456789") + " " + fake("npm_", 36))
        #expect(findings.map(\.description) == ["an AWS key", "an npm token"])
    }

    // MARK: Private keys

    @Test func privateKeyBlocks() {
        let key = "-----BEGIN RSA PRIVATE KEY-----\nMIIEpAIBAAKCAQEA1c7\nabc=\n-----END RSA PRIVATE KEY-----"
        #expect(matches("Here it is:\n\(key)\nthanks") == [key])
        #expect(kinds("-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjEAAAAA") == [.privateKey])  // no END line
        #expect(kinds("-----BEGIN PRIVATE KEY-----\nMIIE\n-----END PRIVATE KEY-----") == [.privateKey])
        #expect(kinds("-----BEGIN PGP PRIVATE KEY BLOCK-----\nlQOYBF\n-----END PGP PRIVATE KEY BLOCK-----") == [.privateKey])
        #expect(kinds("-----BEGIN PUBLIC KEY-----\nMIIBIjAN\n-----END PUBLIC KEY-----") == [])
        #expect(kinds("-----BEGIN CERTIFICATE-----\nMIID\n-----END CERTIFICATE-----") == [])
    }

    @Test func aKeyInsideAPrivateKeyBlockCountsOnce() {
        let text = "-----BEGIN PRIVATE KEY-----\n" + fake("AKIA", 16, "ABCDEFGHIJKLMNOP0123456789") + "\n-----END PRIVATE KEY-----"
        #expect(kinds(text) == [.privateKey])
    }

    // MARK: Card numbers

    @Test func cardNumbers() {
        #expect(matches("Card: 4111 1111 1111 1111, exp 12/29") == ["4111 1111 1111 1111"])
        #expect(kinds("5555-5555-5555-4444") == [.cardNumber])
        #expect(kinds("378282246310005") == [.cardNumber])  // Amex, 15 digits
        #expect(kinds("2223003122003222") == [.cardNumber])  // Mastercard 2-series
    }

    @Test func numbersThatAreNotCards() {
        #expect(kinds("4111 1111 1111 1112") == [])  // fails Luhn
        #expect(kinds("1234567812345670") == [])  // passes Luhn, starts with 1
        #expect(kinds("9111111111111111") == [])  // starts with 9
        #expect(kinds("4111 1111-1111 1111") == [])  // mixed separators
        #expect(kinds("Order 411111111111111101 shipped") == [])  // 18 digits, fails Luhn
        #expect(kinds("Call 0912 345 678 or 028 3823 4567") == [])
        #expect(kinds("Released 2026-12-09, version 0.6.2, build 20261209") == [])
        #expect(kinds("41111111111111111111") == [])  // 20 digits: part of a longer number
    }

    @Test func luhn() {
        #expect(SensitiveTextDetector.luhn([7, 9, 9, 2, 7, 3, 9, 8, 7, 1, 3]))
        #expect(!SensitiveTextDetector.luhn([7, 9, 9, 2, 7, 3, 9, 8, 7, 1, 4]))
    }

    // MARK: IBAN

    @Test func ibans() {
        #expect(matches("Pay to DE89 3704 0044 0532 0130 00 by Friday") == ["DE89 3704 0044 0532 0130 00"])
        #expect(kinds("GB82WEST12345698765432") == [.bankAccount])
        #expect(kinds("GB82WEST12345698765433") == [])  // wrong check digits
        #expect(kinds("ISO8601 and RFC3339 timestamps") == [])
    }

    // MARK: Context

    @Test func valuesAfterAKeywordAndASeparator() {
        let cases: [(text: String, value: String, kind: SensitiveFinding.Kind)] = [
            ("password: Tr0ub4dor&3", "Tr0ub4dor&3", .password),
            ("DB_PASSWORD=\"S3cr3t-pa55\"", "S3cr3t-pa55", .password),
            ("{\"password\": \"hunter2\"}", "hunter2", .password),
            ("mật khẩu: Hoa-Sen-2026", "Hoa-Sen-2026", .password),
            ("let apiKey = \"9f86d081884c7d659a2feaa0c55ad015\"", "9f86d081884c7d659a2feaa0c55ad015", .secret),
            ("export SECRET_KEY=8a1f2c9d7e6b5a4f", "8a1f2c9d7e6b5a4f", .secret),
            ("stripeSecretKey := \"abc123def456\"", "abc123def456", .secret),
            ("client_secret: Xy7-Qp2-Lm9", "Xy7-Qp2-Lm9", .secret),
            ("access_token=Zm9vYmFyYmF6", "Zm9vYmFyYmF6", .secret),
            ("AccountKey=Ab12Cd34Ef56==;", "Ab12Cd34Ef56==", .secret),
        ]
        for (text, value, kind) in cases {
            #expect(matches(text) == [value], "\(text)")
            #expect(kinds(text) == [kind], "\(text)")
        }
    }

    @Test func plainSentences() {
        #expect(matches("By the way, my password is hunter2.") == ["hunter2"])
        #expect(matches("Mật khẩu là Hoa-Sen-2026 nhé") == ["Hoa-Sen-2026"])
        #expect(matches("The password is required and the token is expired.") == [])
    }

    @Test func authorizationHeadersAndURLs() {
        #expect(matches("-H 'Authorization: Basic dXNlcjpwYXNz'") == ["dXNlcjpwYXNz"])
        #expect(labels("Authorization: Bearer 8a1f2c9d7e6b5a4f3e2d") == ["sign-in token"])
        #expect(matches("postgres://admin:S3cr3t-pa55@db.internal:5432/app") == ["S3cr3t-pa55"])
        #expect(kinds("mongodb://app:Pa55w0rd@cluster0.example.net") == [.password])
    }

    @Test func aKnownFormatWinsOverContext() {
        let key = fake("AKIA", 16, "ABCDEFGHIJKLMNOP0123456789")
        #expect(labels("aws_access_key_id = \(key)") == ["AWS key"])
    }

    @Test func namesCodeAndExamplesAreNotValues() {
        let texts = [
            "password: required", "token: Each request needs a token.", "Password: Enter your password.",
            "let token = placeholder(hidden.count)", "apiKey = State(initialValue: key)", "token = config.token",
            "password = newPassword", "password = NewPassword", "password = DEFAULT_PASSWORD", "kind: isPassword ? .password : .secret",
            "API_KEY=${API_KEY}", "TOKEN=$GITHUB_TOKEN", "password: {{ password }}", "password=%s", "password: <your-password>",
            "password: ********", "Bearer sk-proj-•••••3f9a", "postgres://user:password@localhost/db",
            "[protocol://][user[:password]@]proxyhost[:port]", "passport: X12345678", "bypass=abc123def",
            "password_hash: 5f4dcc3b5aa765d61d8327deb882cf99",
        ]
        for text in texts {
            #expect(labels(text) == [], "\(text)")
        }
    }

    @Test func shortValuesAreNot() {
        #expect(SensitiveTextDetector.minimumValueLength == 6)
        #expect(labels("password: ab1") == [])
        #expect(labels("password: abc123") == ["password"])
    }

    // MARK: Concealed copies

    @Test func concealedCopyIsAPasswordWhateverItLooksLike() {
        let findings = SensitiveTextDetector.findings(in: "correct horse", concealed: true)
        #expect(findings.map(\.kind) == [.password])
        #expect(findings.first?.range == "correct horse".startIndex..<"correct horse".endIndex)
        #expect(kinds("", concealed: true) == [])
    }

    // MARK: Ordinary text

    @Test func ordinaryTextHasNoFindings() {
        let texts = [
            "The meeting has been moved to Thursday afternoon.",
            "Cuộc họp đã được dời sang chiều thứ Năm.",
            "See https://github.com/huynguyen-swe/trans-pop/pull/22 and commit 7b65f6e4a1c2d3e4f5a6b7c8d9e0f1a2b3c4d5e6.",
            "UUID 123e4567-e89b-12d3-a456-426614174000, SHA-256 9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08",
            "Price: 1,250,000 VND. Tracking number 1Z999AA10123456784.",
            "The task-oriented sk-learn guide uses AIza as an example prefix.",
            "Forgot your password? Reset it from the sign-in page.",
        ]
        for text in texts {
            #expect(kinds(text) == [], "\(text)")
        }
    }

    @Test func severalFindingsInOrder() {
        let text = "card 4111111111111111 then key " + fake("AKIA", 16, "ABCDEFGHIJKLMNOP0123456789")
        #expect(kinds(text) == [.cardNumber, .token])
    }
}

nonisolated struct SensitiveTextMaskTests {
    private let text = "Use AKIAIOSFODNN7EXAMPLE with card 4111 1111 1111 1111."

    private var masked: MaskedText {
        SensitiveTextMask.hide(text, findings: SensitiveTextDetector.findings(in: text))
    }

    @Test func hidesEachFindingWithANumberedPlaceholder() {
        #expect(masked.text == "Use [[1]] with card [[2]].")
        #expect(masked.hidden.map(\.original) == ["AKIAIOSFODNN7EXAMPLE", "4111 1111 1111 1111"])
        #expect(!masked.isOnlyPlaceholders)
    }

    @Test func restoresTheOriginalsInTheAnswer() {
        let answer = "Dùng [[1]] với thẻ [[2]]."
        #expect(SensitiveTextMask.restore(answer, from: masked) == "Dùng AKIAIOSFODNN7EXAMPLE với thẻ 4111 1111 1111 1111.")
    }

    @Test func restoresWhenTheAnswerReordersPlaceholders() {
        #expect(SensitiveTextMask.restore("[[2]] / [[1]]", from: masked) == "4111 1111 1111 1111 / AKIAIOSFODNN7EXAMPLE")
    }

    @Test func refusesWhenAPlaceholderIsMissingRepeatedOrChanged() {
        #expect(SensitiveTextMask.restore("Dùng [[1]] với thẻ.", from: masked) == nil)
        #expect(SensitiveTextMask.restore("[[1]] [[1]] [[2]]", from: masked) == nil)
        #expect(SensitiveTextMask.restore("Dùng [[ 1 ]] với thẻ [[2]].", from: masked) == nil)
    }

    @Test func anOriginalContainingAPlaceholderIsNotReplacedAgain() {
        let masked = MaskedText(text: "[[1]] [[2]]", hidden: [("[[1]]", "x[[2]]x"), ("[[2]]", "y")])
        #expect(SensitiveTextMask.restore("[[1]] [[2]]", from: masked) == "x[[2]]x y")
    }

    @Test func aTextThatIsOnlyTheSecretLeavesNothingToSend() {
        let secret = " AKIAIOSFODNN7EXAMPLE\n"
        let masked = SensitiveTextMask.hide(secret, findings: SensitiveTextDetector.findings(in: secret))
        #expect(masked.isOnlyPlaceholders)
    }

    @Test func noFindingsLeavesTheTextAsItIs() {
        let masked = SensitiveTextMask.hide("hello", findings: [])
        #expect(masked.text == "hello")
        #expect(masked.hidden.isEmpty)
        #expect(SensitiveTextMask.restore("xin chào", from: masked) == "xin chào")
    }
}
