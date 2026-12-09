import AppKit
import Testing
@testable import TransPop

/// Uses a private, uniquely named pasteboard so the user's clipboard is never touched.
@MainActor
struct PasteboardGuardTests {
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("TransPopTests-\(UUID().uuidString)"))

    private func makeGuard() -> PasteboardGuard {
        PasteboardGuard(pasteboard: pasteboard, pollInterval: .milliseconds(1))
    }

    private func write(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @Test func returnsCopiedTextAndRestoresOriginal() async {
        write("original")
        let text = await makeGuard().copiedText(timeout: .milliseconds(100)) {
            write("selected text")
        }
        #expect(text == CopiedText(text: "selected text"))
        #expect(pasteboard.string(forType: .string) == "original")
    }

    @Test func restoredContentIsMarkedTransient() async {
        write("original")
        _ = await makeGuard().copiedText(timeout: .milliseconds(100)) {
            write("selected text")
        }
        #expect(pasteboard.types?.contains(PasteboardGuard.transientType) == true)
    }

    @Test func keepsAllTypesOfTheOriginalItem() async {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("plain", forType: .string)
        item.setData(Data("{\\rtf1 rich}".utf8), forType: .rtf)
        pasteboard.writeObjects([item])

        _ = await makeGuard().copiedText(timeout: .milliseconds(100)) {
            write("selected text")
        }
        #expect(pasteboard.string(forType: .string) == "plain")
        #expect(pasteboard.data(forType: .rtf) == Data("{\\rtf1 rich}".utf8))
    }

    @Test func returnsNilWhenNothingIsCopied() async {
        write("original")
        let text = await makeGuard().copiedText(timeout: .milliseconds(30)) {}
        #expect(text == nil)
        #expect(pasteboard.string(forType: .string) == "original")
        #expect(pasteboard.types?.contains(PasteboardGuard.transientType) != true)
    }

    @Test func restoresWhenTheAppWipedTheClipboard() async {
        write("original")
        let text = await makeGuard().copiedText(timeout: .milliseconds(30)) {
            pasteboard.clearContents()
        }
        #expect(text == nil)
        #expect(pasteboard.string(forType: .string) == "original")
    }

    @Test func doesNotOverwriteALaterWriteByAnotherApp() async {
        write("original")
        let pasteboard = self.pasteboard
        let text = await makeGuard().copiedText(timeout: .milliseconds(30)) {
            pasteboard.clearContents()
            let image = NSPasteboardItem()
            image.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
            pasteboard.writeObjects([image])
        }
        #expect(text == nil)
        #expect(pasteboard.data(forType: .png) == Data([0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func imageClipboardKeepsPNGAndProvidesTIFFOnDemand() async throws {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        item.setData(try #require(rep.tiffRepresentation), forType: .tiff)
        pasteboard.writeObjects([item])

        let guardian = makeGuard()
        _ = await guardian.copiedText(timeout: .milliseconds(100)) {
            write("selected text")
        }
        #expect(pasteboard.data(forType: .png) == png)
        let tiff = try #require(pasteboard.data(forType: .tiff))
        #expect(NSBitmapImageRep(data: tiff)?.pixelsWide == 64)
        withExtendedLifetime(guardian) {}
    }

    @Test func emptyOriginalStaysEmpty() async {
        pasteboard.clearContents()
        let text = await makeGuard().copiedText(timeout: .milliseconds(100)) {
            write("selected text")
        }
        #expect(text == CopiedText(text: "selected text"))
        #expect(pasteboard.string(forType: .string) == nil)
    }

    @Test func copiesMarkedConcealedSaySo() async {
        write("original")
        let copied = await makeGuard().copiedText(timeout: .milliseconds(100)) {
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setString("hunter2", forType: .string)
            item.setData(Data(), forType: PasteboardGuard.concealedType)
            pasteboard.writeObjects([item])
        }
        #expect(copied == CopiedText(text: "hunter2", isConcealed: true))
        #expect(pasteboard.string(forType: .string) == "original")
    }
}
