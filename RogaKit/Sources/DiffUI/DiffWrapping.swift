import AppKit
import GitCore
import ThemeUI

/// Wrapping a diff's lines to its view (decision 208). A line of the patch is
/// still one row, and a row that's wrapped takes several visual lines, which all
/// have the same height. `DiffDocument` keeps where each row starts, counted in
/// those, so a height in the view still becomes a row without any layout.
nonisolated enum DiffWrapping {
    /// The fewest columns to wrap at, however narrow the view is.
    static let fewestColumns = 10
    /// A document with no more rows than this is wrapped where it's asked for,
    /// which takes about 5 milliseconds. A longer one is wrapped away from the
    /// main actor.
    static let rowsAtOnce = 200

    /// How many columns of text fit beside the line numbers.
    ///
    /// - Parameters:
    ///   - width: How wide the text and its line numbers are together.
    ///   - margin: What else has to stay clear at the right.
    static func columns(in width: CGFloat, besideGutter gutter: CGFloat, margin: CGFloat = 0, metrics: DiffMetrics) -> Int {
        let room = width - gutter - DiffStyle.textPadding * 2 - margin
        return max(fewestColumns, Int((room / metrics.columnWidth).rounded(.down)))
    }

    /// How wide the text container is for some columns. The half point is for
    /// rounding, so that a line that just fits stays whole. It's a whole number of
    /// points, so that the backgrounds drawn beside it meet it without a seam.
    static func containerWidth(columns: Int, metrics: DiffMetrics) -> CGFloat {
        (CGFloat(columns) * metrics.columnWidth + DiffStyle.textPadding * 2 + 0.5).rounded(.up)
    }

    /// About how many visual lines some text takes, from its length alone. It's
    /// a little low, since it takes no account of where the words end.
    static func estimatedLines(length: Int, columns: Int) -> Int {
        max(1, (length + columns - 1) / columns)
    }

    /// Has each line that's too long go on under its own indentation, rather
    /// than at the left edge. Lines that fit cost no attributes.
    static func hang(_ text: NSMutableAttributedString, lineStarts: [Int], columns limit: Int, metrics: DiffMetrics) {
        let units = Array(text.string.utf16)
        var styles: [Int: NSParagraphStyle] = [:]
        for (row, start) in lineStarts.enumerated() {
            let end = row + 1 < lineStarts.count ? lineStarts[row + 1] : units.count
            var column = 0
            var indent = 0
            var isIndenting = true
            for unit in units[start..<max(start, end - 1)] {
                // As wide as fonts usually go, since a line that turns out to fit
                // takes no harm from this.
                column += unit == 0x09 ? DiffStyle.tabWidth - column % DiffStyle.tabWidth : unit < 0x80 ? 1 : 2
                if isIndenting, unit == 0x20 || unit == 0x09 { indent = column } else { isIndenting = false }
            }
            guard column > limit, indent > 0 else { continue }
            // Code that's far to the right would have no room left to go on in.
            let hang = min(indent, limit / 2)
            let style = styles[hang] ?? {
                let style = metrics.paragraph.mutableCopy() as! NSMutableParagraphStyle
                style.headIndent = CGFloat(hang) * metrics.columnWidth
                return style
            }()
            styles[hang] = style
            text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: end - start))
        }
    }

    /// Makes each row as tall on both sides of a change, by putting space under
    /// the side that wrapped into fewer lines.
    static func level(_ old: DiffDocument, _ new: DiffDocument) {
        guard old.wrapColumns != nil, new.wrapColumns != nil, old.rowCount == new.rowCount else { return }
        var padded: (old: [(row: Int, lines: Int)], new: [(row: Int, lines: Int)]) = ([], [])
        for row in 0..<old.rowCount {
            let difference = old.visualLines(ofRow: row).count - new.visualLines(ofRow: row).count
            if difference < 0 { padded.old.append((row, -difference)) }
            if difference > 0 { padded.new.append((row, difference)) }
        }
        old.pad(padded.old)
        new.pad(padded.new)
    }
}

nonisolated extension DiffDocument {
    /// A row, and how far below its top a place is.
    struct Place {
        var row: Int
        var below: CGFloat
    }

    /// The visual lines a row takes: only its own number, unless rows are wrapped.
    func visualLines(ofRow row: Int) -> Range<Int> {
        visualLine(ofRow: row)..<visualLine(ofRow: row + 1)
    }

    /// Where a row starts, from the top of the text.
    func top(ofRow row: Int) -> CGFloat {
        CGFloat(visualLine(ofRow: row)) * metrics.lineHeight
    }

    /// The row at a height in the text, which can be before the first one or past
    /// the last.
    func row(atY y: CGFloat) -> Int {
        row(atVisualLine: Int((y / metrics.lineHeight).rounded(.down)))
    }

    func place(atY y: CGFloat) -> Place {
        let row = row(atY: y)
        return Place(row: row, below: y - top(ofRow: row))
    }

    /// Where a place is in this document, which has the same rows as the one it's
    /// from and can have wrapped them somewhere else.
    func y(of place: Place) -> CGFloat {
        let line = (place.below / metrics.lineHeight).rounded(.down)
        let last = CGFloat(max(visualLines(ofRow: place.row).count - 1, 0))
        return top(ofRow: place.row) + min(line, last) * metrics.lineHeight + place.below - line * metrics.lineHeight
    }
}

extension DiffDocument {
    /// The document wrapped to a pane, for a text that isn't built from a patch,
    /// such as a file with conflicts.
    public func wrapped(to width: CGFloat) -> DiffDocument {
        guard rowCount <= DiffTextBuilder.wholeLayoutLimit else { return self }
        return DiffTextBuilder.wrap(self, text: copyOfText(), columns: DiffTextController.columns(for: self, in: width))
    }

    /// The same away from the main actor, for a long one.
    public func wrapping(to width: CGFloat) async -> DiffDocument {
        guard rowCount <= DiffTextBuilder.wholeLayoutLimit else { return self }
        return await DiffTextBuilder.wrapped(self, text: copyOfText(), columns: DiffTextController.columns(for: self, in: width))
    }

    /// About how many lines it takes in a pane of some width.
    public func estimatedLines(wrappedTo width: CGFloat) -> Int {
        guard rowCount <= DiffTextBuilder.wholeLayoutLimit else { return rowCount }
        let columns = DiffTextController.columns(for: self, in: width)
        return lineStarts.indices.reduce(0) { count, row in
            let end = row + 1 < lineStarts.count ? lineStarts[row + 1] : storage.length
            return count + DiffWrapping.estimatedLines(length: end - lineStarts[row] - 1, columns: columns)
        }
    }
}

/// Wraps the document of a view that shows one at a time, as the view changes
/// width. The scroll of every file has its texts wrapped as they're built.
final class DocumentWrapper {
    enum Change {
        /// A document that has nothing to do with the one showing.
        case another
        /// A newer copy of what's showing.
        case newer
        /// What's showing, wrapped to another width or not any more.
        case rewrapped
    }

    var isOn = false {
        didSet { if isOn != oldValue { follow() } }
    }
    /// How many columns fit in the view, or nil while it has no size.
    var columns: (DiffDocument) -> Int? = { _ in nil }
    /// Puts a document in the view.
    var display: (DiffDocument, Change) -> Void = { _, _ in }

    /// The document as it was built.
    private(set) var given: DiffDocument?
    /// The one that what's in the view was made from.
    private var displayed: DiffDocument?
    /// What it's wrapped to, or is being wrapped to.
    private var wrappedTo: Int?
    private(set) var wrapping: Task<Void, Never>?

    /// Whether what's in the view is the document given last, wrapped or not.
    var isCurrent: Bool { displayed === given }

    isolated deinit {
        wrapping?.cancel()
    }

    func show(_ document: DiffDocument, _ change: Change) {
        guard document !== given else { return }
        given = document
        wrap(change)
    }

    /// Wraps the document again if another number of columns fits now.
    func follow() {
        guard let given, wanted(for: given) != wrappedTo else { return }
        wrap(isCurrent ? .rewrapped : .newer)
    }

    private func wanted(for document: DiffDocument) -> Int? {
        isOn && document.rowCount <= DiffTextBuilder.wholeLayoutLimit ? columns(document) : nil
    }

    private func wrap(_ change: Change) {
        guard let given else { return }
        wrapping?.cancel()
        wrapping = nil
        wrappedTo = wanted(for: given)
        guard let columns = wrappedTo else { return put(given, change) }
        // The text is copied here, since its view can be reading it.
        let text = given.copyOfText()
        if given.rowCount <= DiffWrapping.rowsAtOnce {
            return put(DiffTextBuilder.wrap(given, text: text, columns: columns), change)
        }
        // Another file shows at once, and wraps when that's ready.
        if change == .another { put(given, change) }
        wrapping = Task { [weak self] in
            let document = await DiffTextBuilder.wrapped(given, text: text, columns: columns)
            guard !Task.isCancelled, let self else { return }
            wrapping = nil
            put(document, change == .another ? .rewrapped : change)
        }
    }

    private func put(_ document: DiffDocument, _ change: Change) {
        displayed = given
        display(document, change)
    }
}
