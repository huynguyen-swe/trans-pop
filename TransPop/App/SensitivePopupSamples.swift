#if DEBUG
import Foundation

/// Debug-only: fixed popup states for `--selftest-popup-sensitive <case> [--dark] --snapshot <png>`
/// (plan 6), so the warning and the results of flagged text can be checked without sending anything.
/// The keys and tokens are made up.
enum SensitivePopupSamples {
    static let names = ["translate", "moved", "no-apple", "polish", "only-secret", "failed", "hidden-result", "rewrite-result"]

    static let request = "Send the key in the header: Authorization: Bearer sk-" + "proj-AbCdEfGhIjKlMnOpQrSt3f9a and then call the API."
    static let grammarRequest = "My password are hunter2, and the AWS key is AKIA" + "IOSFODNN7EXAMPLE, dont share it."

    static func state(_ name: String) -> (PopupState, ResultProtection?)? {
        let findings = SensitiveTextDetector.findings(in: request)
        let translatePrompt = SensitivePrompt.make(work: .translate, text: request, findings: findings,
                                                   destination: "Google", onThisMacAvailable: true)
        switch name {
        case "translate":
            return (.sensitive(translatePrompt), nil)
        case "moved":
            var moved = translatePrompt
            moved.moveHighlight(by: 1)
            return (.sensitive(moved), nil)
        case "no-apple":
            return (.sensitive(SensitivePrompt.make(work: .translate, text: request, findings: findings, destination: "Google",
                                                    onThisMacAvailable: false, languagePair: "English → Khmer")), nil)
        case "polish":
            let findings = SensitiveTextDetector.findings(in: grammarRequest)
            return (.sensitive(SensitivePrompt.make(work: .polish, text: grammarRequest, findings: findings,
                                                    destination: "api.example.com", onThisMacAvailable: true)), nil)
        case "only-secret":
            let secret = "AKIA" + "IOSFODNN7EXAMPLE"
            return (.sensitive(SensitivePrompt.make(work: .translate, text: secret, findings: SensitiveTextDetector.findings(in: secret),
                                                    destination: "Google", onThisMacAvailable: true)), nil)
        case "failed":
            let reason = TranslationError.engineUnavailable.localizedDescription
            return (.sensitive(translatePrompt.afterFailure(of: .onThisMac, reason: reason)), nil)
        case "hidden-result":
            let key = String(request[findings[0].range])
            let translation = Translation(text: "Gửi khóa trong header: Authorization: Bearer \(key) rồi gọi API.", detectedSource: "en")
            return (.result(translation), ResultProtection(processedBy: ProcessedByLabel.service("Google", hidden: findings), notSent: [key]))
        case "rewrite-result":
            let result = GrammarFixResult(input: grammarRequest,
                                          text: grammarRequest.replacingOccurrences(of: "password are", with: "password is")
                                              .replacingOccurrences(of: "dont", with: "don't"),
                                          engine: .appleIntelligence)
            return (.rewrite(GrammarFixPresentation.make(result)), ResultProtection(processedBy: ProcessedByLabel.appleIntelligence()))
        default:
            return nil
        }
    }
}
#endif
