import AppKit

/// The live area's frame on screen (plan 10): a dark band just outside the area with a thin light
/// line inside it, so it shows on black letterbox bars too, and a round stop button outside the
/// top-right corner. Dragging a corner resizes the area, dragging an edge moves it, the button stops.
///
/// Only the band and the button take the mouse. The window is transparent elsewhere, and the window
/// server passes clicks on transparent pixels through, so pause, seek and the player's controls
/// inside the area keep working. (Setting `ignoresMouseEvents` either way would turn that off.)
///
/// macOS lets only the active app change the pointer, and TransPop stays inactive so the video's app
/// keeps the keyboard. So hovering the band highlights the part under the pointer and shows a small
/// move or resize sign next to it; the real pointer changes only during a drag (`LiveDragFocus`).
final class LiveAreaFrame {
    private let panel: LiveOverlayPanel
    private let view: FrameView

    /// The area being read.
    var area: CGRect { view.area }
    var windowNumber: Int { panel.windowNumber }
    /// Called once a move or resize ends, with the new area.
    var onAreaChanged: ((CGRect) -> Void)? {
        get { view.onAreaChanged }
        set { view.onAreaChanged = newValue }
    }
    var onStop: (() -> Void)? {
        get { view.onStop }
        set { view.onStop = newValue }
    }
    /// Called with the pointer's screen position as it moves over the frame or leaves it.
    var onPointerMoved: ((CGPoint) -> Void)? {
        get { view.onPointerMoved }
        set { view.onPointerMoved = newValue }
    }
    /// The translation box on screen, nil while it is hidden. The outline isn't drawn over it, so no
    /// line crosses the translation; it still takes the mouse there (`FrameView.coveredRect`).
    var coveredRect: CGRect? {
        get { view.coveredRect }
        set { view.coveredRect = newValue }
    }
    /// Called with the area during a move or resize, as it changes.
    var onAreaMoving: ((CGRect) -> Void)?

    init(area: CGRect) {
        view = FrameView(area: area)
        panel = LiveOverlayPanel(contentRect: LiveAreaGeometry.frameWindowRect(for: area))
        panel.contentView = view
        view.onLayoutChange = { [weak self] in
            guard let self else { return }
            self.updateWindowFrame()
            self.onAreaMoving?(self.view.area)
        }
    }

    /// Shows the frame and waits until the window server has it on screen (the capture filter
    /// only leaves TransPop's windows out once one is listed; see `LiveAreaStream.start`).
    func show() async {
        panel.orderFrontRegardless()
        await panel.waitUntilVisible()
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }

    #if DEBUG
    /// The frame as an image, without showing it, and where it goes on screen (for
    /// `--selftest-live-box --frame` and the tests).
    func snapshot() -> (image: NSBitmapImageRep, rect: CGRect)? {
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: image)
        return (image, LiveAreaGeometry.frameWindowRect(for: area))
    }
    #endif

    private func updateWindowFrame() {
        panel.setFrame(LiveAreaGeometry.frameWindowRect(for: view.area), display: true)
    }
}

/// The panel both live translation windows use: borderless, never active, above full-screen
/// videos on every Space, like the ⌥⇧D overlay.
final class LiveOverlayPanel: NSPanel {
    init(contentRect: CGRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isMovable = false
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class FrameView: NSView {
    private(set) var area: CGRect
    /// Where the translation box is, in screen coordinates. The frame's window stays above the box's:
    /// below it, a box as large as the area would keep the area from being moved or resized. So the
    /// outline leaves this part out instead, except while the pointer is on it or drags it.
    var coveredRect: CGRect? { didSet { if coveredRect != oldValue { needsDisplay = true } } }
    var onAreaChanged: ((CGRect) -> Void)?
    var onStop: (() -> Void)?
    var onLayoutChange: (() -> Void)?
    var onPointerMoved: ((CGPoint) -> Void)?

    private enum Drag {
        case resize(LiveAreaGeometry.Corner)
        case move
        case stop
    }
    private var drag: (kind: Drag, start: CGPoint, startArea: CGRect, screen: CGRect)?
    /// The part of the frame under the pointer while hovering, and where the pointer is (screen coordinates).
    private var hover: (zone: LiveAreaGeometry.FrameZone, point: CGPoint)?
    /// The app to give activation back to when a drag ends.
    private var focus: NSRunningApplication?

    init(area: CGRect) {
        self.area = area
        super.init(frame: CGRect(origin: .zero, size: LiveAreaGeometry.frameWindowRect(for: area).size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The area in this view's coordinates (the window's origin is the frame window rect's).
    private var localArea: CGRect {
        let origin = LiveAreaGeometry.frameWindowRect(for: area).origin
        return area.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    private func toLocal(_ rect: CGRect) -> CGRect {
        let origin = LiveAreaGeometry.frameWindowRect(for: area).origin
        return rect.offsetBy(dx: -origin.x, dy: -origin.y)
    }

    // MARK: Drawing

    static let bandColor = NSColor(white: 0, alpha: 0.85)
    static let lineColor = NSColor(white: 1, alpha: 0.75)
    static let markColor = NSColor(white: 1, alpha: 0.95)
    static let hoverColor = NSColor(white: 1, alpha: 0.3)
    /// The undrawn part of the band. Not fully transparent, or clicks there would pass through to the
    /// video and the band could only be grabbed on its thin outline. 2 % black can't be seen on video.
    static let grabColor = NSColor(white: 0, alpha: 0.02)

    override func draw(_ dirtyRect: NSRect) {
        let inner = localArea

        // The grab band, centered on the outline: almost transparent, but it takes the mouse.
        let band = NSBezierPath(rect: toLocal(LiveAreaGeometry.bandRect(around: area)))
        band.append(NSBezierPath(rect: toLocal(LiveAreaGeometry.bandInnerRect(around: area))).reversed)
        Self.grabColor.setFill()
        band.fill()

        NSGraphicsContext.saveGraphicsState()
        if let coveredRect, !isInUse {
            let box = NSBezierPath(rect: bounds)
            box.append(NSBezierPath(roundedRect: toLocal(coveredRect), xRadius: LiveTranslationBox.cornerRadius,
                                    yRadius: LiveTranslationBox.cornerRadius))
            box.windingRule = .evenOdd
            box.addClip()
        }

        // The outline: a dark line, and a light hairline next to the area so it shows on black bars
        // too. Over an edge it turns white: a drag there moves the area.
        let outline = LiveAreaGeometry.outlineWidth, hairline: CGFloat = 0.5
        let outlinePath = NSBezierPath(rect: inner.insetBy(dx: -outline, dy: -outline))
        outlinePath.append(NSBezierPath(rect: inner).reversed)
        (hover?.zone == .edge ? Self.markColor : Self.bandColor).setFill()
        outlinePath.fill()
        let hairlinePath = NSBezierPath(rect: inner.insetBy(dx: -hairline, dy: -hairline))
        hairlinePath.append(NSBezierPath(rect: inner).reversed)
        Self.lineColor.setFill()
        hairlinePath.fill()

        // Corner marks on the outline: where a drag resizes.
        Self.markColor.setFill()
        let mark = LiveAreaGeometry.cornerMarkLength
        let corners = inner.insetBy(dx: -outline, dy: -outline)
        for (x, y, dx, dy) in [(corners.minX, corners.maxY, 1.0, -1.0), (corners.maxX, corners.maxY, -1.0, -1.0),
                               (corners.minX, corners.minY, 1.0, 1.0), (corners.maxX, corners.minY, -1.0, 1.0)] {
            NSRect(x: dx > 0 ? x : x - mark, y: dy > 0 ? y : y - outline, width: mark, height: outline).fill()
            NSRect(x: dx > 0 ? x : x - outline, y: dy > 0 ? y : y - mark, width: outline, height: mark).fill()
        }

        NSGraphicsContext.restoreGraphicsState()

        drawStopButton(in: toLocal(LiveAreaGeometry.stopButtonRect(for: area)))
        drawHoverHint()
    }

    /// Whether the pointer is on the outline or drags it.
    private var isInUse: Bool {
        if drag != nil { return true }
        switch hover?.zone {
        case .edge, .corner: return true
        case .stopButton, .some(.none), nil: return false
        }
    }

    /// The move or resize sign on the corner, or on the edge under the pointer.
    private func drawHoverHint() {
        guard let hover, let image = LiveCursors.hint(for: hover.zone),
              let screenCenter = LiveAreaGeometry.hintCenter(for: hover.zone, pointer: hover.point, area: area) else { return }
        let origin = LiveAreaGeometry.frameWindowRect(for: area).origin
        let center = CGPoint(x: screenCenter.x - origin.x, y: screenCenter.y - origin.y)
        image.draw(in: CGRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2,
                              width: image.size.width, height: image.size.height))
    }

    private func drawStopButton(in rect: CGRect) {
        let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        Self.bandColor.setFill()
        circle.fill()
        if hover?.zone == .stopButton {
            Self.hoverColor.setFill()
            circle.fill()
        }
        Self.lineColor.setStroke()
        circle.lineWidth = 1
        circle.stroke()
        let cross = NSBezierPath()
        let inset = rect.width * 0.32
        cross.move(to: NSPoint(x: rect.minX + inset, y: rect.minY + inset))
        cross.line(to: NSPoint(x: rect.maxX - inset, y: rect.maxY - inset))
        cross.move(to: NSPoint(x: rect.minX + inset, y: rect.maxY - inset))
        cross.line(to: NSPoint(x: rect.maxX - inset, y: rect.minY + inset))
        cross.lineWidth = 1.2
        cross.lineCapStyle = .round
        Self.markColor.setStroke()
        cross.stroke()
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        guard drag == nil else { return }
        let point = NSEvent.mouseLocation
        onPointerMoved?(point)
        let zone = LiveAreaGeometry.zone(at: point, area: area)
        let previous = hover
        hover = zone == .none ? nil : (zone, point)
        // Redraw when the part changes, or to move the sign with the pointer.
        if previous?.zone != hover?.zone || (hover.map { LiveCursors.hint(for: $0.zone) != nil } ?? false) {
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        onPointerMoved?(NSEvent.mouseLocation)
        guard hover != nil else { return }
        hover = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let point = NSEvent.mouseLocation
        let screen = (NSScreen.screens.first { $0.frame.intersects(area) } ?? NSScreen.main)?.frame ?? .infinite
        switch LiveAreaGeometry.zone(at: point, area: area) {
        case .corner(let corner): drag = (.resize(corner), point, area, screen)
        case .edge: drag = (.move, point, area, screen)
        case .stopButton: drag = (.stop, point, area, screen)
        case .none: drag = nil
        }
        guard let drag else { return }
        switch drag.kind {
        case .resize(let corner):
            focus = LiveDragFocus.begin()
            LiveCursors.resize(corner).set()
        case .move:
            focus = LiveDragFocus.begin()
            LiveCursors.move.set()
        case .stop:
            break
        }
        hover = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let point = NSEvent.mouseLocation
        let delta = CGVector(dx: point.x - drag.start.x, dy: point.y - drag.start.y)
        switch drag.kind {
        case .resize(let corner):
            area = LiveAreaGeometry.resized(drag.startArea, corner: corner, by: delta, within: drag.screen)
            LiveCursors.resize(corner).set()
        case .move:
            area = LiveAreaGeometry.moved(drag.startArea, by: delta, within: drag.screen)
            LiveCursors.move.set()
        case .stop:
            return
        }
        onLayoutChange?()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag else { return }
        self.drag = nil
        needsDisplay = true
        NSCursor.arrow.set()
        LiveDragFocus.end(focus)
        focus = nil
        switch drag.kind {
        case .stop:
            if LiveAreaGeometry.zone(at: NSEvent.mouseLocation, area: area) == .stopButton { onStop?() }
        case .resize, .move:
            if area != drag.startArea { onAreaChanged?(area) }
        }
    }
}

/// macOS lets only the active app set the pointer. TransPop stays inactive so the video's app keeps
/// the keyboard; while the frame or the box is being dragged it activates, so the pointer shows the
/// move or resize, and gives activation back when the mouse is released.
enum LiveDragFocus {
    /// Returns the app that was active, to give back to with `end`.
    static func begin() -> NSRunningApplication? {
        let front = NSWorkspace.shared.frontmostApplication
        guard front?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        NSApp.activate()
        return front
    }

    static func end(_ app: NSRunningApplication?) {
        FocusHandOff.giveBack(to: app)
    }
}

/// The pointers over the frame and the box.
enum LiveCursors {
    static func resize(_ corner: LiveAreaGeometry.Corner) -> NSCursor {
        switch corner {
        case .topLeft: .frameResize(position: .topLeft, directions: .all)
        case .topRight: .frameResize(position: .topRight, directions: .all)
        case .bottomLeft: .frameResize(position: .bottomLeft, directions: .all)
        case .bottomRight: .frameResize(position: .bottomRight, directions: .all)
        }
    }

    static let widthResize: NSCursor = .columnResize(directions: .all)

    /// The sign drawn next to the pointer while hovering a part that can be dragged: white arrows on a
    /// dark disc, visible on any video.
    static func hint(for zone: LiveAreaGeometry.FrameZone) -> NSImage? {
        switch zone {
        case .corner(.topLeft), .corner(.bottomRight): diagonalHint
        case .corner(.topRight), .corner(.bottomLeft): antidiagonalHint
        case .edge: moveHint
        case .stopButton, .none: nil
        }
    }

    static let moveHint = hint(symbol: "arrow.up.and.down.and.arrow.left.and.right")
    static let diagonalHint = hint(symbol: "arrow.up.left.and.arrow.down.right")
    static let antidiagonalHint = hint(symbol: "arrow.up.right.and.arrow.down.left")
    static let widthHint = hint(symbol: "arrow.left.and.right")

    private static func hint(symbol name: String) -> NSImage {
        let size = NSSize(width: LiveAreaGeometry.hintDiameter, height: LiveAreaGeometry.hintDiameter)
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [.white])))
        return NSImage(size: size, flipped: false) { bounds in
            NSColor(white: 0, alpha: 0.85).setFill()
            NSBezierPath(ovalIn: bounds).fill()
            NSColor(white: 1, alpha: 0.75).setStroke()
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.5, dy: 0.5))
            ring.lineWidth = 1
            ring.stroke()
            if let symbol {
                symbol.draw(in: NSRect(x: (bounds.width - symbol.size.width) / 2, y: (bounds.height - symbol.size.height) / 2,
                                       width: symbol.size.width, height: symbol.size.height))
            }
            return true
        }
    }

    /// Four arrows. AppKit has no public move pointer, so it is drawn from the SF Symbol, black with
    /// a white outline like the system's pointers.
    static let move: NSCursor = {
        let size = NSSize(width: 24, height: 24)
        guard let symbol = NSImage(systemSymbolName: "arrow.up.and.down.and.arrow.left.and.right", accessibilityDescription: "Move") else {
            return .openHand
        }
        func tinted(_ color: NSColor, weight: NSFont.Weight) -> NSImage? {
            symbol.withSymbolConfiguration(.init(pointSize: 15, weight: weight)
                .applying(.init(paletteColors: [color])))
        }
        let image = NSImage(size: size, flipped: false) { bounds in
            for (color, weight) in [(NSColor.white, NSFont.Weight.black), (NSColor.black, .semibold)] {
                guard let layer = tinted(color, weight: weight) else { continue }
                let rect = NSRect(x: (bounds.width - layer.size.width) / 2, y: (bounds.height - layer.size.height) / 2,
                                  width: layer.size.width, height: layer.size.height)
                layer.draw(in: rect)
            }
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }()
}
