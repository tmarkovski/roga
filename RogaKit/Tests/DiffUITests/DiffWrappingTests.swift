import AppKit
import GitCore
import ThemeUI
import Testing
@testable import DiffUI

/// Lines wrapped to the view (decision 208).
@Suite(.timeLimit(.minutes(1)))
struct DiffWrappingTests {
    private static let line = DiffMetrics.current.lineHeight
    private static let words = "let value = first(second, third) + fourth(fifth, sixth) + seventh(eighth, ninth)"

    /// A patch whose every third line is too long for a narrow view.
    private static func patch(_ count: Int) throws -> FilePatch {
        let lines = (1...count).map { "+line \($0)" + ($0 % 3 == 0 ? "\t\(words)" : "") + "\n" }
        return try PatchParser.parse(Array(("@@ -0,0 +1,\(count) @@\n" + lines.joined()).utf8))
    }

    private func stackPatch(_ text: String, isSideBySide: Bool = false) throws -> DiffStackPatch {
        DiffStackPatch(OpenedPatch(try PatchParser.parse(Array(text.utf8))), layout: .hunks, isSideBySide: isSideBySide, keepsFirstGap: false)
    }

    /// Where TextKit has the first line of each row, which is what's drawn.
    private func tops(_ document: DiffDocument) -> [CGFloat] {
        document.lineStarts.map {
            document.layoutManager.lineFragmentRect(forGlyphAt: document.layoutManager.glyphIndexForCharacter(at: $0), effectiveRange: nil).minY
        }
    }

    // MARK: Documents

    @Test func aLongLineTakesSeveralLinesAndTheTextStaysTheSame() throws {
        let patch = try stackPatch("@@ -1,2 +1,3 @@\n short\n+    \(Self.words)\n last\n")
        let whole = patch.text().documents[0]
        let wrapped = patch.text(wrapWidth: 300).documents[0]
        #expect(wrapped.storage.string == whole.storage.string)
        #expect(whole.visualLineCount == 3)
        let lines = wrapped.visualLines(ofRow: 1)
        #expect(lines.lowerBound == 1)
        #expect(lines.count > 2)
        #expect(wrapped.visualLine(ofRow: 2) == lines.upperBound)
        #expect(wrapped.visualLineCount == lines.upperBound + 1)
        #expect(tops(wrapped) == (0..<3).map(wrapped.top(ofRow:)))
        // Every line of a row is the row's, and past the ends each is one line.
        #expect(lines.allSatisfy { wrapped.row(atVisualLine: $0) == 1 })
        #expect(wrapped.row(atVisualLine: -2) == -2)
        #expect(wrapped.row(atVisualLine: wrapped.visualLineCount) == 3)
        #expect(wrapped.visualLine(ofRow: 4) == wrapped.visualLineCount + 1)
    }

    @Test func aWrappedLineGoesOnUnderItsIndentation() throws {
        let metrics = DiffMetrics.current
        for (indent, columns) in [("    ", 4), ("\t", 8), ("", 0)] {
            let document = try stackPatch("@@ -0,0 +1 @@\n+\(indent)\(Self.words)\n").text(wrapWidth: 400).documents[0]
            #expect(document.visualLineCount > 1)
            let second = document.layoutManager.glyphRange(
                forBoundingRect: NSRect(x: 0, y: Self.line * 1.5, width: 1_000, height: 1), in: document.container
            )
            let x = document.layoutManager.boundingRect(forGlyphRange: NSRange(location: second.location, length: 1), in: document.container).minX
            #expect(abs(x - DiffStyle.textPadding - CGFloat(columns) * metrics.columnWidth) < 0.5)
        }
    }

    @Test func aWordThatIsTooLongIsSplit() throws {
        let document = try stackPatch("@@ -0,0 +1 @@\n+\(String(repeating: "x", count: 500))\n").text(wrapWidth: 300).documents[0]
        let columns = try #require(document.wrapColumns)
        #expect(document.visualLineCount == (500 + columns - 1) / columns)
    }

    /// Characters outside ASCII are as wide as their fonts make them, and a row's
    /// place comes from the layout, so they can't put what's after them off.
    @Test func rowsAreWhereTheyreDrawnWhateverTheirCharacters() throws {
        let text = (1...40).map { "+\(String(repeating: "日本語 émigré 🎉 ", count: $0 % 7)) \($0)\r\n" }.joined()
        let document = try stackPatch("@@ -0,0 +1,40 @@\n" + text).text(wrapWidth: 320).documents[0]
        #expect(document.visualLineCount > 40)
        #expect(tops(document) == (0..<40).map(document.top(ofRow:)))
    }

    /// The two sides wrap at different places, and what's beside each other has to
    /// stay there.
    @Test func bothSidesOfARowAreAsTall() throws {
        let removed = "-a\n-\(Self.words)\n-c\n", added = "+\(Self.words) \(Self.words)\n+b\n+c\n+\(Self.words)\n"
        let patch = try stackPatch("@@ -1,5 +1,6 @@\n before\n\(removed)\(added) after\n", isSideBySide: true)
        guard case .sides(let old, let new) = patch.text(wrapWidth: 640) else { return #expect(Bool(false)) }
        #expect(old.rowCount == new.rowCount)
        #expect(old.visualLineCount > old.rowCount)
        for document in [old, new] {
            #expect((0..<old.rowCount).map(document.top(ofRow:)) == (0..<old.rowCount).map(old.top(ofRow:)))
            #expect(tops(document) == (0..<old.rowCount).map(old.top(ofRow:)))
        }
    }

    /// Laying out all of the longest patches takes too long, so they aren't wrapped.
    @Test func theLongestPatchesStayAsTheyAre() throws {
        let count = DiffTextBuilder.wholeLayoutLimit + 1
        let patch = try stackPatch("@@ -0,0 +1,\(count) @@\n" + String(repeating: "+\(Self.words)\n", count: count))
        #expect(patch.estimatedLines(wrappedTo: 300) == count)
        let document = patch.text(wrapWidth: 300).documents[0]
        #expect(document.wrapColumns == nil)
        #expect(document.visualLineCount == count)
    }

    @Test(arguments: [false, true]) func theEstimateIsCloseToWhatItTakes(isSideBySide: Bool) throws {
        let patch = DiffStackPatch(OpenedPatch(try Self.patch(300)), layout: .hunks, isSideBySide: isSideBySide, keepsFirstGap: false)
        let count = patch.text(wrapWidth: 500).visualLineCount
        #expect(count > 300)
        #expect(abs(patch.estimatedLines(wrappedTo: 500) - count) < count / 4)
    }

    @Test func aConflictsCardIsAsTallAsItsWrappedLines() throws {
        let sides = ConflictSides(
            ours: .init(name: "main", detail: "", keepTitle: "", keptTitle: ""), theirs: .init(name: "other", detail: "", keepTitle: "", keptTitle: "")
        )
        let file = ConflictedFile.parse(Array("\(Self.words)\n<<<<<<< a\n\(Self.words)\n=======\nshort\n>>>>>>> b\nend\n".utf8))
        let whole = DiffTextBuilder.build(file, sides: sides)
        let wrapped = whole.wrapped(to: 320)
        let before = try #require(whole.placedCards.first), after = try #require(wrapped.placedCards.first)
        #expect(before.rows == whole.conflicts?.cards.first?.rows)
        #expect(after.rows.lowerBound == wrapped.visualLine(ofRow: 1))
        #expect(after.versions[0].body.count == wrapped.visualLines(ofRow: 1 + before.versions[0].body.lowerBound).count)
        #expect(after.versions[0].body.count > 1)
        #expect(after.versions[1].header.lowerBound == after.versions[0].body.upperBound)
        #expect(after.versions[1].body.count == 1)
        #expect(after.foot.count == before.foot.count)
        #expect(after.rows.count == after.foot.upperBound)
        // Its rows are still the ones the commands go by.
        #expect(wrapped.row(ofConflict: 0) == 1)
    }

    // MARK: A view on its own

    private func controller(_ width: CGFloat = 400) -> DiffTextController {
        let controller = DiffTextController()
        controller.view.frame = NSRect(x: 0, y: 0, width: width, height: 200)
        controller.view.layoutSubtreeIfNeeded()
        return controller
    }

    private func resize(_ view: NSView, to width: CGFloat) {
        view.setFrameSize(NSSize(width: width, height: view.frame.height))
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
    }

    /// The row at the top of a view.
    private func topRow(_ controller: DiffTextController) throws -> Int {
        try #require(controller.document).row(atY: controller.scrollView.contentView.bounds.minY - 4)
    }

    @Test func aViewWrapsWhatItShowsAndGoesBack() throws {
        let given = DiffTextBuilder.build(try Self.patch(120))
        let controller = controller()
        controller.show(given)
        #expect(controller.document === given)
        controller.scrollView.contentView.scroll(to: NSPoint(x: 90, y: 4 + 60 * Self.line))
        #expect(try topRow(controller) == 60)

        controller.wrapsLines = true
        let wrapped = try #require(controller.document)
        #expect(wrapped.visualLineCount > given.visualLineCount)
        #expect(try topRow(controller) == 60)
        // There's nothing to scroll to sideways.
        #expect(controller.scrollView.contentView.bounds.minX == 0)
        #expect(controller.textView.frame.width == controller.scrollView.contentSize.width)

        resize(controller.view, to: 700)
        let wider = try #require(controller.document)
        #expect(wider.visualLineCount < wrapped.visualLineCount)
        #expect(try topRow(controller) == 60)

        controller.wrapsLines = false
        #expect(controller.document === given)
        #expect(try topRow(controller) == 60)
    }

    @Test func aLongDocumentShowsAtOnceAndWrapsWhenItsReady() async throws {
        let given = DiffTextBuilder.build(try Self.patch(3_000))
        let controller = controller()
        controller.wrapsLines = true
        controller.show(given)
        #expect(controller.document === given)
        let matches = given.ranges(of: "line 2999")
        controller.showMatches(matches, current: 0)
        try await wait { controller.document?.wrapColumns != nil }
        // The matches are places in the text, which is the same.
        #expect(controller.document?.layoutManager.matches == matches)
        controller.scrollToCurrentMatch()
        let shown = controller.scrollView.contentView.bounds
        let row = try #require(controller.document).top(ofRow: 2_999 + HunkBand.rowCount - 1)
        #expect(shown.minY...shown.maxY ~= row)
    }

    /// The text's container is only as wide as a whole number of columns, and a
    /// text view draws no further than that by itself.
    @Test func aLinesBackgroundGoesToTheEdgeOfTheView() throws {
        let document = try stackPatch("@@ -0,0 +1,2 @@\n+\(Self.words)\n+short\n").text().documents[0]
        // Room for 40 columns and 4 points more.
        let gutter = LineNumberGutter.thickness(digits: document.numberDigits, side: document.side, metrics: document.metrics)
        let controller = controller(gutter + DiffWrapping.containerWidth(columns: 40, metrics: document.metrics) + 4)
        // AppKit doesn't always start a test with the same one, and a legacy
        // scroller takes room.
        controller.scrollView.scrollerStyle = .overlay
        controller.wrapsLines = true
        controller.show(document)
        let text = controller.textView
        let container = try #require(text.textContainer)
        #expect(container.size.width == text.bounds.width - 4)
        let picture = try #require(text.bitmapImageRepForCachingDisplay(in: text.bounds))
        text.cacheDisplay(in: text.bounds, to: picture)
        let scale = CGFloat(picture.pixelsWide) / text.bounds.width
        let y = Int((text.textContainerOrigin.y + Self.line / 2) * scale)
        let inside = try #require(picture.colorAt(x: Int((container.size.width - 2) * scale), y: y))
        #expect(inside.alphaComponent > 0)
        #expect(picture.colorAt(x: picture.pixelsWide - 1, y: y) == inside)
    }

    @Test func aHunksButtonsFindItUnderWrappedLines() throws {
        let text = "@@ -1 +1,2 @@\n a\n+\(Self.words) \(Self.words)\n@@ -10 +11,2 @@\n b\n+c\n"
        let controller = controller()
        controller.wrapsLines = true
        controller.show(DiffTextBuilder.build(try PatchParser.parse(Array(text.utf8))))
        let document = try #require(controller.document)
        let second = document.hunkHeaders[1]
        #expect(document.visualLine(ofRow: second) > second)
        let y = 4 + document.top(ofRow: second)
        #expect(controller.hunkHeader(atTextY: y - 1) == document.hunkHeaders[0])
        #expect(controller.hunkHeader(atTextY: y + 1) == second)
    }

    @Test func aBlameWrapsAndKeepsItsRow() throws {
        let controller = BlameTextController()
        controller.view.frame = NSRect(x: 0, y: 0, width: 640, height: 200)
        controller.view.layoutSubtreeIfNeeded()
        let given = DiffTextBuilder.build(try Self.patch(120), layout: .inline)
        controller.show(given, topRow: 50)
        #expect(controller.topRow == 50)
        controller.blocks = [BlameBlock(rows: 0..<120, commit: nil, subject: "Everything")]
        controller.wrapsLines = true
        #expect(try #require(controller.document).visualLineCount > 120)
        #expect(controller.topRow == 50)
        #expect(controller.blocks.count == 1)
        // A row far down is somewhere else now.
        controller.reveal(row: 100)
        let shown = controller.scrollView.contentView.bounds
        #expect(shown.minY...shown.maxY ~= 4 + (try #require(controller.document)).top(ofRow: 100))
    }

    // MARK: Every file in one scroll

    private final class Files: DiffStackSource {
        var patches: [DiffStackPatch] = []
        var isAtOnce = true
        var built = 0
        weak var stack: DiffStackController?

        func item(_ id: Int) -> DiffStackItem { DiffStackItem(id: id, rowHeight: 30, content: .text(rows: patches[id].rowCount), version: 1 + id) }
        func makeRow() -> NSView { NSView() }
        func fill(_ row: NSView, with id: AnyHashable) {}
        func view(for id: AnyHashable) -> NSView { NSView() }
        func shortText(for id: AnyHashable) -> DiffStackText? { isAtOnce ? text(id) : nil }
        func text(for id: AnyHashable) async -> DiffStackText? { text(id) }
        func estimatedLines(for id: AnyHashable) -> Int? { patches[id.base as! Int].estimatedLines(wrappedTo: stack!.wrapWidth!) }
        func prepare(_ controller: DiffTextController, for id: AnyHashable) {}
        func showed(_ controller: DiffTextController, for id: AnyHashable) {}

        private func text(_ id: AnyHashable) -> DiffStackText {
            built += 1
            return patches[id.base as! Int].text(wrapWidth: stack?.wrapWidth)
        }
    }

    private static var filesKey = 0

    private func stack(_ counts: [Int], isAtOnce: Bool = true, isSideBySide: Bool = false) throws -> (DiffStackController, Files) {
        let files = Files()
        files.isAtOnce = isAtOnce
        files.patches = try counts.map {
            DiffStackPatch(OpenedPatch(try Self.patch($0)), layout: .hunks, isSideBySide: isSideBySide, keepsFirstGap: false)
        }
        let stack = DiffStackController()
        files.stack = stack
        stack.source = files
        // The stack doesn't keep it.
        objc_setAssociatedObject(stack, &Self.filesKey, files, .OBJC_ASSOCIATION_RETAIN)
        stack.scrollView.frame = NSRect(x: 0, y: 0, width: 420, height: 400)
        stack.scrollView.layoutSubtreeIfNeeded()
        stack.show(counts.indices.map(files.item))
        return (stack, files)
    }

    /// The file at the top of the view, the row of its text that's there, and
    /// whether the texts in view are where their files are.
    private func top(_ stack: DiffStackController) throws -> (id: Int, row: Int) {
        let id = try #require(stack.idsInView.first?.base as? Int)
        let controller = try #require(stack.controllers(for: id).first)
        return (id, try topRow(controller))
    }

    /// Checks that each file in view but the last is as tall as its text.
    private func expectNoGaps(_ stack: DiffStackController, _ location: SourceLocation = #_sourceLocation) throws {
        for id in stack.idsInView.dropLast() {
            guard let controller = stack.controllers(for: id).first, let holder = controller.view.superview, !holder.isHidden else { continue }
            let count = try #require(controller.document).visualLineCount
            #expect(controller.scrollView.contentView.bounds.minY + holder.frame.height == 8 + CGFloat(count) * Self.line, sourceLocation: location)
        }
    }

    @Test(arguments: [false, true]) func filesAreAsTallAsTheirWrappedLines(isSideBySide: Bool) async throws {
        let (stack, _) = try stack([4, 60, 5, 6, 90], isSideBySide: isSideBySide)
        let height = stack.keyView.frame.height
        stack.wrapsLines = true
        #expect(stack.keyView.frame.height > height)
        #expect(stack.controllers(for: 0).allSatisfy { $0.document?.wrapColumns != nil })
        for y in stride(from: CGFloat(0), to: stack.keyView.frame.height, by: 90) {
            stack.scroll(to: y)
            try expectNoGaps(stack)
        }
        stack.wrapsLines = false
        // The files near the view go back a moment later.
        try await wait { stack.keyView.frame.height == height }
    }

    @Test func theRowAtTheTopStaysThereAsLinesWrap() throws {
        let (stack, _) = try stack([20, 150, 20, 90])
        stack.scroll(to: 30 + 20 * Self.line + 8 + 4 + 80 * Self.line + 1)
        #expect(try top(stack) == (1, 80))
        stack.wrapsLines = true
        #expect(try top(stack) == (1, 80))
        stack.scrollView.setFrameSize(NSSize(width: 700, height: 400))
        stack.scrollView.layoutSubtreeIfNeeded()
        #expect(try top(stack) == (1, 80))
        stack.scrollView.setFrameSize(NSSize(width: 300, height: 400))
        stack.scrollView.layoutSubtreeIfNeeded()
        #expect(try top(stack) == (1, 80))
        stack.wrapsLines = false
        #expect(try top(stack) == (1, 80))
    }

    /// Unwrapping makes the files shorter, which can leave the view past their end.
    /// The message and the bar are there, since they're placed before the files.
    @Test(arguments: [[60], [150], [40, 12], [20, 60], [90, 5, 60]], [true, false])
    func whatsInViewStaysInPlaceAsLinesUnwrap(counts: [Int], isAtOnce: Bool) async throws {
        for part: CGFloat in [0.3, 0.6, 0.9, 1] {
            let (stack, _) = try stack(counts, isAtOnce: isAtOnce)
            let bar = NSView()
            stack.lead = NSView()
            stack.leadHeight = 120
            stack.bar = bar
            stack.barHeight = 40
            let clip = stack.scrollView.contentView
            var end: CGFloat { stack.keyView.frame.height - clip.bounds.height }
            let unwrappedEnd = end
            stack.wrapsLines = true
            // Going there can bring in files that turn out taller or shorter.
            try await wait {
                stack.scroll(to: end * part)
                return stack.idsInView.allSatisfy { stack.controllers(for: $0).first?.document?.wrapColumns != nil }
            }
            let wrapped = try top(stack)

            stack.wrapsLines = false
            try await wait { end == unwrappedEnd && stack.idsInView.allSatisfy { stack.controllers(for: $0).first?.document?.wrapColumns == nil } }
            let y = clip.bounds.minY
            #expect(bar.frame.minY == max(120, y))
            try expectNoGaps(stack)
            // The same row is at the top, unless the files end before it.
            let unwrapped = try top(stack)
            if y == end {
                #expect(unwrapped.id < wrapped.id || unwrapped.id == wrapped.id && unwrapped.row <= wrapped.row)
            } else {
                #expect(unwrapped == wrapped)
            }
        }
    }

    @Test func aLongFileShowsAsItWasUntilItsWrapped() async throws {
        let (stack, _) = try stack([2_000, 20], isAtOnce: false)
        try await wait { stack.controllers(for: 0).first?.document != nil }
        stack.scroll(to: 4 + 900 * Self.line + 1)
        #expect(try top(stack) == (0, 900))
        stack.wrapsLines = true
        #expect(stack.controllers(for: 0).first?.document?.wrapColumns == nil)
        try await wait { stack.controllers(for: 0).first?.document?.wrapColumns != nil }
        #expect(try top(stack) == (0, 900))
        // A row that's looked for goes by where it is now.
        stack.reveal(textRow: 1_700, of: 0)
        let controller = try #require(stack.controllers(for: 0).first)
        let shown = controller.scrollView.contentView.bounds, y = 4 + (try #require(controller.document)).top(ofRow: 1_700)
        #expect(shown.minY...shown.maxY ~= y)
    }

    /// A file that hasn't been wrapped yet only has an estimate of where its rows
    /// are, so it's gone to again once it has.
    @Test func goesToARowOfAFileThatIsStillToBeWrapped() async throws {
        let (stack, _) = try stack([20, 20, 20, 1_500], isAtOnce: false)
        stack.wrapsLines = true
        stack.reveal(textRow: 1_000, of: 3)
        try await wait { stack.controllers(for: 3).first?.document?.wrapColumns != nil }
        let controller = try #require(stack.controllers(for: 3).first)
        let shown = controller.scrollView.contentView.bounds, y = 4 + (try #require(controller.document)).top(ofRow: 1_000)
        #expect(shown.minY...shown.maxY ~= y)
    }

    /// Dragging the pane's edge only wraps again once another column fits.
    @Test func aPointOfWidthBuildsNothing() throws {
        let (stack, files) = try stack([20, 60])
        stack.wrapsLines = true
        let width = try #require(stack.wrapWidth), built = files.built
        stack.scrollView.setFrameSize(NSSize(width: width + stack.scrollView.frame.width - stack.scrollView.contentSize.width + 1, height: 400))
        stack.scrollView.layoutSubtreeIfNeeded()
        #expect(stack.wrapWidth == width)
        #expect(files.built == built)
    }

    private func wait(until condition: () -> Bool) async throws {
        while !condition() { try await Task.sleep(for: .milliseconds(5)) }
    }
}
