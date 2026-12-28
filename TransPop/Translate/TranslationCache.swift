import Foundation

/// Small least-recently-used cache of translations, so repeating a lookup needs no request.
/// In memory only; cleared when the app quits.
final class TranslationCache {
    struct Key: Hashable {
        var text: String
        var preferences: TranslationPreferences
        /// Whether dictionary data was asked for: live translation doesn't ask, and its entries
        /// must not answer a lookup that wants it.
        var dictionary = true
    }

    let capacity: Int
    private var entries: [Key: TranslationOutcome] = [:]
    /// Least recently used first.
    private var order: [Key] = []

    init(capacity: Int = 50) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    var count: Int { entries.count }

    func value(for key: Key) -> TranslationOutcome? {
        guard let value = entries[key] else { return nil }
        touch(key)
        return value
    }

    func insert(_ value: TranslationOutcome, for key: Key) {
        if entries[key] == nil, entries.count >= capacity, let oldest = order.first {
            entries[oldest] = nil
            order.removeFirst()
        }
        entries[key] = value
        touch(key)
    }

    func removeAll() {
        entries.removeAll()
        order.removeAll()
    }

    private func touch(_ key: Key) {
        if let index = order.firstIndex(of: key) {
            order.remove(at: index)
        }
        order.append(key)
    }
}
