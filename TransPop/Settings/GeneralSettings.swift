import AppKit
import ServiceManagement
import SwiftUI

/// Settings → General: shortcuts, launch at login, the sensitive text check and permissions.
struct GeneralSettings: View {
    @Bindable var settings: AppSettings
    let onShortcutChange: (HotKeyAction, Shortcut) -> String?
    let onShortcutRecording: (Bool) -> Void

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var launchAtLoginError: String?
    @State private var accessibilityGranted = Self.isAccessibilityGranted
    @State private var screenRecordingGranted = Self.isScreenRecordingGranted

    var body: some View {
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

            Section("Startup") {
                Toggle(isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin)) {
                    Text("Launch at login")
                    if let launchAtLoginError {
                        Text(launchAtLoginError)
                    }
                }
            }

            Section("Privacy") {
                Toggle(isOn: Binding(get: { settings.checksSensitiveText }, set: { settings.checksSensitiveText = $0 })) {
                    Text("Ask before translating sensitive text online")
                    Text("When text you translate, fix or polish has a key, sign-in token, card number or password copied from a password manager, it isn't sent to Google or your custom LLM until you agree.")
                }
            }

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
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityGranted = Self.isAccessibilityGranted
            screenRecordingGranted = Self.isScreenRecordingGranted
            launchAtLogin = SMAppService.mainApp.status == .enabled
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
