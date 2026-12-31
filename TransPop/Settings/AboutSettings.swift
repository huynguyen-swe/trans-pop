import AppKit
import SwiftUI

/// Settings → About: the version, updates, support and Quit.
struct AboutSettings: View {
    let updater: UpdateController

    /// The developer's GitHub Sponsors page.
    private static let sponsorURL = URL(string: "https://github.com/sponsors/huynguyen-swe")!

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("TransPop").font(.headline)
                        Text("Version \(Self.version)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Quit TransPop") { NSApp.terminate(nil) }
                }
            }

            Section("Updates") {
                UpdateSettings(updater: updater)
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
        }
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    }
}
