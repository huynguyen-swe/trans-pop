import ApplicationServices

/// Reads the selected text of the focused element through Accessibility, without touching the clipboard.
///
/// Read-only by design: it never sets `AXEnhancedUserInterface` or `AXManualAccessibility`.
/// Those switches make browsers and Electron apps build and keep updating a full accessibility
/// tree for as long as they run, which costs CPU and memory for an occasionally used tool.
/// Apps that don't expose their selection fall back to the Copy menu item and the pointer anchor.
nonisolated struct AXSelectionReader {
    private let log = AppLog(category: "textgrab")

    /// The focused UI element of the app, or nil when Accessibility can't reach it.
    /// - Parameter gate: For a background check: stops it and keeps each call short (see `AXCallGate`).
    func focusedElement(in appElement: AXUIElement, gate: AXCallGate? = nil) -> AXUIElement? {
        guard gate.admit(appElement) else { return nil }
        do {
            return try appElement.element(kAXFocusedUIElementAttribute)
        } catch {
            log.info("Focused element unavailable: \(String(describing: error))")
            return nil
        }
    }

    /// Returns the selection, or nil when the element does not expose it through Accessibility.
    func selectedText(of focused: AXUIElement, gate: AXCallGate? = nil) -> String? {
        guard gate.admit(focused) else { return nil }
        if let text = try? focused.string(kAXSelectedTextAttribute), !text.isEmpty {
            return text
        }
        // WebKit views (Safari, Mail, …) expose the selection as a text marker range.
        guard gate.admit(focused) else { return nil }
        if let range = try? focused.rawValue(of: "AXSelectedTextMarkerRange"), gate.admit(focused),
           let text = try? focused.rawValue(of: "AXStringForTextMarkerRange", parameter: range) as? String,
           !text.isEmpty {
            return text
        }
        return nil
    }

    /// On-screen bounds of the selection in Accessibility coordinates (origin at the top-left of
    /// the primary display, y grows downward), or nil when the app doesn't report them.
    func selectionBounds(of focused: AXUIElement) -> CGRect? {
        if let range = try? focused.rawValue(of: kAXSelectedTextRangeAttribute),
           let value = try? focused.rawValue(of: kAXBoundsForRangeParameterizedAttribute, parameter: range),
           let rect = Self.rect(from: value) {
            return rect
        }
        if let range = try? focused.rawValue(of: "AXSelectedTextMarkerRange"),
           let value = try? focused.rawValue(of: "AXBoundsForTextMarkerRange", parameter: range),
           let rect = Self.rect(from: value) {
            return rect
        }
        return nil
    }

    private static func rect(from value: CFTypeRef) -> CGRect? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == .cgRect else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect), rect.width > 0, rect.height > 0 else { return nil }
        return rect
    }
}
