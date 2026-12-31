import AppKit
import SwiftUI

/// The open tab's settings (plan 18). The tabs are in `SettingsSidebar`, next to it in the window.
struct SettingsView: View {
    @Bindable var settings: AppSettings
    let navigation: SettingsNavigation
    let updater: UpdateController
    let apple: AppleTranslating
    let onShortcutChange: (HotKeyAction, Shortcut) -> String?
    let onShortcutRecording: (Bool) -> Void

    /// Checked here, not in a tab: it can switch the engine back to Google, whichever tab is open.
    @State private var appleAvailability: AppleAvailability = .unsupported

    /// Yellow warning text: the system yellow in dark mode, a darker yellow in light mode, where the
    /// system yellow is too pale to read on the form.
    static let warningColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .systemYellow
            : NSColor(srgbRed: 0.6, green: 0.45, blue: 0, alpha: 1)
    })

    private var preferences: TranslationPreferences { settings.preferences }

    var body: some View {
        detail
            .formStyle(.grouped)
            .task(id: availabilityKey) { await refreshAppleAvailability() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await refreshAppleAvailability() }
            }
    }

    @ViewBuilder
    private var detail: some View {
        switch navigation.tab {
        case .general:
            GeneralSettings(settings: settings, onShortcutChange: onShortcutChange, onShortcutRecording: onShortcutRecording)
        case .translation:
            TranslationSettings(settings: settings, appleAvailability: appleAvailability)
        case .grammar:
            Form { Section("Engine") { GrammarEngineSettings(settings: settings) } }
        case .live:
            LiveTranslationSettings(settings: settings, appleAvailability: appleAvailability)
        case .about:
            AboutSettings(updater: updater)
        }
    }

    // MARK: - Helpers

    private var availabilityKey: String {
        "\(preferences.source.storageValue)→\(preferences.target.rawValue)"
    }

    /// Re-checks Apple for the current pair, and switches back to Google if Apple was chosen but isn't installed.
    private func refreshAppleAvailability() async {
        let availability = await apple.availability(from: preferences.source, to: preferences.target)
        appleAvailability = availability
        if preferences.engine == .apple, availability != .installed {
            settings.fallBackToGoogle(
                reason: "Apple isn't available for \(preferences.source.displayName) → \(preferences.target.displayName), so Google is used."
            )
        }
    }
}

/// The tabs.
struct SettingsSidebar: View {
    let navigation: SettingsNavigation

    var body: some View {
        VStack(spacing: 0) {
            // Keeps the list from reaching under the title bar, where macOS fades its top edge, and the first
            // tab with it. The list never scrolls.
            Color.clear.frame(height: 8)
            // A click below the tabs clears a list's selection; the open tab stays chosen then.
            List(SettingsTab.allCases, selection: Binding(get: { navigation.tab }, set: { if let tab = $0 { navigation.tab = tab } })) { tab in
                TabLabel(tab: tab, isChosen: tab == navigation.tab)
                    .listRowBackground(TabBackground(isChosen: tab == navigation.tab))
            }
            .listStyle(.sidebar)
        }
    }
}

/// The chosen tab's accent color. By itself the sidebar turns gray once a field in the settings has the focus.
private struct TabBackground: View {
    let isChosen: Bool
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        if isChosen, appearsActive {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlAccentColor))
                .padding(.horizontal, 10)
        }
    }
}

/// A tab's icon and name in the color of the settings' own text. By itself a sidebar draws the icon in the
/// Mac's accent color and the name in full black or white, darker than the text next to it.
private struct TabLabel: View {
    let tab: SettingsTab
    let isChosen: Bool
    @Environment(\.appearsActive) private var appearsActive

    /// The label color as it is outside a sidebar; inside one, macOS makes it fully black or white.
    private static let textColor = Color(nsColor: NSColor(name: nil) { appearance in
        var color = NSColor.labelColor
        NSAppearance(named: appearance.bestMatch(from: [.aqua, .darkAqua]) ?? .aqua)?.performAsCurrentDrawingAppearance {
            color = NSColor.labelColor.usingColorSpace(.sRGB) ?? color
        }
        return color
    })

    var body: some View {
        Label {
            // The weight is set here too: the sidebar's own bold stayed on the tab left, and was missing on the
            // new one, after a field in the settings had the focus.
            (color.map { Text(tab.title).foregroundStyle($0) } ?? Text(tab.title))
                .fontWeight(isChosen ? .semibold : .regular)
        } icon: {
            if let color { Image(systemName: tab.icon).foregroundStyle(color) } else { Image(systemName: tab.icon) }
        }
    }

    /// None while another app is in front: the sidebar then dims the name and the icon.
    private var color: Color? {
        guard appearsActive else { return nil }
        return isChosen ? Color(nsColor: .alternateSelectedControlTextColor) : Self.textColor
    }
}
