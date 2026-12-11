#if DEBUG
import Foundation

/// `--selftest-update-check` and `--selftest-update-install` (debug builds only).
enum UpdateSelfTest {
    static func check() async {
        let current = AppVersion.current
        do {
            let release = try await GitHubReleaseFetcher().latestRelease()
            let comparison = release.version > current ? "newer than" : release.version == current ? "the same as" : "older than"
            AppLog.print("""
                [selftest] latest release \(release.version) (\(comparison) \(current))
                [selftest] page \(release.pageURL.absoluteString)
                [selftest] disk image \(release.diskImageURL.absoluteString), \(release.diskImageSize) bytes
                [selftest] important below: \(release.importantBelow.map(String.init(describing:)) ?? "-")\(release.importantBelow.map { current < $0 ? " (important for \(current))" : "" } ?? "")
                """)
        } catch {
            AppLog.print("[selftest] couldn't check: \(error.reason)")
        }
    }

    /// Install steps 2–5 against a local disk image and `<folder>/TransPop.app` (a copy of a release).
    static func install(diskImage: URL, into folder: URL) async {
        let target = folder.appending(path: "TransPop.app", directoryHint: .isDirectory)
        guard let installedVersion = version(of: target) else {
            AppLog.print("[selftest] no TransPop.app with a version in \(folder.path)")
            return
        }
        AppLog.print("[selftest] installed copy: \(installedVersion); availability: \(InstallAvailability.of(bundleURL: target, isDebugBuild: false))")
        var staged: URL?
        do {
            let started = ContinuousClock.now
            staged = try await UpdateInstaller.stage(diskImage: diskImage, replacing: target)
            AppLog.print("[selftest] staged \(staged!.path) in \(ms(since: started))")
            guard let newVersion = version(of: staged!) else {
                AppLog.print("[selftest] the staged app has no version")
                return
            }
            let verifyStarted = ContinuousClock.now
            try await UpdateVerifier.verify(app: staged!, expectedVersion: newVersion, currentVersion: installedVersion)
            AppLog.print("[selftest] verified \(newVersion) in \(ms(since: verifyStarted))")
            let installed = try UpdateInstaller.replace(target, with: staged!)
            AppLog.print("[selftest] replaced: \(installed.path) is now \(version(of: installed).map(String.init(describing:)) ?? "?")")
        } catch {
            if let staged { UpdateInstaller.discard(staged: staged) }
            AppLog.print("[selftest] refused: \((error as? UpdateInstallError)?.reason ?? error.localizedDescription)")
        }
    }

    /// The whole Update Now path against `<folder>/TransPop.app` (a release copy older than the latest
    /// release): check GitHub, download, verify, replace, then quit and open the updated copy.
    static func updateNow(into folder: URL) async -> UpdateController? {
        let target = folder.appending(path: "TransPop.app", directoryHint: .isDirectory)
        guard let installedVersion = version(of: target) else {
            AppLog.print("[selftest] no TransPop.app with a version in \(folder.path)")
            return nil
        }
        let defaults = UserDefaults(suiteName: "TransPopSelfTest-\(UUID().uuidString)")!
        let updater = UpdateController(defaults: defaults, currentVersion: installedVersion,
                                       installAvailability: InstallAvailability.of(bundleURL: target, isDebugBuild: false),
                                       bundleURL: target)
        await updater.check(manual: true)
        guard let release = updater.knownUpdate else {
            AppLog.print("[selftest] no update for \(installedVersion): \(updater.activity)")
            return nil
        }
        AppLog.print("[selftest] \(release.version) is available for \(installedVersion); installing")
        updater.installKnownUpdate()
        var last = ""
        while true {
            let now = "\(updater.activity)"
            if now != last, !now.hasPrefix("downloading") || last.isEmpty {
                AppLog.print("[selftest] \(now)")
                last = now
            }
            if case .installFailed = updater.activity { return updater }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private static func version(of app: URL) -> AppVersion? {
        (NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String)
            .flatMap(AppVersion.init)
    }

    private static func ms(since start: ContinuousClock.Instant) -> String {
        (ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds]))
    }
}

private extension Error {
    var reason: String { (self as? UpdateCheckError)?.reason ?? localizedDescription }
}
#endif
