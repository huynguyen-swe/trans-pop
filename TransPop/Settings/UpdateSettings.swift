import AppKit
import SwiftUI

/// Settings → About → Updates: the automatic-check toggle, the status line with Check for Updates, and a known
/// update with Update Now and Skip This Version (see `plans/auto-update.md` → "UI").
struct UpdateSettings: View {
    @Bindable var updater: UpdateController

    var body: some View {
        Toggle(isOn: $updater.automaticChecks) {
            Text("Check for updates automatically")
            Text("Once a week, TransPop asks GitHub for the latest release. Updates are installed only when you click Update Now.")
        }
        if let release = updater.knownUpdate {
            updateRow(release)
        } else {
            statusRow
        }
    }

    // MARK: - No update known

    private var statusRow: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if updater.activity == .checking {
                    ProgressView().controlSize(.small)
                }
                Button("Check for Updates", action: updater.checkNow)
                    .disabled(updater.activity.isBusy)
            }
        } label: {
            Text(statusText)
        }
    }

    private var statusText: String {
        switch updater.activity {
        case .checking:
            return "Checking…"
        case .checkFailed(let reason):
            return "Couldn't check for updates (\(reason))."
        default:
            if updater.isUpToDate {
                return "TransPop \(updater.currentVersion) is the latest version."
            }
            if let lastCheck = updater.lastCheck {
                return "Last checked \(lastCheck.formatted(date: .abbreviated, time: .shortened))."
            }
            return "Not checked yet."
        }
    }

    // MARK: - Update known

    @ViewBuilder
    private func updateRow(_ release: Release) -> some View {
        LabeledContent {
            updateControls(release)
        } label: {
            Text("TransPop \(release.version.description) is available (you have \(updater.currentVersion.description)).")
            Link("Release notes ↗", destination: release.pageURL)
                .font(.system(size: 11))
        }
        if case .installFailed(let reason) = updater.activity {
            Text("Couldn't install the update (\(reason)).")
                .foregroundStyle(.secondary)
        } else if let note = updater.installAvailability.note {
            Text(note)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func updateControls(_ release: Release) -> some View {
        switch updater.activity {
        case .downloading(let received, let total):
            progress("Downloading… \(Self.megabytes(received)) of \(Self.megabytes(total)) MB",
                     value: total > 0 ? Double(received) / Double(total) : nil, cancellable: true)
        case .verifying:
            progress("Checking the signature…", value: nil, cancellable: true)
        case .installing:
            progress("Installing…", value: nil, cancellable: false)
        case .installFailed:
            downloadButton(release)
        default:
            if updater.installAvailability == .available {
                HStack(spacing: 8) {
                    Button("Skip This Version", action: updater.skipKnownUpdate)
                    Button("Update Now", action: updater.installKnownUpdate)
                        .buttonStyle(.borderedProminent)
                }
            } else {
                downloadButton(release)
            }
        }
    }

    private func progress(_ title: String, value: Double?, cancellable: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .trailing, spacing: 3) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                ProgressView(value: value)
                    .frame(width: 140)
            }
            if cancellable {
                Button("Cancel", action: updater.cancelInstall)
            }
        }
    }

    private func downloadButton(_ release: Release) -> some View {
        Button("Download ↗") { NSWorkspace.shared.open(release.pageURL) }
    }

    private static func megabytes(_ bytes: Int64) -> String {
        (Double(bytes) / 1_000_000).formatted(.number.precision(.fractionLength(1)))
    }
}
