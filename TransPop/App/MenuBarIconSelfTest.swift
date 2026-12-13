#if DEBUG
import AppKit

/// `--selftest-menubar-icon [--update-badge] [--live] --snapshot <png>` (debug builds
/// only): the menu bar icon on a light and a dark menu bar, at its real size (2x pixels) and enlarged,
/// tinted the way macOS tints a template image. To compare drawings; the real menu bar is the final check.
enum MenuBarIconSelfTest {
    static func writeSnapshot(updateBadge: Bool, live: Bool = false, to url: URL) {
        let icon = MenuBarIcon.make(updateBadge: updateBadge, live: live)
        let iconSize = icon.size
        let cell = NSSize(width: 44, height: 24)
        let enlarged: CGFloat = 4
        let bigCell = NSSize(width: iconSize.width * enlarged + 24, height: iconSize.height * enlarged + 16)
        let canvas = NSSize(width: cell.width + bigCell.width, height: bigCell.height * 2)
        let bars: [(background: NSColor, tint: NSColor)] = [
            (NSColor(white: 0.93, alpha: 1), .black),
            (NSColor(white: 0.16, alpha: 1), .white),
        ]
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * scale), pixelsHigh: Int(canvas.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = canvas
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (row, bar) in bars.enumerated() {
            let y = canvas.height - CGFloat(row + 1) * bigCell.height
            bar.background.setFill()
            NSRect(x: 0, y: y, width: canvas.width, height: bigCell.height).fill()
            let small = NSRect(x: (cell.width - iconSize.width) / 2, y: y + (bigCell.height - iconSize.height) / 2,
                               width: iconSize.width, height: iconSize.height)
            draw(icon, in: small, tint: bar.tint)
            let big = NSRect(x: cell.width + 12, y: y + 8,
                             width: iconSize.width * enlarged, height: iconSize.height * enlarged)
            draw(icon, in: big, tint: bar.tint)
        }
        NSGraphicsContext.restoreGraphicsState()
        do {
            try rep.representation(using: .png, properties: [:])?.write(to: url)
            AppLog.print("[selftest] wrote \(url.path)")
        } catch {
            AppLog.print("[selftest] couldn't write \(url.path): \(error.localizedDescription)")
        }
    }

    /// A template image in one color, as the menu bar draws it.
    private static func draw(_ icon: NSImage, in rect: NSRect, tint: NSColor) {
        let tinted = NSImage(size: icon.size, flipped: false) { bounds in
            icon.draw(in: bounds)
            tint.set()
            bounds.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: rect)
    }
}
#endif
