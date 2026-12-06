import AppKit
import GitCore
import Testing
@testable import DiffUI

/// How a file with conflicts shows (decision 60).
struct ConflictDocumentTests {
    let sides = ConflictSides(
        ours: .init(name: "main", detail: "a17f9d3 · Add a retry button", keepTitle: "Keep main's", keptTitle: "Kept main's"),
        theirs: .init(name: "origin/main", detail: "86b3386 · Show the error", keepTitle: "Keep origin/main's", keptTitle: "Kept origin/main's")
    )

    let file = ConflictedFile.parse(Array("""
        top
        <<<<<<< HEAD
        ours
        =======
        theirs
        >>>>>>> origin/main
        middle
        <<<<<<< HEAD
        =======
        added
        >>>>>>> origin/main
        end

        """.utf8))

    func rows(_ document: DiffDocument) -> [String] {
        document.storage.string.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map(String.init)
    }

    func numbers(_ document: DiffDocument) -> [Int?] {
        document.lines.map(\.newNumber)
    }

    @Test func showsEachConflictWithItsSidesNamed() {
        let document = DiffTextBuilder.build(file, choices: [:], sides: sides)
        // A band's rows and a side's are empty, since what they say is drawn over
        // them.
        #expect(rows(document) == [
            "top",
            "",
            "",
            "",
            "ours",
            "",
            "theirs",
            "middle",
            "",
            "",
            "",
            "No lines",
            "",
            "added",
            "end",
        ])
        #expect(document.conflicts?.labels == [
            3: ConflictSideLabel(part: .ours, name: "main", detail: "a17f9d3 · Add a retry button"),
            5: ConflictSideLabel(part: .theirs, name: "origin/main", detail: "86b3386 · Show the error"),
            10: ConflictSideLabel(part: .ours, name: "main", detail: "a17f9d3 · Add a retry button"),
            12: ConflictSideLabel(part: .theirs, name: "origin/main", detail: "86b3386 · Show the error"),
        ])
        // The numbers are the lines on disk, where the markers take lines too.
        #expect(numbers(document) == [1, nil, nil, nil, 3, nil, 5, 7, nil, nil, nil, nil, nil, 10, 12])
        #expect(document.conflictBands == [
            ConflictBand(row: 1, conflict: 0, isResolved: false),
            ConflictBand(row: 8, conflict: 1, isResolved: false),
        ])
        #expect(document.unresolvedConflictRows == [1..<7, 8..<14])
        #expect(document.conflicts?.edits == [0: "ours\ntheirs", 1: "added"])
        #expect(document.hasConflicts)
        #expect(document.hunkHeaders.isEmpty)
    }

    @Test func showsWhatAResolvedConflictKept() {
        let document = DiffTextBuilder.build(file, choices: [0: .both, 1: .ours], sides: sides)
        #expect(rows(document) == [
            "top",
            "",
            "",
            "ours",
            "theirs",
            "middle",
            "",
            "",
            "No lines",
            "end",
        ])
        #expect(numbers(document) == [1, nil, nil, 2, 3, 4, nil, nil, nil, 5])
        #expect(document.conflictBands.map(\.isResolved) == [true, true])
        #expect(document.conflictBands.map(\.kept) == ["Kept both", "Kept main's"])
        #expect(document.unresolvedConflictRows.isEmpty)
        #expect(document.conflicts?.edits.isEmpty == true)
    }

    @Test func colorsEachSide() {
        let document = DiffTextBuilder.build(file, choices: [:], sides: sides)
        #expect(document.background(ofRow: 0) == nil)
        #expect(document.background(ofRow: 4) != nil)
        #expect(document.background(ofRow: 6) != nil)
        #expect(document.conflicts?.rows[4] == .line(.ours))
        #expect(document.conflicts?.rows[6] == .line(.theirs))
        #expect(ConflictRow.line(.ours).bar == ConflictColors.ours)
        #expect(ConflictRow.line(.theirs).bar == ConflictColors.theirs)
        // The row that names a side has its lines' tint and bar.
        #expect(document.background(ofRow: 3) == document.background(ofRow: 4))
        #expect(document.background(ofRow: 5) == document.background(ofRow: 6))
        #expect(ConflictRow.label(.ours).bar == ConflictColors.ours)
        #expect(ConflictRow.label(.theirs).bar == ConflictColors.theirs)
        // A band is filled with gray, and has a line under its last row.
        #expect(document.background(ofRow: 1) == ConflictColors.band)
        #expect(document.conflicts?.rows[1]?.endsBand(before: document.conflicts?.row(after: 1)) == false)
        #expect(document.conflicts?.rows[2]?.endsBand(before: document.conflicts?.row(after: 2)) == true)
    }

    /// A side's lines stand at the top of their rows, so that the air a row has
    /// above its text goes under them, and the side's last line has room under it
    /// (decision 140). The file's lines, and what a resolved conflict kept, stand
    /// where a diff's lines do.
    @Test func standsASidesLinesAtTheTopOfTheirRows() {
        let document = DiffTextBuilder.build(file, choices: [:], sides: sides)
        let layoutManager = document.layoutManager
        layoutManager.ensureLayout(for: document.container)
        func baseline(ofRow row: Int) -> CGFloat {
            layoutManager.location(forGlyphAt: layoutManager.glyphIndexForCharacter(at: document.lineStarts[row])).y
        }
        let metrics = document.metrics
        #expect(metrics.air > 0)
        #expect(baseline(ofRow: 0) == metrics.baseline)
        #expect(baseline(ofRow: 4) == metrics.baseline - metrics.air)
        #expect(baseline(ofRow: 6) == metrics.baseline - metrics.air)
        #expect(baseline(ofRow: 11) == metrics.baseline - metrics.air)
        #expect(baseline(ofRow: 7) == metrics.baseline)

        let resolved = DiffTextBuilder.build(file, choices: [0: .ours], sides: sides)
        resolved.layoutManager.ensureLayout(for: resolved.container)
        #expect(resolved.conflicts?.rows[3] == .line(.kept))
        #expect(resolved.layoutManager.location(forGlyphAt: resolved.layoutManager.glyphIndexForCharacter(at: resolved.lineStarts[3])).y == metrics.baseline)
    }

    @Test func showsWhatBothStartedFromWhenTheFileHasIt() {
        let file = ConflictedFile.parse(Array("<<<<<<< HEAD\nours\n||||||| 18f3a41\nbase\n=======\ntheirs\n>>>>>>> x\n".utf8))
        let document = DiffTextBuilder.build(file, choices: [:], sides: sides)
        #expect(document.conflicts?.labels.values.contains(ConflictSideLabel(part: .base, name: "Common ancestor", detail: "18f3a41")) == true)
        #expect(rows(document).contains("base"))
    }
}
