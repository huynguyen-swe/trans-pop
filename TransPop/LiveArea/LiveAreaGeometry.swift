import CoreGraphics

/// The pure rules of live translation's two windows (plan 10): where the area frame and the
/// translation box take the mouse, how dragging moves or resizes them, their minimum sizes, and
/// keeping them on screen. All rectangles are in AppKit screen coordinates (origin bottom-left,
/// y up), so "top" is `maxY`.
nonisolated enum LiveAreaGeometry {
    // MARK: Design sizes (points)

    /// The visible outline: a dark line with a light hairline inside it, just outside the area, so it
    /// never covers the text being read.
    static let outlineWidth: CGFloat = 2
    /// Where the frame takes the mouse: a band this wide centered on the outline, so a pointer on the
    /// line, or a little either side of it, grabs it. Only the outline is drawn; the rest is filled
    /// almost transparent (`LiveAreaFrame`), because the window server passes clicks on fully
    /// transparent pixels (the inside) through to the window below.
    static let bandWidth: CGFloat = 8
    /// The corner marks along each edge (a drag on them resizes).
    static let cornerMarkLength: CGFloat = 10
    /// How far from a corner, along each edge, a drag resizes instead of moving.
    static let cornerLength: CGFloat = 18
    /// The round stop button, just outside the area's top-right corner (70 % of its first 18 pt).
    static let stopButtonDiameter: CGFloat = 12.6
    /// The space between the visible outline and the stop button.
    static let stopButtonGap: CGFloat = 2
    /// The smallest area: its corners' resize zones must not overlap.
    static let minimumAreaSize = CGSize(width: cornerLength * 2, height: cornerLength * 2)
    /// The move or resize sign shown while hovering: a disc this wide, centered on the corner or
    /// on the edge under the pointer, so the pointer looks like it presses it.
    static let hintDiameter: CGFloat = 22
    /// Around the translation box's left and right sides, centered on them, a drag changes its width.
    static let boxEdgeWidth: CGFloat = 8
    /// Transparent room around the translation box's window, so a sign centered on its side fits.
    static let boxMargin: CGFloat = hintDiameter / 2

    // MARK: Area frame

    enum Corner: CaseIterable, Sendable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    enum FrameZone: Equatable, Sendable {
        case corner(Corner)
        case edge
        case stopButton
        /// Not part of the frame: the inside of the area or outside the band.
        case none
    }

    /// The rectangle the outline's middle runs along.
    static func outlineCenterRect(around area: CGRect) -> CGRect {
        area.insetBy(dx: -outlineWidth / 2, dy: -outlineWidth / 2)
    }

    /// The outer edge of the band.
    static func bandRect(around area: CGRect) -> CGRect {
        outlineCenterRect(around: area).insetBy(dx: -bandWidth / 2, dy: -bandWidth / 2)
    }

    /// The inner edge of the band: inside it, clicks go through to the video.
    static func bandInnerRect(around area: CGRect) -> CGRect {
        outlineCenterRect(around: area).insetBy(dx: bandWidth / 2, dy: bandWidth / 2)
    }

    /// Just off the visible outline's top-right corner. It overlaps the corner's grab zone a little;
    /// the button wins there (`zone(at:area:)` checks it first).
    static func stopButtonRect(for area: CGRect) -> CGRect {
        CGRect(x: area.maxX + outlineWidth + stopButtonGap, y: area.maxY + outlineWidth + stopButtonGap,
               width: stopButtonDiameter, height: stopButtonDiameter)
    }

    /// The frame window: the band with room around it for the hover sign, and the stop button.
    /// The room is transparent while no sign shows, so it passes clicks through.
    static func frameWindowRect(for area: CGRect) -> CGRect {
        bandRect(around: area).insetBy(dx: -hintDiameter / 2, dy: -hintDiameter / 2).union(stopButtonRect(for: area))
    }

    /// Where the hover sign is centered: on the outline's corner, or on the outline where the pointer
    /// is (the nearest of the four lines).
    static func hintCenter(for zone: FrameZone, pointer: CGPoint, area: CGRect) -> CGPoint? {
        let line = outlineCenterRect(around: area)
        switch zone {
        case .corner(.topLeft): return CGPoint(x: line.minX, y: line.maxY)
        case .corner(.topRight): return CGPoint(x: line.maxX, y: line.maxY)
        case .corner(.bottomLeft): return CGPoint(x: line.minX, y: line.minY)
        case .corner(.bottomRight): return CGPoint(x: line.maxX, y: line.minY)
        case .edge:
            let x = min(max(pointer.x, line.minX), line.maxX), y = min(max(pointer.y, line.minY), line.maxY)
            let distances = [abs(pointer.y - line.maxY), abs(pointer.y - line.minY), abs(pointer.x - line.minX), abs(pointer.x - line.maxX)]
            switch distances.indices.min(by: { distances[$0] < distances[$1] })! {
            case 0: return CGPoint(x: x, y: line.maxY)
            case 1: return CGPoint(x: x, y: line.minY)
            case 2: return CGPoint(x: line.minX, y: y)
            default: return CGPoint(x: line.maxX, y: y)
            }
        case .stopButton, .none:
            return nil
        }
    }

    static func zone(at point: CGPoint, area: CGRect) -> FrameZone {
        let button = stopButtonRect(for: area)
        let radius = button.width / 2
        if hypot(point.x - button.midX, point.y - button.midY) <= radius { return .stopButton }

        let band = bandRect(around: area)
        guard band.contains(point), !bandInnerRect(around: area).contains(point) else { return .none }
        let nearLeft = point.x < band.minX + cornerLength
        let nearRight = point.x >= band.maxX - cornerLength
        let nearTop = point.y >= band.maxY - cornerLength
        let nearBottom = point.y < band.minY + cornerLength
        switch (nearLeft, nearRight, nearTop, nearBottom) {
        case (true, _, true, _): return .corner(.topLeft)
        case (_, true, true, _): return .corner(.topRight)
        case (true, _, _, true): return .corner(.bottomLeft)
        case (_, true, _, true): return .corner(.bottomRight)
        default: return .edge
        }
    }

    /// The area after dragging `corner` by `delta`: the opposite corner stays where it is, and the
    /// area keeps its minimum size and stays on `screen`.
    static func resized(_ area: CGRect, corner: Corner, by delta: CGVector, within screen: CGRect) -> CGRect {
        var minX = area.minX, maxX = area.maxX, minY = area.minY, maxY = area.maxY
        switch corner {
        case .topLeft, .bottomLeft:
            minX = min(max(screen.minX, minX + delta.dx), maxX - minimumAreaSize.width)
        case .topRight, .bottomRight:
            maxX = max(min(screen.maxX, maxX + delta.dx), minX + minimumAreaSize.width)
        }
        switch corner {
        case .topLeft, .topRight:
            maxY = max(min(screen.maxY, maxY + delta.dy), minY + minimumAreaSize.height)
        case .bottomLeft, .bottomRight:
            minY = min(max(screen.minY, minY + delta.dy), maxY - minimumAreaSize.height)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// The area after dragging an edge by `delta`, kept whole on `screen`.
    static func moved(_ area: CGRect, by delta: CGVector, within screen: CGRect) -> CGRect {
        keptOn(area.offsetBy(dx: delta.dx, dy: delta.dy), screen: screen)
    }

    /// A drawn area grown around its center to the minimum size, kept on `screen`.
    static func atLeastMinimumSize(_ area: CGRect, within screen: CGRect) -> CGRect {
        let width = max(area.width, minimumAreaSize.width), height = max(area.height, minimumAreaSize.height)
        let grown = CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
        return keptOn(grown, screen: screen)
    }

    /// Moves `rect` the least so it is whole on `screen` (when it fits).
    static func keptOn(_ rect: CGRect, screen: CGRect) -> CGRect {
        var rect = rect
        rect.origin.x = min(max(rect.minX, screen.minX), screen.maxX - rect.width)
        rect.origin.y = min(max(rect.minY, screen.minY), screen.maxY - rect.height)
        return rect
    }

    // MARK: Translation box

    enum BoxZone: Equatable, Sendable {
        case leftEdge, rightEdge, inside, none
    }

    static func boxZone(at point: CGPoint, box: CGRect) -> BoxZone {
        guard point.y >= box.minY, point.y < box.maxY else { return .none }
        let half = boxEdgeWidth / 2
        if abs(point.x - box.minX) <= half { return .leftEdge }
        if abs(point.x - box.maxX) <= half { return .rightEdge }
        return box.contains(point) ? .inside : .none
    }

    /// Where the box's hover sign is centered: on the side being hovered, or under the pointer inside.
    static func boxHintCenter(for zone: BoxZone, pointer: CGPoint, box: CGRect) -> CGPoint? {
        let y = min(max(pointer.y, box.minY), box.maxY)
        switch zone {
        case .leftEdge: return CGPoint(x: box.minX, y: y)
        case .rightEdge: return CGPoint(x: box.maxX, y: y)
        case .inside: return pointer
        case .none: return nil
        }
    }

    /// The box for a top-left `anchor`, a width and the text's height. It grows down from the anchor;
    /// when that would leave `screen`, it moves just enough to stay whole. The anchor itself is kept by
    /// the caller, so the box goes back when the text is shorter.
    static func boxFrame(anchor: CGPoint, width: CGFloat, height: CGFloat, screen: CGRect) -> CGRect {
        keptOn(CGRect(x: anchor.x, y: anchor.y - height, width: width, height: height), screen: screen)
    }

    /// The box's anchor and width after dragging one side by `dx`. The other side stays where it is,
    /// and the width doesn't go below `minimumWidth`.
    static func resizedBox(anchor: CGPoint, width: CGFloat, edge: BoxZone, by dx: CGFloat,
                           minimumWidth: CGFloat) -> (anchor: CGPoint, width: CGFloat) {
        switch edge {
        case .leftEdge:
            let right = anchor.x + width
            let newWidth = max(minimumWidth, width - dx)
            return (CGPoint(x: right - newWidth, y: anchor.y), newWidth)
        case .rightEdge:
            return (anchor, max(minimumWidth, width + dx))
        case .inside, .none:
            return (anchor, width)
        }
    }

    /// The box at the start: over the area, as wide as it.
    static func defaultBox(for area: CGRect) -> (anchor: CGPoint, width: CGFloat) {
        (CGPoint(x: area.minX, y: area.maxY), area.width)
    }
}
