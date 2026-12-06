import AppKit
import SwiftUI

extension View {
    /// Shows `content` on a card that floats under the view while
    /// `isPresented` is true, in place of SwiftUI's `popover`. Roga draws the
    /// card itself, as it draws a dropdown's list, so that it can open and
    /// close the way Roga's own things move rather than with the system
    /// popover's zoom: it fades in as it slides a few points from the view,
    /// and goes at once, as a menu does.
    ///
    /// It follows `isPresented` both ways, as `popover` does: a press
    /// elsewhere in the app, Escape, or Roga going to the background closes
    /// it and sets `isPresented` to false. A press on the view itself is left
    /// to the view, which closes it with `opensOnPress`. The content is read
    /// again each time the view updates, so it follows its arguments while
    /// it shows, and can close the card with `dismissCard`.
    ///
    /// - Parameters:
    ///   - placement: Where the card hangs from the view.
    ///   - takesKeys: Whether the card takes the keys as it opens, for one
    ///     with a field to type in, as Add Repositories has. The window under
    ///     it gets them back as it closes.
    func cardPopover<Content: View>(
        isPresented: Binding<Bool>,
        placement: CardPlacement = .below,
        takesKeys: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        background(CardPopoverAnchor(isPresented: isPresented, placement: placement, takesKeys: takesKeys, content: content))
    }
}

/// Where a card hangs from the view that opens it.
enum CardPlacement {
    /// Under the view, lined up with its leading edge, or over it when
    /// there's no room under it. It slides down as it comes in.
    case below
    /// Beside the view's trailing edge, lined up with its top, or beside its
    /// leading edge when there's no room after it, so that what's under the
    /// view stays in sight. It slides in from the view's side.
    case trailing
}

/// Closes the card a view is on, as `dismiss` closes a popover, which it can't
/// do for a card. Off a card it does nothing.
struct DismissCardAction {
    fileprivate let close: () -> Void

    func callAsFunction() {
        close()
    }
}

extension EnvironmentValues {
    /// Closes the card the view is on (`cardPopover`).
    @Entry var dismissCard = DismissCardAction(close: {})
}

/// How the card looks and moves.
enum CardPopoverMetrics {
    /// The space between the view and the card.
    static let gap: CGFloat = 4
    /// As round as a dropdown's list and the cards in the window.
    static let cornerRadius: CGFloat = 12
    /// The card's own white, and a step lighter than the window in the dark,
    /// as a dropdown's list is.
    static let fill = Palette.gray(light: 1.0, dark: 0.231)
    /// The line around the card, which only just shows against the shadow:
    /// 8% black, or 10% white in the dark.
    static let line = Palette.shade(light: 0.08, dark: 0.10)
    /// The lines between the card's sections: 10% black, or 8% white in the
    /// dark, where the window's own separator would hardly show on the card's
    /// gray.
    static let divider = Palette.shade(light: 0.10, dark: 0.08)
    /// The soft shadow under the card, wide and faint, a little lower than
    /// the card so that it's mostly under it, and a darker one close to its
    /// edge. The dark has stronger ones, since a shadow hardly shows on gray.
    static let shadow = black(light: 0.12, dark: 0.45)
    static let shadowRadius: CGFloat = 12
    static let shadowDrop: CGFloat = 6
    static let edgeShadow = black(light: 0.05, dark: 0.25)
    /// The room around the card in its window for the shadow to fade out in,
    /// more under it, where the shadow falls.
    static let shadowRoom = EdgeInsets(top: 20, leading: 26, bottom: 34, trailing: 26)
    /// How far above its place the card starts, and slides down from.
    static let travel: CGFloat = 6
    /// How long the card takes to come in.
    static let openDuration = 0.16
    /// The space kept between the card and the screen's edges.
    static let screenMargin: CGFloat = 8

    /// Black at one opacity in the light theme and another in the dark, for a
    /// shadow, which darkens in both.
    private static func black(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(white: 0, alpha: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light)
        })
    }
}

/// The view behind the one the card hangs from, which knows where that view
/// is in its window.
private struct CardPopoverAnchor<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let placement: CardPlacement
    let takesKeys: Bool
    let content: () -> Content

    func makeCoordinator() -> CardPopoverController<Content> {
        CardPopoverController()
    }

    func makeNSView(context: Context) -> NSView {
        NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        let controller = context.coordinator
        let isPresented = $isPresented
        controller.closedByItself = { isPresented.wrappedValue = false }
        controller.reducesMotion = context.environment.accessibilityReduceMotion
        controller.placement = placement
        controller.takesKeys = takesKeys
        if self.isPresented, view.window != nil {
            controller.show(content(), under: view)
        } else {
            controller.close()
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: CardPopoverController<Content>) {
        coordinator.close()
    }
}

/// The card while it shows: a window of its own over the view's, as a
/// dropdown's list is, so that it can reach past the window's edges as a
/// popover can. The card draws its own soft shadow in room the window keeps
/// around it, since the system's window shadow is tight and dark at the edge.
/// The window takes the keys only when something in it needs them, such as
/// text being selected, so the window under it keeps its focus, unless the
/// card is one to type in.
@MainActor
final class CardPopoverController<Content: View>: NSObject {
    var closedByItself: () -> Void = {}
    var reducesMotion = false
    var placement = CardPlacement.below
    var takesKeys = false
    private var panel: CardPopoverPanel?
    private var host: NSHostingView<CardPopoverCard<Content>>?
    private weak var anchor: NSView?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    func show(_ content: Content, under anchor: NSView) {
        if let host {
            // Already showing: follow the content's arguments.
            host.rootView = card(content)
            return
        }
        guard let window = anchor.window else { return }
        self.anchor = anchor
        let panel = CardPopoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The card draws its own shadow, which is softer than a window's.
        panel.hasShadow = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.appearance = window.effectiveAppearance
        // In its window before it's measured, which is when its views
        // appear, so that a field that asks for the focus as it appears has
        // a window to take it in.
        let host = CardPopoverHostingView(rootView: card(content))
        panel.contentView = host
        let frame = Self.frame(of: host.fittingSize, placement: placement, from: anchor, in: window)
        self.panel = panel
        self.host = host

        // It comes in from the view's side of it: down from above, or in
        // from the side the view is on.
        let travel = reducesMotion ? 0 : CardPopoverMetrics.travel
        let start = switch placement {
        case .below: frame.offsetBy(dx: 0, dy: travel)
        case .trailing: frame.offsetBy(dx: frame.midX > Self.box(of: anchor, in: window).midX ? -travel : travel, dy: 0)
        }
        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        window.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        if takesKeys { panel.makeKey() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = CardPopoverMetrics.openDuration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.3, 1)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
        }
        watch(window)
    }

    /// Takes the card away at once, as a menu goes, rather than with a fade.
    /// A fade is run by the main thread, which a table or a button holds
    /// until the mouse button comes up, and which the window under the card
    /// keeps busy for a moment as it gets the keys back, so the card lingered
    /// after whatever closed it.
    func close() {
        guard let panel else { return }
        stopWatching()
        self.panel = nil
        host = nil
        let hadKeys = panel.isKeyWindow
        let parent = panel.parent
        parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        // The keys go back to the window under it, if the card had them.
        if hadKeys, let parent, parent.isVisible {
            parent.makeKey()
        }
    }

    /// Closes the card and tells the view, for a close the view didn't ask for.
    private func dismiss() {
        guard panel != nil else { return }
        close()
        closedByItself()
    }

    private func card(_ content: Content) -> CardPopoverCard<Content> {
        CardPopoverCard(content: content) { [weak self] size in
            self?.resize(to: size)
        } dismiss: { [weak self] in
            self?.dismiss()
        }
    }

    /// Keeps the card's top-left corner where it is as its content grows or
    /// shrinks, as when a section arrives after the branch's next look. The
    /// size is the window's, with the room for the shadow.
    private func resize(to size: CGSize) {
        guard let panel, size != panel.frame.size, size.width > 0, size.height > 0 else { return }
        let top = panel.frame.maxY
        panel.setFrame(CGRect(x: panel.frame.minX, y: top - size.height, width: size.width, height: size.height), display: true)
    }

    /// The window for a card of this size, with the room for its shadow,
    /// where `placement` puts the card, inside the screen.
    private static func frame(of size: CGSize, placement: CardPlacement, from anchor: NSView, in window: NSWindow) -> CGRect {
        let room = CardPopoverMetrics.shadowRoom
        let card = CGSize(width: size.width - room.leading - room.trailing, height: size.height - room.top - room.bottom)
        let box = box(of: anchor, in: window)
        let gap = CardPopoverMetrics.gap
        let margin = CardPopoverMetrics.screenMargin
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? box.insetBy(dx: -2000, dy: -2000)
        var x: CGFloat
        var y: CGFloat
        switch placement {
        case .below:
            x = box.minX
            let below = box.minY - gap - card.height
            y = below >= screen.minY + margin ? below : box.maxY + gap
        case .trailing:
            let after = box.maxX + gap
            x = after + card.width <= screen.maxX - margin ? after : box.minX - gap - card.width
            y = box.maxY - card.height
        }
        x = min(max(x, screen.minX + margin), screen.maxX - margin - card.width)
        y = min(max(y, screen.minY + margin), screen.maxY - margin - card.height)
        return CGRect(x: x - room.leading, y: y - room.bottom, width: size.width, height: size.height)
    }

    /// Where the view is on the screen.
    private static func box(of anchor: NSView, in window: NSWindow) -> CGRect {
        window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
    }

    /// Where the card is on the screen, inside the room for its shadow.
    private var cardFrame: CGRect? {
        guard let panel else { return nil }
        let room = CardPopoverMetrics.shadowRoom
        let frame = panel.frame
        return CGRect(
            x: frame.minX + room.leading, y: frame.minY + room.bottom,
            width: frame.width - room.leading - room.trailing, height: frame.height - room.top - room.bottom
        )
    }

    // MARK: What closes it

    private func watch(_ window: NSWindow) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            return handle(event)
        }
        let center = NotificationCenter.default
        let dismiss: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        observers = [
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main, using: dismiss),
            center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main, using: dismiss),
            center.addObserver(forName: NSWindow.willMiniaturizeNotification, object: window, queue: .main, using: dismiss),
        ]
    }

    private func stopWatching() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let panel else { return event }
        if event.type == .keyDown {
            // Escape, as it closes a popover, unless a dropdown's list is open
            // on the card, which Escape closes first.
            guard event.keyCode == 53, panel.childWindows?.isEmpty ?? true else { return event }
            dismiss()
            return nil
        }
        // A press in a window of the card's own, such as a dropdown's list,
        // is a press on the card.
        if let window = event.window, window !== panel, Self.isWindow(window, on: panel) {
            return event
        }
        if event.window === panel {
            // The room for the shadow is the card's window too, but a press
            // there is outside the card. It closes the card and goes no
            // further, since it can't reach the window under it.
            let point = panel.convertPoint(toScreen: event.locationInWindow)
            if let cardFrame, !cardFrame.contains(point) {
                dismiss()
                return nil
            }
            return event
        }
        // A press on the view is the view's, which closes the card itself, so
        // that it doesn't close here and open again there.
        if let anchor, event.window === anchor.window,
           anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
            return event
        }
        // A press elsewhere closes the card and still does what it does, as
        // it does with a popover.
        dismiss()
        return event
    }

    /// Whether a window is one the card's window holds, or one of theirs.
    private static func isWindow(_ window: NSWindow, on panel: NSWindow) -> Bool {
        var parent = window.parent
        while let next = parent {
            if next === panel { return true }
            parent = next.parent
        }
        return false
    }
}

/// The card's window, which takes the keys only when something in it asks.
private final class CardPopoverPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The card's view, which takes a click without its window having to come
/// forward first.
private final class CardPopoverHostingView<Content: View>: NSHostingView<CardPopoverCard<Content>> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The content on a rounded card with a line around it that only just shows
/// and a soft shadow under it, as the Claude app draws its own menus, in the
/// room its window keeps for the shadow. It says how big the window needs to
/// be as the content changes.
struct CardPopoverCard<Content: View>: View {
    let content: Content
    let sized: (CGSize) -> Void
    let dismiss: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CardPopoverMetrics.cornerRadius, style: .continuous)
        content
            .environment(\.dismissCard, DismissCardAction(close: dismiss))
            .background(CardPopoverMetrics.fill)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(CardPopoverMetrics.line, lineWidth: 1)
            }
            .background {
                // Each shadow from its own copy of the card, so that the one
                // at the edge doesn't shadow the wide one as well.
                ZStack {
                    shape
                        .fill(CardPopoverMetrics.fill)
                        .shadow(color: CardPopoverMetrics.shadow, radius: CardPopoverMetrics.shadowRadius, y: CardPopoverMetrics.shadowDrop)
                    shape
                        .fill(CardPopoverMetrics.fill)
                        .shadow(color: CardPopoverMetrics.edgeShadow, radius: 1, y: 1)
                }
            }
            .accessibilityElement(children: .contain)
            .padding(CardPopoverMetrics.shadowRoom)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { sized($0) }
    }
}

/// A line between the sections of a card, which stops short of its edges as
/// the words do, so that it doesn't meet the line around the card.
struct CardDivider: View {
    /// How far in from the card's edges, which is where the sections' words
    /// start.
    var inset: CGFloat = 14

    var body: some View {
        Rectangle()
            .fill(CardPopoverMetrics.divider)
            .frame(height: 1)
            .padding(.horizontal, inset)
            .accessibilityHidden(true)
    }
}
