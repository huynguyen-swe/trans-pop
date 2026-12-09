import AppKit
import Carbon.HIToolbox

/// What a grab attempt found, and how.
struct GrabResult {
    enum Method: String {
        case accessibility
        case menuCopy = "menu Copy"
        case menuCopyDisabled = "menu Copy disabled"
        case keyCopy = "simulated ⌘C"
        case skipped
    }

    /// The selected text, or nil when nothing is selected.
    var text: String?
    var method: Method
    var appName: String
    /// Where the selection is on screen, in AppKit screen coordinates, when the app reports it.
    var selectionBounds: CGRect? = nil
    /// Where the selection was, for putting a result back in its place (Replace).
    var target: SelectionTarget? = nil
    /// The copy was marked concealed by the app (see `CopiedText.isConcealed`).
    var isConcealed = false
}

protocol TextGrabber {
    func grab() async throws -> GrabResult
    /// Whether text is selected, without touching the clipboard (see `SelectionPeek`).
    func peek() -> SelectionPeek
}

enum TextGrabError: LocalizedError {
    case accessibilityNotGranted
    case secureInputActive

    var errorDescription: String? {
        switch self {
        case .accessibilityNotGranted:
            "TransPop needs \(AccessibilityPermission.accessPhrase())."
        case .secureInputActive:
            "Can't read text while a password field is active."
        }
    }
}

/// Tries, in order: Accessibility → the app's Copy menu item → a synthesized ⌘C.
final class SelectedTextGrabber: TextGrabber {
    private let axReader = AXSelectionReader()
    private let menuCopy = EditMenuAction.copy
    private let keyCopy = KeyCopyAction()
    private let pasteboardGuard = PasteboardGuard()
    private let log = AppLog(category: "textgrab")

    private static let safariBundleID = "com.apple.Safari"

    func grab() async throws -> GrabResult {
        guard AccessibilityPermission.isTrusted else { throw TextGrabError.accessibilityNotGranted }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return GrabResult(text: nil, method: .skipped, appName: "TransPop")
        }
        let appName = app.localizedName ?? app.bundleIdentifier ?? "unknown app"

        let appElement = Self.accessibleAppElement(pid: app.processIdentifier)
        appElement.setMessagingTimeout(0.5)

        let focused = axReader.focusedElement(in: appElement)
        let text = focused.flatMap { axReader.selectedText(of: $0) }
        // Bounds are useful even when the text itself has to come from a copy.
        var bounds = selectionBounds(of: focused)
        let target = SelectionTarget(appElement: appElement, focused: focused)

        if let text {
            log.info("Got selection via Accessibility")
            return GrabResult(text: text, method: .accessibility, appName: appName, selectionBounds: bounds, target: target)
        }

        let timeout: Duration = app.bundleIdentifier == Self.safariBundleID ? .milliseconds(400) : .milliseconds(200)
        let lookup = menuCopy.lookup(in: appElement)
        #if DEBUG
        Self.logDiagnostics(appName: appName, appElement: appElement, focused: focused, lookup: lookup)
        #endif

        switch lookup {
        case .found(let item):
            let copied = await pasteboardGuard.copiedText(timeout: timeout) {
                try menuCopy.press(item)
            }
            log.info("Menu Copy returned \(copied == nil ? "nothing" : "text")")
            if bounds == nil { bounds = selectionBounds(of: axReader.focusedElement(in: appElement)) }
            return GrabResult(text: copied?.text, method: .menuCopy, appName: appName, selectionBounds: bounds,
                              target: target, isConcealed: copied?.isConcealed == true)
        case .disabled:
            log.info("Copy menu item is disabled: no selection")
            return GrabResult(text: nil, method: .menuCopyDisabled, appName: appName)
        case .notFound:
            guard !IsSecureEventInputEnabled() else { throw TextGrabError.secureInputActive }
            await keyCopy.waitForModifierRelease()
            let copied = await pasteboardGuard.copiedText(timeout: timeout) {
                keyCopy.postCommandC()
            }
            log.info("Simulated ⌘C returned \(copied == nil ? "nothing" : "text")")
            if bounds == nil { bounds = selectionBounds(of: axReader.focusedElement(in: appElement)) }
            return GrabResult(text: copied?.text, method: .keyCopy, appName: appName, selectionBounds: bounds,
                              target: target, isConcealed: copied?.isConcealed == true)
        }
    }

    /// The longest the menu bar menu waits for `peek()`; past it the items stay enabled (unknown).
    static let peekLimit: Duration = .milliseconds(150)
    /// How long one Accessibility call of the check may block (each element gets it, see `AXCallGate`).
    nonisolated static let peekCallTimeout: Float = 0.15

    /// Accessibility first, then the state of the app's Copy item; never presses Copy or sends ⌘C.
    /// Takes `peekLimit` at most, whatever the app does.
    func peek() -> SelectionPeek {
        guard AccessibilityPermission.isTrusted else { return .accessibilityNeeded }
        guard let app = NSWorkspace.shared.frontmostApplication else { return .unknown }
        // TransPop itself in front (its Settings window): there is no selection to work on.
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return .nothingSelected }
        return Self.peek(pid: app.processIdentifier, within: Self.peekLimit)
    }

    /// Runs `check` on a background thread and waits for it `limit` at most, so a busy or hung app
    /// can't hold the menu up longer (its calls one after another could add up past any per-call
    /// timeout). Past the limit the check is cancelled: it makes no further call, so it ends with
    /// the call it is waiting for, `peekCallTimeout` at most (that call can't be interrupted).
    nonisolated static func peek(pid: pid_t, within limit: Duration,
                                 check: @escaping @Sendable (pid_t, AXCallGate) -> SelectionPeek = checkSelection) -> SelectionPeek {
        let answer = PeekAnswer()
        let gate = AXCallGate(callTimeout: peekCallTimeout)
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInteractive).async {
            answer.set(check(pid, gate))
            done.signal()
        }
        let milliseconds = Int((limit / .milliseconds(1)).rounded(.up))
        guard done.wait(timeout: .now() + .milliseconds(milliseconds)) == .success else {
            gate.cancel()
            return .unknown
        }
        return answer.value ?? .unknown
    }

    /// The check itself (any thread): text from Accessibility, else the Copy item's state.
    nonisolated static func checkSelection(pid: pid_t, gate: AXCallGate) -> SelectionPeek {
        let reader = AXSelectionReader()
        let appElement = accessibleAppElement(pid: pid, gate: gate)
        if let focused = reader.focusedElement(in: appElement, gate: gate),
           let text = reader.selectedText(of: focused, gate: gate) {
            return SelectionPeek.decide(selectedText: text, copyItem: .missing)
        }
        let copyItem: SelectionPeek.CopyItem = switch EditMenuAction.copy.lookup(in: appElement, gate: gate) {
        case .found: .enabled
        case .disabled: .disabled
        case .notFound: .missing
        }
        return SelectionPeek.decide(selectedText: nil, copyItem: copyItem)
    }

    /// The app's Accessibility element. For some apps `NSRunningApplication` reports no pid
    /// (Safari on macOS 27 gives -1), so the element built from it is invalid
    /// (`kAXErrorInvalidUIElement`); the system-wide focused application works then.
    /// - Parameter gate: For a background check (see `AXCallGate`). The system-wide element isn't
    ///   given its timeout: on that element it would change the timeout of every call TransPop makes.
    nonisolated private static func accessibleAppElement(pid: pid_t, gate: AXCallGate? = nil) -> AXUIElement {
        let byPID = AXUIElement.application(pid: pid)
        if pid > 0, gate.admit(byPID), (try? byPID.rawValue(of: kAXRoleAttribute)) != nil {
            return byPID
        }
        guard gate?.isCancelled != true else { return byPID }
        let systemWide = AXUIElementCreateSystemWide()
        systemWide.setMessagingTimeout(0.5)
        if let focusedApp = try? systemWide.element(kAXFocusedApplicationAttribute) {
            var focusedPID: pid_t = 0
            AXUIElementGetPid(focusedApp, &focusedPID)
            #if DEBUG
            print("[grab] app element by pid failed; system-wide focused app pid \(focusedPID) (frontmost \(pid))")
            #endif
            return focusedApp
        }
        return byPID
    }

    #if DEBUG
    /// Why Accessibility didn't give the text, and what the menu lookup found (debug builds only).
    private static func logDiagnostics(appName: String, appElement: AXUIElement, focused: AXUIElement?, lookup: EditMenuAction.Lookup) {
        func describe(_ attribute: String, of element: AXUIElement) -> String {
            do {
                guard let value = try element.rawValue(of: attribute) else { return "no value" }
                if let string = value as? String { return "\"\(string.prefix(40))\" (\(string.count) chars)" }
                return String(describing: CFCopyTypeIDDescription(CFGetTypeID(value)) ?? "?" as CFString)
            } catch {
                return "\(error)"
            }
        }
        var lines = ["[grab] \(appName): Accessibility gave no text"]
        if let focused {
            lines.append("  focused role: \(describe(kAXRoleAttribute, of: focused)), subrole: \(describe(kAXSubroleAttribute, of: focused))")
            lines.append("  AXSelectedText: \(describe(kAXSelectedTextAttribute, of: focused))")
            lines.append("  AXSelectedTextMarkerRange: \(describe("AXSelectedTextMarkerRange", of: focused))")
        } else {
            lines.append("  focused element: \(describe(kAXFocusedUIElementAttribute, of: appElement))")
        }
        let menuBar = (try? appElement.element(kAXMenuBarAttribute)) ?? nil
        let topMenus = menuBar.flatMap { try? $0.elements(kAXChildrenAttribute) }?.count ?? 0
        let lookupText: String = switch lookup {
        case .found: "found, enabled"
        case .disabled: "found, disabled"
        case .notFound: "not found"
        }
        lines.append("  menu bar: \(topMenus) top-level menus · Copy item \(lookupText)")
        print(lines.joined(separator: "\n"))
        fflush(stdout)
    }
    #endif

    private func selectionBounds(of focused: AXUIElement?) -> CGRect? {
        focused.flatMap(axReader.selectionBounds(of:)).flatMap(Self.appKitRect(fromAXRect:))
    }

    /// Converts an Accessibility rect (top-left origin of the primary display) to AppKit screen
    /// coordinates, and drops rects that are not on any screen (some apps report placeholders).
    private static func appKitRect(fromAXRect rect: CGRect) -> CGRect? {
        guard let primary = NSScreen.screens.first else { return nil }
        let converted = PopupPlacement.appKitRect(fromAXRect: rect, primaryScreenHeight: primary.frame.height)
        let onScreen = NSScreen.screens.contains { $0.frame.intersects(converted) }
        return onScreen ? converted : nil
    }
}

/// The answer of a background check, read by the thread that waits for it.
private nonisolated final class PeekAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: SelectionPeek?

    func set(_ value: SelectionPeek) { lock.withLock { stored = value } }
    var value: SelectionPeek? { lock.withLock { stored } }
}
