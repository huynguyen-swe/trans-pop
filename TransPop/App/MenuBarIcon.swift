import AppKit

/// The menu bar icon: the app icon's mark in one color. A selected "A" above the popup,
/// with 文 cut out of the popup and a 1 pt gap between them. 16 pt tall, like the system's
/// menu bar icons. Drawn in code as a template image, so it is sharp at every scale and
/// macOS tints it for light, dark and highlighted menu bars.
/// See DESIGN.md → "App icon".
enum MenuBarIcon {
    /// Point size of the icon in the menu bar.
    static let size = NSSize(width: 18, height: 16)

    /// With the important update badge: 2 pt wider, for the badge's right half.
    static let sizeWithUpdateBadge = NSSize(width: 20, height: 16)

    /// Each badge sticks out 2 pt on its side: the update badge on the right, the live badge on the left.
    static func size(updateBadge: Bool, live: Bool) -> NSSize {
        NSSize(width: size.width + (updateBadge ? 2 : 0) + (live ? 2 : 0), height: size.height)
    }

    /// The drawing uses a 36 × 32 grid (2 units per point), top-left origin. With `updateBadge`, a solid
    /// circle with an up arrow cut out of it sits on the popup's top-right corner, in a round notch cut
    /// out of the popup with a thin gap around it: an important update is waiting in the menu (see
    /// `UpdateController.showsImportantBadge`).
    ///
    /// With `live`, live translation of a screen area is running (plan 10): the same kind of badge on
    /// the popup's top-left corner, with three level bars cut out of it (something running). The image
    /// is 2 pt wider on the left and the drawing moves right by as much.
    static func make(updateBadge: Bool = false, live: Bool = false) -> NSImage {
        let image = NSImage(size: size(updateBadge: updateBadge, live: live), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: size.width / 36, y: size.height / 32)
            if live { context.translateBy(x: liveShift, y: 0) }
            NSColor.black.set()

            stroke(letterA(), width: 2.0)
            popup().fill()
            var centers: [NSPoint] = []
            if updateBadge { centers.append(badgeCenter) }
            if live { centers.append(liveBadgeCenter) }
            for center in centers {
                context.setBlendMode(.clear)
                circle(at: center, radius: badgeRadius + badgeGap).fill()
                context.setBlendMode(.normal)
                circle(at: center, radius: badgeRadius).fill()
            }

            // 文 and the badges' symbols are cut out, so the menu bar shows through them.
            context.setBlendMode(.clear)
            stroke(wen(), width: 1.9)
            if updateBadge { stroke(arrow(), width: 1.8) }
            if live { stroke(levelBars(), width: 1.6) }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription(updateBadge: updateBadge, live: live)
        return image
    }

    static func accessibilityDescription(updateBadge: Bool, live: Bool) -> String {
        switch (updateBadge, live) {
        case (false, false): "TransPop"
        case (true, false): "TransPop, update available"
        case (false, true): "TransPop, live translation on"
        case (true, true): "TransPop, live translation on, update available"
        }
    }

    // MARK: - Shapes (36 × 32 grid)

    /// The live badge mirrors the update badge across the popup's middle (x 18): on its top-left corner.
    static let liveBadgeCenter = NSPoint(x: 36 - badgeCenter.x, y: badgeCenter.y)
    /// How far the drawing moves right when the live badge is on (2 pt), so the badge's left half fits.
    static let liveShift: CGFloat = 4

    private static func letterA() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 13.5, y: 11.9))
        path.line(to: NSPoint(x: 18, y: 1.2))
        path.line(to: NSPoint(x: 22.5, y: 11.9))
        path.move(to: NSPoint(x: 15.2, y: 8.2))
        path.line(to: NSPoint(x: 20.8, y: 8.2))
        return path
    }

    /// The popup's body and pointer as one outline, so no seam shows between them. The tip is
    /// 2 units (1 pt) below the A's feet (11.9, plus half the 2-unit stroke).
    private static func popup() -> NSBezierPath {
        let left: CGFloat = 5, right: CGFloat = 31, top: CGFloat = 17.3, bottom: CGFloat = 32
        let radius: CGFloat = 5, pointerTip = NSPoint(x: 18, y: 14.9), pointerHalfWidth: CGFloat = 3.6
        let path = NSBezierPath()
        path.move(to: NSPoint(x: left, y: top + radius))
        path.appendArc(from: NSPoint(x: left, y: top), to: NSPoint(x: left + radius, y: top), radius: radius)
        path.line(to: NSPoint(x: pointerTip.x - pointerHalfWidth, y: top))
        path.line(to: pointerTip)
        path.line(to: NSPoint(x: pointerTip.x + pointerHalfWidth, y: top))
        path.appendArc(from: NSPoint(x: right, y: top), to: NSPoint(x: right, y: top + radius), radius: radius)
        path.appendArc(from: NSPoint(x: right, y: bottom), to: NSPoint(x: right - radius, y: bottom), radius: radius)
        path.appendArc(from: NSPoint(x: left, y: bottom), to: NSPoint(x: left, y: bottom - radius), radius: radius)
        path.close()
        return path
    }

    /// 文, the same drawing as in `scripts/app-icon.svg` (1024 grid), scaled into the popup
    /// and centered in its body.
    private static func wen() -> NSBezierPath {
        let scale: CGFloat = 9.6 / 174
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            NSPoint(x: 18 + (x - 512) * scale, y: 24.65 + (y - 690) * scale)
        }
        let path = NSBezierPath()
        path.move(to: p(506, 603))
        path.line(to: p(522, 638))
        path.move(to: p(420, 638))
        path.line(to: p(604, 638))
        path.move(to: p(570, 638))
        path.curve(to: p(422, 776), controlPoint1: p(546, 724), controlPoint2: p(492, 756))
        path.move(to: p(456, 638))
        path.curve(to: p(604, 772), controlPoint1: p(498, 724), controlPoint2: p(548, 756))
        return path
    }

    /// Three bars of different heights, like a level meter, cut out of the live badge.
    private static func levelBars() -> NSBezierPath {
        let c = liveBadgeCenter
        let path = NSBezierPath()
        for (dx, half) in [(-2.8, 1.6), (0.0, 3.4), (2.8, 2.3)] as [(CGFloat, CGFloat)] {
            path.move(to: NSPoint(x: c.x + dx, y: c.y - half))
            path.line(to: NSPoint(x: c.x + dx, y: c.y + half))
        }
        return path
    }

    /// The badge: 7 pt across, centered on the popup's top-right corner (the popup spans 5…31 ×
    /// 17.3…32), in the space right of the A, its right side 0.5 pt inside the wider image. The notch
    /// around it (0.75 pt) leaves 文 and the A whole: about 1 pt from 文's top bar, 0.5 pt from the A's foot.
    static let badgeCenter = NSPoint(x: 32, y: 16)
    static let badgeRadius: CGFloat = 7
    /// The ring cut out of the popup around the badge.
    static let badgeGap: CGFloat = 1.5

    private static func circle(at center: NSPoint, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    /// The up arrow cut out of the badge: a shaft and a head, round caps like the A.
    private static func arrow() -> NSBezierPath {
        let x = badgeCenter.x, top = badgeCenter.y - 3.8, bottom = badgeCenter.y + 3.8, half: CGFloat = 2.8
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x, y: bottom))
        path.line(to: NSPoint(x: x, y: top))
        path.move(to: NSPoint(x: x - half, y: top + half))
        path.line(to: NSPoint(x: x, y: top))
        path.line(to: NSPoint(x: x + half, y: top + half))
        return path
    }

    private static func stroke(_ path: NSBezierPath, width: CGFloat) {
        path.lineWidth = width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
    }
}
