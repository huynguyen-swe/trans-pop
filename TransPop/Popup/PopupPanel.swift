import AppKit

/// Borderless, non-activating floating panel: it can take key focus (for Esc, ⌘C and text
/// selection) without activating TransPop or pulling focus away from the app the user is in.
final class PopupPanel: NSPanel {
    /// Called when the user presses Esc.
    var onCancel: (() -> Void)?
    /// Called for ⌘C; returns true when handled.
    var onCopy: (() -> Bool)?
    /// Sees every key press before the views do (the action menu's keys); returns true when handled.
    var onKeyDown: ((NSEvent) -> Bool)?
    /// Called for ⌘R (Replace); returns true when handled.
    var onReplaceKey: (() -> Bool)?
    /// Key equivalents (keys with ⌘) the popup handles itself before the standard ones, e.g. ⌘↩.
    var onKeyEquivalent: ((NSEvent) -> Bool)?

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !event.modifierFlags.contains(.command), let onKeyDown, onKeyDown(event) {
            return
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let onKeyEquivalent, onKeyEquivalent(event) {
            return true
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "c", let onCopy, onCopy() {
            return true
        }
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "r", let onReplaceKey, onReplaceKey() {
            return true
        }
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "a" {
            return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
        }
        return super.performKeyEquivalent(with: event)
    }
}
