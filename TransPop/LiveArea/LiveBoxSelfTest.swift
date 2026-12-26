#if DEBUG
import AppKit

/// `--selftest-live-box ordinary|start|rolling|full|original|error [--width N] [--frame] --snapshot <png>`:
/// draws the live translation box in that state into an image, without opening a window (plan 14).
/// `--frame` draws the area's frame with it, around an area lower than the box.
enum LiveBoxSelfTest {
    static func run(state: String, width: CGFloat, snapshot path: String) {
        guard let content = content(state) else {
            AppLog.print("unknown state \(state)")
            exit(1)
        }
        let box = LiveTranslationBox(area: CGRect(x: 100, y: 300, width: width, height: 120))
        guard let drawn = box.snapshot(of: content, fontSize: 24),
              let image = CommandLine.arguments.contains("--frame") ? withFrame(drawn, of: box, width: width) : drawn,
              let png = image.representation(using: .png, properties: [:]) else {
            AppLog.print("no image")
            exit(1)
        }
        do {
            try png.write(to: URL(fileURLWithPath: path))
            AppLog.print("\(state): \(image.size) → \(path)")
            exit(0)
        } catch {
            AppLog.print("failed: \(error)")
            exit(1)
        }
    }

    /// The box with the frame over it, as their windows are stacked, on the gray of a video.
    private static func withFrame(_ image: NSBitmapImageRep, of box: LiveTranslationBox, width: CGFloat) -> NSBitmapImageRep? {
        let area = CGRect(x: box.frameOnScreen.minX, y: box.frameOnScreen.maxY - 66, width: width, height: 66)
        let frame = LiveAreaFrame(area: area)
        frame.coveredRect = box.frameOnScreen
        let margin = LiveAreaGeometry.boxMargin
        guard let outline = frame.snapshot() else { return nil }
        let boxWindow = box.frameOnScreen.insetBy(dx: -margin, dy: -margin), all = boxWindow.union(outline.rect)
        let picture = NSImage(size: all.size, flipped: false) { bounds in
            NSColor.gray.setFill()
            bounds.fill()
            for (part, rect) in [(image, boxWindow), (outline.image, outline.rect)] {
                part.draw(in: rect.offsetBy(dx: -all.minX, dy: -all.minY), from: .zero, operation: .sourceOver,
                          fraction: 1, respectFlipped: true, hints: nil)
            }
            return true
        }
        return picture.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))
    }

    private static func content(_ state: String) -> LiveBoxContent? {
        let first = "We planted these tomatoes in the spring, and they were tiny.", second = "Now look at them."
        let firstTranslated = "Chúng tôi trồng những cây cà chua này vào mùa xuân, và lúc đó chúng còn bé xíu."
        let secondTranslated = "Giờ thì nhìn chúng xem."
        var content = LiveBoxContent()
        switch state {
        case "ordinary":
            content.show(.init(text: secondTranslated))
        case "start":
            content.set(.init(text: "Chúng tôi trồng những cây"))
        case "rolling", "original":
            let showsOriginal = state == "original"
            content.set(.init(id: 0, text: firstTranslated, original: showsOriginal ? first : nil))
            content.set(.init(id: 1, text: secondTranslated, original: showsOriginal ? second : nil))
            content.set(.init(id: 2, text: "Chúng cao hơn", original: showsOriginal ? "They are taller than me" : nil))
        case "full":
            for id in 0..<3 { content.set(.init(id: id, text: id == 1 ? secondTranslated : firstTranslated)) }
        case "error":
            content.set(.init(id: 0, text: firstTranslated))
            content.set(.init(id: 1, text: "No internet connection.", isSecondary: true))
        default:
            return nil
        }
        return content
    }
}
#endif
