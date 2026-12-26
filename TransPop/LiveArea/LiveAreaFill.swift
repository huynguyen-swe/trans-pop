import AppKit

/// The dark fill over the inside of the live area (Settings → Live translation → Darken the area), so
/// the video under the translation doesn't show. It sits below the translation box and the frame.
/// TransPop's windows are left out of capture, so the text under it is still read.
///
/// While the pointer is over the area or its frame, the fill clears and lets clicks through
/// (`reveal`), so the user can line the area up and use the video's controls.
final class LiveAreaFill {
    /// Not private for the tests.
    let panel: LiveOverlayPanel
    private let view = FillView()
    private var isRevealed = false
    /// How dark it is while the pointer is elsewhere (Settings → Transparency).
    var opacity: Double { didSet { panel.alphaValue = isRevealed ? 0 : opacity } }

    /// Called with the pointer's screen position when it moves over the fill (only while it's dark:
    /// a cleared fill passes the mouse through).
    var onPointerMoved: ((CGPoint) -> Void)? {
        get { view.onPointerMoved }
        set { view.onPointerMoved = newValue }
    }

    init(area: CGRect, opacity: Double) {
        self.opacity = opacity
        panel = LiveOverlayPanel(contentRect: area)
        panel.contentView = view
        panel.alphaValue = opacity
        // The whole fill takes the mouse while dark, so hovering it is noticed.
        panel.ignoresMouseEvents = false
    }

    func show(below window: Int) {
        panel.orderFrontRegardless()
        panel.order(.below, relativeTo: window)
    }

    func setArea(_ area: CGRect) {
        panel.setFrame(area, display: true)
    }

    /// Clears the fill and passes the mouse through (`true`), or darkens it again.
    func reveal(_ revealed: Bool) {
        isRevealed = revealed
        panel.alphaValue = revealed ? 0 : opacity
        panel.ignoresMouseEvents = revealed
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }
}

private final class FillView: NSView {
    var onPointerMoved: ((CGPoint) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onPointerMoved?(NSEvent.mouseLocation) }
    override func mouseMoved(with event: NSEvent) { onPointerMoved?(NSEvent.mouseLocation) }
    override func mouseDown(with event: NSEvent) { onPointerMoved?(NSEvent.mouseLocation) }
}
