import AppKit

/// Owns the menu bar icon and its menu.
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let grantAccessibilityItem = NSMenuItem()
    private let grantScreenRecordingItem = NSMenuItem()
    private let grantSeparator = NSMenuItem.separator()
    /// "TransPop ‹version› is available" with an "Update in Settings" chip, right above Settings, only
    /// while an update is known and not skipped.
    private let updateItem = NSMenuItem()
    /// "No text selected" above the actions, shown when the frontmost app has nothing selected
    /// (the selection items are dimmed then, as in the action menu).
    private let noSelectionItem = NSMenuItem.sectionHeader(title: "No text selected")
    /// "Live translate screen area…", or "Stop live translation" while it runs (plan 10).
    private let liveItem = NSMenuItem()
    /// One item per action, in `AppAction` order.
    private var actionItems: [AppAction: NSMenuItem] = [:]
    private let onAction: (AppAction) -> Void
    private let onSettings: () -> Void
    private let availableUpdate: () -> AppVersion?
    private let onUpdate: () -> Void
    private let onOpen: () -> Void
    private let selectionState: () -> SelectionPeek
    private let isLiveRunning: () -> Bool
    private let onLive: () -> Void
    private var showsUpdateBadge = false
    private var showsLive = false

    init(onAction: @escaping (AppAction) -> Void, onSettings: @escaping () -> Void,
         availableUpdate: @escaping () -> AppVersion?, onUpdate: @escaping () -> Void,
         onOpen: @escaping () -> Void, selectionState: @escaping () -> SelectionPeek,
         isLiveRunning: @escaping () -> Bool, onLive: @escaping () -> Void) {
        self.selectionState = selectionState
        self.isLiveRunning = isLiveRunning
        self.onLive = onLive
        self.onAction = onAction
        self.onSettings = onSettings
        self.availableUpdate = availableUpdate
        self.onUpdate = onUpdate
        self.onOpen = onOpen
        super.init()
        configureButton()
        buildMenu()
    }

    /// Shows the hotkey's current shortcut next to its menu item (the action menu has none).
    func updateShortcut(_ shortcut: Shortcut, for hotKey: HotKeyAction) {
        let action: AppAction
        switch hotKey {
        case .translateSelection: action = .translateSelection
        case .translateArea: action = .translateArea
        case .actionMenu: return
        }
        guard let item = actionItems[action] else { return }
        if let equivalent = shortcut.menuKeyEquivalent {
            item.keyEquivalent = equivalent
            item.keyEquivalentModifierMask = shortcut.modifiers
        } else {
            item.keyEquivalent = ""
        }
    }

    /// The up arrow for an important update (see `UpdateController.showsImportantBadge`).
    func showUpdateBadge(_ shows: Bool) {
        showsUpdateBadge = shows
        updateIcon()
    }

    /// The live translation mark (see `MenuBarIcon.make(live:)`).
    func showLiveTranslation(_ running: Bool) {
        showsLive = running
        updateIcon()
    }

    private func updateIcon() {
        guard let button = statusItem.button else { return }
        // Square like other icons normally; as wide as the image while the badge makes it wider.
        statusItem.length = showsUpdateBadge ? NSStatusItem.variableLength : NSStatusItem.squareLength
        button.image = MenuBarIcon.make(updateBadge: showsUpdateBadge, live: showsLive)
        button.toolTip = MenuBarIcon.accessibilityDescription(updateBadge: showsUpdateBadge, live: showsLive)
    }

    static let startLiveTitle = "Live translate screen area…"
    static let stopLiveTitle = "Stop live translation"

    /// The icons of the items that aren't an `AppAction`. Every item has one: macOS gives Settings a
    /// gear by itself, and the title of an item without an icon isn't aligned with it.
    enum Symbol: String, CaseIterable {
        case grant = "hand.raised"
        case startLive = "captions.bubble"
        case stopLive = "stop.circle"
        case update = "arrow.up.circle"
        case settings = "gearshape"
        case quit = "xmark.rectangle"

        var image: NSImage? { StatusMenuController.image(rawValue) }
    }

    /// The symbol in the middle of a canvas as large for every item. AppKit centers each image in the
    /// icon column and rounds its place, so symbols of different widths end up to 1 pt out of line
    /// (the gear and the Quit icon below it, measured 2026-12-26).
    static func image(_ name: String) -> NSImage? {
        guard let symbol = symbol(name) else { return nil }
        let image = NSImage(size: canvasSize, flipped: false) { bounds in
            symbol.draw(in: NSRect(x: bounds.midX - symbol.size.width / 2, y: bounds.midY - symbol.size.height / 2,
                                   width: symbol.size.width, height: symbol.size.height))
            return true
        }
        image.isTemplate = true
        return image
    }

    /// The menu font's size at the small scale: what AppKit makes of a symbol in a menu.
    private static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .regular, scale: .small))
    }

    /// Fits the widest and the tallest symbol of the menu.
    private static let canvasSize: NSSize = {
        let sizes = (menuActions.map(\.symbol) + Symbol.allCases.map(\.rawValue)).compactMap { symbol($0)?.size }
        return NSSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
    }()

    /// Translate selection, Translate screen area (as before), then the grammar items.
    private static let menuActions: [AppAction] = [.translateSelection, .translateArea, .fixGrammar, .polish, .selectArea]

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        onOpen()
    }

    /// One item per missing permission, re-checked every time the menu opens. Screen Recording is
    /// only offered once "Translate screen area" has been used, so ⌥D-only users never see it.
    /// The selection items are dimmed when the frontmost app has nothing selected (or without
    /// Accessibility, where the Grant item explains why).
    func menuNeedsUpdate(_ menu: NSMenu) {
        let selection = selectionState()
        noSelectionItem.isHidden = selection != .nothingSelected
        for (action, item) in actionItems where action.needsSelection {
            item.isEnabled = selection.allowsSelectionActions
        }
        grantAccessibilityItem.title = "Grant \(AccessibilityPermission.accessPhrase())…"
        grantAccessibilityItem.isHidden = AccessibilityPermission.isTrusted
        grantScreenRecordingItem.isHidden = !ScreenRecordingPermission.hasUsedAreaTranslation() || ScreenRecordingPermission.isGranted
        grantSeparator.isHidden = grantAccessibilityItem.isHidden && grantScreenRecordingItem.isHidden
        let isRunning = isLiveRunning()
        liveItem.title = isRunning ? Self.stopLiveTitle : Self.startLiveTitle
        liveItem.image = (isRunning ? Symbol.stopLive : .startLive).image
        let update = availableUpdate()
        updateItem.title = update.map(Self.updateTitle) ?? ""
        updateItem.isHidden = update == nil
        #if DEBUG
        guard showsEveryItem else { return }
        updateItem.title = Self.updateTitle(update ?? AppVersion("9.9")!)
        for item in menu.items { item.isHidden = false }
        #endif
    }

    #if DEBUG
    private var showsEveryItem = false

    /// Opens the menu for a moment and saves it as an image (`--selftest-menu`). The menu's material
    /// isn't in the image.
    func writeSnapshot(to url: URL, everyItem: Bool) {
        showsEveryItem = everyItem
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        // The menu runs its own run loop mode while it is open.
        let timer = Timer(timeInterval: 0.6, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                // Besides the menu there are the small windows of the menu bar icon.
                let views = NSApp.windows.filter { !before.contains(ObjectIdentifier($0)) && $0.isVisible }.compactMap(\.contentView)
                if let view = views.max(by: { $0.bounds.height < $1.bounds.height }),
                   let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: image)
                    try? image.representation(using: .png, properties: [:])?.write(to: url)
                    AppLog.print("menu: \(image.size) → \(url.path)")
                }
                self?.menu.cancelTracking()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        menu.popUp(positioning: nil, at: NSPoint(x: screen.midX, y: screen.midY), in: nil)
    }
    #endif

    static func updateTitle(_ version: AppVersion) -> String {
        "TransPop \(version) is available"
    }

    static let updateChip = "Update in Settings"

    // MARK: - Private

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.image = MenuBarIcon.make()
        button.toolTip = "TransPop"
    }

    private func buildMenu() {
        menu.delegate = self
        menu.autoenablesItems = false

        grantAccessibilityItem.target = self
        grantAccessibilityItem.action = #selector(grantAccessibility)
        grantAccessibilityItem.image = Symbol.grant.image
        menu.addItem(grantAccessibilityItem)

        grantScreenRecordingItem.title = "Grant Screen Recording access…"
        grantScreenRecordingItem.target = self
        grantScreenRecordingItem.action = #selector(grantScreenRecording)
        grantScreenRecordingItem.image = Symbol.grant.image
        menu.addItem(grantScreenRecordingItem)
        menu.addItem(grantSeparator)

        noSelectionItem.isHidden = true
        menu.addItem(noSelectionItem)

        for action in Self.menuActions {
            let item = NSMenuItem(title: action.title, action: #selector(runAction(_:)), keyEquivalent: "")
            item.target = self
            item.image = Self.image(action.symbol)
            actionItems[action] = item
            menu.addItem(item)
        }

        // Apart from the one-off actions above: it keeps running until stopped.
        menu.addItem(.separator())
        liveItem.title = Self.startLiveTitle
        liveItem.target = self
        liveItem.action = #selector(toggleLive)
        menu.addItem(liveItem)

        menu.addItem(.separator())

        updateItem.target = self
        updateItem.action = #selector(openUpdate)
        updateItem.image = Symbol.update.image
        updateItem.isHidden = true
        // A chip on the right says where the item leads and makes it stand out from the actions. AppKit's
        // own menu item badge: the menu widens to fit the title and the chip, so they never overlap.
        updateItem.badge = NSMenuItemBadge(string: Self.updateChip)
        menu.addItem(updateItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = Symbol.settings.image
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Quit TransPop", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        quitItem.image = Symbol.quit.image
        menu.addItem(quitItem)

        if #available(macOS 27, *) {
            // macOS 27 hides most menu icons unless the app asks for them.
            for item in menu.items { item.preferredImageVisibility = .visible }
        }
        statusItem.menu = menu
    }

    @objc private func grantAccessibility() {
        AccessibilityPermission.requestAccess()
    }

    @objc private func grantScreenRecording() {
        ScreenRecordingPermission.requestAndOpenSystemSettings()
    }

    @objc private func runAction(_ sender: NSMenuItem) {
        guard let action = actionItems.first(where: { $0.value === sender })?.key else { return }
        onAction(action)
    }

    @objc private func toggleLive() {
        onLive()
    }

    @objc private func openSettings() {
        afterMenuCloses { $0.onSettings() }
    }

    @objc private func openUpdate() {
        afterMenuCloses { $0.onUpdate() }
    }

    /// Runs `work` once the menu has closed: menu tracking runs in its own run loop mode, so
    /// `.default` only comes back after it ends. Settings activates TransPop, which macOS may refuse
    /// while the menu is still closing (a guess, being tried; see DESIGN.md → Settings window).
    private func afterMenuCloses(_ work: @escaping @MainActor (StatusMenuController) -> Void) {
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                work(self)
            }
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
