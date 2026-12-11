import Testing
@testable import RogaUI

/// The sidebar's own column (decision 170): what the button and the View menu
/// say, and the width it starts at, taken from what macOS's split view saved.
@Suite
struct SidebarColumnTests {
    @Test func theCommandSaysWhatAClickDoes() {
        var visibility = SidebarVisibility()
        #expect(visibility.commandTitle == "Hide Sidebar")
        visibility.toggle()
        #expect(!visibility.isShown)
        #expect(visibility.commandTitle == "Show Sidebar")
        visibility.toggle()
        #expect(visibility.isShown)
    }

    @Test func takesTheWidthTheSplitViewSaved() {
        let saved = [
            "0.000000, 0.000000, 431.500000, 1348.000000, NO, NO",
            "431.500000, 0.000000, 2128.500000, 1348.000000, NO, NO",
        ]
        #expect(SidebarWidth.splitViewWidth(saved) == 431.5)
    }

    @Test func keepsASavedWidthBetweenTheNarrowestAndTheWidest() {
        #expect(SidebarWidth.splitViewWidth(["0, 0, 144, 800, NO, NO"]) == SidebarWidth.minimum)
        #expect(SidebarWidth.splitViewWidth(["0, 0, 900, 800, NO, NO"]) == SidebarWidth.maximum)
    }

    @Test func ignoresACollapsedOrUnreadableSidebar() {
        #expect(SidebarWidth.splitViewWidth(nil) == nil)
        #expect(SidebarWidth.splitViewWidth([]) == nil)
        #expect(SidebarWidth.splitViewWidth(["0, 0, 0, 800, YES, NO"]) == nil)
        #expect(SidebarWidth.splitViewWidth(["0, 0, 312, 800, YES, NO"]) == nil)
        #expect(SidebarWidth.splitViewWidth(["0, 0, 312, 800, NO, YES"]) == nil)
        #expect(SidebarWidth.splitViewWidth(["not frames"]) == nil)
        #expect(SidebarWidth.splitViewWidth([312]) == nil)
    }
}
