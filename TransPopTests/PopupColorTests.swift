import AppKit
import Testing
@testable import TransPop

struct PopupColorTests {
    /// On the material a text view inherits a vibrant appearance, and gray text gets unreadable over windows
    /// of the opposite shade: it must have the popup's plain one from the start and after a change.
    @Test func textKeepsThePlainAppearance() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        let content = PopupContentView()
        window.contentView = content
        #expect(content.textView.effectiveAppearance.name == .aqua)

        window.appearance = NSAppearance(named: .darkAqua)
        #expect(content.textView.effectiveAppearance.name == .darkAqua)
    }
}
