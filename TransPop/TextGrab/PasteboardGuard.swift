import AppKit

/// Text read from the clipboard after a copy.
struct CopiedText: Equatable {
    var text: String
    /// The copying app marked it `org.nspasteboard.ConcealedType` (password managers do), so it is
    /// a password or similar whatever it looks like (plan 6).
    var isConcealed = false
}

/// Runs a copy action and reads the copied text, then puts the user's clipboard back when it is safe to do so.
final class PasteboardGuard {
    /// Marker that tells clipboard managers to ignore this write.
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    /// Marker password managers put on copied passwords, so clipboard managers don't keep them.
    static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private let pasteboard: NSPasteboard
    private let pollInterval: Duration

    init(pasteboard: NSPasteboard = .general, pollInterval: Duration = .milliseconds(5)) {
        self.pasteboard = pasteboard
        self.pollInterval = pollInterval
    }

    /// - Parameters:
    ///   - timeout: How long to wait for the clipboard to change after `action`.
    ///   - action: Triggers the copy in the other app (menu press or ⌘C).
    /// - Returns: The copied text, or nil when nothing new was copied.
    func copiedText(timeout: Duration, action: () throws -> Void) async -> CopiedText? {
        let backup = snapshot()
        // Baseline taken right before the action, so earlier writes by others are not mistaken for our result.
        let baseline = pasteboard.changeCount
        var acceptedChangeCount: Int?
        var result: CopiedText?

        do {
            try action()
        } catch {
            return nil
        }

        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if pasteboard.changeCount != baseline,
               let text = pasteboard.string(forType: .string), !text.isEmpty {
                result = CopiedText(text: text, isConcealed: pasteboard.types?.contains(Self.concealedType) == true)
                acceptedChangeCount = pasteboard.changeCount
                break
            }
            try? await Task.sleep(for: pollInterval)
        }

        if shouldRestore(baseline: baseline, acceptedChangeCount: acceptedChangeCount) {
            restore(backup)
        }
        return result
    }

    /// Puts `text` on the clipboard (marked transient for clipboard managers), runs `action` (the
    /// app's Paste), waits `settle` for the app to read it, then puts the user's clipboard back,
    /// unless something else was written in the meantime.
    /// - Returns: false when `action` failed (the clipboard is restored at once).
    func paste(_ text: String, settle: Duration = .milliseconds(300), action: () throws -> Void) async -> Bool {
        let backup = snapshot()
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: Self.transientType)
        pasteboard.writeObjects([item])
        let written = pasteboard.changeCount
        do {
            try action()
        } catch {
            restore(backup)
            return false
        }
        try? await Task.sleep(for: settle)
        if pasteboard.changeCount == written {
            restore(backup)
        }
        return true
    }

    /// Restore only when it cannot overwrite something another app wrote in the meantime.
    private func shouldRestore(baseline: Int, acceptedChangeCount: Int?) -> Bool {
        let current = pasteboard.changeCount
        // Our copy is still the latest write.
        if let acceptedChangeCount, current == acceptedChangeCount {
            return true
        }
        // The app copied an empty selection and wiped the clipboard.
        if current != baseline, isEffectivelyEmpty {
            return true
        }
        // Unchanged, or another app wrote something meaningful (e.g. a screenshot tool): leave it.
        return false
    }

    private var isEffectivelyEmpty: Bool {
        guard let items = pasteboard.pasteboardItems, !items.isEmpty else { return true }
        let types = Set(items.flatMap(\.types))
        if types.isEmpty { return true }
        if types == [.string] {
            return (pasteboard.string(forType: .string) ?? "").isEmpty
        }
        return false
    }

    // MARK: - Snapshot

    /// One clipboard item's data by type. When an item has both PNG and TIFF (typical for
    /// screenshots and copied images), only the PNG is copied: the TIFF is uncompressed and can be
    /// tens of MB (≈56 MB for a 5K screenshot), and it is regenerated from the PNG on demand.
    private struct SnapshotItem {
        var data: [NSPasteboard.PasteboardType: Data]
        var tiffFromPNG: Bool
    }

    private typealias Snapshot = [SnapshotItem]

    /// Keeps the TIFF providers of the last restore alive while the clipboard may still ask them.
    private var tiffProviders: [PNGToTIFFProvider] = []

    private func snapshot() -> Snapshot {
        autoreleasepool {
            (pasteboard.pasteboardItems ?? []).map { item in
                let types = item.types
                let tiffFromPNG = types.contains(.tiff) && types.contains(.png)
                var data: [NSPasteboard.PasteboardType: Data] = [:]
                for type in types where !(tiffFromPNG && type == .tiff) {
                    if let value = item.data(forType: type) {
                        data[type] = value
                    }
                }
                return SnapshotItem(data: data, tiffFromPNG: tiffFromPNG)
            }
        }
    }

    private func restore(_ snapshot: Snapshot) {
        pasteboard.clearContents()
        tiffProviders.removeAll()
        let items: [NSPasteboardItem] = snapshot.compactMap { entry in
            guard !entry.data.isEmpty else { return nil }
            let item = NSPasteboardItem()
            for (type, data) in entry.data {
                item.setData(data, forType: type)
            }
            if entry.tiffFromPNG, let png = entry.data[.png] {
                let provider = PNGToTIFFProvider(png: png)
                item.setDataProvider(provider, forTypes: [.tiff])
                tiffProviders.append(provider)
            }
            item.setData(Data(), forType: Self.transientType)
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }
}

/// Produces TIFF from PNG only when an app actually asks for TIFF.
private nonisolated final class PNGToTIFFProvider: NSObject, NSPasteboardItemDataProvider {
    private let png: Data

    init(png: Data) {
        self.png = png
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .tiff, let tiff = NSBitmapImageRep(data: png)?.tiffRepresentation else { return }
        item.setData(tiff, forType: .tiff)
    }
}
