import Foundation

/// Text selected in the popup, for ⌥D and ⌥E (plan 16).
nonisolated struct PopupSelection: Equatable, Sendable {
    /// Without spaces and line breaks at the ends.
    var text: String
    /// Treated as a password, whatever it looks like: the page came from a concealed copy, or the
    /// selection takes only a piece of a part that wasn't sent (a piece may not look like a key).
    var isConcealed = false
    /// Takes a whole part that wasn't sent (a secret put back after "Hide it and send").
    var hasHiddenPart = false

    /// Nil when nothing but spaces and line breaks is selected.
    init?(text: String?, isConcealed: Bool = false, hasHiddenPart: Bool = false) {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        self.text = text
        self.isConcealed = isConcealed
        self.hasHiddenPart = hasHiddenPart
    }

    /// How a selected `range` of `string` meets the parts that weren't sent: takes one whole, or
    /// cuts one. A part that can't be found (split by marked changes) counts as cut, to be safe.
    static func hiddenParts(_ parts: [String], in string: String, range: NSRange) -> (whole: Bool, cut: Bool) {
        let string = string as NSString
        var whole = false, cut = false
        for part in parts where !part.isEmpty {
            var isFound = false
            var search = NSRange(location: 0, length: string.length)
            while true {
                let found = string.range(of: part, options: [], range: search)
                guard found.location != NSNotFound else { break }
                isFound = true
                let shared = NSIntersectionRange(found, range).length
                if shared == found.length { whole = true } else if shared > 0 { cut = true }
                search = NSRange(location: NSMaxRange(found), length: string.length - NSMaxRange(found))
            }
            if !isFound { cut = true }
        }
        return (whole, cut)
    }
}
