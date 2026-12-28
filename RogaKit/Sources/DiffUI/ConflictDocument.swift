import AppKit
import GitCore
import ThemeUI

/// What a conflict's two sides are called, which its card says (decision 60). Roga names them by where they came
/// from, rather than by git's ours and theirs, which swap places in a rebase and a
/// stash pop.
nonisolated public struct ConflictSides: Sendable, Hashable {
    public struct Side: Sendable, Hashable {
        /// What it is, such as `main`, `origin/main`, `a17f9d3` or `the revert`.
        public var name: String
        /// More about it, such as a commit's short hash and subject.
        public var detail: String
        /// What keeping it is called, such as `Keep main's`.
        public var keepTitle: String
        /// What a conflict says once it's kept, such as `Kept main's`.
        public var keptTitle: String

        public init(name: String, detail: String, keepTitle: String, keptTitle: String) {
            self.name = name
            self.detail = detail
            self.keepTitle = keepTitle
            self.keptTitle = keptTitle
        }
    }

    /// The side git calls ours.
    public var ours: Side
    /// The side git calls theirs.
    public var theirs: Side
    /// What to say about the common ancestor in place of the label after its
    /// marker, such as jj's change and description, or nil to show the label.
    public var base: String?

    public init(ours: Side, theirs: Side, base: String? = nil) {
        self.ours = ours
        self.theirs = theirs
        self.base = base
    }
}

/// One of the versions a conflict's card can have, each with a check that puts it
/// in the file (decision 203).
nonisolated public enum ConflictVersionID: Sendable, Hashable {
    /// The side git calls ours.
    case ours
    /// The side git calls theirs.
    case theirs
    /// What an agent suggests.
    case suggestion
    /// Lines someone wrote themselves.
    case own

    var isSide: Bool { self == .ours || self == .theirs }
}

/// The lines someone is writing in a conflict's card. It's a class so that the
/// words typed so far stay when the card scrolls out of view, or shows again in a
/// newer copy of the document, without the document being built for each letter.
public final class ConflictDraft: Sendable {
    public var text: String

    public init(_ text: String) {
        self.text = text
    }

    /// How many lines it has, which is how much room it takes.
    public var lineCount: Int {
        text.utf8.count { $0 == 0x0A } + 1
    }
}

extension ConflictDraft: Hashable {
    nonisolated public static func == (one: ConflictDraft, other: ConflictDraft) -> Bool { one === other }
    nonisolated public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// What a conflict's card shows: which of its versions are checked, and what there
/// is beyond the two sides (decision 203).
nonisolated public struct ConflictCard: Sendable, Hashable {
    /// What's checked.
    public enum Kept: Sendable, Hashable {
        case ours, theirs, both, bothTheirsFirst, suggestion, own
    }

    /// Lines an agent came up with, which nothing uses until someone checks them.
    public struct Suggestion: Sendable, Hashable {
        /// The lines, each with its newline.
        public var lines: [UInt8]
        /// Such as `Suggested by Claude Code`.
        public var name: String
        /// Why, in a sentence.
        public var reason: String
        /// What keeping it is called, such as `Keep Claude Code's`.
        public var keepTitle: String
        /// What the card says once it's kept, such as `Kept Claude Code's`.
        public var keptTitle: String

        public init(lines: [UInt8], name: String, reason: String, keepTitle: String, keptTitle: String) {
            self.lines = lines
            self.name = name
            self.reason = reason
            self.keepTitle = keepTitle
            self.keptTitle = keptTitle
        }
    }

    public var kept: Kept?
    public var suggestion: Suggestion?
    /// The lines someone wrote, each with its newline.
    public var own: [UInt8]?
    /// The lines being written, while someone is writing them.
    public var draft: ConflictDraft?
    /// How many lines the draft had when the card was last laid out.
    public var draftLines = 0
    /// What both sides started from, which says what each one changed.
    public var base: [UInt8]?
    /// What to say in place of a side's lines, such as that it deleted the file.
    public var oursNote: String?
    public var theirsNote: String?
    /// Whether the conflict is about the whole file, as when a side deleted it. Then
    /// only one version can be kept, and there are no lines to write.
    public var isWholeFile = false

    public init(kept: Kept? = nil, base: [UInt8]? = nil) {
        self.kept = kept
        self.base = base
    }

    public var isResolved: Bool { kept != nil }

    /// Whether a version is checked.
    public func keeps(_ version: ConflictVersionID) -> Bool {
        switch (kept, version) {
        case (.ours, .ours), (.theirs, .theirs), (.suggestion, .suggestion), (.own, .own),
             (.both, .ours), (.both, .theirs), (.bothTheirsFirst, .ours), (.bothTheirsFirst, .theirs): true
        default: false
        }
    }

    /// Checks a version, or unchecks it. The two sides can both be checked,
    /// ours first until `swap()`, and an agent's lines or someone's own stand alone.
    public mutating func toggle(_ version: ConflictVersionID) {
        kept = switch version {
        case .ours:
            switch kept {
            case .ours: nil
            case .theirs where !isWholeFile: .both
            case .both, .bothTheirsFirst: .theirs
            default: .ours
            }
        case .theirs:
            switch kept {
            case .theirs: nil
            case .ours where !isWholeFile: .both
            case .both, .bothTheirsFirst: .ours
            default: .theirs
            }
        case .suggestion: kept == .suggestion || suggestion == nil ? nil : .suggestion
        case .own: kept == .own || own == nil ? nil : .own
        }
    }

    /// Turns the order of the two sides around.
    public mutating func swap() {
        switch kept {
        case .both: kept = .bothTheirsFirst
        case .bothTheirsFirst: kept = .both
        default: break
        }
    }

    /// The lines that go in the file, or nil when nothing's checked.
    public var choice: ConflictedFile.Choice? {
        switch kept {
        case .ours: .ours
        case .theirs: .theirs
        case .both: .both
        case .bothTheirsFirst: .bothTheirsFirst
        case .suggestion: suggestion.map { .lines($0.lines) }
        case .own: own.map { .lines($0) }
        case nil: nil
        }
    }

    /// What it says it kept, or nil when nothing's checked.
    func keptTitle(_ sides: ConflictSides) -> String? {
        switch kept {
        case .ours: sides.ours.keptTitle
        case .theirs: sides.theirs.keptTitle
        case .both: "Kept both, \(sides.ours.name) first"
        case .bothTheirsFirst: "Kept both, \(sides.theirs.name) first"
        case .suggestion: suggestion?.keptTitle
        case .own: "Kept your own"
        case nil: nil
        }
    }
}

/// The colors of a file's conflicts, from the canvas's Resolving conflicts page.
/// The two sides' are the color theme's (decision 71).
nonisolated enum ConflictColors {
    static let ours = ColorTheme.following(\.ours)
    static let theirs = ColorTheme.following(\.theirs)
    /// The panel's own color, which is around a card and under a version that's kept.
    static let panel = color(light: 0xFFFFFF, dark: 0x222222)
    /// Under a version that isn't kept while another is, which folds to its name.
    static let folded = color(light: 0xF7F7F6, dark: 0x1D1D1D)
    /// Around a card.
    static let edge = color(light: 0xD2D2CF, dark: 0x4A4A48)
    /// Around the card the keys act on, and the pale ring outside it, which are the
    /// message box's while the cursor is in it.
    static let current = color(light: 0xC94402, lightAlpha: 0.62, dark: 0xF0813F, darkAlpha: 0.7)
    static let currentGlow = color(light: 0xC94402, lightAlpha: 0.13, dark: 0xF0813F, darkAlpha: 0.17)
    /// The brand's orange, for a check.
    static let action = color(light: 0xC94402, dark: 0xF0813F)
    /// The fill of a check that a click would fill in, as a file's has.
    static let actionHover = color(light: 0xC94402, lightAlpha: 0.14, dark: 0xF0813F, darkAlpha: 0.24)
    /// The orange behind white words.
    static let actionFill = color(light: 0xC94402, dark: 0xC94402)
    /// The outline of a check that's empty.
    static let checkOutline = color(light: 0xB8B8B8, dark: 0x6B6B6B)

    static let oursTint = color(light: 0x007AFF, lightAlpha: 0.08, dark: 0x0A84FF, darkAlpha: 0.13)
    static let theirsTint = color(light: 0xAF52DE, lightAlpha: 0.08, dark: 0xBF5AF2, darkAlpha: 0.13)
    static let oursWords = color(light: 0x007AFF, lightAlpha: 0.2, dark: 0x0A84FF, darkAlpha: 0.36)
    static let theirsWords = color(light: 0xAF52DE, lightAlpha: 0.2, dark: 0xBF5AF2, darkAlpha: 0.36)

    private static func color(light: Int, lightAlpha: CGFloat = 1, dark: Int, darkAlpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { @Sendable appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255,
                alpha: isDark ? darkAlpha : lightAlpha
            )
        }
    }
}

/// What a row of a conflicted file is, beyond a line of the file.
nonisolated enum ConflictRow: Sendable, Hashable {
    /// Room for a version's name and check, for the lines being written, or for the
    /// card's foot. It's empty in the text, and `ConflictCardView` draws over it.
    case space
    /// One of a version's lines.
    case line(ConflictVersionID, isKept: Bool)
    /// What a version with no lines says.
    case empty(ConflictVersionID, isKept: Bool)

    /// A side's lines have its tint until something is kept. Then what's kept is on
    /// the panel's own color, as the rest of the file is.
    var background: NSColor? {
        switch self {
        case .line(let version, isKept: false), .empty(let version, isKept: false): ConflictCardLayout.tint(version)
        case .space, .line, .empty: nil
        }
    }

    /// What's behind the words a side changed.
    var changedWords: NSColor? {
        switch self {
        case .line(.ours, isKept: false): ConflictColors.oursWords
        case .line(.theirs, isKept: false): ConflictColors.theirsWords
        case .space, .line, .empty: nil
        }
    }

    /// Whether its text stands at the top of its row rather than the bottom. A row
    /// has some air above its text, which keeps one line off the next, and this
    /// puts it under a version's lines instead, so that they stand in the middle of
    /// the room between the version's name and what's under it (decision 140).
    var raisesText: Bool { self != .space }
}

/// Where the parts of one conflict's card are, in rows of the text and in points
/// from the top of its first row. Every line of a diff is the same height, which is
/// how a position in the view becomes a row, so each part that isn't a line of code
/// takes as many whole rows as it needs. Once lines are wrapped, `placedCards` has
/// these in visual lines instead (decision 208).
nonisolated struct ConflictCardLayout: Sendable, Hashable {
    struct Version: Sendable, Hashable {
        var id: ConflictVersionID
        var name: String
        var detail: String
        var keepTitle: String
        var isKept: Bool
        /// Whether only its name shows, because something else is kept.
        var isFolded: Bool
        /// The rows its name is over, and its lines, counted from the card's first.
        var header: Range<Int>
        var body: Range<Int>
    }

    /// The space around a card, above and below it and at its sides.
    static let topMargin: CGFloat = 5
    static let bottomMargin: CGFloat = 8
    static let sideMargin: CGFloat = 8
    static let cornerRadius: CGFloat = 11
    /// The space under a version's lines.
    static let bodyPadding: CGFloat = 6
    /// The space above the lines being written.
    static let draftPadding: CGFloat = 5
    static let headerHeight: CGFloat = 34
    static let footHeight: CGFloat = 51

    /// The conflict's index in the file.
    var conflict: Int
    var card: ConflictCard
    /// The card's rows in the document.
    var rows: Range<Int>
    var versions: [Version]
    /// The rows of the lines being written, counted from the card's first.
    var draft: Range<Int>?
    /// The rows of the foot, or of the margin under a card that has none because it
    /// can't be resolved here.
    var foot: Range<Int>
    var hasFoot: Bool

    static func rowCount(_ height: CGFloat, _ lineHeight: CGFloat) -> Int {
        Int((height / lineHeight).rounded(.up))
    }

    /// Where a part starts, under the padding of the version above it.
    private func top(ofPartAt row: Int, afterLines: Bool, lineHeight: CGFloat) -> CGFloat {
        CGFloat(row) * lineHeight + (row == 0 ? Self.topMargin : afterLines ? Self.bodyPadding : 0)
    }

    /// A version's area, from the line above it to the line under it.
    func frame(of index: Int, lineHeight: CGFloat) -> (top: CGFloat, nameBottom: CGFloat, bottom: CGFloat) {
        let version = versions[index]
        let top = top(ofPartAt: version.header.lowerBound, afterLines: index > 0 && !versions[index - 1].body.isEmpty, lineHeight: lineHeight)
        let bottom = index + 1 < versions.count
            ? frame(of: index + 1, lineHeight: lineHeight).top
            : (draft.map { self.top(ofPartAt: $0.lowerBound, afterLines: !version.body.isEmpty, lineHeight: lineHeight) } ?? footTop(lineHeight: lineHeight))
        return (top, CGFloat(version.header.upperBound) * lineHeight, bottom)
    }

    /// Where the lines being written are, from the line above them to the one under.
    func draftFrame(lineHeight: CGFloat) -> (top: CGFloat, bottom: CGFloat)? {
        guard let draft else { return nil }
        let top = top(ofPartAt: draft.lowerBound, afterLines: versions.last?.body.isEmpty == false, lineHeight: lineHeight)
        return (top, footTop(lineHeight: lineHeight))
    }

    /// Where the line above the foot is, or the card's edge when it has no foot.
    func footTop(lineHeight: CGFloat) -> CGFloat {
        let isAfterLines = draft == nil && versions.last?.body.isEmpty == false
        return top(ofPartAt: foot.lowerBound, afterLines: isAfterLines, lineHeight: lineHeight)
    }

    /// The bottom of the card, above its margin.
    func bottom(lineHeight: CGFloat) -> CGFloat {
        hasFoot ? CGFloat(foot.upperBound) * lineHeight - Self.bottomMargin : footTop(lineHeight: lineHeight) + 1
    }

    static func tint(_ version: ConflictVersionID) -> NSColor? {
        switch version {
        case .ours: ConflictColors.oursTint
        case .theirs: ConflictColors.theirsTint
        case .suggestion, .own: nil
        }
    }
}

/// What a document of a conflicted file knows beyond its lines.
nonisolated struct ConflictLayout: Sendable {
    /// What each row is, or nil for a line of the file.
    var rows: [ConflictRow?]
    /// The conflicts' cards, in order.
    var cards: [ConflictCardLayout]
    var sides: ConflictSides

    /// The color a row's text takes, when it isn't code.
    static func textColor(_ row: ConflictRow) -> NSColor? {
        switch row {
        case .space, .line: nil
        case .empty: .secondaryLabelColor
        }
    }
}

/// How Roga shows a file with conflicts: its lines, and each conflict as a card
/// with its versions, one under the other (decision 203).
nonisolated extension DiffTextBuilder {
    /// - Parameters:
    ///   - cards: What each conflict's card shows, by the conflict's index. One
    ///     that's left out has nothing kept yet.
    ///   - canResolve: Whether the conflicts can be resolved from here. Otherwise
    ///     the cards have no foot.
    ///   - font: The code font to build it in, which is the one in use unless
    ///     something else is asked for.
    @concurrent
    public static func document(
        for file: ConflictedFile,
        cards: [Int: ConflictCard],
        sides: ConflictSides,
        canResolve: Bool = true,
        in font: CodeFont = .current
    ) async -> DiffDocument {
        build(file, cards: cards, sides: sides, canResolve: canResolve, metrics: .of(font))
    }

    static func build(
        _ file: ConflictedFile,
        cards: [Int: ConflictCard] = [:],
        sides: ConflictSides,
        canResolve: Bool = true,
        metrics: DiffMetrics = .current
    ) -> DiffDocument {
        var bytes: [UInt8] = []
        var lines: [FilePatch.Line] = []
        var rows: [ConflictRow?] = []
        var layouts: [ConflictCardLayout] = []

        func add(_ text: some Collection<UInt8>, _ row: ConflictRow?, number: Int?) {
            let start = bytes.count
            bytes.append(contentsOf: text)
            lines.append(FilePatch.Line(kind: .context, newNumber: number, text: start..<bytes.count))
            bytes.append(0x0A)
            rows.append(row)
        }
        // Adds each line of some text, numbered from a line if it's one, and says
        // how many there were.
        func addLines(_ text: ArraySlice<UInt8>, _ row: ConflictRow?, from number: Int?) -> Int {
            var count = 0
            var start = text.startIndex
            while start < text.endIndex {
                let newline = text[start...].firstIndex(of: 0x0A)
                add(text[start..<(newline ?? text.endIndex)], row, number: number.map { $0 + count })
                count += 1
                start = newline.map { $0 + 1 } ?? text.endIndex
            }
            return count
        }
        func addSpace(_ height: CGFloat) {
            for _ in 0..<ConflictCardLayout.rowCount(height, metrics.lineHeight) { add([], .space, number: nil) }
        }

        func addCard(_ index: Int, _ conflict: ConflictedFile.Conflict) {
            let card = cards[index] ?? ConflictCard()
            let first = rows.count
            var versions: [ConflictCardLayout.Version] = []
            func addVersion(_ id: ConflictVersionID, _ side: (name: String, detail: String, keepTitle: String), _ text: ArraySlice<UInt8>, note: String? = nil) {
                let isKept = card.keeps(id)
                let isFolded = card.isResolved && !isKept
                let header = rows.count - first
                addSpace(ConflictCardLayout.headerHeight)
                let body = rows.count - first
                if !isFolded {
                    if note != nil || text.isEmpty {
                        add(Array((note ?? "No lines").utf8), .empty(id, isKept: isKept), number: nil)
                    } else {
                        _ = addLines(text, .line(id, isKept: isKept), from: nil)
                    }
                }
                versions.append(ConflictCardLayout.Version(
                    id: id, name: side.name, detail: side.detail, keepTitle: side.keepTitle, isKept: isKept, isFolded: isFolded,
                    header: header..<body, body: body..<(rows.count - first)
                ))
            }
            func addSide(_ id: ConflictVersionID) {
                let side = id == .ours ? sides.ours : sides.theirs
                addVersion(
                    id, (side.name, side.detail, side.keepTitle),
                    file.bytes[id == .ours ? conflict.ours : conflict.theirs], note: id == .ours ? card.oursNote : card.theirsNote
                )
            }
            // In the order they have in the file, when that's both.
            for id in card.kept == .bothTheirsFirst ? [ConflictVersionID.theirs, .ours] : [.ours, .theirs] { addSide(id) }
            if let suggestion = card.suggestion {
                addVersion(.suggestion, (suggestion.name, suggestion.reason, suggestion.keepTitle), suggestion.lines[...])
            }
            // While they're being written, the lines are in the draft.
            if let own = card.own, card.draft == nil {
                addVersion(.own, ("Your own", "", "Keep your own"), own[...])
            }
            var draft: Range<Int>?
            if card.draft != nil {
                let start = rows.count - first
                // One more than there are lines, so that a new one has room at once.
                for _ in 0..<(max(card.draftLines, 1) + 2) { add([], .space, number: nil) }
                draft = start..<(rows.count - first)
            }
            let foot = rows.count - first
            addSpace(canResolve ? ConflictCardLayout.footHeight : ConflictCardLayout.bodyPadding + ConflictCardLayout.bottomMargin + 1)
            layouts.append(ConflictCardLayout(
                conflict: index, card: card, rows: first..<rows.count, versions: versions, draft: draft,
                foot: foot..<(rows.count - first), hasFoot: canResolve
            ))
        }

        var position = 0
        var number = 1
        for (index, conflict) in file.conflicts.enumerated() {
            number += addLines(file.bytes[position..<conflict.range.lowerBound], nil, from: number)
            position = conflict.range.upperBound
            addCard(index, conflict)
            // The numbers are the lines on disk, which has the conflict's markers
            // until something is kept.
            let onDisk = cards[index]?.choice.map { file.lines($0, for: conflict) } ?? Array(file.bytes[conflict.range])
            number += onDisk.count { $0 == 0x0A } + (onDisk.last.map { $0 != 0x0A } == true ? 1 : 0)
        }
        _ = addLines(file.bytes[position...], nil, from: number)

        let patch = FilePatch(bytes: bytes, lines: lines)
        return build(patch, conflicts: ConflictLayout(rows: rows, cards: layouts, sides: sides), metrics: metrics)
    }
}
