import AppKit
import ThemeUI

/// One file in a `DiffStackController`: its row, and what's under the row while
/// the file is open.
public struct DiffStackItem {
    public enum Content: Equatable {
        /// The file is folded, or there's nothing to say about it.
        case none
        /// A diff, with how many rows of text it takes. While its patch is still to
        /// come, that's a guess from how many lines changed.
        case text(rows: Int)
        /// Something else, such as a note that the file is binary.
        case view(height: CGFloat)
    }

    public var id: AnyHashable
    /// How tall the file's row is.
    public var rowHeight: CGFloat
    public var content: Content
    /// Changes whenever what's under the row does, and is never used again for
    /// something else, so that a text that's been built can be told from a newer
    /// one.
    public var version: Int

    public init(id: AnyHashable, rowHeight: CGFloat, content: Content, version: Int) {
        self.id = id
        self.rowHeight = rowHeight
        self.content = content
        self.version = version
    }
}

/// The text of one file, or of its two sides for showing beside each other.
nonisolated public enum DiffStackText: Sendable {
    case one(DiffDocument)
    case sides(old: DiffDocument, new: DiffDocument)

    var documents: [DiffDocument] {
        switch self {
        case .one(let document): [document]
        case .sides(let old, let new): [old, new]
        }
    }
}

/// What a `DiffStackController` asks for as files come into view.
public protocol DiffStackSource: AnyObject {
    /// Makes an empty row. The stack uses it for one file after another.
    func makeRow() -> NSView
    /// Puts a file in a row.
    func fill(_ row: NSView, with id: AnyHashable)
    /// The view under the row of a file whose content is one.
    func view(for id: AnyHashable) -> NSView
    /// A file's text right away, if it's short enough to build while scrolling.
    func shortText(for id: AnyHashable) -> DiffStackText?
    /// Reads and builds a file's text.
    func text(for id: AnyHashable) async -> DiffStackText?
    /// Gives a diff view the commands of the file it's about to show.
    func prepare(_ controller: DiffTextController, for id: AnyHashable)
    /// Says that a diff view has another text in it, or a newer one.
    func showed(_ controller: DiffTextController, for id: AnyHashable)
}

/// Every changed file in one scroll (decision 189). Rows are all one height and
/// lines don't wrap, so how tall a file is comes from its patch alone, and so
/// does where everything goes, before any text is built.
///
/// Only the files in view have views. A file's diff is the same view as when it's
/// shown on its own, with its own scroll view, and it's only as tall as the part
/// of it in view. As the stack scrolls, this moves that view along and scrolls
/// the text in it by as much, so a file of 40,000 lines costs what it does on its
/// own.
public final class DiffStackController: NSObject {
    public let scrollView: NSScrollView
    private let stack = StackView()
    public weak var source: (any DiffStackSource)?

    public private(set) var items: [DiffStackItem] = []
    /// Where each file starts, and then where the last one ends.
    private var tops: [CGFloat] = [0]

    private var rows: [AnyHashable: NSView] = [:]
    private var spareRows: [NSView] = []
    private var diffs: [AnyHashable: Diff] = [:]
    private var spareDiffs: [Diff] = []
    private var views: [AnyHashable: NSView] = [:]

    /// The text of the files near the view, and the tasks that build it.
    private var texts: [AnyHashable: (version: Int, text: DiffStackText)] = [:]
    private var builds: [AnyHashable: (version: Int, task: Task<Void, Never>)] = [:]
    /// Where each file that's been scrolled sideways was when it went out of view.
    private var sideways: [AnyHashable: CGFloat] = [:]

    /// How many of the view's heights to build ahead of it, each way.
    private static let reach: CGFloat = 2

    /// The font that the files' texts are built in.
    public var font: CodeFont = .current {
        didSet {
            guard font != oldValue else { return }
            scrollView.verticalLineScroll = DiffMetrics.of(font).lineHeight
            keepingPlace { measure() }
        }
    }

    /// What goes above the files and scrolls away with them, such as the message.
    public var lead: NSView? {
        didSet { replace(oldValue, with: lead) }
    }
    public var leadHeight: CGFloat = 0 {
        didSet {
            guard leadHeight != oldValue else { return }
            // What's in view stays there once the lead has scrolled away.
            let isGone = scrollView.contentView.bounds.minY >= oldValue && oldValue > 0
            measure()
            if isGone { scroll(to: scrollView.contentView.bounds.minY + leadHeight - oldValue) }
            place()
        }
    }

    /// The row between the lead and the files, which stays at the top of the view
    /// once the lead has scrolled away.
    public var bar: NSView? {
        didSet { replace(oldValue, with: bar) }
    }
    public var barHeight: CGFloat = 0 {
        didSet {
            guard barHeight != oldValue else { return }
            measure()
            place()
        }
    }

    /// How much of the lead can still show at its foot when the bar counts as
    /// held, for a bar that takes over what the lead has.
    public var leadFoot: CGFloat = 0
    /// Whether the lead is out of view, but for its foot.
    public private(set) var isBarHeld = false {
        didSet { if isBarHeld != oldValue { barHeldChanged?(isBarHeld) } }
    }
    public var barHeldChanged: ((Bool) -> Void)?
    /// Says that the files in view may have changed.
    public var scrolled: (() -> Void)?

    /// Handles a key pressed while the stack itself has the keyboard, and returns
    /// whether it did.
    public var keyPressed: ((NSEvent) -> Bool)? {
        get { stack.keyPressed }
        set { stack.keyPressed = newValue }
    }
    /// Says that the stack itself has been given the keyboard, or has lost it.
    public var focusChanged: ((Bool) -> Void)? {
        get { stack.focusChanged }
        set { stack.focusChanged = newValue }
    }
    /// What has the keyboard when the files do, rather than one file's text.
    public var keyView: NSView { stack }

    private var isPlacing = false

    override public init() {
        let scrollView = DiffStackScrollView()
        self.scrollView = scrollView
        super.init()
        scrollView.documentView = stack
        scrollView.heldHeight = { [weak self] in
            guard let self else { return 0 }
            return barHeight + (index(at: filesInView.minY).map { self.items[$0].rowHeight } ?? 0)
        }
        scrollView.bar = { [weak self] in self?.bar }
        scrollView.hasVerticalScroller = true
        // A scroll bar that takes room, as with a mouse, has it even when all of
        // the files fit. Otherwise the message would wrap again as opening a file
        // brings the bar, and move everything under it.
        scrollView.autohidesScrollers = false
        scrollView.drawsBackground = false
        scrollView.contentView.drawsBackground = false
        scrollView.verticalLineScroll = DiffMetrics.of(font).lineHeight
        let clip = scrollView.contentView
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(clipScrolled), name: NSView.boundsDidChangeNotification, object: clip)
        center.addObserver(self, selector: #selector(clipResized), name: NSView.frameDidChangeNotification, object: clip)
    }

    isolated deinit {
        for build in builds.values { build.task.cancel() }
    }

    private func replace(_ old: NSView?, with new: NSView?) {
        guard old !== new else { return }
        old?.removeFromSuperview()
        // The bar stays over the files going by, and over the lead going away.
        if let new { stack.addSubview(new, positioned: .above, relativeTo: new === bar ? nil : rows.values.first) }
        if let bar, new !== bar { stack.addSubview(bar, positioned: .above, relativeTo: nil) }
        place()
    }

    // MARK: What it shows

    /// Shows some files, or newer copies of the ones showing.
    ///
    /// - Parameter fromStart: Whether to go to the top, for files that have nothing
    ///   to do with the ones showing. Otherwise the file at the top of the view
    ///   stays there.
    public func show(_ items: [DiffStackItem], fromStart: Bool = false) {
        if fromStart {
            sideways = [:]
            self.items = items
            measure()
            scroll(to: 0)
        } else {
            keepingPlace {
                self.items = items
                measure()
            }
        }
        refill()
        place()
    }

    /// Changes one file, as when its patch arrives or it's folded.
    public func update(_ item: DiffStackItem) {
        guard let index = index(of: item.id) else { return }
        keepingPlace {
            items[index] = item
            measure(from: index)
        }
        if let row = rows[item.id] { source?.fill(row, with: item.id) }
        place()
    }

    /// Fills the rows in view again, as when a file has been checked.
    public func refill() {
        for (id, row) in rows where index(of: id) != nil { source?.fill(row, with: id) }
    }

    /// Gives the diffs in view their commands again.
    public func prepareAgain() {
        for (id, diff) in diffs { prepare(diff, for: id) }
    }

    private var indexes: [AnyHashable: Int] = [:]

    public func index(of id: AnyHashable) -> Int? { indexes[id] }

    private func contentHeight(_ item: DiffStackItem) -> CGFloat {
        switch item.content {
        case .none, .text(rows: 0): 0
        case .text(let rows): DiffTextController.height(lines: rows, in: font)
        case .view(let height): height
        }
    }

    private func measure(from first: Int = 0) {
        if first == 0 {
            indexes = Dictionary(items.enumerated().map { ($1.id, $0) }) { first, _ in first }
            tops = [leadHeight + barHeight]
        } else {
            tops.removeSubrange((first + 1)...)
        }
        tops.reserveCapacity(items.count + 1)
        var top = tops[first]
        for item in items[first...] {
            top += item.rowHeight + contentHeight(item)
            tops.append(top)
        }
        sizeStack()
    }

    private func sizeStack() {
        let size = scrollView.contentSize
        // The lead can always scroll away, however few files there are, so that it
        // isn't stuck halfway when the files fill only some of the view.
        stack.setFrameSize(NSSize(width: size.width, height: max(tops[items.count], size.height)))
    }

    // MARK: Where it's scrolled to

    /// Makes a change that can move files, and puts the one at the top of the view
    /// back where it was. A file that's shorter now, because it was folded while
    /// its row was held at the top, keeps its row there.
    private func keepingPlace(_ change: () -> Void) {
        let clip = scrollView.contentView
        let y = clip.bounds.minY
        // With the lead in view, that's what stays where it is.
        guard y > leadHeight, !items.isEmpty, let first = index(at: y + barHeight) else { return change() }
        let held = (index: first, offset: y + barHeight - tops[first])
        let after = items[first...].lazy.map(\.id)
        change()
        guard let index = after.lazy.compactMap({ self.indexes[$0] }).first else { return }
        guard items[index].id == after.first else { return scroll(to: tops[index] - barHeight) }
        let height = tops[index + 1] - tops[index]
        scroll(to: tops[index] - barHeight + (held.offset < height ? held.offset : 0))
    }

    public func scroll(to y: CGFloat) {
        let clip = scrollView.contentView
        let y = min(max(0, y), max(0, stack.frame.height - clip.bounds.height))
        guard y != clip.bounds.minY else { return }
        clip.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Goes to the start of a file, with its row right under the bar.
    public func scroll(to id: AnyHashable) {
        guard let index = index(of: id) else { return }
        scroll(to: tops[index] - barHeight)
    }

    /// Scrolls only as far as it takes for a file's row to be in view, and some of
    /// what's under it.
    public func reveal(_ id: AnyHashable) {
        guard let index = index(of: id) else { return }
        let visible = filesInView
        let end = min(tops[index + 1], tops[index] + items[index].rowHeight + visible.height / 3)
        if tops[index] < visible.minY {
            scroll(to: tops[index] - barHeight)
        } else if end > visible.maxY {
            scroll(to: min(end - scrollView.contentView.bounds.height, tops[index] - barHeight))
        }
    }

    /// Brings a row of a file's text into view, as for something that's been found
    /// there, with some of what's around it.
    public func reveal(textRow: Int, of id: AnyHashable) {
        guard let index = index(of: id) else { return }
        let lineHeight = DiffMetrics.of(font).lineHeight
        let top = tops[index] + items[index].rowHeight + DiffTextController.top(ofRow: textRow, in: font)
        let visible = filesInView
        // The file's own row is held at the top of them.
        if top < visible.minY + items[index].rowHeight + lineHeight || top > visible.maxY - lineHeight * 3 {
            scroll(to: top - barHeight - items[index].rowHeight - (visible.height / 3).rounded())
        }
    }

    /// Has another click do the same as one on a button in the bar just did, for as
    /// long as the pointer stays there. The bar moves up as the files scroll, and a
    /// second click would otherwise go to whatever came under it.
    public func repeatClick(_ action: @escaping () -> Void) {
        guard let event = NSApp?.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown else { return }
        (scrollView as? DiffStackScrollView)?.repeatClick(at: NSEvent.mouseLocation, action: action)
    }

    /// Lets a click go to what's under the pointer again, as after a key.
    public func stopRepeatingClicks() {
        (scrollView as? DiffStackScrollView)?.stopRepeating()
    }

    /// Scrolls the text of a file sideways to a match in it, if it isn't in view.
    public func revealMatch(in id: AnyHashable) {
        diffs[id]?.controllers.forEach { $0.scrollToCurrentMatch() }
    }

    /// The part of the view that's under the bar.
    private var filesInView: NSRect {
        var visible = scrollView.contentView.bounds
        let top = max(visible.minY, leadHeight) + barHeight
        visible.size.height = max(0, visible.maxY - top)
        visible.origin.y = top
        return visible
    }

    /// The files in view, from the top.
    public var idsInView: [AnyHashable] {
        let visible = filesInView
        guard visible.height > 0, let first = index(at: visible.minY), let last = index(at: visible.maxY - 1) else { return [] }
        return items[first...last].map(\.id)
    }

    /// The diff views that a file is showing in, if it's in view.
    public func controllers(for id: AnyHashable) -> [DiffTextController] {
        diffs[id]?.controllers ?? []
    }

    // MARK: Where things go

    @objc private func clipScrolled() { place() }

    @objc private func clipResized() {
        sizeStack()
        place()
    }

    /// The file at a height in the stack, or the nearest one.
    private func index(at y: CGFloat) -> Int? {
        guard !items.isEmpty else { return nil }
        var low = 0, high = items.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if tops[middle] <= y { low = middle } else { high = middle }
        }
        return low
    }

    /// Puts the files in view where they go. Everything in the stack that stays in
    /// place as it scrolls, such as the bar, is moved along here.
    private func place() {
        guard !isPlacing else { return }
        placeOnce()
        guard shift != 0 else { return }
        let distance = shift
        shift = 0
        // This places everything again.
        scroll(to: scrollView.contentView.bounds.minY + distance)
    }

    private func placeOnce() {
        isPlacing = true
        defer { isPlacing = false }
        let visible = scrollView.contentView.bounds
        lead?.frame = NSRect(x: 0, y: 0, width: visible.width, height: leadHeight)
        bar?.frame = NSRect(x: 0, y: max(leadHeight, visible.minY), width: visible.width, height: barHeight)
        // What's in it would draw past it.
        bar?.isHidden = barHeight == 0
        isBarHeld = leadHeight > 0 && visible.minY >= leadHeight - leadFoot

        let files = filesInView
        guard files.height > 0, let source, let first = index(at: files.minY), let last = index(at: files.maxY - 1) else {
            rows.keys.forEach(putAwayRow)
            diffs.keys.forEach(putAwayDiff)
            views.keys.forEach(putAwayView)
            return
        }
        let range = first...last
        func isInView(_ id: AnyHashable) -> Bool { indexes[id].map(range.contains) ?? false }
        for id in rows.keys where !isInView(id) { putAwayRow(id) }
        for id in diffs.keys where !isInView(id) || !isText(id) { putAwayDiff(id) }
        for id in views.keys where !isInView(id) || isText(id) || contentHeight(items[indexes[id]!]) == 0 { putAwayView(id) }
        for index in range {
            placeRow(index, in: files, source)
            placeContent(index, in: files, source)
        }
        buildAround(files, source)
        scrolled?()
    }

    private func isText(_ id: AnyHashable) -> Bool {
        guard let index = indexes[id], case .text(let rows) = items[index].content else { return false }
        return rows > 0
    }

    private func putAwayRow(_ id: AnyHashable) {
        guard let row = rows.removeValue(forKey: id) else { return }
        row.isHidden = true
        spareRows.append(row)
    }

    private func putAwayDiff(_ id: AnyHashable) {
        guard let diff = diffs.removeValue(forKey: id) else { return }
        sideways[id] = diff.sideways == 0 ? nil : diff.sideways
        diff.version = nil
        diff.view.isHidden = true
        spareDiffs.append(diff)
    }

    private func putAwayView(_ id: AnyHashable) {
        views.removeValue(forKey: id)?.removeFromSuperview()
    }

    private func placeRow(_ index: Int, in files: NSRect, _ source: any DiffStackSource) {
        let item = items[index]
        let row: NSView
        if let shown = rows[item.id] {
            row = shown
        } else {
            row = spareRows.popLast() ?? source.makeRow()
            if row.superview == nil { stack.addSubview(row, positioned: .below, relativeTo: lead ?? bar) }
            rows[item.id] = row
            source.fill(row, with: item.id)
            row.isHidden = false
        }
        // The row stays at the top until its file has gone by.
        let y = min(max(tops[index], files.minY), tops[index + 1] - item.rowHeight)
        let frame = NSRect(x: 0, y: y, width: files.width, height: item.rowHeight)
        if row.frame != frame { row.frame = frame }
    }

    private func placeContent(_ index: Int, in files: NSRect, _ source: any DiffStackSource) {
        let item = items[index]
        guard contentHeight(item) > 0 else { return }
        let start = tops[index] + item.rowHeight
        if case .view(let height) = item.content {
            let view = views[item.id] ?? source.view(for: item.id)
            if view !== views[item.id] {
                views[item.id] = view
                stack.addSubview(view, positioned: .below, relativeTo: nil)
            }
            view.frame = NSRect(x: 0, y: start, width: files.width, height: height)
            return
        }

        let top = max(start, files.minY + item.rowHeight)
        let bottom = min(tops[index + 1], files.maxY)
        let diff: Diff
        if let shown = diffs[item.id] {
            diff = shown
        } else {
            guard bottom > top else { return }
            diff = spareDiffs.popLast() ?? makeDiff()
            diffs[item.id] = diff
            prepare(diff, for: item.id)
        }
        guard bottom > top else {
            diff.view.isHidden = true
            return
        }
        let frame = NSRect(x: 0, y: top, width: files.width, height: bottom - top)
        if diff.view.frame != frame { diff.view.frame = frame }

        if diff.version != item.version {
            if texts[item.id]?.version != item.version, let text = source.shortText(for: item.id) {
                builds.removeValue(forKey: item.id)?.task.cancel()
                texts[item.id] = (item.version, text)
            }
            if let (version, text) = texts[item.id], version == item.version {
                let isNew = diff.version == nil
                diff.show(text)
                diff.version = version
                diff.layOut()
                if isNew { diff.sideways = sideways[item.id] ?? 0 }
                diff.controllers.forEach { source.showed($0, for: item.id) }
            }
        }
        // It's there but empty while the file's text is on its way, with nothing
        // in it from another file. A newer copy takes the place of the one
        // showing.
        diff.view.alphaValue = diff.version == nil ? 0 : 1
        diff.view.isHidden = false
        diff.layOut()
        if diff.version != nil { diff.scroll(to: top - start) }
    }

    private func prepare(_ diff: Diff, for id: AnyHashable) {
        diff.controllers.forEach { source?.prepare($0, for: id) }
    }

    private func makeDiff() -> Diff {
        let diff = Diff(in: scrollView as! DiffStackScrollView)
        // Finding text or extending the selection with the keyboard scrolls only
        // the file, which is as tall as the part of it in view, so the stack goes
        // along.
        diff.scrolled = { [weak self] distance in
            guard let self, !isPlacing else { return }
            let y = scrollView.contentView.bounds.minY
            scroll(to: y + distance)
            // With nowhere further to go, the file goes back.
            if scrollView.contentView.bounds.minY == y { place() }
        }
        diff.shifted = { [weak self] distance in self?.shift += distance }
        diff.newControllers = { [weak self, weak diff] in
            guard let self, let diff, let id = diffs.first(where: { $0.value === diff })?.key else { return }
            prepare(diff, for: id)
        }
        // Under every file's row, which stays over the text going by.
        stack.addSubview(diff.view, positioned: .below, relativeTo: nil)
        return diff
    }

    /// Builds the text of the files in view and near it, away from the main
    /// actor, and lets go of the rest.
    private func buildAround(_ files: NSRect, _ source: any DiffStackSource) {
        let near = files.insetBy(dx: 0, dy: -files.height * Self.reach)
        guard let first = index(at: near.minY), let last = index(at: near.maxY) else { return }
        let range = first...last
        func isNear(_ id: AnyHashable) -> Bool { indexes[id].map(range.contains) ?? false }
        for id in texts.keys where !isNear(id) { texts[id] = nil }
        for (id, build) in builds where !isNear(id) {
            build.task.cancel()
            builds[id] = nil
        }
        for item in items[range] {
            guard case .text(let rows) = item.content, rows > 0,
                  texts[item.id]?.version != item.version, builds[item.id]?.version != item.version else { continue }
            builds[item.id]?.task.cancel()
            builds[item.id] = (item.version, Task { [weak self] in
                let text = await source.text(for: item.id)
                guard !Task.isCancelled, let self else { return }
                finishBuild(of: item.id, version: item.version, text)
            })
        }
    }

    /// How far to scroll once everything's in its place, so that the version of a
    /// conflict that was clicked stays under the pointer.
    private var shift: CGFloat = 0

    private func finishBuild(of id: AnyHashable, version: Int, _ text: DiffStackText?) {
        guard builds[id]?.version == version else { return }
        // Without its text, it's asked for again once something about it changes.
        guard let text else { return }
        builds[id] = nil
        // Reading the file's patch can have said how tall it is, which made
        // another version.
        guard let index = index(of: id) else { return }
        texts[id] = (items[index].version, text)
        place()
    }
}

/// The diff of one file in a stack, in one view or in one for each side.
private final class Diff {
    let view = DiffHalves()
    private(set) var controllers: [DiffTextController] = []
    private unowned let stack: DiffStackScrollView
    /// Which text it's showing, or nil for none.
    var version: Int?
    /// Says that the text scrolled up or down by itself, and how far.
    var scrolled: ((CGFloat) -> Void)?
    /// Says that a newer text has what was clicked somewhere else, and how far off.
    var shifted: ((CGFloat) -> Void)?
    /// Says that there's another diff view, which has no commands yet.
    var newControllers: (() -> Void)?
    /// How far down the stack has put the text.
    private var y: CGFloat = 0
    private var isFollowing = false

    init(in stack: DiffStackScrollView) {
        self.stack = stack
        addController()
    }

    private func addController() {
        let controller = DiffTextController()
        controller.join(stack)
        controller.scrolled = { [weak self, weak controller] in
            guard let self, let controller else { return }
            controllerScrolled(controller)
        }
        controller.shifted = { [weak self] distance in self?.shifted?(distance) }
        controllers.append(controller)
        view.halves = controllers.map(\.view)
    }

    func show(_ text: DiffStackText) {
        let documents = text.documents
        let count = controllers.count
        while controllers.count < documents.count { addController() }
        if controllers.count > documents.count {
            controllers.removeSubrange(documents.count...)
            view.halves = controllers.map(\.view)
        }
        if controllers.count == 2 {
            controllers[0].otherSide = controllers[1]
            controllers[1].otherSide = controllers[0]
        } else {
            controllers[0].otherSide = nil
        }
        if controllers.count > count { newControllers?() }
        isFollowing = true
        layOut()
        for (controller, document) in zip(controllers, documents) { controller.show(document, keepingPosition: true) }
        isFollowing = false
    }

    func layOut() {
        view.layoutSubtreeIfNeeded()
    }

    /// Where the text is scrolled to sideways, which is the same in both halves.
    var sideways: CGFloat {
        get { controllers[0].scrollView.contentView.bounds.minX }
        set { controllers.forEach { scroll($0, to: NSPoint(x: newValue, y: y)) } }
    }

    func scroll(to y: CGFloat) {
        self.y = y
        controllers.forEach { scroll($0, to: NSPoint(x: $0.scrollView.contentView.bounds.minX, y: y)) }
    }

    private func scroll(_ controller: DiffTextController, to origin: NSPoint) {
        let clip = controller.scrollView.contentView
        guard clip.bounds.origin != origin else { return }
        let wasFollowing = isFollowing
        isFollowing = true
        clip.scroll(to: origin)
        controller.scrollView.reflectScrolledClipView(clip)
        isFollowing = wasFollowing
    }

    private func controllerScrolled(_ controller: DiffTextController) {
        guard !isFollowing, version != nil else { return }
        let origin = controller.scrollView.contentView.bounds.origin
        for other in controllers where other !== controller {
            scroll(other, to: NSPoint(x: min(origin.x, other.farthestRight), y: y))
        }
        if abs(origin.y - y) >= 0.5 { scrolled?(origin.y - y) }
    }
}

extension DiffTextController {
    /// How far sideways the text can scroll.
    fileprivate var farthestRight: CGFloat {
        max(0, (scrollView.documentView?.frame.width ?? 0) - scrollView.contentView.bounds.width)
    }
}

/// Puts one diff view in all of its width, or two side by side with a line between.
private final class DiffHalves: NSView {
    var halves: [NSView] = [] {
        didSet {
            for view in oldValue where !halves.contains(view) { view.removeFromSuperview() }
            for view in halves where view.superview !== self { addSubview(view) }
            needsLayout = true
            needsDisplay = true
        }
    }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard halves.count == 2 else {
            halves.first?.frame = bounds
            return
        }
        let middle = (bounds.width / 2).rounded()
        halves[0].frame = NSRect(x: 0, y: 0, width: max(0, middle), height: bounds.height)
        halves[1].frame = NSRect(x: middle + 1, y: 0, width: max(0, bounds.width - middle - 1), height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard halves.count == 2 else { return }
        NSColor.separatorColor.setFill()
        NSRect(x: (bounds.width / 2).rounded(), y: 0, width: 1, height: bounds.height).fill()
    }
}

/// The stack moves its files' views as it scrolls, so they have to be drawn in
/// the same turn. With responsive scrolling, AppKit could show the text's new
/// place before the views had caught up.
final class DiffStackScrollView: NSScrollView {
    override class var isCompatibleWithResponsiveScrolling: Bool { false }

    /// How much of the top is under the bar and the row of the file that's there.
    var heldHeight: () -> CGFloat = { 0 }

    /// The bar, where a click is always the bar's own.
    var bar: () -> NSView? = { nil }
    /// What another click does while the pointer is still where a button in the bar
    /// was clicked, once that has scrolled something else under it.
    private(set) var repeated: (pointer: NSPoint, action: () -> Void)?
    private lazy var repeater = ClickRepeater()

    func repeatClick(at pointer: NSPoint, action: @escaping () -> Void) {
        repeated = (pointer, action)
        repeater.action = { [weak self] in self?.repeated?.action() }
    }

    func stopRepeating() { repeated = nil }

    /// Whether a click with the pointer here, in the window's screen, is one more of
    /// the button's. A hand that's only clicking moves it a point or two.
    func repeats(at pointer: NSPoint) -> Bool {
        guard let first = repeated?.pointer else { return false }
        return abs(pointer.x - first.x) <= 3 && abs(pointer.y - first.y) <= 3
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard let hit, repeated != nil, NSApp?.currentEvent?.type == .leftMouseDown else { return hit }
        return target(of: hit, pointer: NSEvent.mouseLocation)
    }

    /// What takes a click that would go to a view.
    func target(of hit: NSView, pointer: NSPoint) -> NSView {
        guard repeats(at: pointer) else {
            stopRepeating()
            return hit
        }
        return bar().map(hit.isDescendant(of:)) == true ? hit : repeater
    }

    override func scrollWheel(with event: NSEvent) {
        stopRepeating()
        super.scrollWheel(with: event)
    }

    /// Whether the swipe under way moves one file's text sideways. The pointer goes
    /// over several files in a swipe, so it's decided here, once, as the fingers
    /// start to move.
    private var isSideways = false
    /// Whether the fingers are down and haven't moved yet.
    private var isUndecided = false

    /// Whether the file under the pointer should take an event that scrolls.
    func leavesSideways(_ event: NSEvent, canScroll: Bool) -> Bool {
        let isOneStep = event.phase.isEmpty && event.momentumPhase.isEmpty
        if isOneStep || event.phase.contains(.began) || event.phase.contains(.mayBegin) || isUndecided {
            isSideways = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            isUndecided = !isOneStep && event.scrollingDeltaX == 0 && event.scrollingDeltaY == 0
        }
        return isSideways && canScroll
    }
}

/// Takes a click in place of what has scrolled under the pointer.
final class ClickRepeater: NSView {
    var action: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { action?() }
}

private final class StackView: NSView {
    var keyPressed: ((NSEvent) -> Bool)?

    override var isFlipped: Bool { true }
    override class var isCompatibleWithResponsiveScrolling: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    var focusChanged: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        focusChanged?(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        guard super.resignFirstResponder() else { return false }
        focusChanged?(false)
        return true
    }

    override func keyDown(with event: NSEvent) {
        if keyPressed?(event) != true { super.keyDown(with: event) }
    }
}
