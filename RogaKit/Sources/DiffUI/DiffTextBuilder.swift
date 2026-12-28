import AppKit
import GitCore
import ThemeUI

/// How diffs look, whatever font they're in. What depends on the font, such as
/// how tall a row is, is in `DiffMetrics`.
nonisolated enum DiffStyle {
    /// How many columns a tab reaches, as in a terminal.
    static let tabWidth = 8

    /// The space before and after the text, which is inside the text's lines,
    /// so that their backgrounds cover it.
    static let textPadding: CGFloat = 6

    /// Where what a hunk's or a conflict's band says starts, from the view's left
    /// edge rather than the text's, so that it reads as the heading of what's under it.
    static let bandInset: CGFloat = 10

    // A changed line's tints are the color theme's (decision 71). They follow
    // the theme as they're drawn, so a document built in one theme shows in another.
    private static let addedBackground = ColorTheme.following(alpha: 0.14, \.diffAdded)
    private static let removedBackground = ColorTheme.following(alpha: 0.14, \.diffRemoved)
    private static let addedWordBackground = ColorTheme.following(alpha: 0.28, \.diffAdded)
    private static let removedWordBackground = ColorTheme.following(alpha: 0.28, \.diffRemoved)
    /// The bar beside an added line.
    static let addedBar = ColorTheme.following(\.diffAdded)
    /// The stripes beside a removed line.
    static let removedBar = ColorTheme.following(\.diffRemoved)

    static func background(_ kind: FilePatch.Line.Kind) -> NSColor? {
        switch kind {
        case .added: addedBackground
        case .removed: removedBackground
        // A hunk's band has no fill. The layout manager draws its header and line.
        case .hunkHeader, .context, .noNewline: nil
        }
    }

    /// The fill behind the parts of a changed line that differ, over the line's
    /// background.
    static func changedWordBackground(_ kind: FilePatch.Line.Kind) -> NSColor? {
        switch kind {
        case .added: addedWordBackground
        case .removed: removedWordBackground
        case .hunkHeader, .context, .noNewline: nil
        }
    }

    static let changedWordCornerRadius: CGFloat = 3

    /// Behind a row that says how many unmodified lines there are.
    static let gapBackground = NSColor(name: nil) { @Sendable appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.035) : NSColor(white: 0, alpha: 0.025)
    }
    /// Behind the empty rows of one side, where only the other has lines.
    static let fillerBackground = NSColor(name: nil) { @Sendable appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.05) : NSColor(white: 0, alpha: 0.035)
    }

    /// The fill behind the text being searched for.
    static var matchBackground: NSColor { NSColor.systemYellow.withAlphaComponent(0.3) }
    /// The fill behind the match that the search is at.
    static var currentMatchBackground: NSColor { NSColor.systemOrange.withAlphaComponent(0.65) }
}

/// A patch made ready for the text view: what it shows, and which line of the
/// patch each part of the text belongs to. Nothing changes it once it's built,
/// so it can leave the task that built it.
nonisolated public final class DiffDocument: @unchecked Sendable {
    let storage: NSTextStorage
    let layoutManager: DiffLayoutManager
    let container: NSTextContainer
    /// The patch's lines, which the text has one row for each of.
    let lines: [FilePatch.Line]
    /// Where each line starts in `text`, in UTF-16 code units.
    let lineStarts: [Int]
    /// About how many columns the longest line takes, or more, which sets how
    /// far the text scrolls sideways. Non-contiguous layout means the text view
    /// doesn't measure every line, so it can't find this out itself.
    let columns: Int
    /// The parts of changed lines that differ from the other side, in order.
    let changedWords: [NSRange]
    /// The hunks' bands, in order.
    let hunkBands: [HunkBand]
    /// The rows the hunks' bands start at, in order.
    let hunkHeaders: [Int]
    /// Whether this shows a patch's hunks or the whole file (decision 74).
    public let layout: DiffLayout
    /// The first row that's a changed line, which is where a whole file
    /// starts out, or nil when it has none.
    let firstChangedRow: Int?
    /// For a file with conflicts, what its rows are beyond lines of the file
    /// (decision 60), or nil for a patch.
    let conflicts: ConflictLayout?
    /// Which side of the change this has when the two are side by side, or nil
    /// for both in one text.
    public let side: DiffSide?
    /// The rows that are empty because only the other side has lines there.
    let fillerRows: Set<Int>
    /// The measures of the font the text is in, which is how tall its rows are
    /// and how wide its columns.
    let metrics: DiffMetrics
    /// How many columns the rows are wrapped at, or nil when each is one line,
    /// however long (decision 208).
    let wrapColumns: Int?
    /// The visual line each row starts at, and then how many there are, or nil
    /// when every row takes one.
    private var visualLineStarts: [Int]?
    /// The conflicts' cards in visual lines, which is where they go in the view.
    private(set) var placedCards: [ConflictCardLayout]

    /// The code font the document was built in. When another is chosen, the
    /// document is built again rather than changed (decision 73).
    public var font: CodeFont { metrics.codeFont }

    init(
        text: NSAttributedString,
        lines: [FilePatch.Line],
        lineStarts: [Int],
        columns: Int,
        changedWords: [NSRange],
        hunkBands: [HunkBand] = [],
        layout: DiffLayout = .hunks,
        conflicts: ConflictLayout? = nil,
        side: DiffSide? = nil,
        fillerRows: Set<Int> = [],
        metrics: DiffMetrics,
        wrapColumns: Int? = nil
    ) {
        self.metrics = metrics
        self.wrapColumns = wrapColumns
        placedCards = conflicts?.cards ?? []
        self.layout = layout
        self.side = side
        self.fillerRows = fillerRows
        firstChangedRow = lines.firstIndex { $0.kind == .added || $0.kind == .removed }
        storage = NSTextStorage(attributedString: text)
        layoutManager = DiffLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        // The size TextKit's documentation suggests for text that doesn't wrap.
        // Much more than this and it loses precision.
        let width = wrapColumns.map { DiffWrapping.containerWidth(columns: $0, metrics: metrics) } ?? 1e7
        container = NSTextContainer(size: NSSize(width: width, height: 1e7))
        container.widthTracksTextView = false
        container.lineFragmentPadding = DiffStyle.textPadding
        layoutManager.addTextContainer(container)
        self.lines = lines
        self.lineStarts = lineStarts
        self.columns = columns
        self.changedWords = changedWords
        self.hunkBands = hunkBands
        hunkHeaders = hunkBands.map(\.row)
        self.conflicts = conflicts
        layoutManager.document = self
    }

    /// The background of a row, by what it is.
    func background(ofRow row: Int) -> NSColor? {
        if let conflicts {
            return conflicts.rows[row]?.background
        }
        if fillerRows.contains(row) { return DiffStyle.fillerBackground }
        return DiffStyle.background(lines[row].kind)
    }

    /// Whether this shows a file's conflicts rather than a patch.
    public var hasConflicts: Bool { conflicts != nil }

    /// How many rows the text has.
    public var rowCount: Int { lines.count }

    /// How many lines the text takes in the view, which is more than it has rows
    /// when some are wrapped.
    var visualLineCount: Int { visualLineStarts?.last ?? lines.count }

    /// The visual line a row starts at. Before the first row and past the last,
    /// each is one line.
    func visualLine(ofRow row: Int) -> Int {
        guard let visualLineStarts, row > 0 else { return row }
        guard row < visualLineStarts.count else { return visualLineCount + row - rowCount }
        return visualLineStarts[row]
    }

    /// The row that a visual line is part of.
    func row(atVisualLine line: Int) -> Int {
        guard let visualLineStarts, line > 0 else { return line }
        guard line < visualLineCount else { return rowCount + line - visualLineCount }
        var low = 0
        var high = rowCount
        while high - low > 1 {
            let middle = (low + high) / 2
            if visualLineStarts[middle] <= line { low = middle } else { high = middle }
        }
        return low
    }

    /// Finds where each row starts once the text is laid out. It asks TextKit
    /// rather than working out where lines break, which depends on the words and
    /// on the fonts that characters fall back on.
    fileprivate func measure() {
        guard wrapColumns != nil, !lines.isEmpty else { return }
        var starts: [Int] = []
        starts.reserveCapacity(lines.count + 1)
        var end = 0
        let lineHeight = metrics.lineHeight
        layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(for: container)) { rect, _, _, glyphs, _ in
            let character = self.layoutManager.characterIndexForGlyph(at: glyphs.location)
            while starts.count < self.lineStarts.count, self.lineStarts[starts.count] <= character {
                starts.append(Int((rect.minY / lineHeight).rounded()))
            }
            end = Int((rect.maxY / lineHeight).rounded())
        }
        guard starts.count == lines.count else { return }
        starts.append(end)
        visualLineStarts = starts
        placedCards = (conflicts?.cards ?? []).map { card in
            let first = card.rows.lowerBound
            let top = visualLine(ofRow: first)
            func placed(_ rows: Range<Int>) -> Range<Int> {
                visualLine(ofRow: first + rows.lowerBound) - top..<visualLine(ofRow: first + rows.upperBound) - top
            }
            var card = card
            card.rows = top..<visualLine(ofRow: card.rows.upperBound)
            for index in card.versions.indices {
                card.versions[index].header = placed(card.versions[index].header)
                card.versions[index].body = placed(card.versions[index].body)
            }
            card.draft = card.draft.map(placed)
            card.foot = placed(card.foot)
            return card
        }
    }

    /// Puts space under some rows, as tall as some lines, while the document is
    /// still being built.
    func pad(_ rows: [(row: Int, lines: Int)]) {
        guard !rows.isEmpty else { return }
        storage.beginEditing()
        for (row, lines) in rows {
            let start = lineStarts[row]
            let end = row + 1 < lineStarts.count ? lineStarts[row + 1] : storage.length
            let shown = storage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle ?? metrics.paragraph
            let style = shown.mutableCopy() as! NSMutableParagraphStyle
            style.paragraphSpacing = CGFloat(lines) * metrics.lineHeight
            storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: end - start))
        }
        storage.endEditing()
        DiffTextBuilder.layOut(self)
    }

    /// A copy of a document's text, which only the one that's wrapped from it has.
    struct CopiedText: @unchecked Sendable {
        fileprivate let string: NSMutableAttributedString
    }

    func copyOfText() -> CopiedText {
        CopiedText(string: NSMutableAttributedString(attributedString: storage))
    }

    /// The first row of a conflict's card, by the conflict's index.
    public func row(ofConflict conflict: Int) -> Int? {
        conflicts?.cards.first { $0.conflict == conflict }?.rows.lowerBound
    }

    /// The conflict whose card a row is in.
    public func conflict(atRow row: Int) -> Int? {
        conflicts?.cards.first { $0.rows.contains(row) }?.conflict
    }

    /// The band of the hunk that a row belongs to, or nil for a row past the end.
    func hunkBand(atRow row: Int) -> HunkBand? {
        bandIndex(atRow: row).map { hunkBands[$0] }
    }

    /// The first row of the band of the hunk that a row belongs to, or nil for a
    /// row past the end.
    func hunkHeader(atRow row: Int) -> Int? {
        bandIndex(atRow: row).map { hunkHeaders[$0] }
    }

    private func bandIndex(atRow row: Int) -> Int? {
        guard lines.indices.contains(row) else { return nil }
        var low = 0
        var high = hunkHeaders.count
        while low < high {
            let middle = (low + high) / 2
            if hunkHeaders[middle] <= row { low = middle + 1 } else { high = middle }
        }
        return low > 0 ? low - 1 : nil
    }

    /// The first row at or after one that's a line of the file, rather than a
    /// hunk's band or git's remark, or else the last one before it.
    func fileRow(atOrAfter row: Int) -> Int? {
        func isOfFile(_ line: FilePatch.Line) -> Bool { line.kind != .hunkHeader && line.kind != .noNewline }
        let start = min(max(row, 0), lines.count)
        return lines[start...].firstIndex(where: isOfFile) ?? lines[..<start].lastIndex(where: isOfFile)
    }

    /// Where a line of the same diff in the other layout is in this one, for
    /// staying at the same place when the layout changes (decision 74). Every
    /// changed line is in both. A line that hunks leave out gives the header
    /// of the hunk that comes next, or of the last one.
    ///
    /// It goes through the rows, which takes about a millisecond for a
    /// million of them, and it only runs when someone changes the layout.
    func row(showing line: FilePatch.Line) -> (row: Int, isExact: Bool) {
        // A removed line is only in the old file, so it goes by that number.
        let number = line.newNumber ?? line.oldNumber ?? 0
        for (row, other) in lines.enumerated() where other.kind != .hunkHeader && other.kind != .noNewline {
            if other.kind == line.kind, other.oldNumber == line.oldNumber, other.newNumber == line.newNumber {
                return (row, true)
            }
            if let otherNumber = line.newNumber == nil ? other.oldNumber : other.newNumber, otherNumber > number {
                return (hunkHeader(atRow: row) ?? row, false)
            }
        }
        return (hunkHeaders.last ?? max(lines.count - 1, 0), false)
    }

    /// The row that a place in the text is on, such as a match's.
    public func row(ofCharacter character: Int) -> Int { lineIndex(atCharacter: character) }

    /// The index of the line that a position in the text belongs to.
    func lineIndex(atCharacter character: Int) -> Int {
        var low = 0
        var high = lineStarts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if lineStarts[middle] <= character { low = middle } else { high = middle }
        }
        return low
    }

    /// The number of digits in the largest line number.
    var numberDigits: Int { Self.numberDigits(of: lines) }

    static func numberDigits(of lines: [FilePatch.Line]) -> Int {
        let largest = lines.reduce(0) { max($0, $1.oldNumber ?? 0, $1.newNumber ?? 0) }
        return String(largest).count
    }

    /// Where some text shows, ignoring case, away from the main actor, since a
    /// very long patch takes a while.
    @concurrent public func matches(of query: String) async -> [NSRange] {
        ranges(of: query)
    }

    /// Which of some matches is at a place in the patch: the one that's `number`
    /// along, from 0, in the line whose text starts at a byte of the patch.
    public func index(ofMatch number: Int, inLineAt start: Int, among matches: [NSRange]) -> Int? {
        guard let first = matches.firstIndex(where: { match in
            let line = lines[lineIndex(atCharacter: match.location)]
            return line.kind != .hunkHeader && line.text.lowerBound == start && !line.text.isEmpty
        }) else { return nil }
        let index = first + number
        guard matches.indices.contains(index), lineIndex(atCharacter: matches[index].location) == lineIndex(atCharacter: matches[first].location) else { return nil }
        return index
    }

    /// Where some text shows, in order and without overlapping, in UTF-16 code
    /// units, stopping if the task is cancelled.
    func ranges(of query: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let text = storage.string as NSString
        var ranges: [NSRange] = []
        var start = 0
        while !Task.isCancelled {
            let found = text.range(of: query, options: .caseInsensitive, range: NSRange(location: start, length: text.length - start))
            guard found.location != NSNotFound else { break }
            ranges.append(found)
            start = found.upperBound
        }
        return ranges
    }
}

/// Builds what the text view shows from a patch, away from the main actor,
/// since a very long patch takes a while (decision 9). That includes laying out
/// the text, which nothing else is using yet, so the text view has only to draw
/// it. It also means the text view knows how tall the text is, where it would
/// otherwise estimate from the lines it had seen, and be 30% short on a long
/// patch, so that the scroller would move as the estimate changed.
nonisolated public enum DiffTextBuilder {
    /// The most lines to lay out ahead of time. It takes about 15 microseconds
    /// a line, so this many take about 0.8 seconds. It's more than the longest
    /// patch of a file in a release of Linux, which has 40,325 lines. A longer
    /// patch shows at once, and lays out as it's looked at, with an estimated
    /// height.
    static let wholeLayoutLimit = 50_000

    /// The most UTF-8 bytes to show of a line. Drawing a line takes time for
    /// all of it, even the part out of view, so a window of lines as long as
    /// minified code has took up to a second to draw each time the text moved.
    static let lineLimit = 10_000

    /// How many characters to lay out between checks for cancellation.
    private static let layoutStep = 1 << 18

    /// - Parameters:
    ///   - layout: How to lay the patch out. For `inline`, the patch should
    ///     have every line of the file.
    ///   - font: The code font to build it in, which is the one in use unless
    ///     something else is asked for.
    @concurrent
    public static func document(for patch: FilePatch, layout: DiffLayout = .hunks, in font: CodeFont = .current) async -> DiffDocument {
        build(patch, layout: layout, metrics: .of(font))
    }

    /// Builds a patch of a few lines where it's called, such as the sample of a
    /// diff in Settings, which isn't worth a task and shouldn't show empty first.
    public static func document(forShort patch: FilePatch, in font: CodeFont = .current) -> DiffDocument {
        build(patch, metrics: .of(font))
    }

    /// How many rows a patch takes, which says how tall it is before any of its
    /// text is built.
    static func rowCount(of opened: OpenedPatch, layout: DiffLayout, isSideBySide: Bool, keepsFirstGap: Bool) -> Int {
        let dropped = layout == .hunks && !keepsFirstGap && opened.gaps.first?.count == 0 ? 1 : 0
        let bands = layout == .inline ? 0 : (opened.gaps.count - dropped) * HunkBand.rowCount
        guard isSideBySide else { return opened.patch.lines.count - opened.gaps.count + bands }
        return SideRows(layout == .inline ? opened.patch.lines.filter { $0.kind != .hunkHeader } : opened.patch.lines).count + bands
    }

    /// The lines that go in the text, one for each of its rows, and the hunks'
    /// bands among them.
    struct Rows {
        var lines: [FilePatch.Line] = []
        var bands: [HunkBand] = []
        /// How many columns the bands' words take.
        var columns = 0

        /// A whole file comes as one hunk, whose header would only say that it
        /// starts at line 1 (decision 74). A file that became another kind of
        /// file comes as two, the old file and then the new one.
        init(wholeFile patch: FilePatch) {
            lines = patch.lines.filter { $0.kind != .hunkHeader }
        }

        /// Every line as it is, which a file's conflicts are.
        init(asIs patch: FilePatch) {
            lines = patch.lines
        }

        /// Each header becomes a band of empty rows, which still say they're
        /// the header's, so that nothing takes them for lines of the file.
        init(_ patch: FilePatch) {
            lines.reserveCapacity(patch.lines.count + patch.lines.count / 8)
            for (index, line) in patch.lines.enumerated() {
                guard line.kind == .hunkHeader else {
                    lines.append(line)
                    continue
                }
                let header = shownBytes(of: patch.bytes[line.text]).bytes
                let label: String
                if let plain = plainColumns(of: header) {
                    label = String(decoding: header, as: UTF8.self)
                    columns = max(columns, plain)
                } else {
                    label = shownText(of: header)
                    columns = max(columns, estimatedColumns(of: label))
                }
                add(HunkBand(row: lines.count, line: index, label: label), for: line)
            }
        }

        /// The same with bands that say what's left out before each hunk.
        init(_ opened: OpenedPatch, keepsFirstGap: Bool) {
            let patch = opened.patch
            lines.reserveCapacity(patch.lines.count + opened.gaps.count)
            var hunk = 0
            for line in patch.lines {
                guard line.kind == .hunkHeader else {
                    lines.append(line)
                    continue
                }
                defer { hunk += 1 }
                guard opened.gaps.indices.contains(hunk) else { continue }
                let gap = opened.gaps[hunk]
                if gap.count == 0, hunk == 0, !keepsFirstGap { continue }
                add(HunkBand(row: lines.count, line: gap.header, gap: .init(hunk: hunk, count: gap.count, isOpen: gap.isOpen)), for: line)
            }
        }

        private mutating func add(_ band: HunkBand, for line: FilePatch.Line) {
            bands.append(band)
            let empty = FilePatch.Line(kind: .hunkHeader, text: line.text.lowerBound..<line.text.lowerBound)
            lines.append(contentsOf: repeatElement(empty, count: HunkBand.rowCount))
        }
    }

    /// Which row each line of a change goes on when its two sides are beside
    /// each other.
    struct SideRows {
        private let lines: [FilePatch.Line]

        init(_ lines: [FilePatch.Line]) {
            self.lines = lines
        }

        /// Goes through the rows, with the index of the line on each side, or nil
        /// where a side has none. A run of removed and added lines starts with
        /// the first of each beside each other.
        func forEach(_ body: (_ old: Int?, _ new: Int?) -> Void) {
            var removed: [Int] = []
            var added: [Int] = []
            func endRun() {
                for index in 0..<max(removed.count, added.count) {
                    body(index < removed.count ? removed[index] : nil, index < added.count ? added[index] : nil)
                }
                removed.removeAll(keepingCapacity: true)
                added.removeAll(keepingCapacity: true)
            }
            var last = FilePatch.Line.Kind.context
            for (index, line) in lines.enumerated() {
                switch line.kind {
                case .removed:
                    // git prints a run's removed lines before its added ones, so
                    // one after those starts another run.
                    if !added.isEmpty { endRun() }
                    removed.append(index)
                case .added: added.append(index)
                // The remark is about the line before it, on its side.
                case .noNewline where last == .removed: removed.append(index)
                case .noNewline where last == .added: added.append(index)
                case .context, .noNewline, .hunkHeader:
                    endRun()
                    body(index, index)
                }
                if line.kind != .noNewline { last = line.kind }
            }
            endRun()
        }

        /// How many rows there are without the hunks' headers.
        var count: Int {
            var count = 0
            forEach { old, _ in
                if let old, lines[old].kind == .hunkHeader { return }
                count += 1
            }
            return count
        }
    }

    /// Only hunk headers and git's remarks differ from the text's attributes,
    /// and the layout manager draws the lines' backgrounds and the changed
    /// words, so most of a long patch costs no attributes.
    static func build(
        _ patch: FilePatch,
        layout: DiffLayout = .hunks,
        conflicts: ConflictLayout? = nil,
        metrics: DiffMetrics = .current
    ) -> DiffDocument {
        let rows = layout == .inline ? Rows(wholeFile: patch) : conflicts != nil ? Rows(asIs: patch) : Rows(patch)
        return build(rows, of: patch, layout: layout, conflicts: conflicts, metrics: metrics)
    }

    static func build(_ opened: OpenedPatch, keepsFirstGap: Bool = true, metrics: DiffMetrics = .current) -> DiffDocument {
        build(Rows(opened, keepsFirstGap: keepsFirstGap), of: opened.patch, layout: .hunks, metrics: metrics)
    }

    /// - Parameter wrapWidth: How wide the text and its line numbers are together,
    ///   for wrapping the lines to that, or nil for leaving them as long as they are.
    static func build(
        _ rows: Rows, of patch: FilePatch, layout: DiffLayout, conflicts: ConflictLayout? = nil, metrics: DiffMetrics, wrapWidth: CGFloat? = nil
    ) -> DiffDocument {
        let text = RowText(rows.lines, of: patch)
        let changedWords: [NSRange] = if rows.lines.count > wholeLayoutLimit {
            []
        } else if let conflicts {
            conflicts.cards.flatMap { Self.changedWords(in: $0, lines: rows.lines, lineStarts: text.lineStarts, of: patch) }
        } else {
            ChangedWords.ranges(in: Array(text.string.utf16), lines: rows.lines, lineStarts: text.lineStarts)
        }
        return document(rows, text: text, changedWords: changedWords, layout: layout, conflicts: conflicts, metrics: metrics, wrapWidth: wrapWidth)
    }

    /// What each side of a conflict changed in what they both started from. A
    /// conflicted file's sides aren't a change from one to the other, so each is
    /// compared on its own, as if it were a hunk that takes out the lines both
    /// started from and adds the side's.
    private static func changedWords(in card: ConflictCardLayout, lines: [FilePatch.Line], lineStarts: [Int], of patch: FilePatch) -> [NSRange] {
        guard let base = card.card.base, !base.isEmpty, !card.card.isResolved else { return [] }
        var bytes = base
        if bytes.last != 0x0A { bytes.append(0x0A) }
        var removed: [FilePatch.Line] = []
        var start = 0
        for (index, byte) in bytes.enumerated() where byte == 0x0A {
            removed.append(FilePatch.Line(kind: .removed, text: start..<index))
            start = index + 1
        }
        return card.versions.filter(\.id.isSide).flatMap { version -> [NSRange] in
            var hunk = FilePatch(bytes: bytes, lines: removed)
            let first = card.rows.lowerBound + version.body.lowerBound
            for line in lines[first..<(card.rows.lowerBound + version.body.upperBound)] {
                let start = hunk.bytes.count
                hunk.bytes += patch.bytes[line.text]
                hunk.lines.append(FilePatch.Line(kind: .added, text: start..<hunk.bytes.count))
            }
            let text = RowText(hunk.lines, of: hunk)
            let ranges = ChangedWords.ranges(in: Array(text.string.utf16), lines: hunk.lines, lineStarts: text.lineStarts)
            var line = 0
            return ranges.compactMap { range in
                while line + 1 < text.lineStarts.count, text.lineStarts[line + 1] <= range.location { line += 1 }
                guard line >= removed.count else { return nil }
                return NSRange(location: lineStarts[first + line - removed.count] + range.location - text.lineStarts[line], length: range.length)
            }
        }
    }

    /// - Parameter wrapWidth: How wide the two sides and the line between them are
    ///   together, for wrapping each to its half.
    static func buildSides(
        _ rows: Rows, of patch: FilePatch, layout: DiffLayout, metrics: DiffMetrics = .current, wrapWidth: CGFloat? = nil
    ) -> (old: DiffDocument, new: DiffDocument) {
        // What differs is found with both sides together, and then each side
        // gets its own.
        let together = RowText(rows.lines, of: patch)
        let changedWords = rows.lines.count <= wholeLayoutLimit
            ? ChangedWords.ranges(in: Array(together.string.utf16), lines: rows.lines, lineStarts: together.lineStarts)
            : []
        var changedWordsByLine: [Int: [NSRange]] = [:]
        var line = 0
        for range in changedWords {
            while line + 1 < together.lineStarts.count, together.lineStarts[line + 1] <= range.location { line += 1 }
            changedWordsByLine[line, default: []].append(NSRange(location: range.location - together.lineStarts[line], length: range.length))
        }

        var old = (lines: [FilePatch.Line](), from: [Int?](), fillers: Set<Int>())
        var new = old
        SideRows(rows.lines).forEach { oldLine, newLine in
            func add(_ index: Int?, to side: inout (lines: [FilePatch.Line], from: [Int?], fillers: Set<Int>)) {
                side.from.append(index)
                if let index {
                    side.lines.append(rows.lines[index])
                } else {
                    side.fillers.insert(side.lines.count)
                    side.lines.append(FilePatch.Line(kind: .context, text: 0..<0))
                }
            }
            add(oldLine, to: &old)
            add(newLine, to: &new)
        }
        func document(_ built: (lines: [FilePatch.Line], from: [Int?], fillers: Set<Int>), _ side: DiffSide) -> DiffDocument {
            var sideRows = rows
            sideRows.lines = built.lines
            // Where each line went says where each band did.
            var rowOfLine: [Int: Int] = [:]
            for (row, line) in built.from.enumerated() {
                if let line, rows.lines[line].kind == .hunkHeader { rowOfLine[line] = row }
            }
            sideRows.bands = rows.bands.map { band in
                var band = band
                band.row = rowOfLine[band.row] ?? band.row
                return band
            }
            let text = RowText(built.lines, of: patch)
            var words: [NSRange] = []
            for (row, line) in built.from.enumerated() {
                guard let line, let ranges = changedWordsByLine[line] else { continue }
                words += ranges.map { NSRange(location: text.lineStarts[row] + $0.location, length: $0.length) }
            }
            return Self.document(
                sideRows, text: text, changedWords: words, layout: layout, side: side, fillerRows: built.fillers, metrics: metrics,
                wrapWidth: wrapWidth.map { side == .old ? DiffSide.widths(in: $0).old : DiffSide.widths(in: $0).new }
            )
        }
        let sides = (old: document(old, .old), new: document(new, .new))
        DiffWrapping.level(sides.old, sides.new)
        return sides
    }

    /// The text of some rows, one line for each.
    private struct RowText {
        var string: String
        var lineStarts: [Int] = []
        var length = 0
        var columns = 0
        /// What's in gray: the headers and what Roga or git says about a line.
        var secondary: [NSRange] = []

        init(_ lines: [FilePatch.Line], of patch: FilePatch) {
            var utf8: [UInt8] = []
            utf8.reserveCapacity(patch.bytes.count)
            lineStarts.reserveCapacity(lines.count)
            for line in lines {
                lineStarts.append(length)
                let start = length
                let (bytes, isCut) = shownBytes(of: patch.bytes[line.text])
                if let plainColumns = plainColumns(of: bytes) {
                    utf8.append(contentsOf: bytes)
                    length += bytes.count
                    columns = max(columns, plainColumns)
                } else {
                    let shown = shownText(of: bytes)
                    utf8.append(contentsOf: shown.utf8)
                    length += shown.utf16.count
                    columns = max(columns, estimatedColumns(of: shown))
                }
                if line.kind == .hunkHeader || line.kind == .noNewline {
                    secondary.append(NSRange(location: start, length: length - start))
                }
                if isCut {
                    let shownLength = length
                    utf8.append(contentsOf: cutLineNote.utf8)
                    length += cutLineNote.utf16.count
                    columns = max(columns, length - start)
                    secondary.append(NSRange(location: shownLength, length: length - shownLength))
                }
                utf8.append(0x0A)
                length += 1
            }
            string = String(decoding: utf8, as: UTF8.self)
        }
    }

    private static func document(
        _ rows: Rows,
        text: RowText,
        changedWords: [NSRange],
        layout: DiffLayout,
        conflicts: ConflictLayout? = nil,
        side: DiffSide? = nil,
        fillerRows: Set<Int> = [],
        metrics: DiffMetrics,
        wrapWidth: CGFloat?
    ) -> DiffDocument {
        let attributed = NSMutableAttributedString(string: text.string, attributes: [
            .font: metrics.font,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: metrics.paragraph,
        ])
        for range in text.secondary {
            attributed.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range)
        }
        let length = text.length
        if let conflicts {
            let lineStarts = text.lineStarts
            for (index, row) in conflicts.rows.enumerated() {
                guard let row, let color = ConflictLayout.textColor(row) else { continue }
                let end = index + 1 < lineStarts.count ? lineStarts[index + 1] - 1 : length - 1
                let range = NSRange(location: lineStarts[index], length: end - lineStarts[index])
                attributed.addAttribute(.foregroundColor, value: color, range: range)
            }
        }
        // How tall wrapped text is comes from laying all of it out, which is too
        // much for the longest patches.
        let wrapColumns = rows.lines.count > wholeLayoutLimit ? nil : wrapWidth.map { width in
            let gutter = LineNumberGutter.thickness(digits: DiffDocument.numberDigits(of: rows.lines), side: side, metrics: metrics)
            return DiffWrapping.columns(in: width, besideGutter: gutter, metrics: metrics)
        }
        if let wrapColumns { DiffWrapping.hang(attributed, lineStarts: text.lineStarts, columns: wrapColumns, metrics: metrics) }
        let document = DiffDocument(
            // What a gap's row says doesn't scroll, so it doesn't make the text wider.
            text: attributed, lines: rows.lines, lineStarts: text.lineStarts, columns: wrapColumns ?? max(text.columns, rows.columns),
            changedWords: changedWords, hunkBands: rows.bands, layout: layout, conflicts: conflicts, side: side, fillerRows: fillerRows,
            metrics: metrics, wrapColumns: wrapColumns
        )
        layOut(document)
        return document
    }

    /// Lays out all of a document's text, unless it's one of the longest, and finds
    /// where its rows are.
    fileprivate static func layOut(_ document: DiffDocument) {
        guard document.rowCount <= wholeLayoutLimit else { return }
        let length = document.storage.length
        var laidOut = 0
        while laidOut < length {
            guard !Task.isCancelled else { return }
            laidOut = min(laidOut + layoutStep, length)
            document.layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: laidOut))
        }
        document.measure()
    }

    /// The same document with its lines wrapped.
    ///
    /// - Parameter copy: A copy of the document's text, which this changes.
    static func wrap(_ document: DiffDocument, text copy: DiffDocument.CopiedText, columns: Int) -> DiffDocument {
        let text = copy.string
        DiffWrapping.hang(text, lineStarts: document.lineStarts, columns: columns, metrics: document.metrics)
        let wrapped = DiffDocument(
            text: text, lines: document.lines, lineStarts: document.lineStarts, columns: columns, changedWords: document.changedWords,
            hunkBands: document.hunkBands, layout: document.layout, conflicts: document.conflicts, side: document.side,
            fillerRows: document.fillerRows, metrics: document.metrics, wrapColumns: columns
        )
        layOut(wrapped)
        return wrapped
    }

    /// Wraps a document away from the main actor.
    @concurrent
    static func wrapped(_ document: DiffDocument, text: DiffDocument.CopiedText, columns: Int) async -> DiffDocument {
        wrap(document, text: text, columns: columns)
    }

    private static let cutLineNote = " … Line truncated"

    /// The part of a line to show, which is all of it unless it's very long.
    private static func shownBytes(of bytes: ArraySlice<UInt8>) -> (bytes: ArraySlice<UInt8>, isCut: Bool) {
        guard bytes.count > lineLimit else { return (bytes, false) }
        var end = bytes.startIndex + lineLimit
        // Don't stop in the middle of a character, if it's in UTF-8.
        while end > bytes.startIndex, bytes[end] & 0xC0 == 0x80 { end -= 1 }
        return (bytes[..<end], true)
    }

    /// How many columns a line of printable ASCII and tabs takes, or nil if it
    /// has anything else, which takes more care to show. Nearly every line of
    /// code is this kind.
    private static func plainColumns(of bytes: ArraySlice<UInt8>) -> Int? {
        var columns = 0
        for byte in bytes {
            if byte == 0x09 {
                columns += DiffStyle.tabWidth - columns % DiffStyle.tabWidth
            } else if byte >= 0x20, byte < 0x7F {
                columns += 1
            } else {
                return nil
            }
        }
        return columns
    }

    /// The text to show for a line that isn't plain ASCII.
    ///
    /// A file that isn't UTF-8 is probably in Latin-1, which any bytes are
    /// valid in. Control characters, and the ones that end a line, would break
    /// the rule of one row per line, so they show as symbols. A form feed, which
    /// old C code has, would even end the text container. A carriage return at
    /// the end of a line stays, because with the newline after it, it ends the
    /// row like a newline does, and it's still there when the text is copied.
    private static func shownText(of bytes: ArraySlice<UInt8>) -> String {
        let text = String(validating: bytes, as: UTF8.self)
            ?? String(bytes: bytes, encoding: .isoLatin1)
            ?? String(decoding: bytes, as: UTF8.self)
        var scalars = String.UnicodeScalarView()
        let last = text.unicodeScalars.indices.last
        for index in text.unicodeScalars.indices {
            let scalar = text.unicodeScalars[index]
            switch scalar.value {
            case 0x09:
                scalars.append(scalar)
            case 0x0D where index == last:
                scalars.append(scalar)
            case 0..<0x20:
                scalars.append(Unicode.Scalar(0x2400 + scalar.value)!)
            case 0x7F:
                scalars.append("\u{2421}")
            case 0x85, 0x2028, 0x2029:
                scalars.append("\u{2424}")
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// Counts a character outside ASCII as two columns, which is the most that
    /// fonts usually take, so that the end of a long line isn't cut off.
    private static func estimatedColumns(of text: String) -> Int {
        var columns = 0
        for scalar in text.unicodeScalars {
            if scalar == "\t" {
                columns += DiffStyle.tabWidth - columns % DiffStyle.tabWidth
            } else {
                columns += scalar.isASCII ? 1 : 2
            }
        }
        return columns
    }
}
