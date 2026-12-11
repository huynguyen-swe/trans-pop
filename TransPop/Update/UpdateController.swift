import AppKit
import Foundation
import Observation

/// When an automatic check is due: about once a week, counted from the last check (or from the first
/// launch, so a fresh install doesn't contact GitHub right away). There is no timer: the app asks this
/// only at launch and when the Mac wakes.
nonisolated enum UpdateSchedule {
    static let interval: TimeInterval = 7 * 24 * 60 * 60

    static func isDue(lastCheck: Date?, firstLaunch: Date, now: Date) -> Bool {
        let since = lastCheck ?? firstLaunch
        // A clock set back also counts as due, so checks don't stop until it catches up.
        return now.timeIntervalSince(since) >= interval || now < since
    }
}

/// Checks for updates and installs them on Update Now (see `plans/auto-update.md`). Everything shows in
/// Settings → Updates, plus one menu bar menu item while an update is known; nothing pops up.
@Observable
final class UpdateController {
    enum Activity: Equatable {
        case idle
        case checking
        case checkFailed(String)
        case downloading(received: Int64, total: Int64)
        case verifying
        case installing
        case installFailed(String)

        var isBusy: Bool {
            switch self {
            case .checking, .downloading, .verifying, .installing: true
            case .idle, .checkFailed, .installFailed: false
            }
        }
    }

    private(set) var activity: Activity = .idle
    /// A check this session found nothing newer ("TransPop ‹version› is the latest version.").
    private(set) var isUpToDate = false
    private(set) var lastCheck: Date?
    /// The newest release found that is newer than this version; kept until installed, skipped or superseded.
    private(set) var knownUpdate: Release?
    private(set) var skippedVersion: AppVersion?
    /// The important update whose arrow on the menu bar icon has been seen (the menu opened, or a manual
    /// check found it in Settings). The arrow shows once per version.
    private(set) var importantSeenVersion: AppVersion?
    private(set) var installAvailability: InstallAvailability
    /// Bumped to make Settings scroll to its Updates section.
    private(set) var revealRequest = 0
    let currentVersion: AppVersion

    /// "Check for updates automatically" (on by default).
    var automaticChecks: Bool {
        didSet {
            defaults.set(automaticChecks, forKey: Key.automatic)
            if automaticChecks { scheduleAutomaticCheck() } else { pendingCheck?.cancel() }
        }
    }

    /// The update the menu bar menu offers: known and not skipped.
    var menuUpdate: Release? {
        guard let knownUpdate, knownUpdate.version != skippedVersion else { return nil }
        return knownUpdate
    }

    /// The up arrow on the menu bar icon: the menu offers an update that the release notes mark important
    /// for this version, automatic checks are on, and the arrow hasn't been seen for that version yet.
    /// Nothing else appears: the menu item is the same as for any update (see `plans/important-updates.md`).
    var showsImportantBadge: Bool {
        guard automaticChecks, let update = menuUpdate, let importantBelow = update.importantBelow else { return false }
        return currentVersion < importantBelow && update.version != importantSeenVersion
    }

    /// The menu opened: the arrow has done its job for this version.
    func markImportantSeen() {
        guard showsImportantBadge, let version = menuUpdate?.version else { return }
        setImportantSeen(version)
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetcher: ReleaseFetching
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let bundleURL: URL
    @ObservationIgnored private let firstLaunch: Date
    @ObservationIgnored private var pendingCheck: Task<Void, Never>?
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var lastKeyRejectedCheck: Date?

    /// How long after launch or wake an automatic check waits, so it never competes with the user's first action.
    static let automaticCheckDelay: Duration = .seconds(60)

    private enum Key {
        static let automatic = "updates.automatic"
        static let lastCheck = "updates.lastCheck"
        static let firstLaunch = "updates.firstLaunch"
        static let knownUpdate = "updates.known"
        static let skipped = "updates.skipped"
        static let importantSeen = "updates.importantSeen"
        static let lastKeyRejectedCheck = "updates.lastKeyRejectedCheck"
    }

    init(defaults: UserDefaults = .standard,
         fetcher: ReleaseFetching = GitHubReleaseFetcher(),
         currentVersion: AppVersion = .current,
         installAvailability: InstallAvailability = .forRunningApp,
         bundleURL: URL = Bundle.main.bundleURL,
         now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.fetcher = fetcher
        self.currentVersion = currentVersion
        self.installAvailability = installAvailability
        self.bundleURL = bundleURL
        self.now = now
        automaticChecks = defaults.object(forKey: Key.automatic) == nil ? true : defaults.bool(forKey: Key.automatic)
        lastCheck = defaults.object(forKey: Key.lastCheck) as? Date
        if let date = defaults.object(forKey: Key.firstLaunch) as? Date {
            firstLaunch = date
        } else {
            firstLaunch = now()
            defaults.set(firstLaunch, forKey: Key.firstLaunch)
        }
        skippedVersion = defaults.string(forKey: Key.skipped).flatMap(AppVersion.init)
        importantSeenVersion = defaults.string(forKey: Key.importantSeen).flatMap(AppVersion.init)
        lastKeyRejectedCheck = defaults.object(forKey: Key.lastKeyRejectedCheck) as? Date
        knownUpdate = defaults.data(forKey: Key.knownUpdate).flatMap { try? JSONDecoder().decode(Release.self, from: $0) }
        // Installed since (by Update Now or by hand): nothing to offer any more.
        if let knownUpdate, knownUpdate.version <= currentVersion { setKnownUpdate(nil) }
    }

    /// Called once at launch: clears what an earlier attempt left, then checks at launch and on wake when due.
    func start() {
        Task.detached(priority: .utility) { UpdateInstaller.cleanUp() }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleAutomaticCheck() }
        }
        scheduleAutomaticCheck()
    }

    var isAutomaticCheckDue: Bool {
        automaticChecks && UpdateSchedule.isDue(lastCheck: lastCheck, firstLaunch: firstLaunch, now: now())
    }

    /// Starts one delayed check if one is due; nothing waits otherwise.
    func scheduleAutomaticCheck() {
        guard isAutomaticCheckDue else { return }
        pendingCheck?.cancel()
        pendingCheck = Task { [weak self] in
            try? await Task.sleep(for: Self.automaticCheckDelay)
            guard !Task.isCancelled else { return }
            await self?.runAutomaticCheckIfDue()
        }
    }

    func runAutomaticCheckIfDue() async {
        guard isAutomaticCheckDue, !activity.isBusy else { return }
        await check(manual: false)
    }

    /// Whether Google rejecting the bundled key should start a check: automatic checks are on, the menu
    /// offers no update yet, and no check ran for this reason in the last 7 days. The date is stored
    /// because the Google engine's gtx week is in memory only: after every relaunch the first translation
    /// is rejected again, and without it each launch would check (see `plans/important-updates.md`).
    var isCheckAfterRejectedKeyDue: Bool {
        guard automaticChecks, menuUpdate == nil else { return false }
        guard let last = lastKeyRejectedCheck else { return true }
        return UpdateSchedule.isDue(lastCheck: last, firstLaunch: last, now: now())
    }

    /// Google rejected the bundled key: the fix is a release with a new key, which may already be out,
    /// so check now instead of waiting for the weekly check. It counts as an automatic check: it moves
    /// the weekly schedule, says nothing when it fails, and an important update it finds gets the badge.
    func checkAfterRejectedKey() async {
        guard isCheckAfterRejectedKeyDue, !activity.isBusy else { return }
        // Stored before the request, so a failed check doesn't run again at the next launch either.
        lastKeyRejectedCheck = now()
        defaults.set(lastKeyRejectedCheck, forKey: Key.lastKeyRejectedCheck)
        pendingCheck?.cancel()
        await check(manual: false)
    }

    /// The Check for Updates button.
    func checkNow() {
        Task { await check(manual: true) }
    }

    func check(manual: Bool) async {
        guard !activity.isBusy else { return }
        if manual { activity = .checking }
        do {
            let release = try await fetcher.latestRelease()
            lastCheck = now()
            defaults.set(lastCheck, forKey: Key.lastCheck)
            apply(release, manual: manual)
            activity = .idle
        } catch {
            // An automatic check that fails says nothing and tries again at the next launch or wake.
            activity = manual ? .checkFailed(error.reason) : .idle
        }
    }

    private func apply(_ release: Release, manual: Bool) {
        if release.version > currentVersion {
            isUpToDate = false
            // Skip This Version only hides it from automatic checks; the button shows it again.
            if manual || release.version != skippedVersion { setKnownUpdate(release) }
            // A manual check runs in Settings, where the update is on screen: no arrow for it afterwards.
            if manual, let importantBelow = release.importantBelow, currentVersion < importantBelow {
                setImportantSeen(release.version)
            }
        } else {
            isUpToDate = true
            setKnownUpdate(nil)
        }
    }

    func skipKnownUpdate() {
        guard let knownUpdate else { return }
        skippedVersion = knownUpdate.version
        defaults.set(knownUpdate.version.description, forKey: Key.skipped)
        setKnownUpdate(nil)
        if !activity.isBusy { activity = .idle }
    }

    /// The menu bar item: Settings scrolls to the Updates section.
    func reveal() {
        revealRequest += 1
    }

    // MARK: - Install

    /// Update Now: download, verify, replace, relaunch. Nothing is replaced unless every check passes.
    func installKnownUpdate() {
        guard let release = knownUpdate, installAvailability == .available, installTask == nil else { return }
        let target = bundleURL
        let current = currentVersion
        activity = .downloading(received: 0, total: release.diskImageSize)
        installTask = Task { [weak self] in
            var staged: URL?
            do {
                let diskImage = try await UpdateInstaller.download(release) { received, total in
                    Task { @MainActor in self?.showProgress(received: received, total: total) }
                }
                try Task.checkCancellation()
                self?.activity = .verifying
                staged = try await UpdateInstaller.stage(diskImage: diskImage, replacing: target)
                try await UpdateVerifier.verify(app: staged!, expectedVersion: release.version, currentVersion: current)
                try Task.checkCancellation()
                self?.activity = .installing
                let installed = try UpdateInstaller.replace(target, with: staged!)
                UpdateInstaller.cleanUp()
                UpdateInstaller.relaunch(installed)
            } catch {
                if let staged { UpdateInstaller.discard(staged: staged) }
                UpdateInstaller.cleanUp()
                self?.installTask = nil
                if error is CancellationError {
                    self?.activity = .idle
                } else {
                    self?.activity = .installFailed((error as? UpdateInstallError)?.reason ?? error.localizedDescription)
                }
            }
        }
    }

    /// Cancel, offered until the replace starts.
    func cancelInstall() {
        guard activity != .installing else { return }
        installTask?.cancel()
    }

    private func showProgress(received: Int64, total: Int64) {
        guard case .downloading = activity else { return }
        activity = .downloading(received: received, total: total > 0 ? total : knownUpdate?.diskImageSize ?? 0)
    }

    private func setImportantSeen(_ version: AppVersion) {
        importantSeenVersion = version
        defaults.set(version.description, forKey: Key.importantSeen)
    }

    private func setKnownUpdate(_ release: Release?) {
        knownUpdate = release
        if let release, let data = try? JSONEncoder().encode(release) {
            defaults.set(data, forKey: Key.knownUpdate)
        } else {
            defaults.removeObject(forKey: Key.knownUpdate)
        }
    }

    #if DEBUG
    /// Fixed states for `--selftest-settings --update-state <name> --snapshot <png>`.
    func showSample(_ name: String) {
        let release = Release(version: AppVersion("0.5")!, pageURL: Release.latestPageURL,
                              diskImageURL: Release.latestPageURL, diskImageSize: 6_082_000)
        installAvailability = .available
        switch name {
        case "available": knownUpdate = release
        case "downloading": knownUpdate = release; activity = .downloading(received: 3_100_000, total: 6_082_000)
        case "install-failed": knownUpdate = release; activity = .installFailed(UpdateInstallError.badSignature.reason)
        case "translocated": knownUpdate = release; installAvailability = .translocated
        case "latest": lastCheck = now(); isUpToDate = true
        case "check-failed": activity = .checkFailed(UpdateCheckError.offline.reason)
        // An important update for this version, found by an automatic check: the badge on the menu bar icon.
        // The longest version there can be, to see that the menu item and its chip never crowd each other.
        case "important":
            knownUpdate = Release(version: AppVersion("10.10.10.10")!, pageURL: Release.latestPageURL,
                                  diskImageURL: Release.latestPageURL, diskImageSize: 6_082_000,
                                  importantBelow: AppVersion("10.10.10.10")!)
        default: break
        }
    }
    #endif
}

private extension Error {
    var reason: String { (self as? UpdateCheckError)?.reason ?? localizedDescription }
}
