import SwiftUI

/// The system's secondary and tertiary label grays for the current appearance, as plain colors, for
/// gray text in the popup. SwiftUI's `.secondary` / `.tertiary` (and the system label colors
/// themselves) are drawn vibrant on the popup's material, so their shade follows the windows behind
/// it: over a dark window, secondary text came out nearly black (seen live 2026-12-09).
enum PopupGray {
    static let secondary = Color(nsColor: plain(.secondaryLabelColor))
    static let tertiary = Color(nsColor: plain(.tertiaryLabelColor))

    /// `color` resolved for each appearance into ordinary RGB, which AppKit doesn't draw vibrant.
    private static func plain(_ color: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            var resolved = color
            appearance.performAsCurrentDrawingAppearance {
                resolved = color.usingColorSpace(.sRGB) ?? color
            }
            return resolved
        }
    }
}
