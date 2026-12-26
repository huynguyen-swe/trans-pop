import AppKit

/// The live translation box (plan 10): white text on a solid dark background, the same in light and
/// dark mode, like video subtitles. Anchored at its top-left corner: it starts over the area, as wide
/// as it, and grows down with the text. Dragging inside moves it; dragging its left or right side
/// changes its width. Hidden while the area has no text. Hovering shows a move or width sign under
/// the pointer, or ↔ centered on the side; the real pointer changes only during a drag (see
/// `LiveAreaFrame`, `LiveDragFocus`). The window is `LiveAreaGeometry.boxMargin` larger than the box
/// on every side, transparent, so a sign on the side fits; clicks there pass through, except a thin
/// strip outside each side (`boxEdgeWidth`) that resizes, filled almost transparent like the frame's band.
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

    /// Called with the pointer's screen position as it moves over the box or leaves it.
    var onPointerMoved: ((CGPoint) -> Void)? {
        get { view.onPointerMoved }
        set { view.onPointerMoved = newValue }
    }

    /// Called with where the box is on screen when that may have changed, nil once it is hidden.
    var onFrameChanged: ((CGRect?) -> Void)?

    /// Shows `content` at `fontSize` (clamped to the limits), below the frame window when they overlap.
    func show(_ content: LiveBoxContent, fontSize: CGFloat, below frameWindow: Int) {
        view.content = content
        view.fontSize = min(max(fontSize, Self.minimumFontSize), Self.maximumFontSize)
        layout()
        if !panel.isVisible { panel.orderFrontRegardless() }
        panel.order(.below, relativeTo: frameWindow)
        reportFrame()
    }

    func hide() {
        view.content = LiveBoxContent()
        panel.orderOut(nil)
        onFrameChanged?(nil)
    }

    /// The box without its window's transparent margin, in screen coordinates.
    private(set) var frameOnScreen: CGRect {
        get { panel.frame.insetBy(dx: LiveAreaGeometry.boxMargin, dy: LiveAreaGeometry.boxMargin) }
        set { panel.setFrame(newValue.insetBy(dx: -LiveAreaGeometry.boxMargin, dy: -LiveAreaGeometry.boxMargin), display: true) }
    }

    private func reportFrame() {
        onFrameChanged?(frameOnScreen)
    }

    /// Puts the box right below `window` again (above the dark fill, which may have been ordered there).
    func order(below window: Int) {
        guard panel.isVisible else { return }
        panel.order(.below, relativeTo: window)
    }

    func close() {
        panel.orderOut(nil)
        panel.close()
    }

    /// The text's lines when it is wrapped to `width` (none for an empty text).
    static func lines(of text: NSAttributedString, width: CGFloat) -> [NSAttributedString] {
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        var lines: [NSAttributedString] = [], start = 0
        while start < text.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, start, max(1, width)))
            let range = NSRange(location: start, length: count)
            // A space at the end of a line isn't drawn, and could make it wrap again.
            let trimmed = (text.string as NSString).substring(with: range).reversed().prefix { $0.isWhitespace }.count
            lines.append(text.attributedSubstring(from: NSRange(location: start, length: count - trimmed)))
            start += count
        }
        return lines
    }

    #if DEBUG
    /// The lines of rolling text in view after laying `content` out, without showing the box.
    func visibleLines(of content: LiveBoxContent, fontSize: CGFloat) -> [String] {
        view.content = content
        view.fontSize = fontSize
        layout()
        return view.rollingLines.map(\.string)
    }

    /// The box as an image, without showing it (for `--selftest-live-box`).
    func snapshot(of content: LiveBoxContent, fontSize: CGFloat) -> NSBitmapImageRep? {
        view.content = content
        view.fontSize = fontSize
        layout()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: image)
        return image
    }
    #endif

    fileprivate func layout() {
        let screen = (NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main)?.frame ?? .infinite
        let height = view.layOut(forWidth: width - Self.padding.width * 2) + Self.padding.height * 2
        frameOnScreen = LiveAreaGeometry.boxFrame(anchor: anchor, width: width, height: height.rounded(.up), screen: screen)
    }

    fileprivate func move(to newAnchor: CGPoint) {
        anchor = newAnchor
        layout()
        reportFrame()
    }

    fileprivate func resize(anchor newAnchor: CGPoint, width newWidth: CGFloat) {
        anchor = newAnchor
        width = newWidth
        layout()
        reportFrame()
    }

    fileprivate var placement: (anchor: CGPoint, width: CGFloat) { (anchor, width) }

    /// The narrowest box that still fits the text's longest word on a line.
    fileprivate var minimumWidth: CGFloat { view.longestWordWidth + Self.padding.width * 2 }
}

private final class BoxView: NSView {
    weak var box: LiveTranslationBox?
    var onPointerMoved: ((CGPoint) -> Void)?
    var content = LiveBoxContent() {
        didSet {
            if !content.isRolling { scroll = LiveBoxScroll() }
            needsDisplay = true
        }
    }
    private var scroll = LiveBoxScroll()
    var fontSize = LiveTranslationBox.minimumFontSize { didSet { needsDisplay = true } }

    private var drag: (zone: LiveAreaGeometry.BoxZone, start: CGPoint, anchor: CGPoint, width: CGFloat)?
    /// The part under the pointer while hovering, and where the pointer is (screen coordinates).
    private var hover: (zone: LiveAreaGeometry.BoxZone, point: CGPoint)?
    private var focus: NSRunningApplication?

    override var isFlipped: Bool { true }

    /// The box itself in this view: the window has a transparent margin around it.
    private var boxRect: CGRect {
        bounds.insetBy(dx: LiveAreaGeometry.boxMargin, dy: LiveAreaGeometry.boxMargin)
    }

    /// The box in screen coordinates.
    private var boxOnScreen: CGRect? {
        window.map { $0.frame.insetBy(dx: LiveAreaGeometry.boxMargin, dy: LiveAreaGeometry.boxMargin) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static let gray = NSColor(white: 1, alpha: 0.6)

    private func attributes(weight: NSFont.Weight = .medium, color: NSColor = .white) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        // Rolling text grows at its end: centered, every new word would move the whole line.
        paragraph.alignment = content.isRolling ? .left : .center
        // Rolling text is wrapped by `LiveTranslationBox.lines` already.
        paragraph.lineBreakMode = content.isRolling ? .byClipping : .byWordWrapping
        return [
            .font: NSFont.systemFont(ofSize: fontSize, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ]
    }

    private func originalText(_ entry: LiveBoxContent.Entry) -> NSAttributedString {
        NSAttributedString(string: entry.original ?? "", attributes: attributes(weight: .regular, color: Self.gray))
    }

    private func translatedText(_ entry: LiveBoxContent.Entry) -> NSAttributedString {
        NSAttributedString(string: entry.text, attributes: attributes(color: entry.isSecondary ? Self.gray : .white))
    }

    /// An ordinary subtitle: the original (if shown) in gray, then the translation, or a status in gray.
    private var text: NSAttributedString {
        let text = NSMutableAttributedString()
        guard let entry = content.entries.first else { return text }
        if entry.original != nil {
            text.append(originalText(entry))
            text.append(NSAttributedString(string: "\n", attributes: attributes(weight: .regular)))
        }
        text.append(translatedText(entry))
        return text
    }

    private static let drawingOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    /// The lines of rolling text in view, set by `layOut`.
    private(set) var rollingLines: [NSAttributedString] = []

    private var lineHeight: CGFloat {
        NSAttributedString(string: " ", attributes: attributes())
            .boundingRect(with: NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude), options: Self.drawingOptions)
            .height
    }

    /// Lays the content out for that width and returns its height.
    func layOut(forWidth width: CGFloat) -> CGFloat {
        guard content.isRolling else {
            return text.boundingRect(with: NSSize(width: max(1, width), height: .greatestFiniteMagnitude), options: Self.drawingOptions).height
        }
        var lines: [(position: LiveBoxScroll.Line, text: NSAttributedString)] = []
        for entry in content.entries {
            let wrapped = LiveTranslationBox.lines(of: originalText(entry), width: width)
                + LiveTranslationBox.lines(of: translatedText(entry), width: width)
            lines += wrapped.enumerated().map { (.init(entry: entry.id, number: $0.offset), $0.element) }
        }
        let hasOriginals = content.entries.contains { $0.original != nil }
        let view = scroll.view(of: lines.map(\.position), limit: LiveBoxContent.lineLimit * (hasOriginals ? 2 : 1))
        rollingLines = lines[view].map(\.text)
        return CGFloat(scroll.height) * lineHeight
    }

    var longestWordWidth: CGFloat {
        content.entries.flatMap { [$0.original ?? "", $0.text] }.joined(separator: " ").split(whereSeparator: \.isWhitespace)
            .map { NSAttributedString(string: String($0), attributes: attributes()).size().width }
            .max()?.rounded(.up) ?? 0
    }

    /// The part of each side's resize strip outside the box: almost transparent, so it takes the mouse
    /// (see `LiveAreaFrame.grabColor`).
    static let grabColor = NSColor(white: 0, alpha: 0.02)

    override func draw(_ dirtyRect: NSRect) {
        let box = boxRect
        let half = LiveAreaGeometry.boxEdgeWidth / 2
        Self.grabColor.setFill()
        NSRect(x: box.minX - half, y: box.minY, width: half, height: box.height).fill()
        NSRect(x: box.maxX, y: box.minY, width: half, height: box.height).fill()
        LiveTranslationBox.background.setFill()
        NSBezierPath(roundedRect: box, xRadius: LiveTranslationBox.cornerRadius, yRadius: LiveTranslationBox.cornerRadius).fill()
        let inside = box.insetBy(dx: LiveTranslationBox.padding.width, dy: LiveTranslationBox.padding.height)
        guard content.isRolling else {
            text.draw(with: inside, options: Self.drawingOptions)
            return drawHoverHint()
        }
        let height = lineHeight
        for (index, line) in rollingLines.enumerated() {
            line.draw(with: CGRect(x: inside.minX, y: inside.minY + CGFloat(index) * height, width: inside.width, height: height),
                      options: Self.drawingOptions)
        }
        drawHoverHint()
    }

    private func drawHoverHint() {
        guard let hover, let window, let box = boxOnScreen,
              let screenCenter = LiveAreaGeometry.boxHintCenter(for: hover.zone, pointer: hover.point, box: box) else { return }
        let image = hover.zone == .inside ? LiveCursors.moveHint : LiveCursors.widthHint
        // Flipped view: y grows down from the window's top.
        let center = CGPoint(x: screenCenter.x - window.frame.minX, y: window.frame.maxY - screenCenter.y)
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
        guard drag == nil, let box = boxOnScreen else { return }
        let point = NSEvent.mouseLocation
        onPointerMoved?(point)
        let zone = LiveAreaGeometry.boxZone(at: point, box: box)
        hover = zone == .none ? nil : (zone, point)
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        onPointerMoved?(NSEvent.mouseLocation)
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
        guard let box, let onScreen = boxOnScreen else { return }
        let point = NSEvent.mouseLocation
        let zone = LiveAreaGeometry.boxZone(at: point, box: onScreen)
        guard zone != .none else { return }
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
