import Foundation
import Testing
@testable import TransPop

/// Kinds found in `text`, in order.
nonisolated private func kinds(_ text: String, concealed: Bool = false) -> [SensitiveFinding.Kind] {
    SensitiveTextDetector.findings(in: text, concealed: concealed).map(\.kind)
}

/// Texts of the findings, in order.
nonisolated private func matches(_ text: String) -> [String] {
    SensitiveTextDetector.findings(in: text).map { String(text[$0.range]) }
}

nonisolated struct SensitiveTextDetectorTests {
    // MARK: Token formats (one test per row of `tokenFormats`)

    @Test func awsKeys() {
        #expect(matches("aws_access_key_id = AKIAIOSFODNN7EXAMPLE") == ["AKIAIOSFODNN7EXAMPLE"])
        #expect(kinds("temporary ASIAY34FZKBOKMUTVV7A here") == [.awsKey])
        #expect(kinds("AKIAIOSFODNN7EXAMPL") == [])  // one character short
    }

    @Test func githubTokens() {
        #expect(kinds("token ghp_" + String(repeating: "a1B2", count: 9)) == [.githubToken])
        #expect(kinds("gho_" + String(repeating: "x", count: 36)) == [.githubToken])
        #expect(kinds("github_pat_11ABCDEFG0123456789_abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVW") == [.githubToken])
        #expect(kinds("ghp_short") == [])
    }

    @Test func slackTokens() {
        #expect(kinds("xoxb-1234567890-0987654321-AbCdEfGhIjKlMnOp") == [.slackToken])
        #expect(kinds("xoxp-12345") == [])
    }

    @Test func stripeKeys() {
        #expect(kinds("sk_live_" + String(repeating: "4eC39HqLyjWDarjtT1zdp7dc", count: 1)) == [.stripeKey])
        #expect(kinds("rk_test_51ABCDEFghijklmnop") == [.stripeKey])
        #expect(kinds("pk_live_51ABCDEFghijklmnop") == [])  // publishable keys are public
    }

    @Test func googleAPIKeys() {
        #expect(kinds("key=AIzaSyA-1234567890abcdefghijklmnopqrstu") == [.googleAPIKey])
        #expect(kinds("AIzaSyA-123") == [])
    }

    @Test func skKeys() {
        #expect(kinds("Authorization: Bearer sk-proj-AbCdEfGhIjKlMnOpQrStUvWxYz0123456789") == [.apiKey])
        #expect(kinds("sk-ant-api03-AbCdEfGhIjKlMnOpQrStUvWx-yz0123") == [.apiKey])
        #expect(kinds("sk-AbCdEfGhIjKlMnOpQrStUvWx") == [.apiKey])
        #expect(kinds("the sk-learn package and task-oriented work") == [])
    }

    @Test func webTokens() {
        let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"
        #expect(matches("Cookie: session=\(jwt); path=/") == [jwt])
        #expect(kinds("eyJhbGciOiJIUzI1NiJ9 alone") == [])
    }

    @Test func everyTokenFormatCompilesAndHasATest() {
        // A new row in `tokenFormats` needs its own test above; this counts them.
        #expect(SensitiveTextDetector.tokenFormats.count == 8)
        for format in SensitiveTextDetector.tokenFormats {
            #expect((try? NSRegularExpression(pattern: format.pattern)) != nil)
        }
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
        let text = "-----BEGIN PRIVATE KEY-----\nAKIAIOSFODNN7EXAMPLE\n-----END PRIVATE KEY-----"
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
        ]
        for text in texts {
            #expect(kinds(text) == [], "\(text)")
        }
    }

    @Test func severalFindingsInOrder() {
        let text = "card 4111111111111111 then key AKIAIOSFODNN7EXAMPLE"
        #expect(kinds(text) == [.cardNumber, .awsKey])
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
