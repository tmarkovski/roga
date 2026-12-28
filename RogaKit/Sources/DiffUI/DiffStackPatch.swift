import Foundation
import GitCore
import ThemeUI

/// One file's patch as a stack of files shows it: which of the lines between its
/// hunks show, whether it's the whole file, and whether its two sides are beside
/// each other.
nonisolated public struct DiffStackPatch: Sendable {
    public let opened: OpenedPatch
    public let layout: DiffLayout
    public let isSideBySide: Bool
    /// Whether the first hunk has a band when nothing comes before it, for its
    /// buttons to go on.
    public let keepsFirstGap: Bool
    /// How many rows its text takes.
    public let rowCount: Int

    public init(_ opened: OpenedPatch, layout: DiffLayout, isSideBySide: Bool, keepsFirstGap: Bool) {
        self.opened = opened
        self.layout = layout
        self.isSideBySide = isSideBySide
        self.keepsFirstGap = keepsFirstGap
        rowCount = DiffTextBuilder.rowCount(of: opened, layout: layout, isSideBySide: isSideBySide, keepsFirstGap: keepsFirstGap)
    }

    private var rows: DiffTextBuilder.Rows {
        layout == .inline ? DiffTextBuilder.Rows(wholeFile: opened.patch) : DiffTextBuilder.Rows(opened, keepsFirstGap: keepsFirstGap)
    }

    /// Builds the text right here, for a patch that's short enough.
    ///
    /// - Parameter wrapWidth: How wide the pane is, for wrapping lines to it, or
    ///   nil for leaving them as long as they are (decision 208).
    public func text(in font: CodeFont = .current, wrapWidth: CGFloat? = nil) -> DiffStackText {
        let metrics = DiffMetrics.of(font)
        guard isSideBySide else {
            return .one(DiffTextBuilder.build(rows, of: opened.patch, layout: layout, metrics: metrics, wrapWidth: wrapWidth))
        }
        let sides = DiffTextBuilder.buildSides(rows, of: opened.patch, layout: layout, metrics: metrics, wrapWidth: wrapWidth)
        return .sides(old: sides.old, new: sides.new)
    }

    /// Builds the text away from the main actor.
    @concurrent
    public func built(in font: CodeFont = .current, wrapWidth: CGFloat? = nil) async -> DiffStackText {
        text(in: font, wrapWidth: wrapWidth)
    }

    /// About how many lines the text takes in a pane of some width, from how long
    /// each line of the patch is, before any of it is built.
    public func estimatedLines(wrappedTo width: CGFloat, in font: CodeFont = .current) -> Int {
        guard rowCount <= DiffTextBuilder.wholeLayoutLimit else { return rowCount }
        let metrics = DiffMetrics.of(font)
        let lines = opened.patch.lines
        let gutter = LineNumberGutter.thickness(digits: DiffDocument.numberDigits(of: lines), side: isSideBySide ? .old : nil, metrics: metrics)
        let columns = DiffWrapping.columns(in: isSideBySide ? DiffSide.widths(in: width).old : width, besideGutter: gutter, metrics: metrics)
        func extra(_ line: FilePatch.Line) -> Int {
            line.kind == .hunkHeader ? 0 : DiffWrapping.estimatedLines(length: min(line.text.count, DiffTextBuilder.lineLimit), columns: columns) - 1
        }
        guard isSideBySide else { return lines.reduce(rowCount) { $0 + extra($1) } }
        var count = rowCount
        DiffTextBuilder.SideRows(lines).forEach { old, new in
            count += max(old.map { extra(lines[$0]) } ?? 0, new.map { extra(lines[$0]) } ?? 0)
        }
        return count
    }

    /// The row of the line whose text starts at a byte of the patch, worked out
    /// without building the text.
    public func row(ofLineAt start: Int) -> Int? {
        let lines = rows.lines
        func isIt(_ index: Int) -> Bool {
            lines[index].kind != .hunkHeader && lines[index].text.lowerBound == start
        }
        guard isSideBySide else { return lines.indices.first(where: isIt) }
        var row = 0
        var found: Int?
        DiffTextBuilder.SideRows(lines).forEach { old, new in
            if found == nil, old.map(isIt) == true || new.map(isIt) == true { found = row }
            row += 1
        }
        return found
    }
}

/// A place in a file's patch where some text was found.
nonisolated public struct PatchMatch: Sendable, Hashable {
    /// Where its line's text starts, in the patch's bytes.
    public var line: Int
    /// Which of the line's matches it is, from 0.
    public var number: Int

    /// Where some text shows in a patch, ignoring case, in the order of its lines.
    public static func find(_ query: String, in patch: FilePatch) -> [PatchMatch] {
        guard !query.isEmpty else { return [] }
        let wanted = Array(query.utf8)
        // Most code and most of what's looked for is ASCII, which is a hundred
        // times faster to compare as bytes.
        let isPlain = wanted.allSatisfy { $0 < 0x80 }
        let folded = wanted.map(lowercased)
        var matches: [PatchMatch] = []
        patch.bytes.withUnsafeBufferPointer { bytes in
            for line in patch.lines where line.kind != .hunkHeader && line.kind != .noNewline {
                if isPlain {
                    var number = 0
                    var position = line.text.lowerBound
                    while position + folded.count <= line.text.upperBound {
                        var length = 0
                        while length < folded.count, lowercased(bytes[position + length]) == folded[length] { length += 1 }
                        if length == folded.count {
                            matches.append(PatchMatch(line: line.text.lowerBound, number: number))
                            number += 1
                            position += length
                        } else {
                            position += 1
                        }
                    }
                } else {
                    let text = String(decoding: bytes[line.text], as: UTF8.self) as NSString
                    var start = 0
                    var number = 0
                    while true {
                        let found = text.range(of: query, options: .caseInsensitive, range: NSRange(location: start, length: text.length - start))
                        guard found.location != NSNotFound else { break }
                        matches.append(PatchMatch(line: line.text.lowerBound, number: number))
                        number += 1
                        start = found.upperBound
                    }
                }
            }
        }
        return matches
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte
    }
}
