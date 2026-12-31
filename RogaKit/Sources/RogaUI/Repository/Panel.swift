import AppKit
import HistoryUI
import IconUI
import SwiftUI
import ThemeUI

/// The colors of panels. Surfaces are plain, sections are separated by thin
/// lines, and selection is a soft gray rather than the accent color
/// (docs/main-window.md).
///
/// A color that depends on the appearance is worked out in a `@Sendable`
/// closure, here and in the other view modules. On macOS 15, SwiftUI asks for
/// colors on its drawing thread during some animations, and a closure that
/// belongs to the main actor stops the app there.
enum Palette {
    static let surface = gray(light: 1.0, dark: 0.135)
    static let separator = gray(light: 0.885, dark: 0.225)
    /// The band along the top of the window. It's the gray of the Claude app's
    /// strip of tabs in the light theme, close to the sidebar's, so that the
    /// sidebar and the band frame the window's content. In the dark it's as close to the sidebar's gray, which
    /// is a step lighter than the content there.
    static let titleRow = gray(light: 0.96, dark: 0.155)
    /// Behind the sidebar, a shade darker than the panels in the light theme
    /// and a shade lighter in the dark. It's the gray macOS 27's own sidebar
    /// showed, which Roga drew on until it drew the sidebar itself (decision
    /// 170), without the tint that one took from the desktop picture.
    static let sidebar = gray(light: 0.953, dark: 0.157)
    /// The fill under a row while the pointer is over it. It darkens whatever
    /// is behind it, such as the sidebar's material.
    static let hover = Color.primary.opacity(0.075)
    /// The fill under a selected row.
    static let selection = Color.primary.opacity(0.11)
    /// The fill under a button while the pointer is over it: an icon, a chip,
    /// or the button at the end of a row. It's stronger than a row's, as in the
    /// Claude app, so that a button stands out on the row it covers: 10% black
    /// in the light theme, and 15% white in the dark, where a gray as light as
    /// a row's hardly shows.
    static let buttonHover = shade(light: 0.10, dark: 0.15)
    /// The fill under a button that's pressed or turned on, a step stronger
    /// than `buttonHover`, as `selection` is than `hover`.
    static let buttonPressed = shade(light: 0.13, dark: 0.20)
    /// The strongest mark that isn't a color: the main button in a dialog, and a
    /// line that's about to be dragged.
    static let ink = gray(light: 0.102, dark: 0.925)
    /// Words and icons on top of `ink`.
    static let onInk = gray(light: 1.0, dark: 0.086)
    /// The brand's orange, for what a click would run right now.
    static let action = Color(nsColor: NSColor(name: nil) { @Sendable appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 240 / 255, green: 129 / 255, blue: 63 / 255, alpha: 1)
            : NSColor(srgbRed: 201 / 255, green: 68 / 255, blue: 2 / 255, alpha: 1)
    })
    /// The same orange behind white text, which stays dark enough to read in both
    /// appearances.
    static let actionFill = Color(nsColor: NSColor(srgbRed: 201 / 255, green: 68 / 255, blue: 2 / 255, alpha: 1))
    /// The fill of a file's check while the pointer is over it, a pale version of
    /// the orange that a click puts there (decision 191).
    static let actionHover = action(light: 0.14, dark: 0.24)
    /// The edge of the message box over the files, which draws it as a field
    /// to type in (decision 197). It's the gray of a dialog's lines.
    static let fieldEdge = gray(light: 0.839, dark: 0.29)
    /// That edge while the cursor is in the box: the orange of what comes next.
    static let fieldFocus = action(light: 0.62, dark: 0.7)
    /// The pale ring of it outside the edge, 3 points wide.
    static let fieldGlow = action(light: 0.13, dark: 0.17)

    // The color theme's colors (decision 71). Each reads the theme as a view's
    // body asks for it, so the view draws again when the theme changes.

    /// What a branch is drawn in, as its badge in history is (decision 200).
    struct Branch {
        /// The fill of its name while it's checked out here, and the text on it.
        let fill: Color
        let onFill: Color
    }

    static func branch(_ tint: BranchTint) -> Branch {
        let color = ColorTheme.observed.colors.branch(tint)
        return Branch(fill: Color(nsColor: color.fill.color), onFill: Color(nsColor: color.onFill.color))
    }

    /// A branch's icon, in its line's color, or in the gray of the icons around
    /// it when it has none.
    static func icon(_ tint: BranchTint) -> Color {
        tint.lane == nil ? .secondary : Color(nsColor: ColorTheme.observed.colors.branch(tint).mark.color)
    }

    /// A remote's mark, as it is on a badge in history.
    static func remoteMark(isTracked: Bool) -> Color {
        Color(nsColor: GitColors.remoteMark(isTracked: isTracked))
    }

    /// What was added, and commits ahead of the upstream.
    static var green: Color { themed(\.added) }
    /// What was removed, and commits behind the upstream.
    static var red: Color { themed(\.removed) }
    /// What was moved or copied.
    static var blue: Color { themed(\.moved) }

    /// A graph lane's color, which a picture of a graph uses.
    static func lane(_ index: Int) -> Color {
        let lanes = ColorTheme.observed.colors.lanes
        return Color(nsColor: lanes[index % lanes.count].color)
    }

    /// The color the theme in use gives a role.
    static func themed(_ role: KeyPath<ThemeColors, ThemeColor>) -> Color {
        Color(nsColor: ColorTheme.observed.colors[keyPath: role].color)
    }

    /// `action` at a strength for each appearance.
    static func action(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { @Sendable appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(srgbRed: 240 / 255, green: 129 / 255, blue: 63 / 255, alpha: dark)
                : NSColor(srgbRed: 201 / 255, green: 68 / 255, blue: 2 / 255, alpha: light)
        })
    }

    static func gray(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { @Sendable appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(white: isDark ? dark : light, alpha: 1)
        })
    }

    /// Black at one opacity in the light theme and white at another in the
    /// dark, so that it darkens or lightens whatever is behind it.
    static func shade(light: CGFloat, dark: CGFloat) -> Color {
        Color(nsColor: NSColor(name: nil) { @Sendable appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 1, alpha: dark)
                : NSColor(white: 0, alpha: light)
        })
    }
}

/// A plain rectangle with a 40-point header: a title or sub-tabs on the
/// left, and the panel's commands on the right.
struct Panel<Leading: View, Trailing: View, Content: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    leading
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .padding(.horizontal, 10)
            .frame(height: PanelSplitLayout.headerHeight)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: 1)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // The panel is never taller than the room it's given, even when
                // what it shows can't get that short, as when it's minimized to
                // its header. What doesn't fit runs off its bottom edge, so that
                // its header lines up with the one beside it.
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        }
        .background(Palette.surface)
    }
}

/// Two panels, one above the other, with a thin line between them that drags
/// to resize them. The lower one keeps its height as the window changes size,
/// unless that would make the upper one too short. It can also cover the upper
/// one, or fold down to its header.
///
/// In a wide window the two are side by side instead, with the line between
/// them dragging the upper one's width (decision 175). Both are the same views
/// either way, so they keep what they show as the window changes size.
struct PanelSplit<Upper: View, Lower: View>: View {
    var arrangement = PanelArrangement.under
    /// The upper panel's width beside the lower one, or 0 until someone has
    /// dragged it.
    @Binding var upperWidth: Double
    /// The narrowest the lower panel gets beside the upper one.
    var minimumLowerWidth = PanelArrangement.minimumReviewWidth
    /// The lower panel's height, or 0 until someone has dragged it, which leaves
    /// the upper panel `upperHeightUntilDragged`.
    @Binding var lowerHeight: Double
    @Binding var lowerSize: LowerPanelSize
    var upperHeightUntilDragged = 0.0
    @ViewBuilder var upper: Upper
    @ViewBuilder var lower: Lower
    /// The lower panel's height when the current drag started.
    @State private var heightAtStart: Double?
    /// The upper panel's width when the current drag started.
    @State private var widthAtStart: Double?

    var body: some View {
        GeometryReader { geometry in
            let isBeside = arrangement == .beside
            let width = PanelArrangement.historyWidth(upperWidth, in: geometry.size.width, review: minimumLowerWidth)
            let layout = PanelSplitLayout(
                height: geometry.size.height,
                lowerHeight: lowerHeight,
                upperHeightUntilDragged: upperHeightUntilDragged,
                size: lowerSize
            )
            let isCovered = lowerSize == .maximized && !isBeside
            // Both panels stay in place while one covers the other, with no
            // height, so that what they show, such as where history is
            // scrolled to and the diff's place, is still there when they come
            // back.
            let stack = isBeside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            stack {
                upper
                    .frame(width: isBeside ? width : nil, height: isBeside ? nil : layout.upper)
                    .opacity(isCovered ? 0 : 1)
                    .allowsHitTesting(!isCovered)
                    .accessibilityHidden(isCovered)
                PanelDivider(axis: isBeside ? .horizontal : .vertical) { moved in
                    if isBeside {
                        let start = widthAtStart ?? width
                        widthAtStart = start
                        upperWidth = PanelArrangement.historyWidth(max(start + moved, 1), in: geometry.size.width, review: minimumLowerWidth)
                        return
                    }
                    let start = heightAtStart ?? layout.lower
                    heightAtStart = start
                    let dragged = PanelSplitLayout.dragged(to: start - moved, in: geometry.size.height)
                    lowerSize = dragged.size
                    if let height = dragged.height { lowerHeight = height }
                } ended: {
                    heightAtStart = nil
                    widthAtStart = nil
                }
                .frame(height: isCovered ? 0 : nil)
                .opacity(isCovered ? 0 : 1)
                .allowsHitTesting(!isCovered)
                // A minimized panel keeps its header at the top, and what
                // doesn't fit under it is cut off rather than pushing it up.
                lower
                    .frame(maxWidth: .infinity)
                    .frame(height: isBeside ? nil : layout.lower, alignment: .top)
                    .clipped()
            }
        }
    }
}

/// Two panels, side by side, with a thin line between them that drags to resize
/// them. The leading one keeps its width as the window changes size, unless
/// that would make the trailing one too narrow.
struct PanelColumns<Leading: View, Trailing: View>: View {
    @Binding var leadingWidth: Double
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    /// The leading panel's width when the current drag started.
    @State private var widthAtStart: Double?

    private static var minimumWidth: Double { 180 }

    var body: some View {
        GeometryReader { geometry in
            let widest = max(Self.minimumWidth, geometry.size.width - Self.minimumWidth - 1)
            let width = min(max(leadingWidth, Self.minimumWidth), widest)
            HStack(spacing: 0) {
                // What's wider than the column runs off its trailing edge, so
                // that it doesn't move the other panel sideways.
                leading
                    .frame(width: width, alignment: .leading)
                PanelDivider(axis: .horizontal) { moved in
                    let start = widthAtStart ?? width
                    widthAtStart = start
                    leadingWidth = min(max(start + moved, Self.minimumWidth), widest)
                } ended: {
                    widthAtStart = nil
                }
                trailing
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// The main content, and a panel before it that shows and hides, with a thin
/// line between them that drags to resize the panel. The panel gets narrower
/// as the window does, to leave the main content its minimum, and goes back to
/// its width when there's room. The sidebar is one (decision 170).
///
/// The panel stays in the window while it's hidden, closed to no width, rather
/// than going, so that what the sidebar is in the middle of, such as deleting a
/// worktree and the dialog that says how it went, carries on, as it did in
/// macOS's own split view. A hidden panel takes no clicks, keys or VoiceOver.
struct SidePanelColumns<Main: View, Side: View>: View {
    let isShown: Bool
    @Binding var width: Double
    let minimumWidth: Double
    let maximumWidth: Double
    let minimumMainWidth: Double
    @ViewBuilder var main: Main
    @ViewBuilder var side: Side
    /// The panel's width when the current drag started.
    @State private var widthAtStart: Double?
    /// The panel's width during a drag, which is saved once the drag ends. The
    /// saved width is read by the window, so saving it on each step would update
    /// the whole window on every frame.
    @State private var draggedWidth: Double?

    var body: some View {
        GeometryReader { geometry in
            let widest = max(minimumWidth, min(maximumWidth, geometry.size.width - minimumMainWidth - 1))
            let shownWidth = min(max(draggedWidth ?? width, minimumWidth), widest)
            HStack(spacing: 0) {
                panel(width: shownWidth)
                if isShown { divider(shownWidth: shownWidth, widest: widest) }
                main
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The panel, which is the same view whether it shows or not, so that it
    /// keeps what it holds. Hidden, it has no width and hangs off the window's
    /// edge, out of sight.
    private func panel(width shownWidth: Double) -> some View {
        side
            .frame(width: shownWidth)
            .frame(width: isShown ? shownWidth : 0, alignment: .trailing)
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .disabled(!isShown)
            .accessibilityHidden(!isShown)
    }

    private func divider(shownWidth: Double, widest: Double) -> some View {
        PanelDivider(axis: .horizontal) { moved in
            let start = widthAtStart ?? shownWidth
            widthAtStart = start
            draggedWidth = min(max(start + moved, minimumWidth), widest)
        } ended: {
            widthAtStart = nil
            if let draggedWidth { width = draggedWidth }
            draggedWidth = nil
        }
        // It goes up to the top of the window, beside the title row.
        .ignoresSafeArea(edges: .top)
    }
}

/// The thin line between two panels, and the wider area around it that drags
/// it.
private struct PanelDivider: View {
    /// The direction the line moves in.
    let axis: Axis
    /// Says how far the line has moved during a drag.
    let moved: (Double) -> Void
    /// Says that the drag ended, or was cancelled, such as by the window losing
    /// the mouse, which `onEnded` isn't told about.
    let ended: () -> Void
    @State private var isHovering = false
    @GestureState private var isDragging = false

    var body: some View {
        PanelLine(axis: axis, isPointerOver: isHovering, isDragging: isDragging)
            .overlay {
                // Easier to grab than the line, and over both panels.
                Color.clear
                    .frame(width: axis == .horizontal ? 9 : nil, height: axis == .vertical ? 9 : nil)
                    .contentShape(Rectangle())
                    .pointerStyle(axis == .vertical ? .rowResize : .columnResize)
                    .onHover { isHovering = $0 }
                    .gesture(
                        // The line moves during the drag, so measure from the window.
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .updating($isDragging) { _, isDragging, _ in isDragging = true }
                            .onChanged { moved(axis == .vertical ? $0.translation.height : $0.translation.width) }
                    )
            }
            // Gesture state goes back to false when the drag ends and when it's
            // cancelled.
            .onChange(of: isDragging) { _, isDragging in
                if !isDragging { ended() }
            }
            .zIndex(1)
    }
}

/// A thin line between two panels that can be dragged. It stands out once the
/// pointer has rested on it for a moment, and while it's being dragged. A pointer
/// on its way past leaves it alone.
struct PanelLine: View {
    /// The direction the line moves in.
    let axis: Axis
    let isPointerOver: Bool
    var isDragging = false
    @State private var hasRested = false

    private var standsOut: Bool { hasRested || isDragging }

    var body: some View {
        Rectangle()
            .fill(Palette.separator)
            .frame(width: axis == .horizontal ? 1 : nil, height: axis == .vertical ? 1 : nil)
            // Its extra thickness goes over the panels and doesn't move them.
            .overlay {
                Rectangle()
                    .fill(Palette.ink)
                    .frame(width: axis == .horizontal ? 2 : nil, height: axis == .vertical ? 2 : nil)
                    .opacity(standsOut ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: standsOut)
                    .allowsHitTesting(false)
            }
            .task(id: isPointerOver) {
                guard isPointerOver else {
                    hasRested = false
                    return
                }
                guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
                hasRested = true
            }
    }
}

/// A thin icon that gets a rounded gray square while the pointer is over it,
/// for the commands in panel headers and the sidebar (docs/main-window.md).
struct IconButtonStyle: ButtonStyle {
    var size: CGFloat = 32
    /// Whether it stays looking pressed, for as long as what it opened shows.
    var isOn = false

    /// How round the gray is for a button of this size, which the branch's
    /// row also gives the parts beside its buttons (decision 138).
    static func cornerRadius(size: CGFloat) -> CGFloat {
        size >= 28 ? 8 : 7
    }

    func makeBody(configuration: Configuration) -> some View {
        HoverIcon(isPressed: configuration.isPressed || isOn, size: size) {
            configuration.label
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

extension ButtonStyle where Self == IconButtonStyle {
    static var icon: IconButtonStyle { IconButtonStyle() }
    static func icon(size: CGFloat) -> IconButtonStyle { IconButtonStyle(size: size) }
    static func icon(isOn: Bool) -> IconButtonStyle { IconButtonStyle(isOn: isOn) }
}

/// A word in a thin outline that fills with gray while the pointer is over it,
/// as an icon button does, for commands beside the words they're about.
struct OutlinedButtonStyle: ButtonStyle {
    var height: CGFloat = 22
    /// The same as the corners of the icon button of the usual height beside it.
    var cornerRadius: CGFloat = 7
    var horizontalPadding: CGFloat = 8
    /// Whether it's what comes next, which fills it with the brand's orange.
    var isNext = false
    /// Whether it has the outline. Without it, the button is only its word until
    /// the pointer is over it, and then it gets the gray fill alone, the way an
    /// icon button does. That's for one beside a file's path, where an outline
    /// would weigh more than the path does. What comes next is orange either
    /// way, because the orange is what says so.
    var isOutlined = true
    /// Whether it takes something away, which puts its word in red.
    var isDestructive = false

    func makeBody(configuration: Configuration) -> some View {
        HoverOutline(style: self, isPressed: configuration.isPressed) {
            configuration.label
        }
    }
}

extension ButtonStyle where Self == OutlinedButtonStyle {
    static var outlined: OutlinedButtonStyle { OutlinedButtonStyle() }
}

private struct HoverOutline<Label: View>: View {
    let style: OutlinedButtonStyle
    let isPressed: Bool
    @ViewBuilder var label: Label
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
    }

    /// On orange, gray wouldn't show, so white lightens it instead.
    private var fill: Color {
        let isHovered = isHovering && isEnabled
        if style.isNext {
            return isPressed ? .white.opacity(0.22) : isHovered ? .white.opacity(0.12) : .clear
        }
        return isPressed ? Palette.buttonPressed : isHovered ? Palette.buttonHover : .clear
    }

    var body: some View {
        label
            .font(.system(size: 12, weight: style.isNext ? .medium : .regular))
            .foregroundStyle(style.isNext ? AnyShapeStyle(.white) : style.isDestructive ? AnyShapeStyle(Palette.red) : AnyShapeStyle(.primary))
            .padding(.horizontal, style.horizontalPadding)
            .frame(height: style.height)
            .background { shape.fill(fill) }
            .background {
                if style.isNext {
                    shape.fill(Palette.actionFill)
                } else if style.isOutlined {
                    shape.strokeBorder(Palette.separator)
                }
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovering = $0 }
            .fixedSize()
    }
}

/// The small chevron that says whether what's under it shows, at the size and
/// weight of the one on the branch's chip. It turns a quarter of the way around
/// between its two directions. The animation goes no further than the chevron,
/// so what's under it still comes and goes at once. Both directions take the
/// same room, so that nothing beside it moves.
struct Chevron: View {
    let pointsDown: Bool
    /// How strong it is: as gray as the words beside it, or fainter after a
    /// name in the sidebar, where it's one of many.
    var style = HierarchicalShapeStyle.secondary
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        Icon.disclosure.image
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(style)
            .rotationEffect(.degrees(pointsDown ? 0 : -90))
            .animation(reducesMotion ? nil : .easeInOut(duration: 0.18), value: pointsDown)
            .frame(width: 10, height: 10)
    }
}

/// Words or an icon on a heading in a list, the lists of uncommitted files' or
/// the refs card's sections', with nothing around them until the pointer is
/// over them, when they get a rounded gray fill. That way the buttons weigh no
/// more than the heading's title, in words or as icons.
struct HeadingButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverFill(isPressed: configuration.isPressed) {
            configuration.label
        }
    }
}

private struct HoverFill<Label: View>: View {
    let isPressed: Bool
    @ViewBuilder var label: Label
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let isHovered = isHovering && isEnabled
        label
            .background {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isPressed ? Palette.buttonPressed : isHovered ? Palette.buttonHover : .clear)
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovering = $0 }
    }
}

/// An icon in a square that fills with gray while the pointer is over it.
/// Menus use it as their label, because they don't take a button style.
struct HoverIcon<Icon: View>: View {
    var isPressed = false
    var size: CGFloat = 32
    @ViewBuilder var icon: Icon
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let isHovered = isHovering && isEnabled
        icon
            .font(.system(size: size >= 28 ? 16 : 12.5))
            .foregroundStyle(isHovered || isPressed ? .primary : .secondary)
            .frame(width: size, height: size)
            .background {
                RoundedRectangle(cornerRadius: IconButtonStyle.cornerRadius(size: size), style: .continuous)
                    .fill(isPressed ? Palette.buttonPressed : isHovered ? Palette.buttonHover : .clear)
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovering = $0 }
    }
}

/// The box that opens beside a panel's search button, which looks pressed while
/// it's open and closes it when pressed again. It's as tall and as round as the
/// buttons beside it. Its own button clears what's typed, and Escape closes it.
/// The card with the changed files has the same field without the box.
struct PanelSearchField: View {
    let prompt: String
    let label: String
    @Binding var text: String
    @Binding var wantsFocus: Bool
    /// How the search went, which goes at the end of the box.
    var note: String?
    /// What the down arrow does, if anything.
    var moveDown: (() -> Void)?
    /// What Return does, if anything, and whether Shift was held.
    var submit: ((_ isBackwards: Bool) -> Void)?
    /// Whether it's the top of a card, where it looks like the refs card's field:
    /// a magnifying glass and no box, with the card's own line under it.
    var isAtopCard = false
    let close: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: isAtopCard ? 8 : 5) {
            if isAtopCard {
                Icon.search.image
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFocused)
                .onKeyPress(.downArrow) {
                    guard let moveDown else { return .ignored }
                    moveDown()
                    return .handled
                }
                .onKeyPress(keys: [.return], phases: [.down, .repeat]) { press in
                    guard let submit else { return .ignored }
                    submit(press.modifiers.contains(.shift))
                    return .handled
                }
                .onExitCommand(perform: close)
                .accessibilityLabel(label)
            if let note, !text.isEmpty {
                Text(note)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            if !text.isEmpty {
                Button("Clear", icon: .x) {
                    text = ""
                    isFocused = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.icon(size: isAtopCard ? 24 : 32))
                .help("Clear")
            }
        }
        .padding(.leading, isAtopCard ? 0 : 8)
        .padding(.trailing, isAtopCard || !text.isEmpty ? 0 : 8)
        .frame(height: 32)
        .background {
            if !isAtopCard {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Palette.surface)
                    .strokeBorder(Palette.separator)
            }
        }
        .onChange(of: wantsFocus, initial: true) {
            guard wantsFocus else { return }
            wantsFocus = false
            // The field can't take the keyboard until it's in the window, which
            // takes a moment when the command has just shown it. A card's is in
            // its window as the card opens.
            Task {
                try? await Task.sleep(for: .milliseconds(isAtopCard ? 30 : 100))
                isFocused = true
            }
        }
    }
}

extension KeyboardShortcut {
    /// The shortcut's symbols in the order menus show them, such as ⇧ ⌘ O,
    /// with a thin space between each, which reads better outside a menu.
    var symbols: String {
        var symbols: [String] = []
        if modifiers.contains(.control) { symbols.append("⌃") }
        if modifiers.contains(.option) { symbols.append("⌥") }
        if modifiers.contains(.shift) { symbols.append("⇧") }
        if modifiers.contains(.command) { symbols.append("⌘") }
        switch key {
        case .return: symbols.append("↩")
        case .upArrow: symbols.append("↑")
        case .downArrow: symbols.append("↓")
        default: symbols.append(String(key.character).uppercased())
        }
        return symbols.joined(separator: "\u{2009}")
    }
}
