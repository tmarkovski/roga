import AppKit
import SwiftUI

/// The size a workspace window opens at: 1,280 by 800 points, wide enough for
/// the sidebar, the refs panel and the panels between them, or as much of that
/// as the screen has. Setup's window is this size too (decision 69).
public nonisolated enum WindowSize {
    /// The size the boards draw the window at.
    public static let preferred = CGSize(width: 1280, height: 800)

    /// `preferred`, made no wider or taller than `visible`, the part of the
    /// screen outside the menu bar and the Dock.
    static func fitting(_ visible: CGSize) -> CGSize {
        CGSize(width: min(preferred.width, visible.width), height: min(preferred.height, visible.height))
    }

    /// `frame` made no wider or taller than `visible`, and moved to be inside
    /// it, or nil if it's no larger than `visible` already. A window that fits
    /// is left where it is, even partly off the screen, since someone may
    /// have put it there.
    static func fitted(_ frame: CGRect, in visible: CGRect) -> CGRect? {
        guard frame.width > visible.width || frame.height > visible.height else { return nil }
        let width = min(frame.width, visible.width)
        let height = min(frame.height, visible.height)
        return CGRect(
            x: min(max(frame.minX, visible.minX), visible.maxX - width),
            y: min(max(frame.minY, visible.minY), visible.maxY - height),
            width: width,
            height: height
        )
    }
}

/// Makes the window it's in no larger than its screen when the window first
/// shows. macOS keeps a new window's height on the screen but not its width,
/// so on a screen under 1,280 points wide the window would open with both
/// sides off it, and a window put back from a larger screen could too.
/// SwiftUI's `defaultWindowPlacement` would do this for a new window, but
/// macOS 15 doesn't ask it for the window Roga opens at launch.
struct WindowFitsScreen: NSViewRepresentable {
    func makeNSView(context: Context) -> FittingView {
        FittingView()
    }

    func updateNSView(_ view: FittingView, context: Context) {}

    final class FittingView: NSView {
        private weak var fitted: NSWindow?

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window !== fitted else { return }
            fitted = window
            // After this turn of the run loop, when macOS has put back the
            // frame the window had when Roga last quit.
            DispatchQueue.main.async { [weak self] in self?.fit() }
        }

        private func fit() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let visible = (window.screen ?? NSScreen.main)?.visibleFrame,
                  let frame = WindowSize.fitted(window.frame, in: visible) else { return }
            window.setFrame(frame, display: true)
        }
    }
}
