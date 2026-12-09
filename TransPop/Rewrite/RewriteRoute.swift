import Foundation

/// Which engine one Fix grammar or Polish request uses. Normally the one chosen in Settings; text
/// the sensitive text check flagged (plan 6) can go another way for that request only.
nonisolated enum RewriteRoute: Equatable, Sendable {
    /// The engine chosen in Settings.
    case chosen
    /// Apple Intelligence (or, for Fix grammar, spelling only), even when a custom LLM is chosen.
    case onThisMac
    /// The chosen engine, told to keep `SensitiveTextMask` placeholders as they are.
    case chosenKeepingPlaceholders
}
