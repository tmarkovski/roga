import AppKit
import GitCore

/// Draws the background of each line across the full width of the view, which
/// a background color in the text can't do: it would stop where the text does.
/// It also draws the line under each hunk's band, whose rows are empty in the text.
/// What the band says is drawn over the gutter and the text, by `HunkHeaders`, and
/// so is all of a conflict's card but its lines, by `ConflictCardView`.
nonisolated final class DiffLayoutManager: NSLayoutManager, NSLayoutManagerDelegate, @unchecked Sendable {
    weak var document: DiffDocument?
    /// Where the text being searched for shows, in order.
    var matches: [NSRange] = []
    /// Which of the matches the search is at.
    var currentMatch: Int?
    /// A fill over a row's own background, such as for the lines of a block
    /// in a blame that the pointer is over.
    var rowFill: ((Int) -> NSColor?)?

    override init() {
        super.init()
        // It stands some rows' text higher than TextKit would.
        delegate = self
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        delegate = self
    }

    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        var bands: [HunkBand] = []
        if let document, let context = NSGraphicsContext.current?.cgContext {
            enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, glyphs, _ in
                let row = document.lineIndex(atCharacter: self.characterIndexForGlyph(at: glyphs.location))
                if document.lines[row].kind == .hunkHeader, let band = document.hunkBand(atRow: row), bands.last != band {
                    bands.append(band)
                }
                // Much wider than the view, whether or not the text is, and
                // drawing stops at the view's edge.
                self.fill(row, of: document, in: CGRect(x: 0, y: rect.minY + origin.y, width: 1e7, height: rect.height), context)
            }
            drawChangedWords(of: document, forGlyphRange: glyphs, at: origin, in: context)
            enumerateRects(of: matches, forGlyphRange: glyphs, at: origin) { index, rect in
                let color = index == self.currentMatch ? DiffStyle.currentMatchBackground : DiffStyle.matchBackground
                context.setFillColor(color.cgColor)
                context.fill(rect)
            }
        }
        // This draws the selection, over the backgrounds.
        super.drawBackground(forGlyphRange: glyphs, at: origin)
        if let document {
            for band in bands where band.gap == nil {
                draw(band, of: document, at: origin)
            }
        }
    }

    private func fill(_ row: Int, of document: DiffDocument, in rect: CGRect, _ context: CGContext) {
        for color in [document.background(ofRow: row), rowFill?(row)].compactMap(\.self) {
            context.setFillColor(color.cgColor)
            context.fill(rect)
        }
    }

    /// Takes the backgrounds of lines that wrap on to the edge of the view. A text
    /// view draws no further than its container, which for those is only as wide as
    /// a whole number of columns.
    func drawBackgroundsBesideText(in dirty: NSRect, at origin: NSPoint) {
        guard let document, document.wrapColumns != nil, !document.lines.isEmpty,
              let container = textContainers.first, let context = NSGraphicsContext.current?.cgContext else { return }
        let edge = origin.x + container.size.width
        guard dirty.maxX > edge else { return }
        let bottom = min(dirty.maxY - origin.y, CGFloat(document.visualLineCount) * document.metrics.lineHeight)
        var row = document.row(atY: max(0, dirty.minY - origin.y))
        while row < document.lines.count, document.top(ofRow: row) < bottom {
            let height = CGFloat(document.visualLines(ofRow: row).count) * document.metrics.lineHeight
            fill(row, of: document, in: CGRect(x: edge, y: origin.y + document.top(ofRow: row), width: dirty.maxX - edge, height: height), context)
            if document.lines[row].kind == .hunkHeader, let band = document.hunkBand(atRow: row), band.row == row, band.gap == nil {
                draw(band, of: document, at: origin, from: edge)
            }
            row += 1
        }
    }

    /// Stands a conflict's versions' lines at the top of their rows rather than the
    /// bottom, so that the air above a row's text goes under them, and a version's
    /// last line doesn't run up against what's under it (decision 140).
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard let document, let conflicts = document.conflicts, glyphRange.length > 0 else { return false }
        let row = document.lineIndex(atCharacter: characterIndexForGlyph(at: glyphRange.location))
        guard conflicts.rows[row]?.raisesText == true else { return false }
        baselineOffset.pointee -= document.metrics.air
        return true
    }

    /// Draws the line at the bottom of a hunk's band, across the full width of the view.
    private func draw(_ band: HunkBand, of document: DiffDocument, at origin: NSPoint, from x: CGFloat = 0) {
        let metrics = document.metrics
        let top = origin.y + document.top(ofRow: band.row)
        let content = HunkBand.content(lineHeight: metrics.lineHeight)
        NSColor.separatorColor.setFill()
        NSRect(x: x, y: top + content.top + content.height - 1, width: 1e7, height: 1).fill(using: .sourceOver)
    }

    private func drawChangedWords(of document: DiffDocument, forGlyphRange glyphs: NSRange, at origin: NSPoint, in context: CGContext) {
        enumerateRects(of: document.changedWords, forGlyphRange: glyphs, at: origin) { index, rect in
            let row = document.lineIndex(atCharacter: document.changedWords[index].location)
            guard let color = document.conflicts.map({ $0.rows[row]?.changedWords }) ?? DiffStyle.changedWordBackground(document.lines[row].kind) else { return }
            context.setFillColor(color.cgColor)
            let radius = DiffStyle.changedWordCornerRadius
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
    }

    /// Goes through those of some sorted ranges that are among the lines being
    /// drawn, so that only those take any time, however many ranges there are.
    private func enumerateRects(of ranges: [NSRange], forGlyphRange glyphs: NSRange, at origin: NSPoint, body: @escaping (Int, CGRect) -> Void) {
        guard !ranges.isEmpty, let container = textContainers.first else { return }
        let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var index = Self.firstRange(of: ranges, endingAfter: characters.location)
        let isWrapped = document?.wrapColumns != nil
        while index < ranges.count, ranges[index].location < characters.upperBound {
            let range = glyphRange(forCharacterRange: ranges[index], actualCharacterRange: nil)
            if isWrapped {
                // Asked for all of a range that goes on to another line, TextKit
                // starts that line's part at the edge rather than at its indentation.
                enumerateLineFragments(forGlyphRange: range) { _, _, _, line, _ in
                    guard let part = range.intersection(line) else { return }
                    body(index, self.boundingRect(forGlyphRange: part, in: container).offsetBy(dx: origin.x, dy: origin.y))
                }
            } else {
                enumerateEnclosingRects(
                    forGlyphRange: range, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container
                ) { rect, _ in
                    body(index, rect.offsetBy(dx: origin.x, dy: origin.y))
                }
            }
            index += 1
        }
    }

    private static func firstRange(of ranges: [NSRange], endingAfter character: Int) -> Int {
        var low = 0
        var high = ranges.count
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].upperBound <= character { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
