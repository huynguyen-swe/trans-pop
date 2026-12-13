import AppKit
import Foundation
import Testing
import Vision
@testable import TransPop

private func makeDefaults() -> UserDefaults {
    UserDefaults(suiteName: "TransPopTests-\(UUID().uuidString)")!
}

struct AreaShortcutTests {
    @Test func areaDefaultsToOptionShiftD() {
        #expect(HotKeyAction.translateArea.defaultShortcut.displayString == "⌥⇧D")
        #expect(HotKeyAction.translateArea.fallbackShortcut.displayString == "⌃⌥⇧D")
        #expect(HotKeyAction.translateArea.defaultShortcut.isValid)
        #expect(HotKeyAction.translateSelection.defaultShortcut == .default)
    }

    @Test func storeKeepsOneShortcutPerAction() {
        let defaults = makeDefaults()
        let store = ShortcutStore(defaults: defaults)
        #expect(store.load(.translateSelection) == .default)
        #expect(store.load(.translateArea) == .defaultArea)

        let custom = Shortcut(keyCode: 0, modifiers: [.command, .option])
        store.save(custom, for: .translateArea)
        #expect(store.load(.translateArea) == custom)
        #expect(store.load(.translateSelection) == .default)
        // The selection shortcut keeps its original key, so existing settings carry over.
        #expect(defaults.data(forKey: "hotkey.shortcut") == nil)

        store.setRegistrationNote("note", for: .translateArea)
        #expect(store.registrationNote(for: .translateArea) == "note")
        #expect(store.registrationNote(for: .translateSelection) == nil)
    }

    @Test func settingsLoadBothShortcuts() {
        let settings = AppSettings(defaults: makeDefaults())
        #expect(settings.shortcut(for: .translateSelection) == .default)
        #expect(settings.shortcut(for: .translateArea) == .defaultArea)
    }
}

struct PermissionNamingTests {
    @Test func accessibilityPaneIsRenamedOnMacOS27() {
        #expect(AccessibilityPermission.paneName(macOSMajorVersion: 26) == "Accessibility")
        #expect(AccessibilityPermission.accessPhrase(macOSMajorVersion: 26) == "Accessibility access")
        #expect(AccessibilityPermission.paneName(macOSMajorVersion: 27) == "Device Control and Data Access")
        #expect(AccessibilityPermission.accessPhrase(macOSMajorVersion: 27) == "Device Control and Data Access")
    }

    @Test func areaUseIsRemembered() {
        let defaults = makeDefaults()
        #expect(!ScreenRecordingPermission.hasUsedAreaTranslation(defaults: defaults))
        ScreenRecordingPermission.markAreaTranslationUsed(defaults: defaults)
        #expect(ScreenRecordingPermission.hasUsedAreaTranslation(defaults: defaults))
    }

    @Test func popupStatesForTheAreaFlow() {
        #expect(PopupState.reading.text == "Reading text…")
        #expect(PopupState.reading.isSecondary)
        #expect(PopupState.screenRecordingNeeded.text.contains("Screen Recording access"))
        #expect(PopupState.readingSlowly.text.hasPrefix("Reading text…"))
        #expect(PopupState.readingSlowly.text.contains("first time"))
        #expect(PopupState.readingSlowly.isSecondary)
    }
}

struct ScreenAreaGeometryTests {
    @Test func convertsToDisplayLocalTopLeftPoints() {
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        #expect(ScreenAreaCapture.displayLocalRect(CGRect(x: 100, y: 700, width: 200, height: 100), screenFrame: main)
            == CGRect(x: 100, y: 100, width: 200, height: 100))

        // A second display to the right of the main one, lower edge 200 pt below it.
        let side = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
        #expect(ScreenAreaCapture.displayLocalRect(CGRect(x: 1500, y: 600, width: 100, height: 50), screenFrame: side)
            == CGRect(x: 60, y: 230, width: 100, height: 50))
    }
}

struct RecognitionLanguageTests {
    private let supported = ["en-US", "vi-VT", "zh-Hans", "zh-Hant", "ja-JP", "nb-NO", "no-NO"].map(Locale.Language.init(identifier:))

    @Test func matchesByLanguageAndScript() {
        #expect(TextRecognizer.match(.vietnamese, in: supported)?.minimalIdentifier == Locale.Language(identifier: "vi-VT").minimalIdentifier)
        #expect(TextRecognizer.match(.chineseSimplified, in: supported) == Locale.Language(identifier: "zh-Hans"))
        #expect(TextRecognizer.match(.chineseTraditional, in: supported) == Locale.Language(identifier: "zh-Hant"))
        #expect(TextRecognizer.match(.norwegian, in: supported) == Locale.Language(identifier: "nb-NO"))
        #expect(TextRecognizer.match(.greek, in: supported) == nil)
    }

    @Test func detectLanguageLetsVisionDetect() throws {
        let preferences = TranslationPreferences(source: .auto, target: .vietnamese)
        #expect(try TextRecognizer.recognitionLanguages(for: preferences, supported: supported) == nil)
    }

    @Test func readsOnlyTheSourceLanguage() throws {
        let preferences = TranslationPreferences(source: .language(.english), target: .vietnamese)
        let languages = try TextRecognizer.recognitionLanguages(for: preferences, supported: supported)
        #expect(languages?.count == 1)
        #expect(languages?.first?.languageCode == .english)
    }

    @Test func unsupportedSourceLanguageIsReported() {
        let preferences = TranslationPreferences(source: .language(.greek), target: .english)
        #expect(throws: TextRecognitionError.unsupportedLanguage(.greek)) {
            try TextRecognizer.recognitionLanguages(for: preferences, supported: supported)
        }
    }

    @Test func realVisionListCoversVietnamese() {
        #expect(TextRecognizer.match(.vietnamese, in: TextRecognizer.supportedLanguages) != nil)
        #expect(TextRecognizer.match(.english, in: TextRecognizer.supportedLanguages) != nil)
    }
}

/// Runs Vision on rendered text; the first run on a Mac can take several seconds while Vision prepares its model.
@Suite(.disabled(if: VisionInTests.isOff, VisionInTests.reason))
struct TextRecognizerTests {
    private static func render(_ text: String) -> CGImage {
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.black,
        ])
        let textBounds = attributed.boundingRect(with: NSSize(width: 480, height: 10_000), options: [.usesLineFragmentOrigin])
        let size = NSSize(width: 520, height: ceil(textBounds.height) + 40)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        attributed.draw(with: NSRect(x: 20, y: 20, width: 480, height: textBounds.height), options: [.usesLineFragmentOrigin])
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    @Test func joinsWrappedLinesAndKeepsParagraphs() async throws {
        let image = Self.render("""
        If the cache node restarts, it warms itself from the most recent snapshot before taking traffic again. \
        During that time, reads go straight to the primary database.

        The second paragraph is short.
        """)
        let text = try await TextRecognizer.recognize(image, preferences: TranslationPreferences())
        let paragraphs = text.components(separatedBy: "\n\n")
        #expect(paragraphs.count == 2)
        #expect(paragraphs.first?.contains("\n") == false)
        #expect(paragraphs.first?.contains("snapshot before taking traffic") == true)
        #expect(paragraphs.last == "The second paragraph is short.")
    }

    @Test func joinsJapaneseLinesWithoutSpaces() async throws {
        let image = Self.render("キャッシュノードが再起動すると、トラフィックを再び受け付ける前に、最新のスナップショットから自身をウォームアップします。")
        let text = try await TextRecognizer.recognize(image, preferences: TranslationPreferences())
        #expect(text.contains("スナップショット"))
        #expect(!text.contains(" "))
    }

    @Test func blankImageHasNoText() async throws {
        let text = try await TextRecognizer.recognize(Self.render(""), preferences: TranslationPreferences())
        #expect(text.isEmpty)
    }
}

@MainActor
struct PopupCloseTests {
    @Test func closingThePopupReportsItOnce() {
        let popup = PopupController()
        var closed = 0
        popup.onClose = { closed += 1 }
        popup.show(.loading, anchor: .pointer(CGPoint(x: 200, y: 200)))
        popup.close()
        #expect(closed == 1)
        // Closing an already closed popup reports nothing, so a newer task isn't cancelled by mistake.
        popup.close()
        #expect(closed == 1)
    }
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

/// Lets the fake preparation finish only when the test says so.
private actor Latch {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }
}

struct ModelWarmUpTests {
    @Test func runsOnceThenIsReady() async {
        let runs = Counter()
        let warmUp = ModelWarmUp(timeout: .seconds(5)) {
            await runs.increment()
            return true
        }
        await warmUp.waitUntilDone()
        await warmUp.waitUntilDone()
        #expect(await warmUp.state == .ready)
        #expect(await runs.value == 1)
    }

    /// No clock: the preparation can't finish until the test opens the latch, so the read returning
    /// while it still runs proves the cancel didn't wait for it. (Measuring time failed when the
    /// whole suite ran: the test's own 50 ms sleep took ~450 ms waiting for the busy main actor.)
    @Test func cancellingTheReadDoesNotStopThePreparation() async {
        let latch = Latch()
        let warmUp = ModelWarmUp(timeout: .seconds(30)) {
            await latch.wait()
            return !Task.isCancelled
        }
        let read = Task { await warmUp.waitUntilDone() }
        while await warmUp.state != .running { await Task.yield() }
        // Only if the read doesn't stop: open the latch anyway, so the test fails instead of hanging.
        let safetyNet = Task {
            try await Task.sleep(for: .seconds(10))
            await latch.open()
        }
        read.cancel()
        await read.value
        #expect(await warmUp.state == .running)

        safetyNet.cancel()
        await latch.open()
        await warmUp.waitUntilDone()
        #expect(await warmUp.state == .ready)
    }

    @Test func timeoutStopsThePreparationAndAllowsARetry() async throws {
        let runs = Counter()
        // The preparation would take a minute; the 100 ms timeout must end it long before. (A 2 s
        // limit on a 10 s preparation ran out on a busy CI runner: 2.5 s.)
        let warmUp = ModelWarmUp(timeout: .milliseconds(100)) {
            await runs.increment()
            try? await Task.sleep(for: .seconds(60))
            return !Task.isCancelled
        }
        let clock = ContinuousClock()
        let started = clock.now
        await warmUp.waitUntilDone()
        #expect(clock.now - started < .seconds(30))
        #expect(await warmUp.state == .idle)
        // A new read starts the preparation again; wait until it has (a fixed 30 ms could be too short).
        let retry = Task { await warmUp.waitUntilDone() }
        let deadline = clock.now + .seconds(10)
        while await runs.value < 2, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        retry.cancel()
        #expect(await runs.value == 2)
    }

    @Test(.disabled(if: VisionInTests.isOff, VisionInTests.reason))
    func sampleImageHasReadableText() async throws {
        let image = try #require(ModelWarmUp.sampleImage())
        let documents = try await RecognizeDocumentsRequest().perform(on: image)
        #expect(documents.first?.document.text.transcript.contains("text recognition") == true)
    }
}

/// Tests that run Vision's text recognition can be turned off where it can't run: on GitHub's macOS
/// runners (virtual Macs) Vision fails to build its model ("e5rt_e5_compiler_compile call failed")
/// and every read throws. The CI workflow sets `TRANSPOP_TESTS_WITHOUT_VISION` (passed to the tests
/// as `TEST_RUNNER_TRANSPOP_TESTS_WITHOUT_VISION`); on a Mac the tests always run.
nonisolated enum VisionInTests {
    static let isOff = ProcessInfo.processInfo.environment["TRANSPOP_TESTS_WITHOUT_VISION"] != nil
    static let reason: Comment = "Vision's text recognition can't run here (TRANSPOP_TESTS_WITHOUT_VISION is set)"
}

struct AreaSelectionHintTests {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
    let size = CGSize(width: 300, height: 26)

    @Test func theHintSitsBelowAndRightOfThePointer() {
        #expect(RegionSelectionOverlay.hintOrigin(pointer: CGPoint(x: 400, y: 400), size: size, bounds: screen)
                == CGPoint(x: 416, y: 358))
    }

    @Test func nearTheRightEdgeItGoesLeftOfThePointer() {
        #expect(RegionSelectionOverlay.hintOrigin(pointer: CGPoint(x: 900, y: 400), size: size, bounds: screen)
                == CGPoint(x: 584, y: 358))
    }

    @Test func nearTheBottomItGoesAboveThePointer() {
        #expect(RegionSelectionOverlay.hintOrigin(pointer: CGPoint(x: 400, y: 20), size: size, bounds: screen)
                == CGPoint(x: 416, y: 36))
    }

    @Test func eachSelectionSaysWhatToDoAndHowToCancel() {
        for hint in [RegionSelectionOverlay.Hint.translate, RegionSelectionOverlay.Hint.selectText, RegionSelectionOverlay.Hint.live] {
            #expect(hint.hasPrefix("Drag over"))
            #expect(hint.hasSuffix("Esc to cancel"))
        }
    }
}
