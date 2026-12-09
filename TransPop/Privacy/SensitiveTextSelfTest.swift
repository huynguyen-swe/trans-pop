#if DEBUG
import Foundation

/// Debug-only: `--selftest-sensitive <text>` prints what the check finds in `text`, the text
/// "Hide it and send" would send, and how long the check takes (median of 50 runs).
enum SensitiveTextSelfTest {
    static func run(_ text: String) {
        let findings = SensitiveTextDetector.findings(in: text)
        AppLog.print("[selftest sensitive] \(text.count) characters, \(findings.count) found")
        for finding in findings {
            AppLog.print("  \(finding.label): \(text[finding.range])")
        }
        let masked = SensitiveTextMask.hide(text, findings: findings)
        if !findings.isEmpty {
            AppLog.print("  sent when hidden: \(masked.text.prefix(300))")
        }

        let clock = ContinuousClock()
        var times: [Duration] = []
        for _ in 0..<50 {
            let started = clock.now
            _ = SensitiveTextDetector.findings(in: text)
            times.append(clock.now - started)
        }
        times.sort()
        let format = Duration.UnitsFormatStyle(allowedUnits: [.milliseconds, .microseconds], width: .abbreviated)
        AppLog.print("  check: median \(times[times.count / 2].formatted(format)), slowest \(times.last!.formatted(format))")
    }

    /// `--selftest-sensitive-file <path>`: splits the file into paragraphs (blank lines) and prints
    /// how many the check flags, with each finding's label and hidden form, to measure false alarms.
    static func runFile(_ path: String) {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            AppLog.print("[selftest sensitive] can't read \(path)")
            return
        }
        let paragraphs = text.components(separatedBy: "\n\n").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var flagged = 0
        for paragraph in paragraphs {
            let findings = SensitiveTextDetector.findings(in: paragraph)
            guard !findings.isEmpty else { continue }
            flagged += 1
            for finding in findings {
                AppLog.print("  \(finding.label): \(SensitivePrompt.excerpt(of: paragraph, around: finding))")
            }
        }
        AppLog.print("[selftest sensitive] \((path as NSString).lastPathComponent): \(flagged)/\(paragraphs.count) paragraphs flagged")
    }
}
#endif
