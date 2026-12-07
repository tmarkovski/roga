import AppKit
import GitCore
import ThemeUI

/// Owns the text view that shows one file's patch, and the line numbers beside
/// it. It uses TextKit 1 with non-contiguous layout, which lays out only the
/// lines in view, and doesn't wrap lines (decision 9).
public final class DiffTextController: NSObject {
    /// The line numbers and the text.
    public let view: NSView
    public let scrollView: NSScrollView
    private let textView: DiffTextView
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
    /// What each side of a conflict is, over the gutter and the text.
    let conflictSideLabels = ConflictSideLabels()
    public private(set) var document: DiffDocument?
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

    /// Resolves one of a file's conflicts, or puts one back, or nil when the
    /// document showing has none to resolve (decision 60).
    public var resolveConflict: ((ConflictRequest) -> Void)? {
        didSet { updateConflictBars() }
    }

    /// Makes what goes around each unresolved conflict in view, while an agent is
    /// working on them, or nil while none is (decision 68). The view that's made
    /// shouldn't take clicks, since it sits over the conflict's buttons.
    public var makeConflictOutline: (() -> NSView)? {
        didSet {
            conflictOutlines.forEach { $0.removeFromSuperview() }
            conflictOutlines = []
            updateConflictOutlines()
        }
    }

    /// The bars on the conflicts' bands in view, and spare ones, which stay
    /// rather than being made again as the text scrolls.
    private var conflictBars: [ConflictBar] = []
    /// What's around the unresolved conflicts in view, and spare ones.
    private var conflictOutlines: [NSView] = []
    /// Where someone is writing the lines that resolve a conflict.
    private var editor: NSPopover?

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
    /// How far a conflict's outline stays from the view's sides, so that the
    /// light's glow isn't cut off along them.
    static let outlineInset: CGFloat = 2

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
            gutter: gutter, scrollView: scrollView, headers: [hunkHeaders, conflictSideLabels], hunkButtons: [hunkButton, splittingHunkButton, stagingHunkButton]
        )
        view = sides

        super.init()

        for button in hunkButtons {
            button.target = self
            button.action = #selector(hunkButtonPressed)
        }
        sides.pointerChanged = { [weak self] in self?.updateHunkButton() }
        // The scroller shows or hides as the scroll view tiles, which comes after
        // the clip view says it changed size, so the buttons that keep clear of it
        // go again once it has.
        scrollView.tiled = { [weak self] in
            self?.updateHunkButton()
            self?.updateConflictBars()
        }
        textView.menuItems = { [weak self] point in self?.hunkMenuItems(atTextY: point.y) ?? [] }
        textView.isCovered = { [weak self] point in self?.isCovered(atWindowPoint: point) ?? false }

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
        if let position = waitingPosition, scrollView.contentSize.height > 0 {
            waitingPosition = nil
            textView.scroll(position)
        }
        updateHunkButton()
        updateConflictBars()
    }

    /// The gutter doesn't move with the text, so it draws again.
    @objc private func clipViewScrolled() {
        gutter.needsDisplay = true
        updateHunkButton()
        updateConflictBars()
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
        guard document !== self.document else { return }
        var position = scrollView.contentView.bounds.origin
        let old = metrics
        if !keepingPosition {
            position = Self.start(of: document)
        } else if let shown = self.document, shown.layout != document.layout, !shown.hasConflicts, !document.hasConflicts {
            // A copy in the other layout has other rows, so the same place is
            // the same line of the file.
            position.x *= document.metrics.columnWidth / old.columnWidth
            position.y = Self.position(in: document, ofTheLineAt: position.y, in: shown)
        } else if old !== document.metrics {
            // A copy in another font has rows of another height, so the same place
            // is the same row and column rather than the same distance.
            position.x *= document.metrics.columnWidth / old.columnWidth
            position.y = (position.y * document.metrics.lineHeight / old.lineHeight).rounded()
        }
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
        configureTextView()
        textView.sizeToFit()
        updateTextSize()
        textView.needsDisplay = true
        textView.scroll(position)
        // A view that hasn't been given its size yet can't scroll, so the text
        // goes there once it has one.
        waitingPosition = scrollView.contentSize.height > 0 ? nil : position
        updateHunkButton()
        editor?.close()
        updateConflictBars()
    }

    /// Where a document that's just been selected starts. Hunks start at the
    /// top. A whole file starts a few lines above its first change, because
    /// the top of a long file can be a long way from one (decision 74).
    static func start(of document: DiffDocument) -> NSPoint {
        guard document.layout == .inline, let row = document.firstChangedRow, row > linesAboveFirstChange else { return .zero }
        return NSPoint(x: 0, y: inset + CGFloat(row - linesAboveFirstChange) * document.metrics.lineHeight)
    }

    /// How far down a document in the other layout has to be scrolled to stay
    /// at the same line of the file (decision 74). It goes by the first line of
    /// the file in view, which stays as far from the top of the view as it was.
    /// When that line isn't in the hunks, the hunk that comes next starts at
    /// the top instead, and so does a hunk whose first line it is.
    static func position(in document: DiffDocument, ofTheLineAt y: CGFloat, in shown: DiffDocument) -> CGFloat {
        // How many rows are above the view, which is a part of one when a row
        // is cut off at the top.
        let rowsAbove = (y - inset) / shown.metrics.lineHeight
        guard let anchor = shown.fileRow(atOrAfter: Int(rowsAbove.rounded(.down))) else { return 0 }
        var (row, isExact) = document.row(showing: shown.lines[anchor])
        var rowsBelowTop = isExact ? CGFloat(anchor) - rowsAbove : 0
        // A hunk's first line at the top of the view brings the hunk's band
        // with it, which would otherwise be just out of view.
        if isExact, rowsBelowTop <= 0, row > 0, document.lines[row - 1].kind == .hunkHeader {
            while row > 0, document.lines[row - 1].kind == .hunkHeader {
                row -= 1
            }
            rowsBelowTop = 0
        }
        let position = inset + (CGFloat(row) - rowsBelowTop) * document.metrics.lineHeight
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

    /// The first row of the band of the hunk at a height in the text view. Every row
    /// is the same height, so this takes no layout, however long the patch is.
    func hunkHeader(atTextY y: CGFloat) -> Int? {
        let row = ((y - textView.textContainerOrigin.y) / metrics.lineHeight).rounded(.down)
        return document?.hunkHeader(atRow: Int(row))
    }

    /// Shows the buttons for the hunk under the pointer, on its band, and at the edge
    /// of the view, so that they stay put as the text scrolls sideways.
    private func updateHunkButton() {
        guard sides.isPointerInside, let window = view.window else {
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
        guard !commands.isEmpty, let row = hunkHeader(atTextY: y), let header = document?.hunkBand(atRow: row)?.line else {
            hideHunkButtons()
            return
        }
        let content = HunkBand.content(lineHeight: metrics.lineHeight)
        let top = textView.textContainerOrigin.y + CGFloat(row) * metrics.lineHeight + content.top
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
        var right = visible.maxX - scrollerCover(of: visible) - 6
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
    /// to the band's buttons while they show, or to the scroller.
    private func updateHunkHeaders() {
        hunkHeaders.metrics = metrics
        guard let document, !document.hunkBands.isEmpty else {
            hunkHeaders.headers = []
            return
        }
        let lineHeight = metrics.lineHeight
        let origin = textView.textContainerOrigin.y
        let shown = textView.visibleRect
        let firstRow = Int(((shown.minY - origin) / lineHeight).rounded(.down))
        let lastRow = Int(((shown.maxY - origin) / lineHeight).rounded(.up))
        let clip = scrollView.contentView
        let visible = view.convert(clip.bounds, from: clip)
        let end = visible.maxX - scrollerCover(of: visible) - 8
        let buttons = hunkButtons.filter { !$0.isHidden }
        let top = HunkBand.headingTop(lineHeight: lineHeight)
        hunkHeaders.headers = document.hunkBands.filter { $0.row + HunkBand.rowCount > firstRow && $0.row <= lastRow }.map { band in
            let row = hunkHeaders.convert(NSRect(x: 0, y: origin + CGFloat(band.row) * lineHeight + top, width: 1, height: lineHeight), from: textView)
            let onBand = buttons.filter { $0.header == band.line }.map(\.frame.minX)
            let right = onBand.min().map { $0 - 8 } ?? end
            return HunkHeaders.Header(
                label: band.label,
                box: NSRect(x: DiffStyle.bandInset, y: row.minY, width: max(0, right - DiffStyle.bandInset), height: lineHeight)
            )
        }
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
        return commands.map { command in
            let item = NSMenuItem(title: command.title, action: #selector(hunkMenuItemChosen), keyEquivalent: "")
            item.target = self
            item.tag = header
            item.representedObject = command.rawValue
            return item
        }
    }

    @objc private func hunkMenuItemChosen(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let command = HunkButton.Command(rawValue: raw) else { return }
        perform(command, onHunkAt: item.tag)
    }

    // MARK: Conflicts

    private func isCovered(atWindowPoint point: NSPoint) -> Bool {
        let inView = view.convert(point, from: nil)
        let controls: [NSView] = conflictBars + hunkButtons
        return controls.contains { !$0.isHidden && $0.frame.contains(inView) }
    }

    /// Puts a bar on each conflict's band in view, as wide as the view, so that its
    /// label and buttons stay put as the text scrolls sideways. A bar has no buttons
    /// while the conflicts can't be resolved from here.
    func updateConflictBars() {
        updateConflictOutlines()
        updateConflictSideLabels()
        guard let document, let conflicts = document.conflicts, !document.conflictBands.isEmpty else {
            conflictBars.forEach { $0.isHidden = true }
            return
        }
        let clip = scrollView.contentView
        let visible = view.convert(clip.bounds, from: clip)
        let origin = textView.textContainerOrigin.y
        let shown = textView.visibleRect
        let firstRow = Int(((shown.minY - origin) / metrics.lineHeight).rounded(.down))
        let lastRow = Int(((shown.maxY - origin) / metrics.lineHeight).rounded(.up))
        let bands = document.conflictBands.filter { $0.row + ConflictBand.rowCount > firstRow && $0.row <= lastRow }
        let count = document.conflictBands.count
        while conflictBars.count < bands.count {
            let bar = ConflictBar()
            bar.onAction = { [weak self] bar, action, button in self?.conflictAction(action, of: bar, from: button) }
            bar.scrollTarget = scrollView
            sides.addSubview(bar)
            conflictBars.append(bar)
        }
        for (index, bar) in conflictBars.enumerated() {
            guard index < bands.count else {
                bar.isHidden = true
                continue
            }
            let band = bands[index]
            bar.show(band, sides: conflicts.sides, of: count, canResolve: resolveConflict != nil)
            let top = origin + CGFloat(band.row) * metrics.lineHeight
            let row = view.convert(NSRect(x: 0, y: top, width: 1, height: ConflictBar.height(lineHeight: metrics.lineHeight)), from: textView)
            bar.place(in: NSRect(x: 0, y: row.minY, width: visible.maxX, height: row.height), covered: scrollerCover(of: visible))
            bar.isHidden = row.maxY <= visible.minY || row.minY >= visible.maxY
        }
    }

    /// Puts what each side in view is on the row above its lines, from the view's
    /// left edge to the scroller.
    private func updateConflictSideLabels() {
        guard let document, let conflicts = document.conflicts, !conflicts.labels.isEmpty else {
            conflictSideLabels.labels = []
            return
        }
        let lineHeight = metrics.lineHeight
        let origin = textView.textContainerOrigin.y
        let shown = textView.visibleRect
        let firstRow = Int(((shown.minY - origin) / lineHeight).rounded(.down))
        let lastRow = Int(((shown.maxY - origin) / lineHeight).rounded(.up))
        let clip = scrollView.contentView
        let visible = view.convert(clip.bounds, from: clip)
        let end = visible.maxX - scrollerCover(of: visible) - 8
        conflictSideLabels.labels = conflicts.labels.filter { firstRow...lastRow ~= $0.key }.sorted { $0.key < $1.key }.map { row, label in
            let box = conflictSideLabels.convert(NSRect(x: 0, y: origin + CGFloat(row) * lineHeight, width: 1, height: lineHeight), from: textView)
            return ConflictSideLabels.Label(
                label: label,
                box: NSRect(x: DiffStyle.bandInset, y: box.minY, width: max(0, end - DiffStyle.bandInset), height: lineHeight)
            )
        }
    }

    /// Puts an outline around each unresolved conflict in view: the whole section,
    /// line numbers included, as wide as the view whichever way the text is
    /// scrolled sideways, and cut off where it runs past the view's top or bottom.
    private func updateConflictOutlines() {
        guard let make = makeConflictOutline, let document else {
            conflictOutlines.forEach { $0.isHidden = true }
            return
        }
        let origin = textView.textContainerOrigin.y
        let shown = textView.visibleRect
        let firstRow = Int(((shown.minY - origin) / metrics.lineHeight).rounded(.down))
        let lastRow = Int(((shown.maxY - origin) / metrics.lineHeight).rounded(.up))
        let blocks = document.unresolvedConflictRows.filter { $0.upperBound > firstRow && $0.lowerBound <= lastRow }
        while conflictOutlines.count < blocks.count {
            let outline = make()
            // Under the bars and the hunk's button, which it mustn't draw across.
            sides.addSubview(outline, positioned: .above, relativeTo: scrollView)
            conflictOutlines.append(outline)
        }
        for (index, outline) in conflictOutlines.enumerated() {
            guard index < blocks.count else {
                outline.isHidden = true
                continue
            }
            let rows = blocks[index]
            // It starts at the top of the conflict's band, which has no gap above it.
            let block = view.convert(
                NSRect(x: 0, y: origin + CGFloat(rows.lowerBound) * metrics.lineHeight, width: 1, height: CGFloat(rows.count) * metrics.lineHeight),
                from: textView
            )
            outline.frame = NSRect(x: Self.outlineInset, y: block.minY, width: max(view.bounds.width - 2 * Self.outlineInset, 0), height: block.height)
            outline.isHidden = false
        }
    }

    private func conflictAction(_ action: ConflictBar.Action, of bar: ConflictBar, from button: NSButton) {
        switch action {
        case .keep(let choice): resolveConflict?(.choose(bar.conflict, choice))
        case .undo: resolveConflict?(.undo(bar.conflict))
        case .showSides(let shows): resolveConflict?(.showSides(bar.conflict, shows))
        case .edit: edit(bar.conflict, from: button)
        }
    }

    /// Opens a box for writing the lines that resolve a conflict, under its Edit…
    /// button, starting with both sides.
    private func edit(_ conflict: Int, from button: NSButton) {
        guard let document, let text = document.conflicts?.edits[conflict] else { return }
        editor?.close()
        let count = document.conflictBands.count
        let controller = ConflictEditor(heading: "Conflict \(conflict + 1) of \(count)", text: text)
        let popover = NSPopover()
        popover.contentViewController = controller
        popover.behavior = .transient
        controller.onFinish = { [weak self, weak popover] text in
            popover?.close()
            guard let self, let text, self.document === document else { return }
            self.resolveConflict?(.choose(conflict, .lines(ConflictedFile.lines(typed: text))))
        }
        editor = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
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
        guard let layoutManager = document?.layoutManager,
              matches != layoutManager.matches || current != layoutManager.currentMatch else { return }
        layoutManager.matches = matches
        layoutManager.currentMatch = current
        textView.needsDisplay = true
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
}

/// Puts the gutter on the left and the text in the rest, and the hunks' headers and
/// buttons and the conflicts' sides' names over those, where they don't scroll. It
/// says when the pointer moves over any of it.
private final class SideBySideView: NSView {
    private let gutter: LineNumberGutter
    private let scrollView: NSScrollView
    /// What's drawn over the gutter and the text, as wide as both.
    private let headers: [NSView]
    /// Says that the pointer moved, or came or went.
    var pointerChanged: () -> Void = {}
    private(set) var isPointerInside = false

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
