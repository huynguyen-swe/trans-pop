import AppKit
import ImageIO

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.mainMenu = MainMenu.make()
        app.run()
    }

    private let log = AppLog(category: "app")
    private let shortcutStore = ShortcutStore()
    private let settings = AppSettings()
    private var statusMenu: StatusMenuController?
    private let textGrabber: TextGrabber = SelectedTextGrabber()
    /// When Google rejects the bundled key, a release with a new key may be out: check for it.
    private lazy var translator = GoogleEngine(onKeyRejected: { [weak self] in
        Task { @MainActor in await self?.updater.checkAfterRejectedKey() }
    })
    private let apple = AppleTranslator()
    private lazy var service = TranslationService(google: translator, apple: apple)
    private lazy var grammarFix = GrammarFixService(customRewriter: { [settings] in Self.customRewriter(settings) })
    private lazy var polish = PolishService(customRewriter: { [settings] in Self.customRewriter(settings) })

    /// The custom LLM when it is the chosen grammar engine (read for every request).
    private static func customRewriter(_ settings: AppSettings) -> ModelRewriter? {
        guard settings.rewriteEngine == .customLLM else { return nil }
        return ModelRewriter(model: ChatCompletionsModel(configuration: settings.customLLM))
    }
    private let popup = PopupController()
    private let settingsWindow = SettingsWindowController()
    private let settingsNavigation = SettingsNavigation()
    private lazy var updater = UpdateController(defaults: Self.updateDefaults)
    private var importantBadgeTask: Task<Void, Never>?

    /// Debug sample states of the updater keep their data apart from the real one.
    private static var updateDefaults: UserDefaults {
        #if DEBUG
        if CommandLine.arguments.contains("--selftest-important-badge") {
            return UserDefaults(suiteName: "TransPopSelfTest-\(UUID().uuidString)")!
        }
        #endif
        return .standard
    }
    private let areaSelection = RegionSelectionOverlay()
    private var currentTask: Task<Void, Never>?

    private var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The app is the test host; don't grab the hotkey or add a menu bar icon during tests.
        guard !isRunningUnitTests else { return }
        let statusMenu = StatusMenuController(
            onAction: { [weak self] action in self?.run(action, source: "menu") },
            onSettings: { [weak self] in self?.openSettings() },
            availableUpdate: { [weak self] in self?.updater.menuUpdate?.version },
            onUpdate: { [weak self] in self?.openSettings(tab: .about) },
            onOpen: { [weak self] in self?.updater.markImportantSeen() },
            selectionState: { [textGrabber] in textGrabber.peek() },
            isLiveRunning: { [weak self] in self?.liveSession != nil },
            onLive: { [weak self] in self?.toggleLiveTranslation() }
        )
        self.statusMenu = statusMenu
        updater.start()
        #if DEBUG
        // `--selftest-important-badge` pretends an important update is known (the arrow on the menu bar
        // icon, until the menu opens), with its own throwaway settings.
        if CommandLine.arguments.contains("--selftest-important-badge") { updater.showSample("important") }
        #endif
        // The arrow follows the updater; it changes only when a check, the menu or Settings changes it.
        importantBadgeTask = Task { [updater, weak statusMenu] in
            for await shows in Observations({ updater.showsImportantBadge }) {
                statusMenu?.showUpdateBadge(shows)
            }
        }
        // Closing the popup, for any reason, stops the work behind it: screen capture, text recognition
        // (Vision stops at once, even while preparing its model) and the translation request.
        popup.onClose = { [weak self] in
            self?.currentTask?.cancel()
            self?.popupText = nil
            self?.pendingSensitive = nil
        }
        popup.onChooseAction = { [weak self] action in self?.run(action, source: "action menu") }
        popup.onChooseLanguage = { [weak self] language in self?.translateMenuSelection(into: language) }
        popup.onLeaveLanguageList = { [weak self] in self?.returnToActionMenu() }
        popup.onReplace = { [weak self] text in self?.replaceSelection(with: text) }
        popup.onOpenSettings = { [weak self] in self?.openSettings(tab: $0) }
        popup.onBack = { [weak self] in self?.goBack() }
        popup.onSensitiveChoice = { [weak self] choice in self?.chooseForSensitive(choice) }
        popup.onLiveEngineChoice = { [weak self] choice in self?.chooseLiveEngine(choice) }
        HotKeyAction.allCases.forEach(registerSavedHotKey)

        #if DEBUG
        // `--selftest-service <text>` translates through TranslationService with the saved settings
        // (override one with e.g. `-translation.engine apple`), to measure a full translation.
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-service"),
           CommandLine.arguments.indices.contains(index + 1) {
            let text = CommandLine.arguments[index + 1]
            let preferences = settings.preferences
            Task { [service] in
                do {
                    let started = ContinuousClock.now
                    let outcome = try await service.translate(text, preferences: preferences) { translation in
                        print("[selftest] shown before the dictionary, after \(Self.ms(.now - started)): \(translation.text)")
                    }
                    let elapsed = (ContinuousClock.now - started).formatted(.units(allowed: [.milliseconds]))
                    let word = outcome.translation.word.map { " (dictionary: \($0.alternatives.count) other translations, \($0.definitions.count) definitions)" }
                    print("[selftest] \(outcome.engine.rawValue) in \(elapsed): \(text) → \(outcome.translation.text)\(word ?? " (no dictionary)")")
                } catch {
                    print("[selftest] failed: \(error)")
                }
                fflush(stdout)
            }
        }
        // `--selftest-sensitive <text>` prints what the sensitive text check finds and how long it takes, then quits.
        if let path = Self.argument(after: "--selftest-sensitive-file") {
            SensitiveTextSelfTest.runFile(path)
            exit(0)
        }
        if let text = Self.argument(after: "--selftest-sensitive") {
            SensitiveTextSelfTest.run(text)
            exit(0)
        }
        // `--selftest-grammar <text>` / `--selftest-polish <text>` run one text through that feature;
        // `--selftest-grammar-samples` / `--selftest-polish-samples` run the plan's sample sets.
        if let text = Self.argument(after: "--selftest-grammar") {
            Task { [grammarFix] in await GrammarFixSelfTest.run([text], service: grammarFix) }
        }
        if CommandLine.arguments.contains("--selftest-grammar-samples") {
            Task { [grammarFix] in await GrammarFixSelfTest.run(GrammarFixSelfTest.samples, service: grammarFix) }
        }
        if let text = Self.argument(after: "--selftest-polish") {
            Task { [polish] in await PolishSelfTest.run([text], service: polish) }
        }
        if CommandLine.arguments.contains("--selftest-polish-samples") {
            Task { [polish] in await PolishSelfTest.run(PolishSelfTest.samples, service: polish) }
        }
        // `--selftest-google-endpoint translate-pa|gtx <text>` asks one Google endpoint directly
        // (no fallback, From = Detect, Into = Vietnamese), to compare them or check a new key.
        if let name = Self.argument(after: "--selftest-google-endpoint"),
           let kind = GoogleEndpointKind(rawValue: name),
           let text = Self.argument(after: name) {
            let endpoint: GoogleEndpoint = kind == .translatePa ? TranslatePaEndpoint() : GtxEndpoint()
            Task {
                let started = ContinuousClock.now
                do {
                    let translation = try await endpoint.translate(text, from: "auto", to: "vi")
                    let elapsed = (ContinuousClock.now - started).formatted(.units(allowed: [.milliseconds]))
                    let word = translation.word.map { " · \($0.alternatives.count) other translations, \($0.definitions.count) definitions, phonetic \($0.phonetic ?? "-")" } ?? ""
                    print("[selftest] \(kind.rawValue) in \(elapsed): \(text) → \(translation.text) (source \(translation.detectedSource ?? "-"))\(word)")
                } catch {
                    print("[selftest] \(kind.rawValue) failed: \(error)")
                }
                fflush(stdout)
                exit(0)
            }
        }
        // `open TransPop.app --args --selftest-translate` translates a fixed word at launch,
        // to check the network path of the app process without a key press.
        if CommandLine.arguments.contains("--selftest-translate") {
            Task { [translator] in
                for word in ["branch", "build"] {
                    do {
                        let translation = try await translator.translate(word, from: "auto", to: "vi")
                        print("[selftest] \(word) → \(translation.text)")
                    } catch {
                        print("[selftest] \(word) failed: \(error)")
                    }
                    fflush(stdout)
                }
            }
        }
        // `--selftest-ocr <image>` reads the text in an image file with the area recognizer and translates it.
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-ocr"),
           CommandLine.arguments.indices.contains(index + 1) {
            let url = URL(fileURLWithPath: CommandLine.arguments[index + 1])
            let preferences = settings.preferences
            Task { [service] in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    AppLog.print("[selftest] can't open \(url.path)")
                    return
                }
                do {
                    let started = ContinuousClock.now
                    let text = try await TextRecognizer.recognize(image, preferences: preferences)
                    AppLog.print("[selftest] read in \((ContinuousClock.now - started).formatted(.units(allowed: [.milliseconds]))):\n\(text)")
                    guard let prepared = TextPreprocessor.prepare(text) else { return }
                    let outcome = try await service.translate(prepared, preferences: preferences)
                    AppLog.print("[selftest] → \(outcome.translation.text)")
                } catch {
                    AppLog.print("[selftest] failed: \(error)")
                }
            }
        }
        // `--selftest-area x,y,w,h` translates that screen area (AppKit coordinates) as if it had been dragged.
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-area"),
           CommandLine.arguments.indices.contains(index + 1) {
            let numbers = CommandLine.arguments[index + 1].split(separator: ",").compactMap { Double($0) }
            if numbers.count == 4 {
                translateText(in: CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]), source: "selftest")
            }
        }
        // `--selftest-live-start x,y,w,h [--stop-after N [--runs R]]` starts live translation on that area, as
        // if it had been drawn. `--stop-after` stops it after N seconds; `--runs` starts it again R times in
        // all, printing the footprint after each stop (to check that repeated runs don't keep memory).
        if let value = Self.argument(after: "--selftest-live-start") {
            let numbers = value.split(separator: ",").compactMap { Double($0) }
            if numbers.count == 4 {
                let area = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
                let languages = (try? TextRecognizer.recognitionLanguages(for: settings.preferences, supported: TextRecognizer.supportedLanguages)) ?? nil
                if let seconds = Self.argument(after: "--stop-after").flatMap(Double.init) {
                    let runs = Self.argument(after: "--runs").flatMap(Int.init) ?? 1
                    Task {
                        for run in 1...runs {
                            startLiveTranslation(in: area, languages: languages, usesGoogle: false)
                            try? await Task.sleep(for: .seconds(seconds))
                            AppLog.print("[live] run \(run): footprint before stopping \(MemoryRelief.footprint() / 1_048_576) MB")
                            liveSession?.stop()
                            try? await Task.sleep(for: .seconds(5))
                            AppLog.print("[live] run \(run): footprint 5 s after stopping \(MemoryRelief.footprint() / 1_048_576) MB")
                        }
                    }
                } else {
                    startLiveTranslation(in: area, languages: languages, usesGoogle: false)
                }
            }
        }
        // `--selftest-live-area x,y,w,h [options]` runs live translation of that area with no UI (plan 10).
        if let value = Self.argument(after: "--selftest-live-area") {
            let numbers = value.split(separator: ",").compactMap { Double($0) }
            if numbers.count == 4 {
                LiveAreaSelfTest.run(area: CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]),
                                     service: service, preferences: settings.preferences)
            }
        }
        // `--selftest-live-box <state> [--width N] [--frame] --snapshot <png>` draws the live translation box (plan 14).
        if let state = Self.argument(after: "--selftest-live-box"), let path = Self.argument(after: "--snapshot") {
            LiveBoxSelfTest.run(state: state, width: Self.argument(after: "--width").flatMap(Double.init).map { CGFloat($0) } ?? 620,
                                snapshot: path)
        }
        // `--selftest-live-video <file> [options]` replays a recording of subtitles offline (plan 14).
        if let path = Self.argument(after: "--selftest-live-video") {
            LiveVideoSelfTest.run(file: URL(fileURLWithPath: path), service: service, preferences: settings.livePreferences)
        }
        // `--selftest-speech-assets [--release]` lists (and lets go of) the speech models TransPop holds.
        if CommandLine.arguments.contains("--selftest-speech-assets") {
            LiveCaptionsSelfTest.assets()
        }
        // `--selftest-live-readiness [--spoken <locale>] [--all-pairs]` prints what this Mac has for the live
        // features; `--selftest-translation-prompt <from> <into>` tries macOS's download prompt (plan 13).
        if CommandLine.arguments.contains("--selftest-live-readiness") {
            LiveReadinessSelfTest.run(preferences: settings.preferences, liveEngine: settings.liveEngine, apple: apple)
        }
        if let source = Self.argument(after: "--selftest-translation-prompt"),
           let index = CommandLine.arguments.firstIndex(of: source), CommandLine.arguments.indices.contains(index + 1) {
            LiveReadinessSelfTest.prompt(from: source, to: CommandLine.arguments[index + 1])
        }
        // `--selftest-live-captions <locale> [options]` taps the sound the Mac plays, recognizes it and
        // translates each sentence with the live engine, with no UI (plan 12).
        if let identifier = Self.argument(after: "--selftest-live-captions") {
            let locale = Locale(identifier: identifier)
            var preferences = settings.preferences
            if let code = locale.language.languageCode?.identifier, let language = Language(code: code) {
                preferences.source = .language(language)
            }
            let service = service, settings = settings, spoken = preferences
            let translate: LiveCaptionsSelfTest.Translate = { (text: String) async throws -> (text: String, engine: String) in
                var live = settings.livePreferences
                live.source = spoken.source
                guard let prepared = TextPreprocessor.prepare(text) else { return (text: "", engine: "-") }
                let outcome = try await service.translate(prepared, preferences: live, dictionary: false)
                return (text: outcome.translation.text, engine: "\(outcome.engine)")
            }
            LiveCaptionsSelfTest.run(locale: locale, translate: CommandLine.arguments.contains("--no-translate") ? nil : translate)
        }
        // `--selftest-settings-front` opens Settings while another app is active (no click, so macOS may
        // refuse to activate TransPop) and prints whether the window ended up in front.
        if CommandLine.arguments.contains("--selftest-settings-front") {
            Task {
                openSettings()
                try? await Task.sleep(for: .seconds(1))
                AppLog.print("[selftest] TransPop active: \(NSApp.isActive); front window belongs to: \(SettingsWindowController.frontmostWindowOwner())")
                NSApp.terminate(nil)
            }
        }
        // `--selftest-settings [--tab <name>] [--update-state <name>] [--dark] --snapshot <png>` opens Settings on that
        // tab (About, in that fixed update state, when one is given; see UpdateController.showSample) and saves a
        // picture of the window.
        if CommandLine.arguments.contains("--selftest-settings") {
            if let state = Self.argument(after: "--update-state") { updater.showSample(state) }
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            let tab = Self.argument(after: "--tab").flatMap(SettingsTab.init(rawValue:))
            openSettings(tab: tab ?? (Self.argument(after: "--update-state") != nil ? .about : nil))
            if let pathIndex = CommandLine.arguments.firstIndex(of: "--snapshot"),
               CommandLine.arguments.indices.contains(pathIndex + 1) {
                Task { [settingsWindow] in
                    try? await Task.sleep(for: .milliseconds(800))
                    settingsWindow.writeSnapshot(to: URL(fileURLWithPath: CommandLine.arguments[pathIndex + 1]))
                }
            }
        }
        // `--selftest-menubar-icon [--update-badge] [--live] --snapshot <png>` saves the menu bar icon on a light
        // and a dark menu bar, then quits.
        if CommandLine.arguments.contains("--selftest-menubar-icon"), let path = Self.argument(after: "--snapshot") {
            MenuBarIconSelfTest.writeSnapshot(updateBadge: CommandLine.arguments.contains("--update-badge"),
                                              live: CommandLine.arguments.contains("--live"),
                                              to: URL(fileURLWithPath: path))
            exit(0)
        }
        // `--selftest-update-check` asks GitHub for the latest release and prints it with the comparison.
        if CommandLine.arguments.contains("--selftest-update-check") {
            Task { await UpdateSelfTest.check() }
        }
        // `--selftest-update-install <TransPop.dmg> --into <folder>` runs the install steps (copy out of
        // the disk image, verify, replace) against a local disk image and the TransPop.app in <folder>.
        if let diskImage = Self.argument(after: "--selftest-update-install"), let folder = Self.argument(after: "--into") {
            Task { await UpdateSelfTest.install(diskImage: URL(fileURLWithPath: diskImage), into: URL(fileURLWithPath: folder)) }
        }
        // `--selftest-update-now --into <folder>` runs the whole Update Now path against <folder>/TransPop.app.
        if CommandLine.arguments.contains("--selftest-update-now"), let folder = Self.argument(after: "--into") {
            Task { _ = await UpdateSelfTest.updateNow(into: URL(fileURLWithPath: folder)) }
        }
        // `--selftest-popup-permission --snapshot <png>` shows the "Accessibility needed" popup.
        if CommandLine.arguments.contains("--selftest-popup-permission"), let screen = NSScreen.main {
            popup.show(.accessibilityNeeded, anchor: .pointer(CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)))
            if let pathIndex = CommandLine.arguments.firstIndex(of: "--snapshot"),
               CommandLine.arguments.indices.contains(pathIndex + 1) {
                Task { [popup] in
                    try? await Task.sleep(for: .milliseconds(500))
                    popup.writeSnapshot(to: URL(fileURLWithPath: CommandLine.arguments[pathIndex + 1]))
                }
            }
        }
        // `--selftest-popup-state reading-slowly|screen-recording|live-download|live-unsupported|live-detect|live-vision|
        // polish-off|polish-preparing|polish-unsupported|llm-not-set-up [--dark] --snapshot <png>` shows that popup state (the live ones: plan 13's check before drawing).
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-popup-state"),
           CommandLine.arguments.indices.contains(index + 1), let screen = NSScreen.main {
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            let states: [String: PopupState] = [
                "reading-slowly": .readingSlowly, "screen-recording": .screenRecordingNeeded,
                "live-download": .liveEngine(LiveEnginePrompt(source: .japanese, target: .vietnamese, canDownload: true)),
                "live-unsupported": .liveEngine(LiveEnginePrompt(source: .khmer, target: .vietnamese, canDownload: false)),
                "live-detect": .liveEngine(LiveEnginePrompt(source: nil, target: .vietnamese, canDownload: true)),
                "polish-off": .rewriteFailure(PolishError.unavailable(.appleIntelligenceNotEnabled)),
                "polish-preparing": .rewriteFailure(PolishError.unavailable(.modelNotReady)),
                "polish-unsupported": .rewriteFailure(PolishError.unavailable(.deviceNotEligible)),
                "llm-not-set-up": .rewriteFailure(PolishError.service(.notConfigured)),
                "live-vision": .settingsProblem(TextRecognitionError.unsupportedLanguage(.greek).localizedDescription, tab: .translation),
            ]
            if let state = states[CommandLine.arguments[index + 1]] {
                popup.show(state, anchor: .pointer(CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)))
                if let pathIndex = CommandLine.arguments.firstIndex(of: "--snapshot"),
                   CommandLine.arguments.indices.contains(pathIndex + 1) {
                    Task { [popup] in
                        try? await Task.sleep(for: .milliseconds(500))
                        popup.writeSnapshot(to: URL(fileURLWithPath: CommandLine.arguments[pathIndex + 1]))
                    }
                }
            }
        }
        // `--selftest-sensitive-flow on-mac|hide|anyway <text>` runs ⌥D's path on `text` with the saved
        // settings: prints the warning, makes the choice, prints the result and its label, then quits.
        if let choiceName = Self.argument(after: "--selftest-sensitive-flow"),
           let text = Self.argument(after: choiceName), let screen = NSScreen.main {
            let choice: SensitiveChoice? = ["on-mac": .onThisMac, "hide": .hideAndSend, "anyway": .sendAnyway][choiceName]
            Task { [weak self] in
                guard let self, let choice else { exit(1) }
                let trace = RequestTrace(prefix: "selftest")
                self.popup.show(.loading, anchor: .pointer(CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)))
                await self.translate(text, preferences: self.settings.preferences, trace: trace)
                trace.flush()
                AppLog.print("[selftest] shown: \(self.popup.debugState.map { "\($0)" } ?? "nothing")")
                self.chooseForSensitive(choice)
                await self.currentTask?.value
                AppLog.print("[selftest] after \(choiceName): \(self.popup.debugState.map { "\($0)" } ?? "nothing")")
                AppLog.print("[selftest] label: \(self.popup.debugProtection?.processedBy ?? "none")")
                exit(0)
            }
        }
        // `--selftest-popup-sensitive <case> [--dark] [--replace] --snapshot <png>` shows the sensitive
        // text warning or a flagged text's result (see SensitivePopupSamples.names).
        if let name = Self.argument(after: "--selftest-popup-sensitive"), let (state, protection) = SensitivePopupSamples.state(name),
           let screen = NSScreen.main {
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            popup.replaceEnabled = CommandLine.arguments.contains("--replace")
            popup.show(.loading, anchor: .pointer(CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)))
            popup.update(state, protection: protection)
            if let path = Self.argument(after: "--snapshot") {
                Task { [popup] in
                    try? await Task.sleep(for: .milliseconds(500))
                    popup.writeSnapshot(to: URL(fileURLWithPath: path))
                    exit(0)
                }
            }
        }
        // `--selftest-popup-grammar <case> --snapshot <png> [--dark] [--replace]` shows a fixed grammar,
        // polish or menu translation popup state (see RewritePopupSamples.names), with Replace if asked.
        if let name = Self.argument(after: "--selftest-popup-grammar"), let state = RewritePopupSamples.state(name),
           let screen = NSScreen.main {
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            popup.show(.loading, anchor: .pointer(CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)))
            if CommandLine.arguments.contains("--back") { popup.keepPage() }
            popup.replaceEnabled = CommandLine.arguments.contains("--replace")
            popup.update(state)
            if let path = Self.argument(after: "--snapshot") {
                Task { [popup] in
                    try? await Task.sleep(for: .milliseconds(500))
                    popup.writeSnapshot(to: URL(fileURLWithPath: path))
                }
            }
        }
        // `--selftest-popup-read-text [--long] [--dark] --snapshot <png>` shows text read from a screen
        // area with its actions ("Select text in screen area").
        if CommandLine.arguments.contains("--selftest-popup-read-text"), let screen = NSScreen.main {
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            let text = CommandLine.arguments.contains("--long") ? RewritePopupSamples.longReadText : RewritePopupSamples.shortReadText
            let model = ActionMenuModel(actions: AppAction.readTextActions,
                                        translateTitle: Self.translateTitle(for: settings.preferences))
            popup.show(.readText(text, model), anchor: .pointer(CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)))
            if let path = Self.argument(after: "--snapshot") {
                Task { [popup] in
                    try? await Task.sleep(for: .milliseconds(500))
                    popup.writeSnapshot(to: URL(fileURLWithPath: path))
                }
            }
        }
        // `--selftest-selection-peek <seconds>` prints what the menu bar menu would find in the frontmost
        // app (and how long it took) once a second.
        if let seconds = Self.argument(after: "--selftest-selection-peek").flatMap(Int.init) {
            Task { [textGrabber] in
                for _ in 0..<seconds {
                    let clock = ContinuousClock()
                    let started = clock.now
                    let peek = textGrabber.peek()
                    let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
                    AppLog.print("[selftest] \(app): \(peek) in \(Self.ms(clock.now - started))")
                    try? await Task.sleep(for: .seconds(1))
                }
                NSApp.terminate(nil)
            }
        }
        // `--selftest-read-text-flow` runs the read text actions and Back without a screen area or keys,
        // and prints what the popup shows after each step.
        if CommandLine.arguments.contains("--selftest-read-text-flow") {
            Task { await runReadTextFlowSelfTest() }
        }
        // `--selftest-popup-selection [--dark] [--snapshot-dir <folder>]` selects text in the popup, runs ⌥D, ⌥E
        // and Back on it with the saved settings, and prints what the popup shows after each step.
        if CommandLine.arguments.contains("--selftest-popup-selection") {
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            Task { await runPopupSelectionSelfTest() }
        }
        // `--selftest-menu [--every-item] [--dark] --snapshot <png>` opens the menu bar menu for a moment and
        // saves it, then quits.
        if CommandLine.arguments.contains("--selftest-menu"), let path = Self.argument(after: "--snapshot") {
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            Task { [statusMenu] in
                statusMenu.writeSnapshot(to: URL(fileURLWithPath: path), everyItem: CommandLine.arguments.contains("--every-item"))
                exit(0)
            }
        }
        // `--selftest-action-menu [--no-selection | --languages] [--dark] --snapshot <png>` shows the
        // action menu, or its "Translate to…" list.
        if CommandLine.arguments.contains("--selftest-action-menu"), let screen = NSScreen.main {
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            let model = ActionMenuModel(hasSelection: !CommandLine.arguments.contains("--no-selection"),
                                        translateTitle: Self.translateTitle(for: settings.preferences))
            let state: PopupState = CommandLine.arguments.contains("--languages")
                ? .languageList(LanguageChooser(recents: [.english, .japanese, .french]))
                : .actionMenu(model)
            popup.show(state, anchor: .pointer(CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)))
            if let path = Self.argument(after: "--snapshot") {
                Task { [popup] in
                    try? await Task.sleep(for: .milliseconds(500))
                    popup.writeSnapshot(to: URL(fileURLWithPath: path))
                }
            }
        }
        // `--selftest-popup <word> [--expanded] [--dark]` shows the popup for a word in the middle of
        // the main screen, with the dictionary expanded if asked, to check the layout without selecting text.
        if let index = CommandLine.arguments.firstIndex(of: "--selftest-popup"),
           CommandLine.arguments.indices.contains(index + 1) {
            let word = CommandLine.arguments[index + 1]
            if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
            Task { [translator, popup] in
                guard let screen = NSScreen.main,
                      let translation = try? await translator.translate(word, from: "auto", to: "vi") else { return }
                let center = CGPoint(x: screen.visibleFrame.midX - 200, y: screen.visibleFrame.midY + 200)
                popup.show(.result(translation), anchor: .pointer(center))
                if CommandLine.arguments.contains("--expanded") { popup.toggleDictionary() }
                if let pathIndex = CommandLine.arguments.firstIndex(of: "--snapshot"),
                   CommandLine.arguments.indices.contains(pathIndex + 1) {
                    try? await Task.sleep(for: .milliseconds(500))
                    popup.writeSnapshot(to: URL(fileURLWithPath: CommandLine.arguments[pathIndex + 1]))
                }
            }
        }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyCenter.shared.unregisterAll()
    }

    // MARK: - Settings

    /// Opening Settings re-checks Apple's language packs (they may have changed since the last check);
    /// nothing is checked at launch. Without a tab, the one open last.
    private func openSettings(tab: SettingsTab? = nil) {
        apple.invalidateAvailability()
        if let tab { settingsNavigation.tab = tab }
        settingsWindow.show(SettingsView(
            settings: settings,
            navigation: settingsNavigation,
            updater: updater,
            apple: apple,
            onShortcutChange: { [weak self] action, shortcut in self?.changeShortcut(action, to: shortcut) },
            onShortcutRecording: { [weak self] recording in self?.pauseHotKey(recording) }
        ), navigation: settingsNavigation)
    }

    /// Registers `shortcut` for `action`; on failure keeps the current one. Returns an error message for Settings.
    private func changeShortcut(_ action: HotKeyAction, to shortcut: Shortcut) -> String? {
        if let other = HotKeyAction.allCases.first(where: { $0 != action && settings.shortcut(for: $0) == shortcut }) {
            return "Already used for \(other.title)."
        }
        let previous = settings.shortcut(for: action)
        do {
            try registerHotKey(shortcut, for: action)
        } catch {
            try? registerHotKey(previous, for: action)
            return error.localizedDescription
        }
        shortcutStore.save(shortcut, for: action)
        shortcutStore.setRegistrationNote(nil, for: action)
        settings.shortcuts[action] = shortcut
        return nil
    }

    /// While the recorder listens, no hotkey may fire.
    private func pauseHotKey(_ paused: Bool) {
        if paused {
            HotKeyCenter.shared.unregisterAll()
        } else {
            for action in HotKeyAction.allCases {
                try? registerHotKey(settings.shortcut(for: action), for: action)
            }
        }
    }

    // MARK: - Hotkey

    private func registerHotKey(_ shortcut: Shortcut, for action: HotKeyAction) throws {
        try HotKeyCenter.shared.register(shortcut, for: action) { [weak self] in
            switch action {
            case .translateSelection: self?.translateSelection(source: "hotkey")
            case .translateArea: self?.translateArea(source: "hotkey")
            case .actionMenu: self?.openActionMenu(source: "hotkey")
            }
        }
        statusMenu?.updateShortcut(shortcut, for: action)
    }

    /// Registers the saved shortcut at launch. If the default is rejected by the system, falls back
    /// to the same key with ⌃ added and remembers why.
    private func registerSavedHotKey(_ action: HotKeyAction) {
        let shortcut = settings.shortcut(for: action)
        do {
            try registerHotKey(shortcut, for: action)
            shortcutStore.setRegistrationNote(nil, for: action)
            log.info("Registered hotkey \(shortcut.displayString) for \(action.title)")
        } catch {
            log.error("Failed to register \(shortcut.displayString): \(error.localizedDescription)")
            guard shortcut == action.defaultShortcut else { return }
            let fallback = action.fallbackShortcut
            do {
                try registerHotKey(fallback, for: action)
                settings.shortcuts[action] = fallback
                shortcutStore.setRegistrationNote(
                    "\(shortcut.displayString) could not be registered on this macOS version, so \(fallback.displayString) is used instead.",
                    for: action
                )
                log.info("Registered fallback hotkey \(fallback.displayString)")
            } catch {
                log.error("Failed to register fallback hotkey: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Actions

    /// Runs an action chosen in the action menu or the menu bar menu.
    private func run(_ action: AppAction, source: String) {
        // Chosen under text read from a screen area, or in the menu opened for text selected in the popup:
        // work on that text, in the open popup.
        if action.needsSelection {
            if let text = popup.readText {
                popup.keepPage(highlighting: action)
                run(action, on: PopupText(text: text))
                return
            }
            if popup.isShowingActionMenu, let text = popupText {
                run(action, on: text)
                return
            }
        }
        // From the action menu, the selection was grabbed before the menu opened; grabbing again
        // would fail, because the menu panel has key focus.
        let selection = popup.isShowingActionMenu ? menuSelection : nil
        menuSelection = nil
        switch action {
        case .translateTo:
            // Only offered in the action menu, with a selection; the list keeps it for the pick.
            guard let selection else { return }
            menuSelection = selection
            popup.show(.languageList(LanguageChooser(recents: recentLanguages.languages)), anchor: selection.anchor)
        case .translateSelection:
            if let selection {
                runOnGrabbed(selection, source: source) { [weak self] raw, anchor, trace, concealed in
                    guard let self else { return }
                    await self.showTranslation(of: raw, anchor: anchor, preferences: self.settings.preferences, trace: trace, concealed: concealed)
                }
            } else {
                translateSelection(source: source)
            }
        case .fixGrammar, .polish:
            let perform: SelectionWork = { [weak self] raw, anchor, trace, concealed in
                await self?.rewrite(raw, with: action, anchor: anchor, trace: trace, concealed: concealed)
            }
            if let selection {
                runOnGrabbed(selection, source: source, perform: perform)
            } else {
                runOnSelection(source: source, replaceable: true, perform: perform)
            }
        case .translateArea:
            translateArea(source: source)
        case .selectArea:
            selectArea(source: source)
        case .copyText:
            // Only offered under read text; the popup copies it.
            break
        }
    }

    // MARK: - Select text in screen area

    /// Draw an area, read it, and show the text with the actions to run on it.
    private func selectArea(source: String) {
        log.info("Select text in screen area triggered from \(source)")
        readArea(source: source, hint: RegionSelectionOverlay.Hint.selectText) { [weak self] text, trace in
            guard let self else { return }
            trace.add("→ read text shown")
            self.popup.update(.readText(text, ActionMenuModel(actions: AppAction.readTextActions,
                                                              translateTitle: Self.translateTitle(for: self.settings.preferences))))
        }
    }

    // MARK: - Text in the popup

    /// Text in the open popup to work on: read from a screen area, or selected in the popup (plan 16).
    /// The page it is on is kept first (`PopupController.keepPage`), so its results offer Back. They
    /// have no Replace: there is no text field to write into.
    private struct PopupText {
        var text: String
        var isConcealed = false
        /// The action menu shown for it (⌥E), for Esc in "Translate to…".
        var menu: ActionMenuModel?
    }

    /// Kept while an action or a language is being chosen for it.
    private var popupText: PopupText?

    /// The text selected in the popup, with its page kept for Back; nil when nothing is selected.
    private func takePopupSelection() -> PopupText? {
        guard let selection = popup.selection else { return nil }
        // A part that wasn't sent stays sensitive, also when the check no longer recognizes it without
        // the text around it. Checked here only for such parts (up to ~4 ms for the longest text).
        let isConcealed = selection.isConcealed
            || (selection.hasHiddenPart && SensitiveTextDetector.findings(in: selection.text).isEmpty)
        popup.keepPage()
        return PopupText(text: selection.text, isConcealed: isConcealed)
    }

    /// Back: stops a request still running and shows the page before.
    private func goBack() {
        currentTask?.cancel()
        pendingSensitive = nil
        popupText = nil
        popup.goBack()
    }

    private func run(_ action: AppAction, on text: PopupText) {
        popupText = nil
        switch action {
        case .translateSelection:
            translate(text, preferences: settings.preferences)
        case .translateTo:
            popupText = text
            popup.update(.languageList(LanguageChooser(recents: recentLanguages.languages)))
        case .fixGrammar, .polish:
            currentTask?.cancel()
            currentTask = Task { [weak self] in
                let trace = RequestTrace(prefix: "popup text")
                defer { trace.flush() }
                await self?.rewrite(text.text, with: action, anchor: nil, trace: trace, concealed: text.isConcealed)
                if Task.isCancelled { trace.discard() }
            }
        case .translateArea, .selectArea, .copyText:
            break
        }
    }

    private func translate(_ text: PopupText, preferences: TranslationPreferences) {
        popupText = nil
        currentTask?.cancel()
        guard let prepared = TextPreprocessor.prepare(text.text) else {
            popup.update(.message("No text selected."))
            return
        }
        popup.update(.loading)
        currentTask = Task { [weak self] in
            let trace = RequestTrace(prefix: "popup text")
            defer { trace.flush() }
            await self?.translate(prepared, preferences: preferences, trace: trace, concealed: text.isConcealed)
            if Task.isCancelled { trace.discard() }
        }
    }

    // MARK: - Action menu

    /// The selection grabbed when the action menu opened, used by the action chosen in it.
    private var menuSelection: GrabbedSelection?
    private let recentLanguages = RecentLanguages()

    /// "Translate to…": translates the menu's selection into the picked language, from whatever
    /// language it is in, and remembers the pick.
    private func translateMenuSelection(into language: Language) {
        if let text = popupText {
            recentLanguages.add(language)
            translate(text, preferences: settings.preferences.into(language))
            return
        }
        guard let selection = menuSelection else { return }
        menuSelection = nil
        recentLanguages.add(language)
        let preferences = settings.preferences.into(language)
        runOnGrabbed(selection, source: "action menu") { [weak self] raw, anchor, trace, concealed in
            await self?.showTranslation(of: raw, anchor: anchor, preferences: preferences, trace: trace, concealed: concealed)
        }
    }

    /// Esc in "Translate to…": back to the menu (or the read text), with "Translate to…" highlighted.
    private func returnToActionMenu() {
        if let text = popupText {
            guard var menu = text.menu else { goBack(); return }
            menu.highlight(.translateTo)
            popup.update(.actionMenu(menu))
            return
        }
        guard let selection = menuSelection else { popup.close(); return }
        var model = ActionMenuModel(hasSelection: true, translateTitle: Self.translateTitle(for: settings.preferences))
        model.highlight(.translateTo)
        popup.show(.actionMenu(model), anchor: selection.anchor)
    }

    /// Entry point for ⌥E: grab the selection first (the menu takes key focus, which would catch
    /// the simulated ⌘C of the last-resort grab), then show the menu next to it.
    private func openActionMenu(source: String) {
        log.info("Action menu triggered from \(source)")
        if popup.isShowingActionMenu {
            // Opened for text selected in the popup: back to that page.
            if popupText != nil { goBack() } else { popup.close() }
            return
        }
        // Text selected in the popup comes before the app's selection.
        if var text = takePopupSelection() {
            let menu = ActionMenuModel(hasSelection: true, translateTitle: Self.translateTitle(for: settings.preferences))
            text.menu = menu
            popupText = text
            grammarFix.prewarm()
            popup.update(.actionMenu(menu))
            return
        }
        areaSelection.cancel()
        currentTask?.cancel()
        menuSelection = nil
        let returningApp = popup.close()
        let pointer = NSEvent.mouseLocation
        grammarFix.prewarm()

        let translateTitle = Self.translateTitle(for: settings.preferences)
        currentTask = Task { [weak self, popup] in
            let trace = RequestTrace(prefix: "\(source) menu")
            defer { trace.flush() }
            do {
                guard let self else { return }
                let grabbed = try await self.grabSelection(returningApp: returningApp, pointer: pointer, trace: trace)
                self.menuSelection = grabbed.text == nil ? nil : grabbed
                popup.show(.actionMenu(ActionMenuModel(hasSelection: grabbed.text != nil, translateTitle: translateTitle)),
                           anchor: grabbed.anchor)
            } catch where error is CancellationError || Task.isCancelled {
                trace.discard()
            } catch {
                trace.add("Failed: \(error.localizedDescription)")
                // Without Accessibility there is no selection, but screen areas still work.
                if (error as? TextGrabError) == .accessibilityNotGranted {
                    popup.show(.actionMenu(ActionMenuModel(hasSelection: false, translateTitle: translateTitle)),
                               anchor: .pointer(pointer))
                } else {
                    popup.show(.message(error.localizedDescription), anchor: .pointer(pointer))
                }
            }
        }
    }

    /// "Translate to Vietnamese": what ⌥D does, named after "Translate into".
    static func translateTitle(for preferences: TranslationPreferences) -> String {
        "Translate to \(preferences.target.displayName)"
    }

    // MARK: - Selection

    private struct GrabbedSelection {
        /// The selected text as grabbed (nil when nothing is selected).
        var text: String?
        var anchor: PopupAnchor
        /// Where to put a result back (Replace).
        var target: SelectionTarget?
        /// The copy was marked concealed by the app (a password manager), see `CopiedText`.
        var isConcealed = false
    }

    /// Work on grabbed text: the text, where the popup goes, the request's trace, and whether the
    /// copy was marked concealed.
    private typealias SelectionWork = (_ text: String, _ anchor: PopupAnchor, _ trace: RequestTrace, _ concealed: Bool) async -> Void

    private func grabSelection(returningApp: NSRunningApplication?, pointer: CGPoint, trace: RequestTrace) async throws -> GrabbedSelection {
        if let returningApp {
            await FocusHandOff.waitUntilActive(returningApp)
        }
        let clock = ContinuousClock()
        let started = clock.now
        let result = try await textGrabber.grab()
        try Task.checkCancellation()
        let via = "\(result.appName) · \(result.method.rawValue)"
        let anchor = result.selectionBounds.map { PopupAnchor.selection($0, pointer: pointer) } ?? .pointer(pointer)
        guard let text = result.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            trace.add("\(via) · no text selected")
            return GrabbedSelection(text: nil, anchor: anchor, target: nil)
        }
        trace.add("\(via) · \(text.count) chars: \(text)")
        trace.add("  anchor: \(result.selectionBounds.map { "selection \($0)" } ?? "pointer")")
        trace.add("  grab \(Self.ms(clock.now - started))")
        if result.isConcealed { trace.add("  copy marked concealed") }
        return GrabbedSelection(text: text, anchor: anchor, target: result.target, isConcealed: result.isConcealed)
    }

    /// Grabs the selection (closing any popup first), then runs `perform` with it; shows why when
    /// there is nothing to work on.
    /// - Parameter replaceable: Whether the result offers Replace.
    private func runOnSelection(source: String, replaceable: Bool = false,
                                perform: @escaping SelectionWork) {
        areaSelection.cancel()
        currentTask?.cancel()
        // Close first: the popup is a key window, and a synthesized ⌘C must reach the user's app, not the popup.
        // A screen-area popup also gives activation back to that app; wait for it before reading the selection.
        let returningApp = popup.close()
        let pointer = NSEvent.mouseLocation
        currentTask = Task { [weak self, popup] in
            let trace = RequestTrace(prefix: source)
            defer { trace.flush() }
            do {
                guard let self else { return }
                let grabbed = try await self.grabSelection(returningApp: returningApp, pointer: pointer, trace: trace)
                guard let text = grabbed.text else {
                    popup.show(.message("No text selected."), anchor: .pointer(pointer))
                    return
                }
                self.prepareReplace(for: replaceable ? grabbed : nil)
                await perform(text, grabbed.anchor, trace, grabbed.isConcealed)
            } catch where error is CancellationError || Task.isCancelled {
                // A newer request replaced this one.
                trace.discard()
            } catch {
                trace.add("Failed: \(error.localizedDescription)")
                let state: PopupState = (error as? TextGrabError) == .accessibilityNotGranted
                    ? .accessibilityNeeded
                    : .message(error.localizedDescription)
                popup.show(state, anchor: .pointer(pointer))
            }
        }
    }

    /// Runs `perform` on a selection grabbed earlier (when the action menu opened). Its results
    /// offer Replace.
    private func runOnGrabbed(_ selection: GrabbedSelection, source: String,
                              perform: @escaping SelectionWork) {
        currentTask?.cancel()
        guard let text = selection.text else { return }
        prepareReplace(for: selection)
        currentTask = Task {
            let trace = RequestTrace(prefix: source)
            defer { trace.flush() }
            await perform(text, selection.anchor, trace, selection.isConcealed)
            if Task.isCancelled { trace.discard() }
        }
    }

    // MARK: - Replace

    /// Where Replace writes, for the result in the popup (nil: Replace isn't offered).
    private var replaceTarget: (target: SelectionTarget, anchor: PopupAnchor)?
    private let replacer = SelectionReplacer()

    /// Replace is offered only when the selection is inside the focused element and that element
    /// is editable (`SelectionTarget.canReplace`); otherwise the result has Copy only.
    private func prepareReplace(for selection: GrabbedSelection?) {
        replaceTarget = selection.flatMap { selection in
            guard let text = selection.text, let target = selection.target, target.canReplace(text) else { return nil }
            return (target, selection.anchor)
        }
        popup.replaceEnabled = replaceTarget != nil
    }

    /// The popup's Replace: closes the popup (so the app gets its keys back), then writes the text
    /// in place of the selection, or copies it and says why.
    private func replaceSelection(with text: String) {
        guard let (target, anchor) = replaceTarget else { return }
        replaceTarget = nil
        popup.close()
        Task { [replacer, popup, log] in
            let outcome = await replacer.replace(target, with: text)
            log.info("Replace: \(outcome)")
            switch outcome {
            case .replaced:
                break
            case .copied:
                popup.show(.message("Couldn't replace the text here. Copied instead."), anchor: anchor)
            case .selectionChanged:
                popup.show(.message("The selection changed, so the text was copied instead."), anchor: anchor)
            }
        }
    }

    // MARK: - Translation

    /// Entry point for ⌥D: grab the selection, show the popup, translate.
    private func translateSelection(source: String) {
        log.info("Translate selection triggered from \(source)")
        if source == "hotkey" {
            // Text selected in the popup comes first (also while its action menu or language list is open);
            // else, when the popup's translation has a dictionary, the hotkey toggles it. Selecting new text in
            // an app means clicking there, which closes the popup first.
            let isChoosing = popup.isShowingActionMenu || popup.isShowingLanguageList
            if let text = (isChoosing ? popupText : nil) ?? takePopupSelection() {
                translate(text, preferences: settings.preferences)
                return
            }
            if popup.canToggleDictionary {
                popup.toggleDictionary()
                return
            }
        }
        runOnSelection(source: source) { [weak self] raw, anchor, trace, concealed in
            guard let self else { return }
            await self.showTranslation(of: raw, anchor: anchor, preferences: self.settings.preferences, trace: trace, concealed: concealed)
        }
    }

    /// Shows the loading popup at `anchor` and translates the selected text into it.
    private func showTranslation(of raw: String, anchor: PopupAnchor, preferences: TranslationPreferences,
                                 trace: RequestTrace, concealed: Bool = false) async {
        guard let text = TextPreprocessor.prepare(raw) else {
            popup.show(.message("No text selected."), anchor: anchor)
            return
        }
        popup.show(.loading, anchor: anchor)
        await translate(text, preferences: preferences, trace: trace, concealed: concealed)
    }

    // MARK: - Live translation of a screen area (plan 10)

    private var liveSession: LiveAreaSession?
    /// The check before drawing a live area (plan 13); a new start cancels it.
    private var liveCheck: Task<Void, Never>?
    /// What a live start waits on while the engine prompt is shown.
    private var pendingLiveStart: PendingLiveStart?
    private struct PendingLiveStart {
        var languages: [Locale.Language]?
        var previousApp: NSRunningApplication?
    }

    /// The menu bar item: stops a running live translation, or lets the user draw an area and starts one.
    private func toggleLiveTranslation() {
        if let liveSession {
            liveSession.stop()
            return
        }
        if areaSelection.isActive {
            areaSelection.cancel()
            return
        }
        currentTask?.cancel()
        let returningApp = popup.close()
        ScreenRecordingPermission.markAreaTranslationUsed()
        guard ScreenRecordingPermission.isGranted || ScreenRecordingPermission.request() else {
            popup.show(.screenRecordingNeeded, anchor: .pointer(NSEvent.mouseLocation))
            return
        }
        let languages: [Locale.Language]?
        do {
            languages = try TextRecognizer.recognitionLanguages(for: settings.preferences, supported: TextRecognizer.supportedLanguages)
        } catch {
            // Fixed with "Translate from" in Settings, so the popup offers Open Settings (plan 13, decision 4).
            popup.show(.settingsProblem(error.localizedDescription, tab: .translation), anchor: .pointer(NSEvent.mouseLocation))
            return
        }
        // Before drawing: can the live engine translate From → Into here? Only Apple can be
        // missing something; live translation never moves to Google on its own (plan 13).
        let live = settings.livePreferences
        liveCheck?.cancel()
        liveCheck = Task { [weak self, apple] in
            let readiness = await LiveReadiness.check(live, apple: apple)
            guard !Task.isCancelled, let self else { return }
            switch readiness {
            case .ready:
                self.drawLiveArea(languages: languages, previousApp: returningApp, usesGoogle: false)
            case .appleMissing(let source, let target, let canDownload):
                self.log.info("Live translation: Apple can't translate \(String(describing: source)) → \(target) (download: \(canDownload))")
                self.pendingLiveStart = PendingLiveStart(languages: languages, previousApp: returningApp)
                let prompt = LiveEnginePrompt(source: source, target: target, canDownload: canDownload)
                self.popup.show(.liveEngine(prompt), anchor: .pointer(NSEvent.mouseLocation))
            }
        }
    }

    /// The button clicked in live translation's engine prompt.
    private func chooseLiveEngine(_ choice: LiveEnginePromptChoice) {
        let pending = pendingLiveStart
        pendingLiveStart = nil
        let app = popup.close() ?? pending?.previousApp
        guard let pending else { return }
        switch choice {
        case .cancel:
            break
        case .useGoogleThisTime:
            drawLiveArea(languages: pending.languages, previousApp: app, usesGoogle: true)
        case .getLanguages:
            // The next start checks again (`LiveReadiness` re-checks what isn't installed).
            NSWorkspace.shared.open(AppleTranslator.languagesSettingsURL)
        }
    }

    private func drawLiveArea(languages: [Locale.Language]?, previousApp: NSRunningApplication?, usesGoogle: Bool) {
        areaSelection.begin(hint: RegionSelectionOverlay.Hint.live, previousApp: previousApp) { [weak self] area, previousApp in
            // The video's app gets the keyboard back at once: live translation never takes it.
            FocusHandOff.giveBack(to: previousApp)
            guard let self, let area else { return }
            self.startLiveTranslation(in: area, languages: languages, usesGoogle: usesGoogle)
        }
    }

    /// `usesGoogle`: the user chose "Use Google This Time" because Apple can't translate the pair;
    /// for this run only. Otherwise the live engine from Settings, read for each line.
    private func startLiveTranslation(in selected: CGRect, languages: [Locale.Language]?, usesGoogle: Bool) {
        let screen = (NSScreen.screens.first { $0.frame.intersects(selected) } ?? NSScreen.main)?.frame ?? selected
        let area = LiveAreaGeometry.atLeastMinimumSize(selected, within: screen)
        let livePreferences = { @MainActor [settings] in
            var live = settings.livePreferences
            if usesGoogle { live.engine = .google }
            return live
        }
        let translator = LiveTranslator(service: service, preferences: livePreferences,
                                        checksSensitiveText: { [settings] in settings.checksSensitiveText })
        let session = LiveAreaSession(area: area, languages: languages, translator: translator,
                                      display: { [settings] in settings.liveDisplay },
                                      fillOpacity: { [settings] in settings.liveFillOpacity })
        session.onEnd = { [weak self, weak session] error in
            guard let self, self.liveSession === session else { return }
            self.liveSession = nil
            self.statusMenu?.showLiveTranslation(false)
            if let error {
                self.log.error("Live translation ended: \(error)")
                self.showLiveTranslationError(error)
            }
        }
        liveSession = session
        statusMenu?.showLiveTranslation(true)
        log.info("Live translation started on \(Int(area.width))×\(Int(area.height)) pt")
        Task {
            do {
                try await session.start()
            } catch {
                guard liveSession === session else { return }
                liveSession = nil
                statusMenu?.showLiveTranslation(false)
                showLiveTranslationError(error)
            }
        }
    }

    private func showLiveTranslationError(_ error: Error) {
        let anchor = PopupAnchor.pointer(NSEvent.mouseLocation)
        if (error as? ScreenCaptureError) == .permissionDenied {
            popup.show(.screenRecordingNeeded, anchor: anchor)
        } else {
            popup.show(.message("Live translation stopped: \(error.localizedDescription)"), anchor: anchor)
        }
    }

    /// Entry point for ⌥⇧D: drag a box on screen, read the text in it, translate.
    /// Pressing the hotkey again while selecting cancels.
    private func translateArea(source: String) {
        log.info("Translate screen area triggered from \(source)")
        readArea(source: source, hint: RegionSelectionOverlay.Hint.translate) { [weak self] text, trace in
            guard let self else { return }
            self.popup.update(.loading)
            await self.translate(text, preferences: self.settings.preferences, trace: trace)
        }
    }

    /// Lets the user drag a box on screen, reads the text in it, and hands the text to `then`
    /// (with the popup open under the area). Pressing a hotkey again while selecting cancels.
    private func readArea(source: String, hint: String, then: @escaping (String, RequestTrace) async -> Void) {
        if areaSelection.isActive {
            areaSelection.cancel()
            return
        }
        currentTask?.cancel()
        let returningApp = popup.close()
        ScreenRecordingPermission.markAreaTranslationUsed()
        // The first request shows the system prompt; until access is granted, explain and stop.
        guard ScreenRecordingPermission.isGranted || ScreenRecordingPermission.request() else {
            popup.show(.screenRecordingNeeded, anchor: .pointer(NSEvent.mouseLocation))
            return
        }
        areaSelection.begin(hint: hint, previousApp: returningApp) { [weak self] area, previousApp in
            guard let area else { return }
            self?.readText(in: area, source: source, focusReturnApp: previousApp, then: then)
        }
    }

    /// Translates the text in `area` (used by `--selftest-area`).
    private func translateText(in area: CGRect, source: String) {
        readText(in: area, source: source) { [weak self] text, trace in
            guard let self else { return }
            self.popup.update(.loading)
            await self.translate(text, preferences: self.settings.preferences, trace: trace)
        }
    }

    /// - Parameter focusReturnApp: TransPop stays active while the popup is open (so Esc and ⌘C reach it);
    ///   this app gets activation back when it closes.
    private func readText(in area: CGRect, source: String, focusReturnApp: NSRunningApplication? = nil,
                          then: @escaping (String, RequestTrace) async -> Void) {
        let preferences = settings.preferences
        let anchor = PopupAnchor.selection(area, pointer: NSEvent.mouseLocation)
        popup.show(.reading, anchor: anchor, focusReturnApp: focusReturnApp)
        currentTask = Task { [popup] in
            let clock = ContinuousClock()
            let started = clock.now
            let trace = RequestTrace(prefix: "\(source) area")
            defer { trace.flush() }
            do {
                var raw: String
                do {
                    // When reading takes long (Vision compiles its model the first time, 12–26 s),
                    // say why. A normal read takes ~100 ms and never shows the hint.
                    let slowHint = Task {
                        try? await Task.sleep(for: Self.slowReadingDelay)
                        guard !Task.isCancelled else { return }
                        popup.update(.readingSlowly)
                    }
                    defer { slowHint.cancel() }
                    // The image only lives inside this block; it's released as soon as the text is read.
                    let image = try await ScreenAreaCapture.capture(area)
                    trace.add("captured \(Int(area.width))×\(Int(area.height)) pt → \(image.width)×\(image.height) px in \(Self.ms(clock.now - started))")
                    raw = try await TextRecognizer.recognize(image, preferences: preferences)
                }
                try Task.checkCancellation()
                trace.add("read in \(Self.ms(clock.now - started)): \(raw)")
                guard let text = TextPreprocessor.prepare(raw) else {
                    popup.update(.message("No text found in the selected area."))
                    return
                }
                await then(text, trace)
            } catch where error is CancellationError || Task.isCancelled {
                trace.discard()
            } catch {
                trace.add("Failed: \(error.localizedDescription)")
                popup.update((error as? ScreenCaptureError) == .permissionDenied ? .screenRecordingNeeded : .message(error.localizedDescription))
            }
        }
    }

    // MARK: - Sensitive text (plan 6)

    /// Flagged text waiting for the user's choice in the warning, kept only while the popup is open.
    private struct PendingSensitive {
        var work: SensitiveWork
        var text: String
        var findings: [SensitiveFinding]
        var preferences = TranslationPreferences()
        var action: AppAction = .translateSelection
        /// "Google", or the custom LLM's host.
        var destination = "Google"
        /// The warning shown; nil when nothing had to be asked (the chosen engine is on the Mac).
        var prompt: SensitivePrompt?
    }

    private var pendingSensitive: PendingSensitive?

    /// What the check finds, when it is turned on (Settings); logged by label only, never the text.
    /// Runs off the main thread: up to ~4 ms for the longest text (20,000 characters).
    private func sensitiveFindings(in text: String, concealed: Bool, trace: RequestTrace) async -> [SensitiveFinding] {
        guard settings.checksSensitiveText else { return [] }
        let findings = await Task.detached(priority: .userInitiated) {
            SensitiveTextDetector.findings(in: text, concealed: concealed)
        }.value
        if !findings.isEmpty { trace.add("sensitive: \(findings.map(\.label).joined(separator: ", "))") }
        return findings
    }

    /// "English → Vietnamese", or "into Vietnamese" when the source isn't known.
    private static func languagePair(_ text: String, preferences: TranslationPreferences) -> String {
        let into = preferences.target.displayName
        guard let from = preferences.source.language ?? LanguageDetector().detect(text) else { return "into \(into)" }
        return "\(from.displayName) → \(into)"
    }

    /// Shows the warning (at `anchor`, or in the open popup) and waits for a choice.
    private func ask(_ pending: PendingSensitive, anchor: PopupAnchor?, trace: RequestTrace) {
        guard let prompt = pending.prompt else { return }
        pendingSensitive = pending
        trace.add("→ asked before sending")
        if let anchor { popup.show(.sensitive(prompt), anchor: anchor) } else { popup.update(.sensitive(prompt)) }
    }

    private func chooseForSensitive(_ choice: SensitiveChoice) {
        guard let pending = pendingSensitive, pending.prompt?.option(choice) != nil else { return }
        currentTask?.cancel()
        currentTask = Task { [weak self] in
            let trace = RequestTrace(prefix: "sensitive")
            defer { trace.flush() }
            trace.add("chose \(choice)")
            await self?.runFlagged(choice, pending, anchor: nil, trace: trace)
            if Task.isCancelled { trace.discard() }
        }
    }

    /// Runs flagged work the way the user chose: on this Mac, hidden, or as it is. No cache, no
    /// fallback; a failure shows the warning again with the choices left.
    private func runFlagged(_ choice: SensitiveChoice, _ pending: PendingSensitive, anchor: PopupAnchor?,
                            trace: RequestTrace) async {
        let masked = choice == .hideAndSend ? SensitiveTextMask.hide(pending.text, findings: pending.findings) : nil
        let sent = masked?.text ?? pending.text
        let notSent = masked?.hidden.map(\.original) ?? []
        let working: PopupState = switch pending.work {
        case .translate: .loading
        case .fixGrammar: .working("Checking grammar…")
        case .polish: .working("Polishing…")
        }
        if let anchor { popup.show(working, anchor: anchor) } else { popup.update(working) }
        let clock = ContinuousClock()
        let started = clock.now
        do {
            switch pending.work {
            case .translate:
                let engine: TranslationEngineKind = choice == .onThisMac ? .apple : .google
                var translation = try await service.translateFlagged(sent, engine: engine, preferences: pending.preferences).translation
                try Task.checkCancellation()
                if let masked {
                    guard let restored = SensitiveTextMask.restore(translation.text, from: masked) else {
                        throw SensitiveRunError.notRestored(pending.destination)
                    }
                    translation.text = restored
                }
                let label = engine == .apple
                    ? ProcessedByLabel.appleTranslation()
                    : ProcessedByLabel.service("Google", hidden: masked == nil ? nil : pending.findings)
                popup.update(.result(translation), protection: ResultProtection(processedBy: label, notSent: notSent))
            case .fixGrammar, .polish:
                let route: RewriteRoute = switch choice {
                case .onThisMac: .onThisMac
                case .hideAndSend: .chosenKeepingPlaceholders
                case .sendAnyway: .chosen
                }
                let restore: (String) throws -> String = { text in
                    guard let masked else { return text }
                    guard let restored = SensitiveTextMask.restore(text, from: masked) else {
                        throw SensitiveRunError.notRestored(pending.destination)
                    }
                    return restored
                }
                let hidden = masked == nil ? nil : pending.findings
                let presentation: RewritePresentation
                let label: String
                if pending.work == .polish {
                    var result = try await polish.polish(sent, route: route)
                    result.input = try restore(result.input)
                    result.text = try restore(result.text)
                    presentation = PolishPresentation.make(result)
                    label = route == .onThisMac ? ProcessedByLabel.appleIntelligence() : ProcessedByLabel.service(pending.destination, hidden: hidden)
                } else {
                    var result = try await grammarFix.fix(sent, route: route)
                    result.input = try restore(result.input)
                    result.text = try restore(result.text)
                    presentation = GrammarFixPresentation.make(result, customLLMChosen: grammarFix.usesCustomLLM)
                    label = switch result.engine {
                    case .appleIntelligence: ProcessedByLabel.appleIntelligence()
                    case .spellingOnly: ProcessedByLabel.spellingOnly()
                    case .customLLM: ProcessedByLabel.service(pending.destination, hidden: hidden)
                    }
                }
                try Task.checkCancellation()
                popup.update(.rewrite(presentation), protection: ResultProtection(processedBy: label, notSent: notSent))
            }
            trace.add("→ \(choice) in \(Self.ms(clock.now - started))")
        } catch where error is CancellationError || Task.isCancelled {
            trace.discard()
        } catch {
            trace.add("Failed: \(error.localizedDescription)")
            let reason = error.localizedDescription
            guard let prompt = pending.prompt else {
                popup.update(.rewriteFailure(error))
                return
            }
            var retry = pending
            retry.prompt = prompt.afterFailure(of: choice, reason: reason)
            ask(retry, anchor: nil, trace: trace)
        }
    }

    // MARK: - Fix grammar and polish

    /// Shows the working state (at `anchor`, or in the open popup when nil), runs the feature and
    /// shows its result.
    private func rewrite(_ text: String, with action: AppAction, anchor: PopupAnchor?, trace: RequestTrace,
                         concealed: Bool = false) async {
        // Back (or another action) may have cancelled this before it started; don't show "working".
        guard !Task.isCancelled else { return }
        pendingSensitive = nil
        popup.isConcealed = concealed
        let findings = await sensitiveFindings(in: text, concealed: concealed, trace: trace)
        // The popup may have closed, or another request started, while the check ran.
        guard !Task.isCancelled else { return }
        if !findings.isEmpty {
            let work: SensitiveWork = action == .polish ? .polish : .fixGrammar
            let usesCustomLLM = action == .polish ? polish.usesCustomLLM : grammarFix.usesCustomLLM
            var pending = PendingSensitive(work: work, text: text, findings: findings, action: action)
            // Apple Intelligence keeps it on the Mac: nothing to ask.
            guard usesCustomLLM else {
                await runFlagged(.onThisMac, pending, anchor: anchor, trace: trace)
                return
            }
            let ready = action == .polish ? polish.appleIntelligenceIsReady(for: text) : grammarFix.appleIntelligenceIsReady(for: text)
            pending.destination = settings.customLLMHost
            pending.prompt = SensitivePrompt.make(work: work, text: text, findings: findings,
                                                  destination: pending.destination, onThisMacAvailable: ready)
            ask(pending, anchor: anchor, trace: trace)
            return
        }
        let working: PopupState = .working(action == .polish ? "Polishing…" : "Checking grammar…")
        if let anchor { popup.show(working, anchor: anchor) } else { popup.update(working) }
        let clock = ContinuousClock()
        let started = clock.now
        do {
            let presentation: RewritePresentation
            switch action {
            case .polish:
                presentation = PolishPresentation.make(try await polish.polish(text))
            default:
                presentation = GrammarFixPresentation.make(try await grammarFix.fix(text))
            }
            try Task.checkCancellation()
            popup.update(.rewrite(presentation))
            trace.add("→ \(action.title): \(presentation.changeCountLabel) in \(Self.ms(clock.now - started))")
        } catch where error is CancellationError || Task.isCancelled {
            trace.discard()
        } catch {
            trace.add("Failed: \(error.localizedDescription)")
            popup.update(.rewriteFailure(error))
        }
    }

    /// Translates text that is already in the open popup's loading state, and shows the result.
    private func translate(_ text: String, preferences: TranslationPreferences, trace: RequestTrace,
                           concealed: Bool = false) async {
        // Back may have cancelled this before it started.
        guard !Task.isCancelled else { return }
        pendingSensitive = nil
        popup.isConcealed = concealed
        let findings = await sensitiveFindings(in: text, concealed: concealed, trace: trace)
        // The popup may have closed, or another request started, while the check ran.
        guard !Task.isCancelled else { return }
        if !findings.isEmpty {
            var pending = PendingSensitive(work: .translate, text: text, findings: findings, preferences: preferences)
            // Apple keeps it on the Mac (and flagged text never falls back to Google): nothing to ask.
            guard preferences.engine == .google else {
                await runFlagged(.onThisMac, pending, anchor: nil, trace: trace)
                return
            }
            let appleCan = await service.appleCanTranslate(text, preferences: preferences)
            guard !Task.isCancelled else { return }
            pending.prompt = SensitivePrompt.make(work: .translate, text: text, findings: findings, destination: "Google",
                                                  onThisMacAvailable: appleCan,
                                                  languagePair: Self.languagePair(text, preferences: preferences))
            ask(pending, anchor: nil, trace: trace)
            return
        }
        let clock = ContinuousClock()
        let started = clock.now
        do {
            // Apple's translation of a word shows at once; its dictionary data is added when it arrives.
            var shown: Translation?
            let outcome = try await service.translate(text, preferences: preferences) { [weak self] translation in
                shown = translation
                self?.popup.update(.result(translation))
                trace.add("  shown before the dictionary, after \(Self.ms(clock.now - started))")
            }
            try Task.checkCancellation()
            let translation = outcome.translation
            if let shown {
                if let word = translation.word { popup.addDictionary(word, to: shown) }
            } else {
                popup.update(.result(translation))
            }
            let engine = outcome.engine.rawValue + (outcome.usedFallback ? " (fallback)" : "")
            trace.add("→ \(engine) [\(translation.detectedSource ?? "?")] \(translation.text)\(translation.word == nil ? "" : " + dictionary")")
            trace.add("  translate \(Self.ms(clock.now - started))")
        } catch where error is CancellationError || Task.isCancelled {
            trace.discard()
        } catch {
            trace.add("Failed: \(error.localizedDescription)")
            popup.update(.message(error.localizedDescription))
        }
    }

    /// How long reading a screen area may take before the popup explains the wait.
    private static let slowReadingDelay: Duration = .milliseconds(1500)

    private static func ms(_ duration: Duration) -> String {
        duration.formatted(.units(allowed: [.milliseconds]))
    }

    #if DEBUG
    private func runReadTextFlowSelfTest() async {
        guard let screen = NSScreen.main else { return }
        func describe() -> String {
            switch popup.debugState {
            case .readText(_, let model)?: "read text, highlighted \(model.highlightedAction.map { "\($0)" } ?? "none")"
            case .result(let translation)?: "translation: \(translation.text)"
            case .rewrite(let presentation)?: "rewrite: \(presentation.output) (\(presentation.changeCountLabel))"
            case .languageList?: "language list"
            case let state?: "\(state)"
            case nil: "closed"
            }
        }
        var snapshotIndex = 0
        func step(_ name: String, wait: Duration = .seconds(4)) async {
            try? await Task.sleep(for: wait)
            AppLog.print("[selftest] \(name) → \(describe()); back offered: \(popup.canGoBack)")
            if let folder = Self.argument(after: "--snapshot-dir") {
                snapshotIndex += 1
                popup.writeSnapshot(to: URL(fileURLWithPath: folder).appending(path: "flow-\(snapshotIndex).png"))
            }
        }
        // `--hover`: put the pointer where the list's rows will be before Back, as when Back grows the
        // popup under a still mouse.
        func pointAtRows() async {
            guard CommandLine.arguments.contains("--hover") else { return }
            let frame = popup.debugFrame
            let top = (NSScreen.screens.first?.frame.maxY ?? 0) - frame.maxY
            CGWarpMouseCursorPosition(CGPoint(x: frame.minX + 60, y: top + 80))
            try? await Task.sleep(for: .milliseconds(200))
        }
        popup.show(.readText("Maybe we make a deal", ActionMenuModel(actions: AppAction.readTextActions, translateTitle: "x")),
                   anchor: .pointer(CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)))
        await step("shown", wait: .milliseconds(200))
        run(.translateSelection, source: "selftest")
        await step("D")
        await pointAtRows()
        popup.onBack?()
        await step("back", wait: .milliseconds(200))
        run(.fixGrammar, source: "selftest")
        await step("G", wait: .seconds(8))
        await pointAtRows()
        popup.onBack?()
        await step("back", wait: .milliseconds(200))
        run(.translateTo, source: "selftest")
        await step("L", wait: .milliseconds(200))
        popup.onLeaveLanguageList?()
        await step("Esc in the list", wait: .milliseconds(200))
        run(.translateTo, source: "selftest")
        popup.onChooseLanguage?(.japanese)
        await step("L → Japanese")
        popup.onBack?()
        run(.polish, source: "selftest")
        popup.onBack?()
        await step("P then Back at once (cancelled)", wait: .seconds(8))
        popup.close()
        await step("closed", wait: .milliseconds(200))
        AppLog.print("[selftest] text kept after close: \(popupText != nil || popup.canGoBack)")
        NSApp.terminate(nil)
    }

    private func runPopupSelectionSelfTest() async {
        guard let screen = NSScreen.main else { return }
        var snapshotIndex = 0
        func step(_ name: String) async {
            await currentTask?.value
            try? await Task.sleep(for: .milliseconds(200))
            let shown = switch popup.debugState {
            case .result(let translation)?: "translation\(popup.debugIsDictionaryExpanded ? " with dictionary" : ""): \(translation.text)"
            case .rewrite(let presentation)?: "rewrite: \(presentation.output)"
            case .actionMenu(let model)?: "action menu, highlighted \(model.highlightedAction.map { "\($0)" } ?? "none")"
            case .languageList?: "language list"
            case let state?: "\(state)"
            case nil: "closed"
            }
            AppLog.print("[selftest] \(name) → \(shown); Back: \(popup.canGoBack); Replace: \(popup.replaceEnabled); scrolled \(Int(popup.debugScrollOffset))")
            if let folder = Self.argument(after: "--snapshot-dir") {
                snapshotIndex += 1
                popup.writeSnapshot(to: URL(fileURLWithPath: folder).appending(path: "selection-\(snapshotIndex).png"))
            }
        }
        let gloss = "a feeling of worry, nervousness, or unease, typically about an imminent event or something with an uncertain outcome."
        let word = WordInfo(source: "anxiety", phonetic: "aNGˈzīədē",
                            alternatives: [.init(term: "lo ngại", partOfSpeech: "danh từ", backTranslations: ["fear", "anxiety", "fret"])],
                            definitions: [.init(partOfSpeech: "danh từ", gloss: gloss, example: "he felt a surge of anxiety")])
        popup.show(.result(Translation(text: "sự lo lắng", detectedSource: "en", word: word)),
                   anchor: .pointer(CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)))
        popup.replaceEnabled = true
        translateSelection(source: "hotkey")
        await step("⌥D, nothing selected")
        popup.debugSelect(gloss)
        translateSelection(source: "hotkey")
        await step("⌥D on the definition")
        if case .result(let translation)? = popup.debugState {
            popup.debugSelect(String(translation.text.prefix { $0 != "," }))
        }
        openActionMenu(source: "selftest")
        await step("⌥E on part of the result")
        run(.translateTo, source: "selftest")
        await step("L")
        popup.onLeaveLanguageList?()
        await step("Esc in the list")
        run(.translateTo, source: "selftest")
        popup.onChooseLanguage?(.japanese)
        await step("L → Japanese")
        popup.onBack?()
        await step("Back")
        popup.debugSelect("lo")
        openActionMenu(source: "selftest")
        openActionMenu(source: "selftest")
        await step("⌥E twice")
        popup.onBack?()
        await step("Back")
        popup.debugSelect("he felt a surge of anxiety")
        openActionMenu(source: "selftest")
        run(.polish, source: "selftest")
        await step("⌥E, P on the example")
        popup.onBack?()
        translateSelection(source: "hotkey")
        await step("Back, then ⌥D with nothing selected")
        popup.close()
        AppLog.print("[selftest] kept after close: \(popupText != nil || popup.canGoBack)")
        exit(0)
    }

    /// The command-line argument that follows `flag`, if any.
    private static func argument(after flag: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
        return arguments[index + 1]
    }
    #endif
}
