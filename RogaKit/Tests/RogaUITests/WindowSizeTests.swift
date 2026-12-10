import CoreGraphics
import Testing
@testable import RogaUI

/// How large a new workspace window is, on screens of different sizes.
@Suite struct WindowSizeTests {
    @Test func aScreenWithRoomGetsTheWholeSize() {
        #expect(WindowSize.fitting(CGSize(width: 1512, height: 944)) == CGSize(width: 1280, height: 800))
        #expect(WindowSize.fitting(CGSize(width: 1280, height: 800)) == CGSize(width: 1280, height: 800))
    }

    @Test func aSmallerScreenGetsAsMuchAsItHas() {
        // A 1,024 by 768 screen, less the menu bar.
        #expect(WindowSize.fitting(CGSize(width: 1024, height: 743)) == CGSize(width: 1024, height: 743))
        // Narrower than the window but tall enough, as with a screen turned on
        // its side.
        #expect(WindowSize.fitting(CGSize(width: 1080, height: 1895)) == CGSize(width: 1080, height: 800))
        // Wide enough but short.
        #expect(WindowSize.fitting(CGSize(width: 1440, height: 640)) == CGSize(width: 1280, height: 640))
    }

    /// The part of a 1,024 by 768 screen outside the menu bar and a Dock 57
    /// points tall, as a macOS 15 virtual machine has it.
    let small = CGRect(x: 0, y: 57, width: 1024, height: 686)

    @Test func aWindowWiderThanTheScreenIsTrimmedAndMovedOntoIt() {
        // Where macOS put a new 1,280-point window on that screen.
        let opened = CGRect(x: -128, y: 57, width: 1280, height: 686)
        #expect(WindowSize.fitted(opened, in: small) == small)
        // One put back from a larger screen, its top off this one.
        let restored = CGRect(x: 300, y: 100, width: 1500, height: 900)
        #expect(WindowSize.fitted(restored, in: small) == small)
        // Only too wide: it keeps its height and how high it is.
        let wide = CGRect(x: 40, y: 200, width: 1100, height: 400)
        #expect(WindowSize.fitted(wide, in: small) == CGRect(x: 0, y: 200, width: 1024, height: 400))
    }

    @Test func aWindowThatFitsIsLeftAlone() {
        #expect(WindowSize.fitted(CGRect(x: 100, y: 100, width: 800, height: 500), in: small) == nil)
        #expect(WindowSize.fitted(small, in: small) == nil)
        // Partly off the screen, but no larger than it, as someone may leave it.
        #expect(WindowSize.fitted(CGRect(x: 600, y: 57, width: 800, height: 600), in: small) == nil)
    }

    @Test func aScreenToTheLeftKeepsTheWindowOnIt() {
        // A second screen to the left of the main one has negative x.
        let left = CGRect(x: -1024, y: 0, width: 1024, height: 743)
        let frame = CGRect(x: -1200, y: 0, width: 1280, height: 743)
        #expect(WindowSize.fitted(frame, in: left) == left)
    }

    @Test func setupOpensAtTheSameSize() {
        #expect(SetupLayout.window == WindowSize.preferred)
    }
}
