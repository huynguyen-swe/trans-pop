import ApplicationServices
import Foundation

/// Errors from the Accessibility C API, wrapped for Swift.
nonisolated struct AXCallError: Error, CustomStringConvertible {
    let code: AXError
    let attribute: String

    var description: String { "AX \(attribute) failed (\(code.rawValue))" }
}

/// Thin typed wrappers over the `AXUIElement` C API.
nonisolated extension AXUIElement {
    static func application(pid: pid_t) -> AXUIElement {
        AXUIElementCreateApplication(pid)
    }

    /// Limits how long calls to this element (and its app) may block, in seconds.
    func setMessagingTimeout(_ seconds: Float) {
        AXUIElementSetMessagingTimeout(self, seconds)
    }

    func rawValue(of attribute: String) throws -> CFTypeRef? {
        var value: CFTypeRef?
        let code = AXUIElementCopyAttributeValue(self, attribute as CFString, &value)
        switch code {
        case .success:
            return value
        case .noValue:
            return nil
        default:
            throw AXCallError(code: code, attribute: attribute)
        }
    }

    func rawValue(of attribute: String, parameter: CFTypeRef) throws -> CFTypeRef? {
        var value: CFTypeRef?
        let code = AXUIElementCopyParameterizedAttributeValue(self, attribute as CFString, parameter, &value)
        switch code {
        case .success:
            return value
        case .noValue:
            return nil
        default:
            throw AXCallError(code: code, attribute: attribute)
        }
    }

    func string(_ attribute: String) throws -> String? {
        try rawValue(of: attribute) as? String
    }

    func bool(_ attribute: String) throws -> Bool? {
        try rawValue(of: attribute) as? Bool
    }

    func int(_ attribute: String) throws -> Int? {
        (try rawValue(of: attribute) as? NSNumber)?.intValue
    }

    func element(_ attribute: String) throws -> AXUIElement? {
        guard let value = try rawValue(of: attribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    func elements(_ attribute: String) throws -> [AXUIElement] {
        guard let array = try rawValue(of: attribute) as? [AnyObject] else { return [] }
        return array.compactMap { item in
            CFGetTypeID(item) == AXUIElementGetTypeID() ? (item as! AXUIElement) : nil
        }
    }

    @discardableResult
    func set(_ attribute: String, to value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(self, attribute as CFString, value)
    }

    func perform(_ action: String) throws {
        let code = AXUIElementPerformAction(self, action as CFString)
        guard code == .success else { throw AXCallError(code: code, attribute: action) }
    }
}

/// Keeps a background Accessibility check short: every call gets `callTimeout`, and once nobody
/// waits for the answer (`cancel()`) no further call is made. A call already waiting can't be
/// interrupted (the API has no cancel), so the check ends at most `callTimeout` after `cancel()`.
nonisolated final class AXCallGate: @unchecked Sendable {
    let callTimeout: Float
    private let lock = NSLock()
    private var cancelled = false

    init(callTimeout: Float) {
        self.callTimeout = callTimeout
    }

    func cancel() { lock.withLock { cancelled = true } }

    var isCancelled: Bool { lock.withLock { cancelled } }

    /// Call before each call to `element`: false once cancelled; else limits the element's calls to
    /// `callTimeout` (elements obtained from another element don't inherit its timeout). Local only:
    /// setting the timeout sends nothing to the app.
    func admit(_ element: AXUIElement) -> Bool {
        guard !isCancelled else { return false }
        element.setMessagingTimeout(callTimeout)
        return true
    }
}

nonisolated extension Optional where Wrapped == AXCallGate {
    /// No gate (the ⌥D / ⌥E grab): every call is allowed, with the element's own timeout.
    func admit(_ element: AXUIElement) -> Bool {
        self?.admit(element) ?? true
    }
}
