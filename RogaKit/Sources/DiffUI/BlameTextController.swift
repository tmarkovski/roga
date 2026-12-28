import AppKit
import GitCore
import ThemeUI

/// Lines of a file, one after another, that one commit last changed, as the
/// gutter of a blame shows them.
public struct BlameBlock: Hashable {
    /// The rows it takes, counting from 0.
    public var rows: Range<Int>
    /// The commit, or nil for lines nobody has committed yet.
    public var commit: ObjectID?
    public var subject: String
    public var date: String
    public var shortID: String
    public var author: String
    /// How old the commit is among the file's, from 0 for the newest to
    /// `ages - 1` for the oldest, which sets how dark its bar is.
    public var age: Int
    /// A small picture before the author, such as the one for an agent's commit.
    public var mark: NSImage?

    public init(
        rows: Range<Int>,
        commit: ObjectID?,
        subject: String,
        date: String = "",
        shortID: String = "",
        author: String = "",
        age: Int = 0,
        mark: NSImage? = nil
    ) {
        self.rows = rows
        self.commit = commit
        self.subject = subject
        self.date = date
        self.shortID = shortID
        self.author = author
        self.age = age
        self.mark = mark
    }

    /// Whether the lines are ones nobody has committed yet.
    public var isUncommitted: Bool { commit == nil }

    /// How many shades the bars take, from the newest commits to the oldest.
    public static let ages = 6
}

/// Shows a file with who last changed each line: the file's
/// lines in a text view like a diff's, and a gutter beside them that says which
/// commit each block of lines came from, with each line's number and a bar whose
/// shade says how old the commit is. The lines that the version showing changed
/// are green, as they are in its diff.
public final class BlameTextController: NSObject {
    /// The gutter and the text.
    public let view: NSView
    public let scrollView: NSScrollView
    private let textView: DiffTextView
    private let gutter: BlameGutter
    public private(set) var document: DiffDocument?
    private let wrapper = DocumentWrapper()
    /// Whether long lines are wrapped to the view (decision 208).
    public var wrapsLines: Bool {
        get { wrapper.isOn }
        set { wrapper.isOn = newValue }
    }

    /// The blocks, in the order of their rows. Rows that git hasn't placed yet
    /// are in none.
    public var blocks: [BlameBlock] {
        get { gutter.blocks }
        set {
            gutter.blocks = newValue
            textView.needsDisplay = true
        }
    }

    /// The block that's selected, as while its popover shows, by its index.
    public var selectedBlock: Int? {
        get { gutter.selectedBlock }
        set {
            gutter.selectedBlock = newValue
            textView.needsDisplay = true
        }
    }

    /// The commit whose blocks are lit, because the pointer is over its row in
    /// history, or nil for none. The uncommitted lines are lit by `.some(nil)`.
    public var litCommit: ObjectID?? {
        get { gutter.litCommit }
        set { gutter.litCommit = newValue }
    }

    /// Says which block the pointer is over, by its index, or nil when it
    /// leaves them.
    public var pointedAtBlock: ((Int?) -> Void)? {
        get { gutter.pointedAtBlock }
        set { gutter.pointedAtBlock = newValue }
    }

    /// Says that a block was clicked, by its index, with the view and the
    /// rectangle in it that a popover for it should point at.
    public var clickedBlock: ((Int, NSView, NSRect) -> Void)? {
        get { gutter.clickedBlock }
        set { gutter.clickedBlock = newValue }
    }

    /// The space above and below the text, as in a diff.
    private static let inset: CGFloat = 4
    /// Where the text should be scrolled to once the view has a size.
    private var waitingPosition: NSPoint?

    private var metrics: DiffMetrics {
        document?.metrics ?? .current
    }

    override public init() {
        textView = DiffTextView(frame: .zero, textContainer: nil)
        let scrollView = NSScrollView()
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

        gutter = BlameGutter(textView: textView, scrollView: scrollView)
        view = BlameSidesView(gutter: gutter, scrollView: scrollView)
        super.init()

        wrapper.columns = { [weak self] in self?.columns(for: $0) }
        wrapper.display = { [weak self] in self?.display($0, $1) }
        configureTextView()
        let clipView = scrollView.contentView
        clipView.postsFrameChangedNotifications = true
        clipView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(clipViewChangedSize), name: NSView.frameDidChangeNotification, object: clipView)
        center.addObserver(self, selector: #selector(clipViewScrolled), name: NSView.boundsDidChangeNotification, object: clipView)
        gutter.blocksChanged = { [weak self] in self?.textView.needsDisplay = true }
    }

    isolated deinit {
        letGoOfDocument()
    }

    @objc private func clipViewChangedSize() {
        updateTextSize()
        wrapper.follow()
        if let position = waitingPosition, scrollView.contentSize.height > 0 {
            waitingPosition = nil
            textView.scroll(position)
        }
    }

    @objc private func clipViewScrolled() {
        gutter.needsDisplay = true
        gutter.pointerMayHaveMoved()
    }

    /// The first row in view, counting from 0.
    public var topRow: Int {
        let y = scrollView.contentView.bounds.minY - Self.inset
        return max(0, document?.row(atVisualLine: Int((y / metrics.lineHeight).rounded())) ?? 0)
    }

    /// Shows a file's lines, with no blocks until they're given.
    ///
    /// - Parameter topRow: The row to scroll to the top of the view, or nil
    ///   to stay as far down as the text was.
    public func show(_ document: DiffDocument, topRow: Int?) {
        guard document !== wrapper.given else { return }
        shownRow = topRow ?? self.topRow
        // Its blocks come after it, for its own rows.
        gutter.blocks = []
        gutter.selectedBlock = nil
        wrapper.show(document, .another)
    }

    /// The row to have at the top of the view once the document given last shows.
    private var shownRow = 0

    /// How many columns fit in the view, or nil while it has no size.
    private func columns(for document: DiffDocument) -> Int? {
        guard view.bounds.width > 0 else { return nil }
        // Room for a scroller that takes some, as in a diff.
        let scroller = scrollView.scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        return DiffWrapping.columns(
            in: view.bounds.width - scroller, besideGutter: BlameGutter.thickness(digits: document.numberDigits, metrics: document.metrics),
            metrics: document.metrics
        )
    }

    private func display(_ document: DiffDocument, _ change: DocumentWrapper.Change) {
        guard document !== self.document else { return }
        var position = NSPoint(x: 0, y: shownRow == 0 ? 0 : Self.inset + document.top(ofRow: min(shownRow, max(document.lines.count - 1, 0))))
        if change == .rewrapped, let shown = self.document {
            position.y = DiffTextController.position(in: document, ofTheRowAt: waitingPosition?.y ?? scrollView.contentView.bounds.minY, in: shown)
        }
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        letGoOfDocument()
        self.document = document
        gutter.document = document
        document.layoutManager.rowFill = { [weak gutter] row in gutter?.fill(ofRow: row) }
        scrollView.verticalLineScroll = document.metrics.lineHeight
        scrollView.horizontalLineScroll = document.metrics.columnWidth * 4
        view.needsLayout = true
        document.container.textView?.textContainer = nil
        document.container.textView = textView
        configureTextView()
        textView.sizeToFit()
        updateTextSize()
        textView.needsDisplay = true
        textView.scroll(position)
        waitingPosition = scrollView.contentSize.height > 0 ? nil : position
    }

    /// Scrolls so that a row shows, a few rows from the top, unless it's in view.
    public func reveal(row: Int) {
        let lineHeight = metrics.lineHeight
        let y = Self.inset + (document?.top(ofRow: row) ?? 0)
        let visible = scrollView.contentView.bounds
        guard y < visible.minY || y + lineHeight > visible.maxY else { return }
        textView.scroll(NSPoint(x: visible.minX, y: max(0, y - lineHeight * 3)))
    }

    private func letGoOfDocument() {
        document?.layoutManager.rowFill = nil
        guard let container = document?.container, container.textView === textView else { return }
        textView.textContainer = nil
        container.textView = nil
    }

    private func configureTextView() {
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesRuler = false
        textView.allowsUndo = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: Self.inset)
    }

    private func updateTextSize() {
        let visible = scrollView.contentSize
        let width = CGFloat(document?.columns ?? 0) * metrics.columnWidth + DiffStyle.textPadding * 2
        textView.minSize = NSSize(width: 0, height: visible.height)
        textView.setFrameSize(NSSize(width: max(width, visible.width), height: max(textView.frame.height, visible.height)))
    }
}

/// The gutter of a blame: for each block of lines, the commit's subject and date
/// on its first row and its hash and author on its second, then each line's
/// number, and a bar whose shade goes from dark for the file's newest commit to
/// faint for its oldest, in gray so that it doesn't compete with the theme's
/// colors. A line that the version showing changed has a green bar instead.
///
/// It stays put as the text scrolls sideways, as a diff's line numbers do.
final class BlameGutter: NSView {
    /// How wide the part that describes the blocks is.
    static let blockWidth: CGFloat = 264
    private static let blockLeading: CGFloat = 12
    private static let blockTrailing: CGFloat = 10
    private static let numberGap: CGFloat = 8
    private static let barWidth: CGFloat = 4
    private static let fewestDigits = 3

    /// How wide the gutter is for numbers of some digits.
    static func thickness(digits: Int, metrics: DiffMetrics) -> CGFloat {
        (blockWidth + numberGap + CGFloat(max(digits, fewestDigits)) * metrics.digitWidth + numberGap + barWidth).rounded(.up)
    }

    private let textView: NSTextView
    private let scrollView: NSScrollView

    var document: DiffDocument? {
        didSet {
            digits = max(document?.numberDigits ?? 0, Self.fewestDigits)
            metrics = document?.metrics ?? .current
            needsDisplay = true
            superview?.needsLayout = true
        }
    }

    var blocks: [BlameBlock] = [] {
        didSet {
            if blocks != oldValue {
                hoveredBlock = nil
                needsDisplay = true
                pointerMayHaveMoved()
            }
        }
    }

    var selectedBlock: Int? {
        didSet { if selectedBlock != oldValue { needsDisplay = true } }
    }

    var litCommit: ObjectID?? {
        didSet { if litCommit != oldValue { needsDisplay = true } }
    }

    var pointedAtBlock: ((Int?) -> Void)?
    var clickedBlock: ((Int, NSView, NSRect) -> Void)?
    /// Says that what the text's rows are filled with changed.
    var blocksChanged: (() -> Void)?

    private(set) var hoveredBlock: Int? {
        didSet {
            guard hoveredBlock != oldValue else { return }
            needsDisplay = true
            blocksChanged?()
            pointedAtBlock?(hoveredBlock)
        }
    }

    private var digits = BlameGutter.fewestDigits
    private var metrics = DiffMetrics.current

    /// How wide the gutter is for the document showing.
    var thickness: CGFloat { Self.thickness(digits: digits, metrics: metrics) }

    init(textView: NSTextView, scrollView: NSScrollView) {
        self.textView = textView
        self.scrollView = scrollView
        super.init(frame: .zero)
        clipsToBounds = true
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate],
            owner: self
        ))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Blame")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Gutters aren't loaded from files")
    }

    override var isFlipped: Bool { true }

    // MARK: Where things are

    /// Where the text view's first row is in this view, as the text scrolls.
    private var top: CGFloat {
        convert(NSPoint.zero, from: textView).y + textView.textContainerOrigin.y
    }

    private func row(atY y: CGFloat) -> Int? {
        guard let document else { return nil }
        let row = document.row(atY: y - top)
        return document.lines.indices.contains(row) ? row : nil
    }

    /// The index of the block a row is in, if git has placed it yet.
    func blockIndex(atRow row: Int) -> Int? {
        var low = 0
        var high = blocks.count
        while low < high {
            let middle = (low + high) / 2
            if blocks[middle].rows.upperBound <= row { low = middle + 1 } else { high = middle }
        }
        return low < blocks.count && blocks[low].rows.contains(row) ? low : nil
    }

    private func block(at point: NSPoint) -> Int? {
        guard point.x >= 0, point.x < Self.blockWidth, let row = row(atY: point.y) else { return nil }
        return blockIndex(atRow: row)
    }

    /// Where a block's rows are in this view.
    private func rect(of block: BlameBlock) -> NSRect {
        guard let document else { return .zero }
        let start = document.top(ofRow: block.rows.lowerBound)
        return NSRect(x: 0, y: top + start, width: Self.blockWidth, height: document.top(ofRow: block.rows.upperBound) - start)
    }

    // MARK: The pointer

    override func mouseMoved(with event: NSEvent) {
        hoveredBlock = block(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        hoveredBlock = block(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        hoveredBlock = nil
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    /// Finds the block under the pointer again, since the text moved under it.
    func pointerMayHaveMoved() {
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        hoveredBlock = bounds.contains(point) ? block(at: point) : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let index = block(at: convert(event.locationInWindow, from: nil)) else { return }
        // Only the part of the block that's in view, so that the popover
        // points at something that shows.
        let shown = rect(of: blocks[index]).intersection(visibleRect)
        clickedBlock?(index, self, shown.isEmpty ? rect(of: blocks[index]) : shown)
    }

    override func scrollWheel(with event: NSEvent) {
        scrollView.scrollWheel(with: event)
    }

    // MARK: Drawing

    /// What fills a row of the text, for the block the pointer is over or the
    /// one that's selected.
    func fill(ofRow row: Int) -> NSColor? {
        guard let index = blockIndex(atRow: row) else { return nil }
        if index == selectedBlock { return Self.selection }
        if index == hoveredBlock { return Self.hover }
        return nil
    }

    private static let gutterFill = NSColor(name: nil) { @Sendable appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.03) : NSColor(white: 0, alpha: 0.025)
    }
    private static let hover = NSColor(name: nil) { @Sendable appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.075) : NSColor(white: 0, alpha: 0.075)
    }
    private static let selection = NSColor(name: nil) { @Sendable appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.11) : NSColor(white: 0, alpha: 0.11)
    }
    /// The shades of the bars, from the newest commits to the oldest.
    private static let ageShades: [NSColor] = {
        let light: [CGFloat] = [0.6, 0.45, 0.32, 0.22, 0.14, 0.08]
        let dark: [CGFloat] = [0.66, 0.48, 0.34, 0.23, 0.15, 0.09]
        return (0..<BlameBlock.ages).map { age in
            NSColor(name: nil) { @Sendable appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(white: 1, alpha: dark[age]) : NSColor(white: 0, alpha: light[age])
            }
        }
    }()
    /// What lights a block whose commit's row the pointer is over in history:
    /// the first lane's
    /// color, which every row of a file's history is in.
    private static let lit = ColorTheme.following(alpha: 0.14) { $0.lanes[0] }

    private static let subjectFont = NSFont.systemFont(ofSize: 12)
    private static let detailFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
    private static let hashFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    override func draw(_ dirtyRect: NSRect) {
        guard let document else { return }
        let lineHeight = metrics.lineHeight
        let top = top
        let first = max(0, document.row(atY: bounds.minY - top))
        let last = min(document.lines.count, document.row(atY: bounds.maxY - top) + 2)
        let blockColumn = NSRect(x: 0, y: bounds.minY, width: Self.blockWidth, height: bounds.height)
        Self.gutterFill.setFill()
        blockColumn.fill(using: .sourceOver)
        guard first < last else {
            drawSeparator()
            return
        }

        let numberRight = Self.blockWidth + Self.numberGap + CGFloat(digits) * metrics.digitWidth
        let barX = numberRight + Self.numberGap
        var glyphs: [CGGlyph] = []
        var positions: [CGPoint] = []
        var lines: [CGRect] = []
        let context = NSGraphicsContext.current?.cgContext

        for row in first..<last {
            // A row that's wrapped takes several lines, with its number on the first.
            let y = top + document.top(ofRow: row)
            let height = top + document.top(ofRow: row + 1) - y
            let rowRect = NSRect(x: 0, y: y, width: bounds.width, height: height)
            let index = blockIndex(atRow: row)
            let block = index.map { blocks[$0] }
            if let index, let block {
                if let fill = fill(ofRow: row) {
                    fill.setFill()
                    rowRect.fill(using: .sourceOver)
                } else if litCommit == .some(block.commit) {
                    Self.lit.setFill()
                    NSRect(x: 0, y: y, width: Self.blockWidth, height: height).fill(using: .sourceOver)
                }
                if row == block.rows.lowerBound, row > 0 {
                    lines.append(CGRect(x: 0, y: y, width: Self.blockWidth, height: 1))
                }
                var line = NSRect(x: 0, y: y, width: bounds.width, height: lineHeight)
                if row == block.rows.lowerBound {
                    drawFirstRow(of: block, in: line)
                    line.origin.y += lineHeight
                    // The second line can be the rest of the first row.
                    if height > lineHeight { drawSecondRow(of: block, in: line) }
                } else if row == block.rows.lowerBound + 1, document.visualLines(ofRow: block.rows.lowerBound).count == 1 {
                    drawSecondRow(of: block, in: line)
                }
            }
            // The line's number.
            var number = row + 1
            var x = numberRight
            let baseline = -(y + metrics.baseline)
            repeat {
                x -= metrics.digitWidth
                glyphs.append(metrics.digitGlyphs[number % 10])
                positions.append(CGPoint(x: x, y: baseline))
                number /= 10
            } while number > 0
            // The bar.
            let bar = NSRect(x: barX, y: y, width: Self.barWidth, height: height)
            if document.lines[row].kind == .added {
                DiffStyle.addedBar.setFill()
                bar.fill()
            } else if let block, !block.isUncommitted {
                Self.ageShades[min(max(block.age, 0), BlameBlock.ages - 1)].setFill()
                bar.fill(using: .sourceOver)
            }
        }

        if let context {
            context.saveGState()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            NSColor.tertiaryLabelColor.setFill()
            CTFontDrawGlyphs(metrics.numberFont, glyphs, positions, glyphs.count, context)
            context.restoreGState()
        }
        NSColor.separatorColor.setFill()
        for line in lines {
            line.fill(using: .sourceOver)
        }
        drawSeparator()
    }

    /// The line between the blocks and the numbers.
    private func drawSeparator() {
        NSColor.separatorColor.setFill()
        NSRect(x: Self.blockWidth - 1, y: bounds.minY, width: 1, height: bounds.height).fill(using: .sourceOver)
    }

    /// The commit's subject, and its date at the end.
    private func drawFirstRow(of block: BlameBlock, in row: NSRect) {
        var x = Self.blockLeading
        let right = Self.blockWidth - Self.blockTrailing
        if block.isUncommitted {
            // A hollow dot, as the row for uncommitted changes has in history.
            let size: CGFloat = 7
            let dot = NSRect(x: x + 0.5, y: row.midY - size / 2, width: size, height: size)
            NSColor.secondaryLabelColor.setStroke()
            let path = NSBezierPath(ovalIn: dot)
            path.lineWidth = 1.4
            path.stroke()
            x += size + 6
        }
        let date = NSAttributedString(string: block.date, attributes: [.font: Self.detailFont, .foregroundColor: NSColor.secondaryLabelColor])
        let dateWidth = block.date.isEmpty ? 0 : ceil(date.size().width)
        if dateWidth > 0 {
            draw(date, in: NSRect(x: right - dateWidth, y: row.minY, width: dateWidth, height: row.height))
        }
        let subjectRight = dateWidth > 0 ? right - dateWidth - 8 : right
        let subject = NSAttributedString(string: block.subject, attributes: [
            .font: Self.subjectFont,
            .foregroundColor: block.isUncommitted ? NSColor.secondaryLabelColor : NSColor.labelColor,
            .paragraphStyle: Self.truncating,
        ])
        draw(subject, in: NSRect(x: x, y: row.minY, width: max(0, subjectRight - x), height: row.height))
    }

    /// The commit's short hash, then the author, after a mark if it has one.
    private func drawSecondRow(of block: BlameBlock, in row: NSRect) {
        guard !block.isUncommitted else { return }
        var x = Self.blockLeading
        let right = Self.blockWidth - Self.blockTrailing
        let hash = NSAttributedString(string: block.shortID, attributes: [.font: Self.hashFont, .foregroundColor: NSColor.secondaryLabelColor])
        let hashWidth = ceil(hash.size().width)
        draw(hash, in: NSRect(x: x, y: row.minY, width: hashWidth, height: row.height))
        x += hashWidth + 6
        if let mark = block.mark {
            let size: CGFloat = 12
            let tinted = mark.copy() as? NSImage ?? mark
            tinted.isTemplate = true
            NSGraphicsContext.current?.saveGraphicsState()
            let rect = NSRect(x: x, y: row.midY - size / 2, width: size, height: size)
            tinted.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.6, respectFlipped: true, hints: nil)
            NSGraphicsContext.current?.restoreGraphicsState()
            x += size + 4
        }
        let author = NSAttributedString(string: block.author, attributes: [
            .font: Self.subjectFont,
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: Self.truncating,
        ])
        draw(author, in: NSRect(x: x, y: row.minY, width: max(0, right - x), height: row.height))
    }

    private static let truncating: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return style
    }()

    /// Draws a line of text in the middle of a row's height.
    private func draw(_ text: NSAttributedString, in rect: NSRect) {
        guard rect.width > 0 else { return }
        let height = ceil(text.size().height)
        text.draw(
            with: NSRect(x: rect.minX, y: rect.minY + ((rect.height - height) / 2).rounded(), width: rect.width, height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        )
    }

    // MARK: Accessibility

    override func accessibilityChildren() -> [Any]? {
        nil
    }
}

/// Puts the gutter on the left and the text in the rest.
private final class BlameSidesView: NSView {
    private let gutter: BlameGutter
    private let scrollView: NSScrollView

    init(gutter: BlameGutter, scrollView: NSScrollView) {
        self.gutter = gutter
        self.scrollView = scrollView
        super.init(frame: .zero)
        clipsToBounds = true
        addSubview(gutter)
        addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("This view isn't loaded from files")
    }

    override func layout() {
        super.layout()
        let thickness = gutter.thickness
        gutter.frame = NSRect(x: 0, y: 0, width: thickness, height: bounds.height)
        scrollView.frame = NSRect(x: thickness, y: 0, width: max(0, bounds.width - thickness), height: bounds.height)
    }
}
