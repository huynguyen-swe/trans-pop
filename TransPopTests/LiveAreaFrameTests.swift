import AppKit
import Testing
@testable import TransPop

@MainActor
struct LiveAreaFrameTests {
    private let area = CGRect(x: 100, y: 100, width: 400, height: 100)

    /// How opaque the frame is at a point of the screen.
    private func alpha(at point: CGPoint, covered: CGRect?) throws -> CGFloat {
        let frame = LiveAreaFrame(area: area)
        frame.coveredRect = covered
        let (image, rect) = try #require(frame.snapshot())
        let scale = CGFloat(image.pixelsWide) / rect.width
        let color = image.colorAt(x: Int((point.x - rect.minX) * scale), y: Int((rect.maxY - point.y) * scale))
        return try #require(color).alphaComponent
    }

    // The bottom of the outline is the 2 pt below y 100.
    private let onTheLine = CGPoint(x: 300, y: 99)

    @Test func theOutlineIsNotDrawnOverTheTranslation() throws {
        #expect(try alpha(at: onTheLine, covered: nil) > 0.5)
        #expect(try alpha(at: onTheLine, covered: CGRect(x: 100, y: 60, width: 400, height: 140)) < 0.1)
        // Only that part is left out.
        #expect(try alpha(at: onTheLine, covered: CGRect(x: 100, y: 60, width: 100, height: 140)) > 0.5)
    }

    @Test func theCoveredOutlineStillTakesTheMouse() throws {
        // The window server passes clicks through fully transparent pixels only.
        #expect(try alpha(at: onTheLine, covered: CGRect(x: 100, y: 60, width: 400, height: 140)) > 0)
    }

    @Test func theStopButtonIsAlwaysDrawn() throws {
        let button = LiveAreaGeometry.stopButtonRect(for: area)
        #expect(try alpha(at: CGPoint(x: button.midX, y: button.midY), covered: button.insetBy(dx: -20, dy: -20)) > 0.5)
    }
}

@MainActor
struct LiveAreaFillTests {
    @Test func theFillClearsForThePointerAndComesBackAsItWas() {
        let fill = LiveAreaFill(area: CGRect(x: 100, y: 100, width: 400, height: 100), opacity: 0.75)
        #expect(fill.panel.alphaValue == 0.75)
        fill.reveal(true)
        #expect(fill.panel.alphaValue == 0)
        fill.opacity = 0.5 // changed meanwhile: it stays clear
        #expect(fill.panel.alphaValue == 0)
        fill.reveal(false)
        #expect(fill.panel.alphaValue == 0.5)
        #expect(!fill.panel.ignoresMouseEvents)
    }
}
