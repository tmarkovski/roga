import AppKit
import GitCore
import ThemeUI

/// Owns the text view that shows one file's patch, and the line numbers beside
/// it. It uses TextKit 1 with non-contiguous layout, which lays out only the
/// lines in view (decision 9). Lines go on past the view's edge unless they're
/// wrapped (decision 208).
public final class DiffTextController: NSObject {
    /// The line numbers and the text.
    public let view: NSView
    public let scrollView: NSScrollView
    let textView: DiffTextView
    private let gutter: LineNumberGutter
    private let sides: SideBySideView
    /// The buttons on a hunk's band: Discard Hunk, then Stage Hunk or Unstage Hunk
    /// at the edge, as a file's row has them. In a jj workspace, Split Hunk
    /// comes between them, and Squash Hunk is at the edge (decision 142).
    let hunkButton = HunkButton(.discard)
    let splittingHunkButton = HunkButton(.split)
    let stagingHunkButton = HunkButton(.stage)
    private var hunkButtons: [HunkButton] { [hunkButton, splittingHunkButton, stagingHunkButton] }
    /// What each hunk's band says, over the gutter and the text.
    let hunkHeaders = HunkHeaders()
    public private(set) var document: DiffDocument?
    private let wrapper = DocumentWrapper()
    /// Whether long lines are wrapped to the view, for a view on its own. A stack
    /// gives this texts that are wrapped already.
    public var wrapsLines: Bool {
        get { wrapper.isOn }
        set { wrapper.isOn = newValue }
    }
    /// Where the text being searched for is, and which match the search is at.
    private var matches: (ranges: [NSRange], current: Int?) = ([], nil)
    /// Whether the view only shows a diff, as the sample in Settings does: its
    /// text can't be selected, and it has no scrollers.
    public var isPicture = false {
        didSet {
            configureTextView()
            scrollView.hasVerticalScroller = !isPicture
            scrollView.hasHorizontalScroller = !isPicture
        }
    }

    /// Takes a hunk out of the file, by the index of its header among the patch's
    /// lines, or nil when the hunks showing can't be taken out (decision 39).
    public var discardHunk: ((Int) -> Void)? {
        didSet { updateHunkButton() }
    }

    /// Puts a hunk of an unstaged diff into the index, by the index of its header,
    /// or nil when the hunks showing can't be staged.
    public var stageHunk: ((Int) -> Void)? {
        didSet { updateHunkButton() }
    }

    /// Takes a hunk of a staged diff back out of the index, by the index of its
    /// header, or nil when the hunks showing can't be unstaged.
    public var unstageHunk: ((Int) -> Void)? {
        didSet { updateHunkButton() }
    }

    /// Moves a hunk of a jj working copy's diff into its parent, by the index
    /// of its header, or nil when the hunks showing can't go on their own.
    public var squashHunk: ((Int) -> Void)? {
        didSet { updateHunkButton() }
    }

    /// Moves a hunk of a jj working copy's diff into a change of its own, by
    /// the index of its header, or nil when the hunks showing can't go on
    /// their own.
    public var splitHunk: ((Int) -> Void)? {
        didSet { updateHunkButton() }
    }

    /// Shows the unmodified lines before a hunk, or hides them again, by the
    /// hunk's place among the patch's, from 0 (decision 189).
    public var toggleGap: ((Int) -> Void)? {
        didSet { updateHunkHeaders() }
    }

    /// The other side of the change, when this shows one side of it. The pointer
    /// over either is over the hunk in both, and its buttons are on the new side.
    weak var otherSide: DiffTextController?
    /// How much of the view's right edge is kept clear of buttons, for a scroller
    /// that isn't this view's.
    var trailingRoom: CGFloat = 0
    /// Says that the text has been given the keyboard, as by a press in it.
    public var focused: (() -> Void)? {
        get { textView.focused }
        set { textView.focused = newValue }
    }
    /// Says that the text has scrolled, either way.
    var scrolled: (() -> Void)?

    /// Does what someone asks about one of a file's conflicts, or nil when the
    /// document showing has none to resolve (decision 60).
    public var resolveConflict: ((ConflictRequest) -> Void)? {
        didSet { updateConflictCards() }
    }

    /// Which conflict's card the keys act on, and how an agent is getting on.
    public var conflictStatus = ConflictStatus() {
        didSet { if conflictStatus != oldValue { updateConflictCards() } }
    }

    /// Makes what goes around a conflict's card while an agent is working on it
    /// (decision 68). The view that's made shouldn't take clicks, since it's over
    /// the card's buttons.
    public var makeConflictOutline: (() -> NSView)?
    /// How round a conflict's card is, which what goes around it follows.
    public static let conflictCornerRadius = ConflictCardLayout.cornerRadius
    /// Makes the mark at the card's foot meanwhile.
    public var makeAgentMark: (() -> NSView)?

    /// Handles a key pressed while the text has the keyboard, and returns whether
    /// it did.
    public var keyPressed: ((NSEvent) -> Bool)? {
        get { textView.keyPressed }
        set { textView.keyPressed = newValue }
    }

    /// The cards in view, by their conflict.
    private(set) var conflictCards: [Int: ConflictCardView] = [:]
    /// The version someone clicked, which stays where it is when the versions above
    /// it fold.
    private var clickedVersion: (conflict: Int, version: ConflictVersionID)?
    /// Moves the text by some points once it shows another document, when this isn't
    /// what scrolls it.
    var shifted: ((CGFloat) -> Void)?

    /// The space above and below the text.
    private static let inset: CGFloat = 4
    /// How many lines show above a whole file's first change when the file is
    /// selected, which is as many as git puts above a hunk's.
    static let linesAboveFirstChange = 3
    /// Where the text should be scrolled to once the view has a size.
    private var waitingPosition: NSPoint?

    /// How tall the view has to be to show a patch of some lines in a code font
    /// without scrolling: a row for each, and the space above and below the text.
    public static func height(lines: Int, in font: CodeFont = .current) -> CGFloat {
        CGFloat(lines) * DiffMetrics.of(font).lineHeight + inset * 2
    }

    /// The measures of the font the document showing was built in, which say
    /// where its rows are. With no document, they're the font's in use.
    private var metrics: DiffMetrics {
        document?.metrics ?? .current
    }

    override public init() {
        // Made this way, it uses TextKit 1, and it doesn't own its text system.
        // One that does would take the text with it when it went away, which a
        // later text view might be showing.
        textView = DiffTextView(frame: .zero, textContainer: nil)
        let scrollView = TilingScrollView()
        self.scrollView = scrollView
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        scrollView.documentView = textView
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true

        gutter = LineNumberGutter(textView: textView)
        sides = SideBySideView(
            gutter: gutter, scrollView: scrollView, headers: [hunkHeaders], hunkButtons: [hunkButton, splittingHunkButton, stagingHunkButton]
        )
        view = sides

        super.init()

        for button in hunkButtons {
            button.target = self
            button.action = #selector(hunkButtonPressed)
        }
        sides.pointerChanged = { [weak self] in
            self?.updateHunkButton()
            self?.otherSide?.updateHunkButton()
            self?.hoverConflictCards()
        }
        sides.isOnGap = { [weak self] point in self?.gap(atWindowPoint: point) != nil }
        sides.pressed = { [weak self] point in
            guard let self, let gap = gap(atWindowPoint: point) else { return }
            toggleGap?(gap.hunk)
        }
        sides.gapMenu = { [weak self] point in
            guard let self else { return [] }
            return hunkMenuItems(atTextY: textView.convert(point, from: nil).y)
        }
        // The scroller shows or hides as the scroll view tiles, which comes after
        // the clip view says it changed size, so the buttons that keep clear of it
        // go again once it has.
        scrollView.tiled = { [weak self] in
            self?.updateHunkButton()
            self?.updateConflictCards()
        }
        textView.menuItems = { [weak self] point in self?.hunkMenuItems(atTextY: point.y) ?? [] }
        textView.isCovered = { [weak self] point in self?.isCovered(atWindowPoint: point) ?? false }
        textView.clicked = { [weak self] point in self?.clickedText(atWindowPoint: point) }

        wrapper.columns = { [weak self] in self?.columns(for: $0) }
        wrapper.display = { [weak self] in self?.display($0, $1) }

        configureTextView()
        followMetrics()
        let clipView = scrollView.contentView
        clipView.postsFrameChangedNotifications = true
        clipView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(clipViewChangedSize), name: NSView.frameDidChangeNotification, object: clipView)
        center.addObserver(self, selector: #selector(clipViewScrolled), name: NSView.boundsDidChangeNotification, object: clipView)
    }

    @objc private func clipViewChangedSize() {
        updateTextSize()
        wrapper.follow()
        if let position = waitingPosition, scrollView.contentSize.height > 0 {
            waitingPosition = nil
            textView.scroll(position)
        }
        updateHunkButton()
        updateConflictCards()
    }

    /// Makes this one of many files in one scroll. The view is only as tall as
    /// the part of the file in sight, so the stack does the scrolling up and down,
    /// and this still scrolls sideways.
    func join(_ stack: DiffStackScrollView) {
        scrollView.hasVerticalScroller = false
        scrollView.verticalScrollElasticity = .none
        scrollView.scrollerStyle = .overlay
        (scrollView as? TilingScrollView)?.stack = stack
        textView.stack = stack
    }

    /// The gutter doesn't move with the text, so it draws again.
    @objc private func clipViewScrolled() {
        gutter.needsDisplay = true
        updateHunkButton()
        updateConflictCards()
        scrolled?()
    }

    isolated deinit {
        letGoOfDocument()
    }

    /// Shows a patch from its start, which for a whole file is a few lines
    /// above its first change.
    ///
    /// - Parameter keepingPosition: Whether the text stays scrolled to the same
    ///   place, for a newer copy of the document showing. A copy in the other
    ///   layout stays at the same line of the file.
    public func show(_ document: DiffDocument, keepingPosition: Bool = false) {
        wrapper.show(document, keepingPosition ? .newer : .another)
    }

    /// How many columns fit in the view, or nil while it has no size.
    private func columns(for document: DiffDocument) -> Int? {
        guard view.bounds.width > 0 else { return nil }
        var width = view.bounds.width
        // A scroller that takes room comes and goes with how tall the text is,
        // which wrapping changes, so its room is always left.
        if scrollView.hasVerticalScroller, scrollView.scrollerStyle == .legacy {
            width -= NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        }
        return Self.columns(for: document, in: width)
    }

    /// How many columns of a document fit in some width beside its line numbers.
    /// A conflict's card has its edge at the right of its lines.
    static func columns(for document: DiffDocument, in width: CGFloat) -> Int {
        DiffWrapping.columns(
            in: width, besideGutter: LineNumberGutter.thickness(digits: document.numberDigits, side: document.side, metrics: document.metrics),
            margin: document.hasConflicts ? ConflictCardLayout.sideMargin : 0, metrics: document.metrics
        )
    }

    private func display(_ document: DiffDocument, _ change: DocumentWrapper.Change) {
        guard document !== self.document else { return }
        let keepingPosition = change != .another
        var position = scrollView.contentView.bounds.origin
        let old = metrics
        if change == .rewrapped, let shown = self.document {
            // The same rows, so the one at the top of the view stays there.
            let y = waitingPosition?.y ?? position.y
            position = NSPoint(x: 0, y: Self.position(in: document, ofTheRowAt: y, in: shown))
        } else if !keepingPosition {
            position = Self.start(of: document)
        } else if let shown = self.document, shown.layout != document.layout, !shown.hasConflicts, !document.hasConflicts {
            // A copy in the other layout has other rows, so the same place is
            // the same line of the file.
            position.x *= document.metrics.columnWidth / old.columnWidth
            position.y = Self.position(in: document, ofTheLineAt: position.y, in: shown)
        } else if let shown = self.document, shown.wrapColumns != nil || document.wrapColumns != nil, shown.rowCount == document.rowCount {
            position = NSPoint(x: 0, y: Self.position(in: document, ofTheRowAt: position.y, in: shown))
        } else if old !== document.metrics {
            // A copy in another font has rows of another height, so the same place
            // is the same row and column rather than the same distance.
            position.x *= document.metrics.columnWidth / old.columnWidth
            position.y = (position.y * document.metrics.lineHeight / old.lineHeight).rounded()
        }
        if keepingPosition, let shift = shiftForClickedVersion(to: document) {
            if let shifted { shifted(shift) } else { position.y = max(0, position.y + shift) }
        }
        clickedVersion = nil
        // The selection is a place in the old text, which the new one may not have.
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        letGoOfDocument()
        self.document = document
        gutter.document = document
        followMetrics()
        view.needsLayout = true
        // An earlier view may still have this document, when a window goes to
        // another worktree and back.
        document.container.textView?.textContainer = nil
        document.container.textView = textView
        mark()
        configureTextView()
        textView.sizeToFit()
        updateTextSize()
        textView.needsDisplay = true
        textView.scroll(position)
        // A view that hasn't been given its size yet can't scroll, so the text
        // goes there once it has one.
        waitingPosition = scrollView.contentSize.height > 0 ? nil : position
        updateHunkButton()
        updateConflictCards()
    }

    /// Where a document that's just been selected starts. Hunks start at the
    /// top. A whole file starts a few lines above its first change, because
    /// the top of a long file can be a long way from one (decision 74).
    static func start(of document: DiffDocument) -> NSPoint {
        guard document.layout == .inline, let row = document.firstChangedRow, row > linesAboveFirstChange else { return .zero }
        return NSPoint(x: 0, y: inset + document.top(ofRow: row - linesAboveFirstChange))
    }

    /// How far down a document in the other layout has to be scrolled to stay
    /// at the same line of the file (decision 74). It goes by the first line of
    /// the file in view, which stays as far from the top of the view as it was.
    /// When that line isn't in the hunks, the hunk that comes next starts at
    /// the top instead, and so does a hunk whose first line it is.
    static func position(in document: DiffDocument, ofTheLineAt y: CGFloat, in shown: DiffDocument) -> CGFloat {
        // How many lines are above the view, which is a part of one when a line
        // is cut off at the top.
        let linesAbove = (y - inset) / shown.metrics.lineHeight
        guard let anchor = shown.fileRow(atOrAfter: shown.row(atY: y - inset)) else { return 0 }
        var (row, isExact) = document.row(showing: shown.lines[anchor])
        var linesBelowTop = isExact ? CGFloat(shown.visualLine(ofRow: anchor)) - linesAbove : 0
        // A hunk's first line at the top of the view brings the hunk's band
        // with it, which would otherwise be just out of view.
        if isExact, linesBelowTop <= 0, row > 0, document.lines[row - 1].kind == .hunkHeader {
            while row > 0, document.lines[row - 1].kind == .hunkHeader {
                row -= 1
            }
            linesBelowTop = 0
        }
        let position = inset + (CGFloat(document.visualLine(ofRow: row)) - linesBelowTop) * document.metrics.lineHeight
        // The first row has the space above the text over it, which shows
        // when the text is at its start.
        return position <= inset ? 0 : position.rounded()
    }

    /// Sets what depends on the font: how far a step of scrolling goes, and how
    /// tall a hunk's buttons can be on its band.
    private func followMetrics() {
        scrollView.verticalLineScroll = metrics.lineHeight
        scrollView.horizontalLineScroll = metrics.columnWidth * 4
        for button in hunkButtons {
            button.height = HunkBand.buttonHeight(lineHeight: metrics.lineHeight)
        }
    }

    /// A text view that's going away takes its text container with it, so it
    /// has to give up one that another text view may go on to show. The text
    /// view and the container each keep a pointer to the other.
    private func letGoOfDocument() {
        guard let container = document?.container, container.textView === textView else { return }
        textView.textContainer = nil
        container.textView = nil
    }

    // MARK: Hunks

    /// The first row of the band of the hunk at a height in the text view. Every line
    /// is the same height, so this takes no layout, however long the patch is.
    func hunkHeader(atTextY y: CGFloat) -> Int? {
        document.flatMap { $0.hunkHeader(atRow: $0.row(atY: y - textView.textContainerOrigin.y)) }
    }

    /// Shows the buttons for the hunk under the pointer, on its band, and at the edge
    /// of the view, so that they stay put as the text scrolls sideways.
    private func updateHunkButton() {
        let isPointerInside = sides.isPointerInside || otherSide?.sides.isPointerInside == true
        guard isPointerInside, let window = view.window else {
            for button in hunkButtons {
                button.isHidden = true
                button.isHovering = false
            }
            updateHunkHeaders()
            return
        }
        let pointer = window.mouseLocationOutsideOfEventStream
        showHunkButtons(atTextY: textView.convert(pointer, from: nil).y)
        let inView = view.convert(pointer, from: nil)
        for button in hunkButtons {
            button.isHovering = !button.isHidden && button.frame.contains(inView)
        }
    }

    /// What can be done to a hunk of the diff showing, in the order its buttons
    /// go along the band.
    private var hunkCommands: [HunkButton.Command] {
        // With the two sides beside each other, the buttons are at the right edge
        // of both.
        if document?.side == .old { return [] }
        var commands: [HunkButton.Command] = []
        if discardHunk != nil { commands.append(.discard) }
        if splitHunk != nil { commands.append(.split) }
        if stageHunk != nil {
            commands.append(.stage)
        } else if unstageHunk != nil {
            commands.append(.unstage)
        } else if squashHunk != nil {
            commands.append(.squash)
        }
        return commands
    }

    /// Shows the buttons for the hunk at a height in the text view, if something can
    /// be done to it and its band is in view. They go in the band below its gap,
    /// above its line, and they say which hunk by its header's place in the patch.
    func showHunkButtons(atTextY y: CGFloat) {
        let commands = hunkCommands
        guard !commands.isEmpty, let document, let row = hunkHeader(atTextY: y), let hunk = document.hunkBand(atRow: row) else {
            hideHunkButtons()
            return
        }
        let header = hunk.line
        let content = hunk.content(lineHeight: metrics.lineHeight)
        let top = textView.textContainerOrigin.y + document.top(ofRow: row) + content.top
        let band = view.convert(NSRect(x: 0, y: top, width: 1, height: content.height - 1), from: textView)
        let clip = scrollView.contentView
        let visible = view.convert(clip.bounds, from: clip)
        guard visible.minY...visible.maxY ~= band.midY else {
            hideHunkButtons()
            return
        }
        if let staging = commands.first(where: { $0 != .discard && $0 != .split }) {
            stagingHunkButton.command = staging
        }
        let shown = commands.map { command in
            switch command {
            case .discard: hunkButton
            case .split: splittingHunkButton
            case .stage, .unstage, .squash: stagingHunkButton
            }
        }
        var right = visible.maxX - max(scrollerCover(of: visible), trailingRoom) - 6
        for button in shown.reversed() {
            let size = button.size
            button.frame = NSRect(x: right - size.width, y: (band.midY - size.height / 2).rounded(), width: size.width, height: size.height)
            button.header = header
            button.isHidden = false
            right -= size.width + 4
        }
        for button in hunkButtons where !shown.contains(button) {
            button.isHidden = true
        }
        updateHunkHeaders()
    }

    private func hideHunkButtons() {
        for button in hunkButtons {
            button.isHidden = true
        }
        updateHunkHeaders()
    }

    /// Puts the header of each hunk in view on its band, from the view's left edge
    /// to the band's buttons while they show, or to the scroller. With the two
    /// sides beside each other it goes across both.
    private func updateHunkHeaders() {
        hunkHeaders.metrics = metrics
        guard let document, !document.hunkBands.isEmpty else {
            hunkHeaders.headers = []
            return
        }
        let lineHeight = metrics.lineHeight
        let origin = textView.textContainerOrigin.y
        let shown = textView.visibleRect
        let firstRow = document.row(atY: shown.minY - origin)
        let lastRow = document.row(atY: shown.maxY - origin) + 1
        let hovered = hoveredGap ?? otherSide?.hoveredGap
        // The words go on into the new side, which draws the rest of them, as if
        // the two views were one.
        let start = document.side == .new ? -(otherSide.map { view.frame.minX - $0.view.frame.minX } ?? 0) : 0
        hunkHeaders.headers = document.hunkBands.filter { $0.row + HunkBand.rowCount > firstRow && $0.row <= lastRow }.map { band in
            let content = band.content(lineHeight: lineHeight)
            let top = band.headingTop(lineHeight: lineHeight)
            let row = hunkHeaders.convert(NSRect(x: 0, y: origin + document.top(ofRow: band.row) + top, width: 1, height: lineHeight), from: textView)
            let right = if document.side == .old, let otherSide {
                otherSide.view.frame.minX - view.frame.minX + otherSide.bandEnd(line: band.line)
            } else {
                bandEnd(line: band.line)
            }
            let left = start + DiffStyle.bandInset
            return HunkHeaders.Header(
                label: band.label,
                gap: band.gap,
                isHovering: band.gap != nil && band.gap == hovered && toggleGap != nil,
                box: NSRect(x: left, y: row.minY, width: max(0, right - left), height: lineHeight),
                fill: band.gap == nil ? nil : NSRect(x: 0, y: row.minY - top + content.top, width: view.bounds.width, height: content.height),
                isBlank: document.side == .new && otherSide == nil
            )
        }
        // The old side's words end where the new side's buttons start.
        if document.side == .new { otherSide?.updateHunkHeaders() }
    }

    /// Where a band's words have to end: before its buttons while they show, or
    /// before the scroller.
    private func bandEnd(line: Int) -> CGFloat {
        if let first = hunkButtons.filter({ !$0.isHidden && $0.header == line }).map(\.frame.minX).min() { return first - 8 }
        let clip = scrollView.contentView
        let visible = view.convert(clip.bounds, from: clip)
        return visible.maxX - scrollerCover(of: visible) - 8
    }

    /// The gap whose band the pointer is on in this view.
    private var hoveredGap: HunkBand.Gap? {
        guard sides.isPointerInside, let window = view.window else { return nil }
        return gap(atWindowPoint: window.mouseLocationOutsideOfEventStream)
    }

    /// How much of the view's right edge an overlay scroller covers. That kind of
    /// scroller draws over the text rather than taking room from it, and it shows
    /// while the text scrolls or the pointer is near, so the buttons on a band stop
    /// short of it. A legacy scroller already takes its room from the clip view,
    /// and one that's hidden because the text fits covers nothing.
    private func scrollerCover(of visible: NSRect) -> CGFloat {
        guard scrollView.scrollerStyle == .overlay, let scroller = scrollView.verticalScroller, !scroller.isHidden else { return 0 }
        return max(0, visible.maxX - view.convert(scroller.frame, from: scrollView).minX)
    }

    @objc private func hunkButtonPressed(_ button: HunkButton) {
        // The next hunk moves up under the pointer, and that's not what a double-click
        // meant to take.
        guard NSApp?.currentEvent?.isRepeatedClick != true, let header = button.header else { return }
        perform(button.command, onHunkAt: header)
    }

    private func perform(_ command: HunkButton.Command, onHunkAt header: Int) {
        switch command {
        case .discard: discardHunk?(header)
        case .stage: stageHunk?(header)
        case .unstage: unstageHunk?(header)
        case .squash: squashHunk?(header)
        case .split: splitHunk?(header)
        }
    }

    /// What right-clicking a hunk offers: staging or unstaging it, then discarding it,
    /// as far as the diff showing allows.
    func hunkMenuItems(atTextY y: CGFloat) -> [NSMenuItem] {
        guard let row = hunkHeader(atTextY: y), let header = document?.hunkBand(atRow: row)?.line else { return [] }
        // The one that takes something away goes last, as in other menus.
        let commands = hunkCommands.filter { $0 != .discard } + hunkCommands.filter { $0 == .discard }
        return gapMenuItems(atTextY: y) + commands.map { command in
            let item = NSMenuItem(title: command.title, action: #selector(hunkMenuItemChosen), keyEquivalent: "")
            item.target = self
            item.tag = header
            item.representedObject = command.rawValue
            return item
        }
    }

    /// The unmodified lines whose band is at a place in the window, if a press
    /// there can show or hide them.
    private func gap(atWindowPoint point: NSPoint) -> HunkBand.Gap? {
        guard toggleGap != nil, !isCoveredByControl(atWindowPoint: point) else { return nil }
        guard let document else { return nil }
        let row = document.row(atY: textView.convert(point, from: nil).y - textView.textContainerOrigin.y)
        guard document.lines.indices.contains(row), document.lines[row].kind == .hunkHeader,
              let gap = document.hunkBand(atRow: row)?.gap, gap.count > 0
        else { return nil }
        return gap
    }

    /// Showing the lines left out before a hunk, from anywhere in the hunk.
    private func gapMenuItems(atTextY y: CGFloat) -> [NSMenuItem] {
        guard toggleGap != nil, let row = hunkHeader(atTextY: y), let gap = document?.hunkBand(atRow: row)?.gap, gap.count > 0 else { return [] }
        let item = NSMenuItem(title: (gap.isOpen ? "Hide " : "Show ") + gap.words, action: #selector(gapMenuItemChosen), keyEquivalent: "")
        item.target = self
        item.tag = gap.hunk
        return [item]
    }

    @objc private func gapMenuItemChosen(_ item: NSMenuItem) {
        toggleGap?(item.tag)
    }

    @objc private func hunkMenuItemChosen(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let command = HunkButton.Command(rawValue: raw) else { return }
        perform(command, onHunkAt: item.tag)
    }

    // MARK: Conflicts

    private func isCovered(atWindowPoint point: NSPoint) -> Bool {
        isCoveredByControl(atWindowPoint: point) || gap(atWindowPoint: point) != nil
    }

    /// A card's lines are text that can be selected, but a click on them checks the
    /// version they're in, so the pointer stays an arrow all over the card.
    private func isCoveredByControl(atWindowPoint point: NSPoint) -> Bool {
        let inView = view.convert(point, from: nil)
        if hunkButtons.contains(where: { !$0.isHidden && $0.frame.contains(inView) }) { return true }
        return conflictCards.values.contains { !$0.isHidden && $0.frame.contains(inView) }
    }

    /// Puts each conflict's card over its rows, as wide as the view, so that its
    /// names and buttons stay put as the text scrolls sideways. The cards have no
    /// checks and no buttons while the conflicts can't be resolved from here.
    func updateConflictCards() {
        guard let document, let conflicts = document.conflicts else {
            conflictCards.values.forEach { $0.removeFromSuperview() }
            conflictCards = [:]
            return
        }
        let clip = scrollView.contentView
        let visible = view.convert(clip.bounds, from: clip)
        let origin = textView.textContainerOrigin.y
        let shown = textView.visibleRect
        let firstRow = Int(((shown.minY - origin) / metrics.lineHeight).rounded(.down))
        let lastRow = Int(((shown.maxY - origin) / metrics.lineHeight).rounded(.up))
        // One that's being written in stays, so that it keeps the keyboard.
        let layouts = document.placedCards.filter { layout in
            layout.rows.upperBound > firstRow && layout.rows.lowerBound <= lastRow || layout.card.draft != nil
        }
        let inView = Set(layouts.map(\.conflict))
        for (conflict, card) in conflictCards where !inView.contains(conflict) {
            card.removeFromSuperview()
            conflictCards[conflict] = nil
        }
        for layout in layouts {
            let card = conflictCards[layout.conflict] ?? makeConflictCard(layout, sides: conflicts.sides)
            card.show(layout, sides: conflicts.sides, metrics: metrics, status: conflictStatus, canResolve: resolveConflict != nil && layout.hasFoot)
            card.textStart = clip.convert(NSPoint(x: clip.bounds.minX, y: 0), to: view).x
            card.covered = scrollerCover(of: visible)
            let rows = view.convert(
                NSRect(x: 0, y: origin + CGFloat(layout.rows.lowerBound) * metrics.lineHeight, width: 1, height: card.height), from: textView
            )
            let frame = NSRect(x: 0, y: rows.minY, width: view.bounds.width, height: card.height)
            if card.frame != frame { card.frame = frame }
        }
        hoverConflictCards()
    }

    private func makeConflictCard(_ layout: ConflictCardLayout, sides names: ConflictSides) -> ConflictCardView {
        let card = ConflictCardView(layout, sides: names, metrics: metrics)
        card.send = { [weak self] request in
            guard let self else { return }
            if case .toggle(let conflict, let version) = request { clickedVersion = (conflict, version) }
            // The keys work on the card that was clicked. Lines being written have
            // the keyboard themselves.
            switch request {
            case .edit, .resizeDraft: break
            default: takeKeyboard()
            }
            resolveConflict?(request)
        }
        card.makeOutline = { [weak self] in self?.makeConflictOutline?() ?? NSView() }
        card.makeAgentMark = { [weak self] in self?.makeAgentMark?() ?? NSView() }
        card.giveBackKeyboard = { [weak self] in self?.takeKeyboard() }
        card.bringIntoView = { [weak self, weak card] part, line in card.map { self?.bringIntoView(part, orLine: line, of: $0) } }
        card.scrollTarget = scrollView
        conflictCards[layout.conflict] = card
        sides.addSubview(card)
        return card
    }

    /// Gives the keyboard to the text, or to the stack it's in.
    private func takeKeyboard() {
        view.window?.makeFirstResponder(textView.stack?.documentView ?? textView)
    }

    /// Scrolls no further than it takes to show a part of a card, or the line of it
    /// when the part is taller than the view.
    private func bringIntoView(_ part: NSRect, orLine line: NSRect, of card: ConflictCardView) {
        let stack = (scrollView as? TilingScrollView)?.stack
        let scrollView = stack ?? scrollView
        guard let content = scrollView.documentView else { return }
        let clip = scrollView.contentView, held = stack?.heldHeight() ?? 0
        let wanted = content.convert(part.height <= clip.bounds.height - held ? part : line, from: card)
        let y = max(min(clip.bounds.minY, wanted.minY - held), wanted.maxY - clip.bounds.height)
        guard y != clip.bounds.minY else { return }
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: y), size: clip.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    private func hoverConflictCards() {
        guard !conflictCards.isEmpty else { return }
        let pointer = sides.isPointerInside ? view.window?.mouseLocationOutsideOfEventStream : nil
        let inView = pointer.map { view.convert($0, from: nil) }.flatMap { view.bounds.contains($0) ? $0 : nil }
        for card in conflictCards.values { card.pointerMoved(to: inView.flatMap { card.frame.contains($0) ? card.convert($0, from: view) : nil }) }
    }

    /// A click on the text that selected none of it, which on a conflict's version
    /// checks it.
    private func clickedText(atWindowPoint point: NSPoint) {
        guard resolveConflict != nil else { return }
        let inView = view.convert(point, from: nil)
        guard let card = conflictCards.values.first(where: { $0.frame.contains(inView) }) else { return }
        card.clicked(at: card.convert(inView, from: view))
    }

    /// How far a newer document has to move for the version someone clicked to stay
    /// under the pointer.
    private func shiftForClickedVersion(to document: DiffDocument) -> CGFloat? {
        guard let clickedVersion, let old = self.document?.placedCards.first(where: { $0.conflict == clickedVersion.conflict }),
              let new = document.placedCards.first(where: { $0.conflict == clickedVersion.conflict }),
              let oldTop = ConflictCardView.top(of: clickedVersion.version, in: old, lineHeight: metrics.lineHeight),
              let newTop = ConflictCardView.top(of: clickedVersion.version, in: new, lineHeight: document.metrics.lineHeight)
        else { return nil }
        let shift = newTop - oldTop + CGFloat(new.rows.lowerBound) * document.metrics.lineHeight - CGFloat(old.rows.lowerBound) * metrics.lineHeight
        return shift == 0 ? nil : shift
    }

    /// Brings a conflict's card into view, for a view that does its own scrolling.
    public func reveal(conflict: Int) {
        guard let document, let row = document.row(ofConflict: conflict) else { return }
        let y = textView.textContainerOrigin.y + document.top(ofRow: row)
        let clip = scrollView.contentView
        let top = min(max(0, y - (clip.bounds.height / 4).rounded()), max(0, textView.frame.height - clip.bounds.height))
        textView.scroll(NSPoint(x: clip.bounds.minX, y: top))
    }

    /// TextKit keeps most of a text view's settings with its layout manager, so
    /// they need setting for each document.
    private func configureTextView() {
        textView.isEditable = false
        textView.isSelectable = !isPicture
        // Copying gives plain text rather than colored text.
        textView.isRichText = false
        textView.usesRuler = false
        textView.allowsUndo = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: Self.inset)
    }

    /// Marks where the text being searched for shows in the document showing,
    /// and which match the search is at.
    public func showMatches(_ matches: [NSRange], current: Int?) {
        self.matches = (matches, current)
        mark()
    }

    /// The matches are places in the document that was given last, which can still
    /// be on its way when it's being wrapped.
    private func mark() {
        guard let layoutManager = document?.layoutManager, wrapper.isCurrent,
              matches.ranges != layoutManager.matches || matches.current != layoutManager.currentMatch else { return }
        layoutManager.matches = matches.ranges
        layoutManager.currentMatch = matches.current
        textView.needsDisplay = true
    }

    /// Where a visual line starts, from the top of the view when it shows all of its
    /// text.
    static func top(ofLine line: Int, in font: CodeFont) -> CGFloat {
        inset + CGFloat(line) * DiffMetrics.of(font).lineHeight
    }

    /// How far down a copy that's wrapped somewhere else has to be scrolled to have
    /// the same row at the top.
    static func position(in document: DiffDocument, ofTheRowAt y: CGFloat, in shown: DiffDocument) -> CGFloat {
        y <= inset ? y : (inset + document.y(of: shown.place(atY: y - inset))).rounded()
    }

    /// Brings the match the search is at into view, with some of what's around it.
    public func scrollToCurrentMatch() {
        guard let document, let match = currentMatch else { return }
        let glyphs = document.layoutManager.glyphRange(forCharacterRange: match, actualCharacterRange: nil)
        let origin = textView.textContainerOrigin
        let rect = document.layoutManager.boundingRect(forGlyphRange: glyphs, in: document.container)
            .offsetBy(dx: origin.x, dy: origin.y)
        textView.scrollToVisible(rect.insetBy(dx: -metrics.columnWidth * 8, dy: -metrics.lineHeight * 3))
    }

    /// Selects the match the search is at, and gives the text the keyboard,
    /// for when the search closes.
    public func endFind() {
        if let currentMatch { textView.setSelectedRange(currentMatch) }
        textView.window?.makeFirstResponder(textView)
    }

    private var currentMatch: NSRange? {
        guard let layoutManager = document?.layoutManager, let current = layoutManager.currentMatch else { return nil }
        return layoutManager.matches[current]
    }

    /// Makes the text as wide as its longest line, or as the view if that's
    /// wider, since the lines' backgrounds fill it.
    private func updateTextSize() {
        let visible = scrollView.contentSize
        let width = CGFloat(document?.columns ?? 0) * metrics.columnWidth + DiffStyle.textPadding * 2
        textView.minSize = NSSize(width: 0, height: visible.height)
        textView.setFrameSize(NSSize(width: max(width, visible.width), height: max(textView.frame.height, visible.height)))
    }
}

/// A scroll view that says when it has laid out its scrollers, and so whether an
/// overlay scroller is showing.
private final class TilingScrollView: NSScrollView {
    var tiled: (() -> Void)?

    override func tile() {
        super.tile()
        tiled?()
    }

    /// The scroll that this file is one of many in, which takes the pointer's
    /// scrolling up and down.
    weak var stack: DiffStackScrollView?

    override func scrollWheel(with event: NSEvent) {
        if let stack, !stack.leavesSideways(event, canScroll: canScrollSideways) {
            stack.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    private var canScrollSideways: Bool {
        (documentView?.frame.width ?? 0) > contentView.bounds.width + 0.5
    }
}

/// Puts the gutter on the left and the text in the rest, and the hunks' headers and
/// buttons and the conflicts' cards over those, where they don't scroll sideways. It
/// says when the pointer moves over any of it.
private final class SideBySideView: NSView {
    private let gutter: LineNumberGutter
    private let scrollView: NSScrollView
    /// What's drawn over the gutter and the text, as wide as both.
    private let headers: [NSView]
    /// Says that the pointer moved, or came or went.
    var pointerChanged: () -> Void = {}
    private(set) var isPointerInside = false
    /// Whether a place in the window is on a band that opens or closes a gap.
    var isOnGap: (NSPoint) -> Bool = { _ in false }
    /// Opens or closes the gap at a place in the window.
    var pressed: (NSPoint) -> Void = { _ in }
    /// What right-clicking a gap's band offers.
    var gapMenu: (NSPoint) -> [NSMenuItem] = { _ in [] }

    init(gutter: LineNumberGutter, scrollView: NSScrollView, headers: [NSView], hunkButtons: [HunkButton]) {
        self.gutter = gutter
        self.scrollView = scrollView
        self.headers = headers
        super.init(frame: .zero)
        // A band cut off at the top would otherwise put its buttons over the header.
        clipsToBounds = true
        addSubview(gutter)
        addSubview(scrollView)
        for view in headers {
            addSubview(view)
        }
        for button in hunkButtons {
            addSubview(button)
        }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        ))
    }

    /// A press on a gap's band comes here, whether it's over the gutter or the
    /// text, so that it doesn't start a selection.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let hit, hit !== self, !(hit is HunkButton), let superview, isOnGap(superview.convert(point, to: nil)) else { return hit }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard isOnGap(event.locationInWindow) else { return super.mouseDown(with: event) }
        pressed(event.locationInWindow)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let items = gapMenu(event.locationInWindow)
        guard !items.isEmpty else { return super.menu(for: event) }
        let menu = NSMenu()
        menu.allowsContextMenuPlugIns = false
        items.forEach(menu.addItem)
        return menu
    }

    /// Whether the scroll view has an event that came from here, which it hands
    /// back when it can't scroll that way.
    private var isScrolling = false

    /// Scrolling over the line numbers or a band scrolls the text too.
    override func scrollWheel(with event: NSEvent) {
        guard !isScrolling else { return super.scrollWheel(with: event) }
        isScrolling = true
        scrollView.scrollWheel(with: event)
        isScrolling = false
    }

    override func mouseEntered(with event: NSEvent) {
        isPointerInside = true
        pointerChanged()
    }

    override func mouseMoved(with event: NSEvent) {
        isPointerInside = true
        pointerChanged()
    }

    override func mouseExited(with event: NSEvent) {
        isPointerInside = false
        pointerChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("This view isn't loaded from files")
    }

    override func layout() {
        super.layout()
        let thickness = gutter.thickness
        gutter.frame = NSRect(x: 0, y: 0, width: thickness, height: bounds.height)
        // Before the scroll view, because sizing it places the headers at once,
        // in their view's own coordinates, which have to be the new ones by then.
        for view in headers {
            view.frame = bounds
        }
        scrollView.frame = NSRect(x: thickness, y: 0, width: max(0, bounds.width - thickness), height: bounds.height)
    }
}
