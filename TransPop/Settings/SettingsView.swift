import AppKit
import ServiceManagement
import SwiftUI

/// The Settings window content (see the "Settings window" mockup).
struct SettingsView: View {
    @Bindable var settings: AppSettings
    let updater: UpdateController
    let apple: AppleTranslating
    let onShortcutChange: (HotKeyAction, Shortcut) -> String?
    let onShortcutRecording: (Bool) -> Void

    @State private var appleAvailability: AppleAvailability = .unsupported
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginError: String?
    @State private var accessibilityGranted = Self.isAccessibilityGranted
    @State private var screenRecordingGranted = Self.isScreenRecordingGranted
    /// The form's full content height, measured from its scroll view.
    @State private var contentHeight: CGFloat = 600
    /// The last `updater.revealRequest` scrolled to, so reopening Settings normally doesn't scroll.
    @State private var handledRevealRequest = 0

    static let updatesSectionID = "updates"

    /// Yellow warning text: the system yellow in dark mode, a darker yellow in light mode, where the
    /// system yellow is too pale to read on the form.
    static let warningColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .systemYellow
            : NSColor(srgbRed: 0.6, green: 0.45, blue: 0, alpha: 1)
    })

    /// The developer's GitHub Sponsors page (Settings → Support TransPop).
    private static let sponsorURL = URL(string: "https://github.com/sponsors/huynguyen-swe")!

    private var preferences: TranslationPreferences { settings.preferences }

    var body: some View {
        ScrollViewReader { proxy in
            form
                .task(id: updater.revealRequest) {
                    guard updater.revealRequest != handledRevealRequest else { return }
                    handledRevealRequest = updater.revealRequest
                    // Once the form has its height (first open), then scroll.
                    try? await Task.sleep(for: .milliseconds(150))
                    withAnimation { proxy.scrollTo(Self.updatesSectionID, anchor: .top) }
                }
        }
    }

    private var form: some View {
        Form {
            Section("Shortcuts") {
                ForEach(HotKeyAction.allCases, id: \.self) { action in
                    LabeledContent(action.title) {
                        ShortcutRecorderView(
                            shortcut: settings.shortcut(for: action),
                            defaultShortcut: action.defaultShortcut,
                            onChange: { onShortcutChange(action, $0) },
                            onRecordingChange: onShortcutRecording
                        )
                    }
                }
            }

            Section("Translation") {
                LanguagePicker(title: "Translate from", selection: preferences.source, includesDetect: true) { choice in
                    settings.setSource(choice)
                }
                LanguagePicker(title: "Translate into", selection: .language(preferences.target), includesDetect: false) { choice in
                    if let language = choice.language { settings.setTarget(language) }
                }
            }

            Section("Engines") {
                Picker(selection: Binding(get: { preferences.engine }, set: settings.setEngine)) {
                    Text(TranslationEngineKind.google.displayName).tag(TranslationEngineKind.google)
                    switch appleAvailability {
                    case .installed:
                        Text(TranslationEngineKind.apple.displayName).tag(TranslationEngineKind.apple)
                    case .needsDownload:
                        Text("\(TranslationEngineKind.apple.displayName) · needs download")
                            .tag(TranslationEngineKind.apple)
                            .selectionDisabled()
                    case .unsupported:
                        EmptyView()
                    }
                } label: {
                    Text("Translation engine")
                    if let note = engineHint {
                        Text(note)
                    }
                }
                if appleAvailability == .needsDownload {
                    Button("Open Translation Languages…") {
                        NSWorkspace.shared.open(AppleTranslator.languagesSettingsURL)
                    }
                }
                Picker(selection: Binding(get: { preferences.dictionaryEngine }, set: settings.setDictionaryEngine)) {
                    ForEach(DictionaryEngineKind.allCases, id: \.self) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                } label: {
                    Text("Dictionary engine")
                    Text("For words and phrases it has an entry for. With the Apple engine, single words only.")
                }
                Toggle(isOn: Binding(get: { preferences.fallbackEnabled }, set: settings.setFallbackEnabled)) {
                    Text("Use the other translation engine when one fails")
                    Text("One-off translations only, e.g. when Google is rate-limited or you are offline. Live translation, Fix grammar and Polish never switch engines.")
                }
                GrammarEngineSettings(settings: settings)
            }

            Section("Live translation") {
                Picker(selection: $settings.liveEngine) {
                    ForEach(LiveEngineChoice.allCases, id: \.self) { choice in
                        if choice == .apple, appleAvailability != .installed {
                            Text(choice.displayName + (appleAvailability == .needsDownload ? " · needs download" : " · not available"))
                                .tag(choice)
                                .selectionDisabled()
                        } else {
                            Text(choice.displayName).tag(choice)
                        }
                    }
                } label: {
                    Text("Engine")
                    let usesGoogle = settings.liveUsesGoogle
                    if settings.livePreferences.engine == .apple, appleAvailability != .installed {
                        Text("Apple can't translate \(preferences.source.displayName) → \(preferences.target.displayName) on this Mac yet. Live translation asks what to do when it starts.")
                    } else if !usesGoogle {
                        Text("Apple translates on this Mac; Google gets one request per subtitle line, and several per sentence of automatic captions.")
                    }
                    if usesGoogle {
                        Text("\(Image(systemName: "exclamationmark.triangle.fill")) Live translation asks Google for every new subtitle line, and several times per sentence of automatic captions, so Google may limit TransPop for a while during a long video. Apple has no limit.")
                            .foregroundStyle(Self.warningColor)
                    }
                }
                Picker(selection: $settings.liveDisplay) {
                    ForEach(LiveDisplay.allCases, id: \.self) { display in
                        Text(display.displayName).tag(display)
                    }
                } label: {
                    Text("Show")
                    Text("The translation covers the original, or shows it above the translation.")
                }
                Toggle(isOn: $settings.liveDarkensArea) {
                    Text("Darken the area")
                    Text("Hides the video under the area. It clears while the pointer is over the area, so you can adjust it and use the video's controls.")
                }
                LabeledContent {
                    HStack {
                        // Whole steps of 5 %, without the marks a stepped slider draws.
                        Slider(value: Binding(get: { settings.liveFillTransparency },
                                              set: { settings.liveFillTransparency = ($0 * 20).rounded() / 20 }),
                               in: AppSettings.liveFillTransparencyRange) { Text("Transparency") }
                            .labelsHidden()
                            .frame(width: 140)
                        Text(settings.liveFillTransparency, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 36, alignment: .trailing)
                    }
                } label: {
                    Text("Transparency")
                    Text("How much of the video shows through the darkened area.")
                }
                .disabled(!settings.liveDarkensArea)
            }

            Section("Privacy") {
                Toggle(isOn: Binding(get: { settings.checksSensitiveText }, set: { settings.checksSensitiveText = $0 })) {
                    Text("Check for sensitive text before sending")
                    Text("Keys, sign-in tokens, card numbers and passwords copied from a password manager stay on this Mac unless you choose to send them.")
                }
            }

            Section("General") {
                Toggle(isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin)) {
                    Text("Launch at login")
                    if let launchAtLoginError {
                        Text(launchAtLoginError)
                    }
                }
            }

            Section("Updates") {
                UpdateSettings(updater: updater)
            }
            .id(Self.updatesSectionID)

            Section("Permissions") {
                PermissionRow(
                    name: AccessibilityPermission.paneName(),
                    purpose: "Needed to read selected text (\(settings.shortcut(for: .translateSelection).displayString)).",
                    granted: accessibilityGranted
                ) {
                    // Always open the pane: `requestAccess()` does nothing once access is granted.
                    AccessibilityPermission.openSystemSettings()
                }
                PermissionRow(
                    name: "Screen Recording",
                    purpose: "Needed to read text in a screen area (\(settings.shortcut(for: .translateArea).displayString)).",
                    granted: screenRecordingGranted
                ) {
                    if screenRecordingGranted {
                        ScreenRecordingPermission.openSystemSettings()
                    } else {
                        // Asking first lists TransPop in the pane.
                        ScreenRecordingPermission.requestAndOpenSystemSettings()
                    }
                }
            }

            Section {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Support TransPop")
                        Text("TransPop is free, with no ads or tracking. If it saves you time, you can sponsor its development.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { NSWorkspace.shared.open(Self.sponsorURL) } label: {
                        Label("Sponsor ↗", systemImage: "heart")
                    }
                }
            }

            Section {
                HStack {
                    Text("TransPop \(Self.version)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit TransPop") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentSize.height }) { _, height in
            contentHeight = height
        }
        // As tall as the content, but never taller than the screen; the form scrolls beyond that.
        .frame(width: 500, height: min(contentHeight, Self.maxHeight))
        .task(id: availabilityKey) { await refreshAppleAvailability() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityGranted = Self.isAccessibilityGranted
            screenRecordingGranted = Self.isScreenRecordingGranted
            launchAtLogin = SMAppService.mainApp.status == .enabled
            Task { await refreshAppleAvailability() }
        }
    }

    // MARK: - Helpers

    private var availabilityKey: String {
        "\(preferences.source.storageValue)→\(preferences.target.rawValue)"
    }

    private var engineHint: String? {
        if let note = settings.engineNote { return note }
        if appleAvailability == .needsDownload {
            return "To use Apple, download the languages in System Settings → General → Language & Region → Translation Languages."
        }
        return nil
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

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "Couldn't change this: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private static var isAccessibilityGranted: Bool {
        showsPermissionsGranted || AccessibilityPermission.isTrusted
    }

    private static var isScreenRecordingGranted: Bool {
        showsPermissionsGranted || ScreenRecordingPermission.isGranted
    }

    /// `--selftest-settings --granted` shows both permissions as granted (README screenshot from a debug
    /// build, which macOS treats as another app than the signed release).
    private static var showsPermissionsGranted: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--selftest-settings") && CommandLine.arguments.contains("--granted")
        #else
        false
        #endif
    }

    /// Leaves room for the title bar and a margin on the screen the window opens on.
    private static var maxHeight: CGFloat {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.height ?? 800
        return max(360, visible - 80)
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }
}

/// A permission's status, what needs it, and a button that opens its System Settings pane.
private struct PermissionRow: View {
    let name: String
    let purpose: String
    let granted: Bool
    let open: () -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(granted ? Color.green : Color.orange)
                        .frame(width: 8, height: 8)
                    Text(granted ? "Granted" : "Not granted")
                }
                Button("Open System Settings", action: open)
                    .accessibilityLabel("Open \(name) settings")
            }
        } label: {
            Text(name)
            Text(purpose)
        }
    }
}
