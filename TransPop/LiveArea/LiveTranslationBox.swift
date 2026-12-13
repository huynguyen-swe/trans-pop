import AppKit

/// The live translation box (plan 10): white text on a solid dark background, the same in light and
/// dark mode, like video subtitles. Anchored at its top-left corner: it starts over the area, as wide
/// as it, and grows down with the text. Dragging inside moves it; dragging its left or right side
/// changes its width. Hidden while the area has no text. Hovering shows a move or width sign under
/// the pointer; the real pointer changes only during a drag (see `LiveAreaFrame`, `LiveDragFocus`).
final class LiveTranslationBox {
    private let panel: LiveOverlayPanel
    private let view: BoxView
    /// Where the user put the box: its top-left corner and width. The shown frame may sit higher
    /// to stay on screen.
    private var anchor: CGPoint
    private var width: CGFloat

    /// Text sizes for the translation, in points: the original's line height within these limits.
    static let minimumFontSize = NSFont.systemFontSize
    static let maximumFontSize: CGFloat = 40
    /// Space between the text and the box's sides.
    static let padding = NSSize(width: 12, height: 6)
    static let background = NSColor(white: 0.08, alpha: 1)
    static let cornerRadius: CGFloat = 6

    init(area: CGRect) {
        (anchor, width) = LiveAreaGeometry.defaultBox(for: area)
        view = BoxView()
        panel = LiveOverlayPanel(contentRect: CGRect(x: anchor.x, y: anchor.y, width: width, height: 1))
        panel.contentView = view
        view.box = self
    }

    var isVisible: Bool { panel.isVisible }

    /// Shows `text` at `fontSize` (clamped to the limits), below the frame window when they overlap.
    /// - Parameters:
    ///   - original: Shown above the text, in gray ("Translation and original").
    ///   - secondary: Status or error text, in gray.
    func show(_ text: String, original: String? = nil, fontSize: CGFloat, secondary: Bool = false, below frameWindow: Int) {
        view.text = text
        view.original = original
        view.fontSize = min(max(fontSize, Self.minimumFontSize), Self.maximumFontSize)
        view.isSecondary = secondary
        layout()
        if !panel.isVisible { panel.orderFrontRegardless() }
        panel.order(.below, relativeTo: frameWindow)
    }

    func hide() {
        panel.orderOut(nil)
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }

    fileprivate func layout() {
        let screen = (NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main)?.frame ?? .infinite
        let height = view.textHeight(forWidth: width - Self.padding.width * 2) + Self.padding.height * 2
        panel.setFrame(LiveAreaGeometry.boxFrame(anchor: anchor, width: width, height: height.rounded(.up), screen: screen),
                       display: true)
    }

    fileprivate func move(to newAnchor: CGPoint) {
        anchor = newAnchor
        layout()
    }

    fileprivate func resize(anchor newAnchor: CGPoint, width newWidth: CGFloat) {
        anchor = newAnchor
        width = newWidth
        layout()
    }

    fileprivate var placement: (anchor: CGPoint, width: CGFloat) { (anchor, width) }

    /// The narrowest box that still fits the text's longest word on a line.
    fileprivate var minimumWidth: CGFloat { view.longestWordWidth + Self.padding.width * 2 }
}

private final class BoxView: NSView {
    weak var box: LiveTranslationBox?
    var text = "" { didSet { needsDisplay = true } }
    var original: String? { didSet { needsDisplay = true } }
    var fontSize = LiveTranslationBox.minimumFontSize { didSet { needsDisplay = true } }
    /// Status text (such as "Preparing text recognition…") in gray instead of white.
    var isSecondary = false { didSet { needsDisplay = true } }

    private var drag: (zone: LiveAreaGeometry.BoxZone, start: CGPoint, anchor: CGPoint, width: CGFloat)?
    /// The part under the pointer while hovering, and where the pointer is (screen coordinates).
    private var hover: (zone: LiveAreaGeometry.BoxZone, point: CGPoint)?
    private var focus: NSRunningApplication?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static let gray = NSColor(white: 1, alpha: 0.6)

    private func attributes(weight: NSFont.Weight = .medium, color: NSColor = .white) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        return [
            .font: NSFont.systemFont(ofSize: fontSize, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
    }

    /// The original (if shown) in gray, then the translation, or a status in gray.
    private var content: NSAttributedString {
        let content = NSMutableAttributedString()
        if let original {
            content.append(NSAttributedString(string: original + "\n", attributes: attributes(weight: .regular, color: Self.gray)))
        }
        content.append(NSAttributedString(string: text, attributes: attributes(color: isSecondary ? Self.gray : .white)))
        return content
    }

    func textHeight(forWidth width: CGFloat) -> CGFloat {
        content
            .boundingRect(with: NSSize(width: max(1, width), height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading])
            .height
    }

    var longestWordWidth: CGFloat {
        ((original ?? "") + " " + text).split(whereSeparator: \.isWhitespace)
            .map { NSAttributedString(string: String($0), attributes: attributes()).size().width }
            .max()?.rounded(.up) ?? 0
    }

    override func draw(_ dirtyRect: NSRect) {
        LiveTranslationBox.background.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: LiveTranslationBox.cornerRadius, yRadius: LiveTranslationBox.cornerRadius).fill()
        let padding = LiveTranslationBox.padding
        content
            .draw(with: bounds.insetBy(dx: padding.width, dy: padding.height), options: [.usesLineFragmentOrigin, .usesFontLeading])
        drawHoverHint()
    }

    private func drawHoverHint() {
        guard let hover, let window else { return }
        let image: NSImage
        switch hover.zone {
        case .leftEdge, .rightEdge: image = LiveCursors.widthHint
        case .inside: image = LiveCursors.moveHint
        case .none: return
        }
        // Flipped view: y grows down from the window's top.
        let pointer = CGPoint(x: hover.point.x - window.frame.minX, y: window.frame.maxY - hover.point.y)
        // Under the pointer, as on the frame, kept inside the box (it can't draw outside its window).
        let room = bounds.insetBy(dx: image.size.width / 2, dy: image.size.height / 2)
        let center = CGPoint(x: room.width >= 0 ? min(max(pointer.x, room.minX), room.maxX) : bounds.midX,
                             y: room.height >= 0 ? min(max(pointer.y, room.minY), room.maxY) : bounds.midY)
        image.draw(in: CGRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2,
                              width: image.size.width, height: image.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        guard drag == nil, let frame = window?.frame else { return }
        let point = NSEvent.mouseLocation
        let zone = LiveAreaGeometry.boxZone(at: point, box: frame)
        hover = zone == .none ? nil : (zone, point)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        guard hover != nil else { return }
        hover = nil
        needsDisplay = true
    }

    /// The pointer during a drag (TransPop is active then).
    private func cursor(for zone: LiveAreaGeometry.BoxZone) -> NSCursor {
        switch zone {
        case .leftEdge, .rightEdge: LiveCursors.widthResize
        case .inside: LiveCursors.move
        case .none: .arrow
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let box, let frame = window?.frame else { return }
        let point = NSEvent.mouseLocation
        let zone = LiveAreaGeometry.boxZone(at: point, box: frame)
        drag = (zone, point, box.placement.anchor, box.placement.width)
        focus = LiveDragFocus.begin()
        cursor(for: zone).set()
        hover = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag, let box else { return }
        let point = NSEvent.mouseLocation
        switch drag.zone {
        case .inside:
            box.move(to: CGPoint(x: drag.anchor.x + point.x - drag.start.x, y: drag.anchor.y + point.y - drag.start.y))
            cursor(for: .inside).set()
        case .leftEdge, .rightEdge:
            let resized = LiveAreaGeometry.resizedBox(anchor: drag.anchor, width: drag.width, edge: drag.zone,
                                                      by: point.x - drag.start.x, minimumWidth: box.minimumWidth)
            box.resize(anchor: resized.anchor, width: resized.width)
            LiveCursors.widthResize.set()
        case .none:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        drag = nil
        NSCursor.arrow.set()
        LiveDragFocus.end(focus)
        focus = nil
    }
}
