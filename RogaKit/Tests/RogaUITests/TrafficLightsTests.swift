import AppKit
import Testing
@testable import RogaUI

/// Roga's own traffic lights in the title row (decision 96).
struct TrafficLightsTests {
    /// The view they're in sits over the whole window. In full screen it hides
    /// them, and the sidebar's button takes their place under it, so the view
    /// mustn't take clicks of its own there or the button never gets them.
    @Test func onlyTheButtonsTakeClicks() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let lights = TrafficLights.ButtonsView()
        window.contentView?.addSubview(lights)
        lights.frame = NSRect(origin: NSPoint(x: 17, y: 20), size: lights.intrinsicContentSize)
        lights.layoutSubtreeIfNeeded()

        let buttons = lights.subviews.compactMap { $0 as? NSButton }
        try #require(buttons.count == 3)
        func middle(_ rect: NSRect) -> NSPoint {
            lights.convert(NSPoint(x: rect.midX, y: rect.midY), to: lights.superview)
        }
        for button in buttons {
            let hit = try #require(lights.hitTest(middle(button.frame)))
            #expect(hit.isDescendant(of: button))
        }
        // Between the close and minimize buttons.
        let gap = NSRect(x: buttons[0].frame.maxX, y: buttons[0].frame.minY, width: buttons[1].frame.minX - buttons[0].frame.maxX, height: buttons[0].frame.height)
        try #require(gap.width > 0)
        #expect(lights.hitTest(middle(gap)) == nil)

        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        for button in buttons {
            #expect(button.isHidden)
            #expect(lights.hitTest(middle(button.frame)) == nil)
        }
    }
}
