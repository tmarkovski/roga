import AppKit
import CommitGraph
import IconUI
import ThemeUI

/// A row of the commit list. It draws the selection as a soft gray rounded
/// rectangle rather than in the accent color, which is kept for the graph.
final class CommitRowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("CommitRowView")

    static let selectionColor = NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor(white: isDark ? 0.245 : 0.91, alpha: 1)
    }

    static let selectionRadius: CGFloat = 7

    /// Where a row's fill goes, given where the row is.
    static func selectionFrame(inRow row: NSRect) -> NSRect {
        row.insetBy(dx: 6, dy: 0)
    }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
    }

    required init?(coder: NSCoder) {
        fatalError("Rows are made in code.")
    }

    /// A faded row's text is stronger while it's selected.
    override var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            for case let cell as CommitCellView in subviews where cell.content?.isFaded == true {
                cell.needsDisplay = true
            }
        }
    }

    /// Selected rows next to each other make one block, with rounded corners only
    /// at its ends (decision 56).
    override func drawSelection(in dirtyRect: NSRect) {
        Self.selectionColor.setFill()
        let frame = Self.selectionFrame(inRow: bounds)
        NSBezierPath(roundedRect: frame, xRadius: Self.selectionRadius, yRadius: Self.selectionRadius).fill()
        // Rows are flipped, so the row above starts at the top, where y is 0.
        if isPreviousRowSelected {
            NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: Self.selectionRadius).fill()
        }
        if isNextRowSelected {
            NSRect(x: frame.minX, y: frame.maxY - Self.selectionRadius, width: frame.width, height: Self.selectionRadius).fill()
        }
    }
}

/// The line around a row while its menu is open. It runs just outside where the
/// row's fill goes, whether or not the row is selected, and shares its corners.
/// That takes it over the rows on either side, so it's a view above the table
/// rather than something a row draws.
final class CommitRowOutlineView: NSView {
    static let lineWidth: CGFloat = 2

    init(aroundRow row: NSRect) {
        let outset = -Self.lineWidth
        super.init(frame: CommitRowView.selectionFrame(inRow: row).insetBy(dx: outset, dy: outset))
    }

    required init?(coder: NSCoder) {
        fatalError("The outline is made in code.")
    }

    /// Lets the pointer through to the row.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        // A line is centered on its path, so the path runs along the middle of
        // the line, with a radius that puts the line's inner edge on the fill's.
        let middle = Self.lineWidth / 2
        let radius = CommitRowView.selectionRadius + middle
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: middle, dy: middle), xRadius: radius, yRadius: radius)
        path.lineWidth = Self.lineWidth
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }
}

/// The contents of a row: the graph, badges for refs and the subject on the
/// left, then the author, the date and the short ID in columns on the right. It draws the
/// text itself instead of using text fields, which keeps scrolling fast.
final class CommitCellView: NSView {
    static let identifier = NSUserInterfaceItemIdentifier("CommitCellView")
    static let height: CGFloat = 28

    var content: CommitRowContent? {
        didSet {
            if content != oldValue {
                needsDisplay = true
                updateToolTips()
            }
        }
    }

    /// The index of the badge the pointer is over, which has a border.
    var hoveredBadge: Int? {
        didSet {
            if hoveredBadge != oldValue { needsDisplay = true }
        }
    }

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
    }

    required init?(coder: NSCoder) {
        fatalError("Rows are made in code.")
    }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateToolTips()
    }

    /// Where the badges with tooltips are, then the signed commit's shield.
    private var toolTipFrames: [NSRect] = []
    /// Where the signed commit's shield is, if it has one.
    private var signedMarkFrame: NSRect?

    /// What the shield after a signed commit's short ID says under the
    /// pointer, since it can't say whether the signature is good.
    static let signedMarkToolTip = "Signed commit. Select it to verify the signature."

    /// Gives each badge and the shield a tooltip, since they're drawn rather
    /// than being views.
    private func updateToolTips() {
        var frames: [NSRect] = []
        signedMarkFrame = nil
        if let content, !content.badges.isEmpty || content.isSigned {
            let layout = CommitRowLayout(content: content, size: bounds.size)
            signedMarkFrame = layout.signedMark
            frames = layout.badges + [layout.signedMark].compactMap { $0 }
        }
        guard frames != toolTipFrames else { return }
        toolTipFrames = frames
        removeAllToolTips()
        for frame in frames { addToolTip(frame, owner: self, userData: nil) }
    }

    /// The tint on a commit that a count in the title row would move, which is
    /// the brand's orange.
    private static let previewColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 240 / 255, green: 129 / 255, blue: 63 / 255, alpha: 0.16)
            : NSColor(srgbRed: 201 / 255, green: 68 / 255, blue: 2 / 255, alpha: 0.1)
    }

    /// How strong a faded row's text and badges are, for a commit the checked-out
    /// branch is missing. A selected one is stronger, to be easy to read, and still
    /// fainter than the rows around it.
    static func fadedOpacity(isSelected: Bool) -> CGFloat {
        isSelected ? 0.7 : 0.45
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let content else { return }
        if content.isPreviewed {
            Self.previewColor.setFill()
            NSBezierPath(
                roundedRect: CommitRowView.selectionFrame(inRow: bounds),
                xRadius: CommitRowView.selectionRadius,
                yRadius: CommitRowView.selectionRadius
            ).fill()
        }
        if content.isLit {
            // As a branch's tab is lit when the pointer is over the branch
            // (decision 119): its color at 14%, inside a ring of it.
            let color = GitColors.lanes[(content.lanes?.color ?? 0) % GitColors.lanes.count]
            let frame = CommitRowView.selectionFrame(inRow: bounds).insetBy(dx: 0.75, dy: 0.75)
            let path = NSBezierPath(roundedRect: frame, xRadius: CommitRowView.selectionRadius - 0.75, yRadius: CommitRowView.selectionRadius - 0.75)
            color.withAlphaComponent(0.14).setFill()
            path.fill()
            color.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
        let layout = CommitRowLayout(content: content, size: bounds.size)
        content.stackLine?.draw(height: bounds.height)
        if let lanes = content.lanes {
            LaneRenderer.draw(
                lanes, at: CommitRowLayout.graphX, height: bounds.height,
                isHollow: content.isWorkingTree, isCurrent: content.isCurrent,
                ringColor: GitColors.remote(content.currentSlot).mark, isFaded: content.isFaded,
                isImmutable: content.isImmutable, conflict: content.conflict
            )
        }
        // The text and badges are faded as one layer, so that a badge's text
        // doesn't show its fill through it.
        let context = content.isFaded ? NSGraphicsContext.current?.cgContext : nil
        if let context {
            context.saveGState()
            context.setAlpha(Self.fadedOpacity(isSelected: (superview as? NSTableRowView)?.isSelected == true))
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer {
            if let context {
                context.endTransparencyLayer()
                context.restoreGState()
            }
        }
        for column in layout.columns {
            if let text = column.text {
                if column.stress > 0 {
                    drawStressed(text, stress: column.stress, at: column.x, width: column.width)
                } else {
                    draw(text, at: column.x, width: column.width, style: column.style)
                }
            }
        }
        // A signed commit has a shield after its short ID, in the author's and
        // date's gray, which says it has a signature, not that it's good
        // (decision 104). The layout keeps room for it in the short ID's column.
        if let frame = layout.signedMark, let shield = Self.signedMark() {
            draw(shield, at: frame.minX, in: textFrame(at: frame.minX, width: frame.width, style: Style.shortID))
        }
        for (index, frame) in layout.badges.enumerated() {
            drawBadge(content.badges[index], in: frame, isHovered: index == hoveredBadge)
        }
        if let subject = content.subject, layout.subjectMaxX > layout.subjectX {
            let style = Self.subjectStyle(of: content)
            if let conflict = content.conflict {
                drawConflicted(subject, mark: conflict, body: content.body, style: style, layout: layout)
            } else {
                draw(subject, at: layout.subjectX, width: layout.subjectMaxX - layout.subjectX, style: style)
                if let body = content.body, !body.isEmpty { drawBody(body, after: subject, in: style, layout: layout) }
            }
        }
    }

    /// How a row's subject is drawn.
    static func subjectStyle(of content: CommitRowContent) -> Style {
        content.isWarning ? Style.warningSubject
            : content.isWorkingTree || content.isUndescribed ? Style.uncommittedSubject
            : content.isCurrent ? Style.currentSubject
            : Style.subject
    }

    /// What follows a conflicted jj change's subject when where its conflict
    /// starts isn't known, in the subject's room, which a long subject gives
    /// up first.
    static let conflictWord = "Conflict"

    /// A conflicted change's subject, what follows it, and its body after
    /// that while there's room: the word Conflict, a Starts here pill with
    /// Resolve… after it, or From and the change where the conflict starts
    /// (decision 145).
    private func drawConflicted(_ subject: String, mark: ConflictMark, body: String?, style: Style, layout: CommitRowLayout) {
        let placement = ConflictPlacement(mark: mark, subject: subject, subjectStyle: style, layout: layout, size: bounds.size)
        if placement.subjectWidth > 0 {
            draw(subject, at: layout.subjectX, width: placement.subjectWidth, style: style)
        }
        if placement.markWidth > 0 {
            switch mark {
            case .conflicted:
                draw(Self.conflictWord, at: placement.markX, width: placement.markWidth, style: Style.conflict)
            case .start:
                drawStartsHere(at: placement.markX, width: placement.markWidth)
                if let button = placement.resolveButton { drawResolveButton(in: button) }
            case .carried(let from, let stress):
                drawCarried(from: from, stress: stress, at: placement.markX, width: placement.markWidth)
            }
        }
        if let body, !body.isEmpty {
            drawBody(body, from: placement.bodyX, maxX: layout.subjectMaxX)
        }
    }

    /// The red pill that says a conflict starts here: a warning icon and
    /// Starts here, in white.
    private func drawStartsHere(at x: CGFloat, width: CGFloat) {
        let height = ConflictPlacement.pillHeight
        let pill = NSRect(x: x, y: ((bounds.height - height) / 2).rounded(.down), width: width, height: height)
        NSGraphicsContext.current?.saveGraphicsState()
        defer { NSGraphicsContext.current?.restoreGraphicsState() }
        let shape = NSBezierPath(roundedRect: pill, xRadius: ConflictPlacement.pillRadius, yRadius: ConflictPlacement.pillRadius)
        GitColors.red.setFill()
        shape.fill()
        shape.addClip()
        var textX = pill.minX + ConflictPlacement.pillPadding
        if let icon = Self.warningIcon(color: .white) {
            draw(icon, at: textX, in: pill)
        }
        textX += ConflictPlacement.iconSize + ConflictPlacement.iconGap
        draw(ConflictPlacement.startWords, at: textX, width: pill.maxX - textX, style: Style.startsHere)
    }

    /// The Resolve… button after Starts here, in ink, which the list's
    /// controller presses from where it is.
    private func drawResolveButton(in frame: NSRect) {
        let radius = ConflictPlacement.buttonRadius
        NSColor.labelColor.setFill()
        NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).fill()
        draw(ConflictPlacement.resolveWords, at: frame.minX + ConflictPlacement.buttonPadding, width: frame.width - 2 * ConflictPlacement.buttonPadding, style: Style.resolveButton)
    }

    /// From and the change a carried conflict starts in, in gray, after a red
    /// warning icon.
    private func drawCarried(from change: String, stress: Int, at x: CGFloat, width: CGFloat) {
        let maxX = x + width
        let line = NSRect(x: x, y: 0, width: width, height: bounds.height)
        if let icon = Self.warningIcon(color: GitColors.red), ConflictPlacement.iconSize <= width {
            draw(icon, at: x, in: line)
        }
        var textX = x + ConflictPlacement.iconSize + ConflictPlacement.iconGap
        let words = CommitRowLayout.width(of: ConflictPlacement.fromWords, in: Style.carriedFrom)
        draw(ConflictPlacement.fromWords, at: textX, width: max(0, min(words, maxX - textX)), style: Style.carriedFrom)
        textX += words + 4
        guard textX < maxX else { return }
        let split = change.index(change.startIndex, offsetBy: min(stress, change.count))
        let string = NSMutableAttributedString(string: String(change[..<split]), attributes: Style.stressedCarriedChange.attributes)
        string.append(NSAttributedString(string: String(change[split...]), attributes: Style.carriedChange.attributes))
        string.draw(with: textFrame(at: textX, width: maxX - textX, style: Style.carriedChange), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private struct WarningKey: Hashable {
        var isWhite: Bool
        var isDark: Bool
        var theme: ColorTheme
    }

    /// The warning icons made so far, white for the pill and red after From.
    private static var warningIcons: [WarningKey: NSImage] = [:]

    private static func warningIcon(color: NSColor) -> NSImage? {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = WarningKey(isWhite: color == .white, isDark: isDark, theme: ColorTheme.current)
        if let icon = warningIcons[key] { return icon }
        let configuration = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let icon = Icon.warning.nsImage?.withSymbolConfiguration(configuration)
        warningIcons[key] = icon
        return icon
    }

    /// A short ID whose first `stress` letters are darker and heavier, as jj
    /// draws a change ID's shortest prefix.
    private func drawStressed(_ text: String, stress: Int, at x: CGFloat, width: CGFloat) {
        let split = text.index(text.startIndex, offsetBy: min(stress, text.count))
        let string = NSMutableAttributedString(string: String(text[..<split]), attributes: Style.stressedShortID.attributes)
        string.append(NSAttributedString(string: String(text[split...]), attributes: Style.shortID.attributes))
        string.draw(with: textFrame(at: x, width: width, style: Style.shortID), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    /// Draws the body in whatever room the subject leaves, if that's enough to
    /// be worth reading.
    private func drawBody(_ body: String, after subject: String, in subjectStyle: Style, layout: CommitRowLayout) {
        let subjectWidth = ceil((subject as NSString).size(withAttributes: subjectStyle.attributes).width)
        drawBody(body, from: layout.subjectX + subjectWidth + CommitRowLayout.bodyGap, maxX: layout.subjectMaxX)
    }

    /// Draws the body from `x`, if there's enough room before `maxX` to be worth
    /// reading.
    private func drawBody(_ body: String, from x: CGFloat, maxX: CGFloat) {
        let width = maxX - x
        guard width >= CommitRowLayout.minimumBodyWidth else { return }
        // Laying out text takes time in proportion to its length, so this leaves
        // out what can't fit, going by how narrow a line's characters can average.
        draw(String(body.prefix(Int(width / 5))), at: x, width: width, style: Style.detail)
    }

    private func draw(_ text: String, at x: CGFloat, width: CGFloat, style: Style) {
        let rect = textFrame(at: x, width: width, style: style)
        (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: style.attributes)
    }

    /// Where a piece of the row's text goes.
    private func textFrame(at x: CGFloat, width: CGFloat, style: Style) -> NSRect {
        // Rounding down puts every font in the row on one baseline, level with the bottom
        // of a badge's icons. Rounding to nearest put fonts with an odd line height 1 point lower.
        NSRect(x: x, y: ((bounds.height - style.lineHeight) / 2).rounded(.down), width: width, height: style.lineHeight)
    }

    private func drawBadge(_ badge: CommitRowContent.Badge, in rect: NSRect, isHovered: Bool) {
        let look = BadgeLook.of(badge)
        let padding = CommitRowLayout.badgePadding

        look.fill.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        (isHovered ? look.text : look.edge).setStroke()
        let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5)
        if badge.kind == .mark { edge.setLineDash([2, 2], count: 2, phase: 0) }
        edge.stroke()

        var textX = rect.minX + padding
        if let icon = Self.icon(for: badge.kind) {
            draw(icon, at: textX, in: rect)
            textX += icon.size.width + CommitRowLayout.badgeIconGap
        }
        // The name gives way when the badge is cut short, and what follows it stays.
        var textMaxX = rect.maxX - padding
        if badge.cloudCount > 0 {
            // A badge cut very short keeps as many clouds as stay inside it,
            // the upstream's first.
            let size = CommitRowLayout.cloudSize
            let step = size + CommitRowLayout.badgeCloudGap
            let fitting = max(0, min(badge.cloudCount, Int((textMaxX - rect.minX - padding + CommitRowLayout.badgeCloudGap) / step)))
            var x = textMaxX - CGFloat(fitting) * step + CommitRowLayout.badgeCloudGap
            textMaxX = x - CommitRowLayout.badgeIconGap
            for index in 0..<max(0, fitting) {
                // On a filled badge, every cloud is the color of its text.
                let color = look.cloudsTakeText ? look.text : GitColors.remote(badge.cloudSlot(index)).mark
                drawCloud(isFilled: badge.isCloudFilled(index), color: color, at: x, in: rect)
                x += step
            }
        }
        let (name, remote) = badge.nameAndRemote
        if let remote {
            let width = CommitRowLayout.width(of: remote, in: look.remoteStyle)
            textMaxX -= width
            draw(remote, at: textMaxX, width: width, style: look.remoteStyle)
            textMaxX -= CommitRowLayout.badgeDividerGap + 1
            look.text.withAlphaComponent(0.5).setFill()
            NSRect(x: textMaxX.rounded(), y: rect.midY - 6, width: 1, height: 12).fill()
            textMaxX -= CommitRowLayout.badgeDividerGap
        }
        draw(name, at: textX, width: max(0, textMaxX - textX), style: badge.jjBookmark == .deletedHere ? look.struckStyle : look.style)
    }

    private func draw(_ icon: NSImage, at x: CGFloat, in rect: NSRect) {
        let iconRect = NSRect(x: x, y: rect.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height)
        icon.draw(in: iconRect.integral, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// A cloud for one of the remotes a badge stands for: filled where a branch
    /// here tracks the remote's branch, and outlined where nothing does
    /// (decision 134). It's drawn from a path rather than a symbol, because a
    /// symbol can't be filled.
    private func drawCloud(isFilled: Bool, color: NSColor, at x: CGFloat, in rect: NSRect) {
        let size = CommitRowLayout.cloudSize
        let box = CGRect(x: x, y: (rect.midY - size / 2).rounded(), width: size, height: size)
        let path = NSBezierPath(cgPath: Cloud.path(in: box))
        path.lineWidth = CommitRowLayout.cloudLineWidth
        path.lineJoinStyle = .round
        if isFilled {
            color.setFill()
            path.fill()
        }
        color.setStroke()
        path.stroke()
    }

    fileprivate static func icon(for kind: CommitRowContent.Badge.Kind) -> NSImage? {
        switch kind {
        case .tag: symbol(.tag, size: 8.5, weight: .regular, for: kind)
        case .currentBranch, .detachedHead, .branch, .remoteBranch, .mark, .currentWorkspace, .workspace: nil
        }
    }

    private struct SymbolKey: Hashable {
        var icon: Icon
        var kind: CommitRowContent.Badge.Kind
        var isDark: Bool
        var theme: ColorTheme
    }

    /// The symbols made so far. Making one takes a few hundred microseconds, far
    /// more than drawing it again, and a row needs each one to lay out and to draw.
    private static var symbols: [SymbolKey: NSImage] = [:]
    /// The shield after a signed commit's short ID, for each appearance.
    private static var signedMarks: [Bool: NSImage] = [:]

    /// The shield after a signed commit's short ID, as tall as the short ID's
    /// digits and in the author's and date's gray, a step darker than the
    /// short ID, so that it can be seen at a glance.
    static func signedMark() -> NSImage? {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if let mark = signedMarks[isDark] { return mark }
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor]))
        let mark = Icon.shield.nsImage?.withSymbolConfiguration(configuration)
        signedMarks[isDark] = mark
        return mark
    }

    private static func symbol(_ icon: Icon, size: CGFloat, weight: NSFont.Weight, for kind: CommitRowContent.Badge.Kind) -> NSImage? {
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = SymbolKey(icon: icon, kind: kind, isDark: isDark, theme: ColorTheme.current)
        if let symbol = symbols[key] { return symbol }
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [BadgeLook.of(CommitRowContent.Badge(title: "", kind: kind)).text]))
        let symbol = icon.nsImage?.withSymbolConfiguration(configuration)
        symbols[key] = symbol
        return symbol
    }

    // Each row reads as one piece of text to VoiceOver, since its text is
    // drawn rather than held in text fields.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { content?.spokenText }

    /// The font and color for each kind of text.
    struct Style {
        let font: NSFont
        let attributes: [NSAttributedString.Key: Any]
        let lineHeight: CGFloat

        init(font: NSFont, color: NSColor, isStruck: Bool = false) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            self.font = font
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
            if isStruck { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            self.attributes = attributes
            lineHeight = ceil(font.ascender - font.descender)
        }

        static let subject = Style(font: .systemFont(ofSize: 13), color: .labelColor)
        static let currentSubject = Style(font: .systemFont(ofSize: 13, weight: .semibold), color: .labelColor)
        static let warningSubject = Style(font: .systemFont(ofSize: 13, weight: .semibold), color: GitColors.red)
        /// The words of the row for uncommitted changes, in the gray of the
        /// author and date, because they aren't a commit on the branch yet, as
        /// its hollow dot says (decision 86). A faded row says the same of a
        /// commit a pull would bring, but fading would dim the dot too. A jj
        /// change with no description has its words in it too (decision 142).
        static let uncommittedSubject = Style(font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
        static let detail = Style(font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
        static let shortID = Style(font: .monospacedSystemFont(ofSize: 11.5, weight: .regular), color: .tertiaryLabelColor)
        /// The letters of a jj change ID that are enough to name it, in full
        /// color (decision 141).
        static let stressedShortID = Style(font: .monospacedSystemFont(ofSize: 11.5, weight: .semibold), color: .labelColor)
        /// The word after a conflicted jj change's subject.
        static let conflict = Style(font: .systemFont(ofSize: 12, weight: .semibold), color: GitColors.red)
        /// Starts here, in white on its red pill (decision 145).
        static let startsHere = Style(font: .systemFont(ofSize: 12, weight: .semibold), color: .white)
        /// Resolve…, in the window's color on ink.
        static let resolveButton = Style(font: .systemFont(ofSize: 12, weight: .medium), color: .windowBackgroundColor)
        /// From, before the change a carried conflict starts in.
        static let carriedFrom = Style(font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
        static let carriedChange = Style(font: .monospacedSystemFont(ofSize: 11.5, weight: .regular), color: .secondaryLabelColor)
        static let stressedCarriedChange = Style(font: .monospacedSystemFont(ofSize: 11.5, weight: .semibold), color: .secondaryLabelColor)

    }

    /// What a badge looks like. Its colors are opaque, so that it looks the same
    /// on a selected row. Only where you are is filled, which sets it apart by its
    /// shape. A local branch takes the color of the remote its upstream is on,
    /// filled while it's checked out here and outlined otherwise, and one with no
    /// upstream is ink on gray (decision 134). A remote's branch and a tag stay
    /// in warm gray, and a remote's branch's cloud says which remote it's on.
    struct BadgeLook {
        let fill: NSColor
        let edge: NSColor
        let text: NSColor
        let style: Style
        /// For the name of a remote's copy of a bookmark deleted here
        /// (decision 142).
        let struckStyle: Style
        /// For the remote's name after a branch's.
        let remoteStyle: Style
        /// Whether its clouds take its text's color rather than each its own
        /// remote's, as they do on a filled badge.
        let cloudsTakeText: Bool

        private init(fill: NSColor, edge: NSColor, text: NSColor, weight: NSFont.Weight = .medium, cloudsTakeText: Bool = false) {
            self.fill = fill
            self.edge = edge
            self.text = text
            style = Style(font: .systemFont(ofSize: 11, weight: weight), color: text)
            struckStyle = Style(font: .systemFont(ofSize: 11, weight: weight), color: text, isStruck: true)
            remoteStyle = Style(font: .systemFont(ofSize: 11), color: text)
            self.cloudsTakeText = cloudsTakeText
        }

        private static let plainFill = GitColors.color(light: 0xFFFFFF, dark: 0x2A2A29)
        private static let plainEdge = GitColors.color(light: 0xBDBDB8, dark: 0x62625C)

        /// The branch checked out here, or a detached `HEAD`, filled in its
        /// remote's color.
        private static func here(_ slot: Int?) -> BadgeLook {
            let remote = GitColors.remote(slot)
            return BadgeLook(fill: remote.fill, edge: remote.fill, text: GitColors.onCurrent, weight: .bold, cloudsTakeText: true)
        }

        /// Another local branch, outlined in its remote's color, or ink on gray
        /// with no upstream.
        private static func yours(_ slot: Int?) -> BadgeLook {
            let remote = GitColors.remote(slot)
            return BadgeLook(fill: plainFill, edge: slot == nil ? plainEdge : remote.mark, text: remote.text)
        }

        private static let others = BadgeLook(fill: plainFill, edge: plainEdge, text: GitColors.color(light: 0x55554F, dark: 0xC4C4BE))
        /// A jj bookmark that's conflicted, in the red of a conflicted change's
        /// cross (decision 142).
        private static let conflicted = BadgeLook(fill: plainFill, edge: GitColors.red, text: GitColors.red)
        /// A mark isn't a ref, so it's lighter, and its edge is dashed.
        private static let mark = BadgeLook(fill: plainFill, edge: plainEdge, text: GitColors.color(light: 0x6E6E68, dark: 0xA8A8A2), weight: .regular)

        private enum Key: Hashable {
            case here(Int?)
            case yours(Int?)
        }

        /// The looks made so far for each remote's color. Each color follows the
        /// theme and the appearance as it's drawn, so a look never goes stale,
        /// and there's one for each slot of the theme's colors at most.
        private static var looks: [Key: BadgeLook] = [:]

        private static func look(_ key: Key) -> BadgeLook {
            if let look = looks[key] { return look }
            let look = switch key {
            case .here(let slot): here(slot)
            case .yours(let slot): yours(slot)
            }
            looks[key] = look
            return look
        }

        static func of(_ badge: CommitRowContent.Badge) -> BadgeLook {
            if badge.jjBookmark == .conflicted { return conflicted }
            let slot = badge.colors.slot.map { $0 % GitColors.remoteColorCount }
            switch badge.kind {
            case .currentBranch, .detachedHead: return look(.here(slot))
            case .branch: return look(.yours(slot))
            // A workspace has no remote, so it's gray: filled for this one,
            // outlined for the others.
            case .currentWorkspace: return look(.here(nil))
            case .workspace: return look(.yours(nil))
            case .remoteBranch, .tag: return others
            case .mark: return mark
            }
        }
    }
}

extension CommitCellView: NSViewToolTipOwner {
    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard let content else { return "" }
        if signedMarkFrame?.contains(point) == true { return Self.signedMarkToolTip }
        guard let index = toolTipFrames.firstIndex(where: { $0.contains(point) }), index < content.badges.count else { return "" }
        return content.badges[index].spokenTitle
    }
}

/// Where the parts of a row go, which drawing it and finding what the pointer
/// is over both need.
struct CommitRowLayout {
    struct Column {
        var text: String?
        var x: CGFloat
        var width: CGFloat
        var style: CommitCellView.Style
        /// How many of the text's first letters are stressed, for a jj change ID.
        var stress = 0
    }

    static let graphX = inset - LaneRenderer.spacing / 2
    static let badgePadding: CGFloat = 6
    static let badgeIconGap: CGFloat = 3
    /// The space between the clouds on a badge that stands for several remotes.
    static let badgeCloudGap: CGFloat = 1
    /// The box a cloud on a badge is drawn in, which stands for Lucide's 24
    /// points at half their size (decision 134).
    static let cloudSize: CGFloat = 12
    /// How thick a cloud's line is, which is Lucide's 2 points in its box, a
    /// little heavier so that it reads at half size.
    static let cloudLineWidth: CGFloat = 1.1
    /// The space on each side of the line between a branch's name and its remote's.
    static let badgeDividerGap: CGFloat = 4
    /// The space between a short ID and the shield after it.
    static let signedMarkGap: CGFloat = 4
    /// The space between the subject and the body.
    static let bodyGap: CGFloat = 10
    /// Less room than this for the body isn't worth drawing.
    static let minimumBodyWidth: CGFloat = 60
    private static let inset: CGFloat = 14
    private static let gap: CGFloat = 10
    /// The space between a row's graph and its text.
    private static let graphGap: CGFloat = 6
    /// The room a row's subject keeps before the columns on the right give way.
    private static let minimumSubjectWidth: CGFloat = 120

    /// The columns on the right that fit.
    private(set) var columns: [Column] = []
    /// Where each badge goes, for as many of a row's badges as fit.
    private(set) var badges: [NSRect] = []
    /// Where the shield after a signed commit's short ID goes, while the
    /// short ID's column shows (decision 104).
    private(set) var signedMark: NSRect?
    private(set) var subjectX: CGFloat
    private(set) var subjectMaxX: CGFloat

    /// Where the text starts after a graph that shows `columns` columns.
    private static func textX(afterGraphColumns columns: Int) -> CGFloat {
        graphX + LaneRenderer.width(columns: columns) + graphGap
    }

    init(content: CommitRowContent, size: NSSize) {
        // The text starts after the row's own graph, so it stays in place whatever
        // other rows are in view. The graph starts so that its first column
        // lines up with the text in rows without one.
        var left = content.lanes.map { Self.textX(afterGraphColumns: $0.width) } ?? Self.inset
        var right = size.width - Self.inset

        // The columns on the right give way, starting from the author, when
        // the row is too narrow for them and some of the subject. That goes by the
        // widest a graph can be rather than this row's, so that every row shows
        // the same columns.
        let subjectRoom = Self.textX(afterGraphColumns: LaneRenderer.maxColumns) + Self.minimumSubjectWidth
        let columns: [(text: String?, width: CGFloat, style: CommitCellView.Style)] = [
            // Room for the eight digits and a signed commit's shield after
            // them, in every row, so that the columns line up (decision 104).
            (content.shortID, 76, CommitCellView.Style.shortID),
            (content.date, 120, CommitCellView.Style.detail),
            (content.author, 130, CommitCellView.Style.detail),
        ]
        // A row for uncommitted changes has nothing to put in them, and what it
        // says can be long, so its text gets their room.
        for column in columns where !content.isWorkingTree {
            guard right - column.width - Self.gap >= subjectRoom else { break }
            right -= column.width
            self.columns.append(Column(text: column.text, x: right, width: column.width, style: column.style, stress: self.columns.isEmpty ? content.shortIDStress : 0))
            right -= Self.gap
        }
        // The shield always fits after the short ID: a short ID too long for
        // both is cut short instead, as it would be anyway.
        if content.isSigned, let hash = self.columns.first, hash.text == content.shortID, let shield = CommitCellView.signedMark() {
            let room = hash.width - Self.signedMarkGap - shield.size.width
            let textWidth = min(Self.width(of: content.shortID, in: CommitCellView.Style.shortID), room)
            self.columns[0].width = textWidth
            signedMark = NSRect(x: hash.x + textWidth + Self.signedMarkGap, y: 0, width: shield.size.width, height: size.height)
        }

        for badge in content.badges {
            guard right - left > 40 else { break }
            let width = min(Self.badgeWidth(badge), right - left)
            let height: CGFloat = 18
            let frame = NSRect(x: left, y: ((size.height - height) / 2).rounded(), width: width, height: height)
            badges.append(frame)
            left = frame.maxX + 5
        }
        subjectX = left
        subjectMaxX = right
    }

    private static func badgeWidth(_ badge: CommitRowContent.Badge) -> CGFloat {
        let look = CommitCellView.BadgeLook.of(badge)
        let (name, remote) = badge.nameAndRemote
        let iconWidth = CommitCellView.icon(for: badge.kind).map { $0.size.width + badgeIconGap } ?? 0
        let clouds = CGFloat(badge.cloudCount)
        let cloudWidth = clouds == 0 ? 0 : badgeIconGap + clouds * cloudSize + (clouds - 1) * badgeCloudGap
        let remoteWidth = remote.map { badgeDividerGap + 1 + badgeDividerGap + width(of: $0, in: look.remoteStyle) } ?? 0
        return badgePadding + iconWidth + width(of: name, in: look.style) + remoteWidth + cloudWidth + badgePadding
    }

    static func width(of text: String, in style: CommitCellView.Style) -> CGFloat {
        ceil((text as NSString).size(withAttributes: style.attributes).width)
    }
}
