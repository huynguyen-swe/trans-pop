import Foundation
import Observation

/// The tabs of the Settings window, in the sidebar's order (plan 18).
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, translation, grammar, live, about

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .translation: "Translation"
        case .grammar: "Grammar and polish"
        case .live: "Live translation"
        case .about: "About"
        }
    }

    /// SF Symbol.
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .translation: "character.bubble"
        case .grammar: "text.badge.checkmark"
        case .live: "captions.bubble"
        case .about: "info.circle"
        }
    }
}

/// The open tab. Kept while TransPop runs, so Settings opens where it was left; not saved.
@Observable
final class SettingsNavigation {
    var tab = SettingsTab.general
}
