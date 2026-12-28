import AppKit
import GitCore
import Testing
@testable import DiffUI

/// Every changed file in one scroll (decision 189).
@Suite(.timeLimit(.minutes(1)))
struct DiffStackControllerTests {
    /// Files of one hunk each, as tall as asked for.
    private final class Files: DiffStackSource {
        var lines: [Int: Int] = [:]
        var isAtOnce = true
        var isSideBySide = false
        var filled: [ObjectIdentifier: Int] = [:]
        var prepared: [Int] = []
        var built: [Int] = []

        func patch(_ id: Int) throws -> OpenedPatch {
            let count = lines[id]!
            return OpenedPatch(try PatchParser.parse(Array(("@@ -1,\(count) +1,\(count) @@\n" + (1...count).map { " file \(id) line \($0)\n" }.joined()).utf8)))
        }

        func item(_ id: Int, isOpen: Bool = true, version: Int = 1) -> DiffStackItem {
            DiffStackItem(id: id, rowHeight: 30, content: isOpen ? .text(rows: lines[id]!) : .none, version: version * 1_000 + id)
        }

        func makeRow() -> NSView { NSView() }
        func fill(_ row: NSView, with id: AnyHashable) { filled[ObjectIdentifier(row)] = id.base as? Int }
        func view(for id: AnyHashable) -> NSView { NSTextField(labelWithString: "Binary") }
        func shortText(for id: AnyHashable) -> DiffStackText? { isAtOnce ? build(id.base as! Int) : nil }
        func text(for id: AnyHashable) async -> DiffStackText? { build(id.base as! Int) }
        func prepare(_ controller: DiffTextController, for id: AnyHashable) { prepared.append(id.base as! Int) }
        func showed(_ controller: DiffTextController, for id: AnyHashable) {}

        private func build(_ id: Int) -> DiffStackText? {
            built.append(id)
            guard let patch = try? patch(id) else { return nil }
            return DiffStackPatch(patch, layout: .hunks, isSideBySide: isSideBySide, keepsFirstGap: false).text()
        }

        func estimatedLines(for id: AnyHashable) -> Int? { nil }
    }

    private static var filesKey = 0
    private static let line = DiffMetrics.current.lineHeight

    private func stack(_ lines: [Int], lead: CGFloat = 0, bar: CGFloat = 0, height: CGFloat = 400) -> (DiffStackController, Files) {
        let files = Files()
        files.lines = Dictionary(uniqueKeysWithValues: lines.enumerated().map { ($0, $1) })
        let stack = DiffStackController()
        stack.source = files
        // The stack doesn't keep it, and not every test needs it.
        objc_setAssociatedObject(stack, &Self.filesKey, files, .OBJC_ASSOCIATION_RETAIN)
        stack.scrollView.frame = NSRect(x: 0, y: 0, width: 500, height: height)
        stack.scrollView.layoutSubtreeIfNeeded()
        stack.lead = NSView()
        stack.bar = NSView()
        stack.leadHeight = lead
        stack.barHeight = bar
        stack.show(lines.indices.map { files.item($0) })
        return (stack, files)
    }

    private func scrolled(_ stack: DiffStackController) -> CGFloat { stack.scrollView.contentView.bounds.minY }

    /// The first line of a file's text that's showing, and where it is in the stack.
    private func firstLine(_ stack: DiffStackController, _ id: Int) throws -> (text: String, y: CGFloat) {
        let controller = try #require(stack.controllers(for: id).first)
        let document = try #require(controller.document)
        let clip = controller.scrollView.contentView
        let row = Int((max(0, clip.bounds.minY - 4) / Self.line).rounded(.up))
        let text = (document.storage.string as NSString).substring(from: document.lineStarts[row]).prefix { $0 != "\n" }
        let y = controller.scrollView.convert(NSPoint(x: 0, y: 4 + CGFloat(row) * Self.line - clip.bounds.minY), to: stack.keyView).y
        return (String(text), y)
    }

    /// A button in the bar scrolls the files, which can bring a card's check under the
    /// pointer. Clicks that go on in the same place are still the button's.
    @Test func clicksInTheSamePlaceGoOnBeingTheBars() throws {
        let (stack, _) = stack([40, 40], bar: 40)
        let scrollView = try #require(stack.scrollView as? DiffStackScrollView), file = NSView(), inBar = NSView()
        try #require(stack.bar).addSubview(inBar)
        let place = NSPoint(x: 300, y: 300)
        var clicks = 0
        #expect(scrollView.target(of: file, pointer: place) === file)
        scrollView.repeatClick(at: place) { clicks += 1 }
        let target = try #require(scrollView.target(of: file, pointer: NSPoint(x: 302, y: 299)) as? ClickRepeater)
        target.action?()
        #expect(clicks == 1)
        // The bar's own buttons take theirs.
        #expect(scrollView.target(of: inBar, pointer: place) === inBar)
        // Moving away ends it, also for coming back.
        #expect(scrollView.target(of: file, pointer: NSPoint(x: 310, y: 300)) === file)
        #expect(scrollView.target(of: file, pointer: place) === file)
        scrollView.repeatClick(at: place) { clicks += 1 }
        stack.stopRepeatingClicks()
        #expect(scrollView.target(of: file, pointer: place) === file)
        #expect(clicks == 1)
    }

    @Test func showsOnlyTheFilesInView() {
        let (stack, files) = stack([10, 10, 500, 10, 10], height: 500)
        #expect(stack.idsInView == [0, 1, 2])
        #expect(stack.controllers(for: 2).count == 1)
        #expect(stack.controllers(for: 3).isEmpty)
        #expect(stack.keyView.frame.height == 5 * 30 + 540 * Self.line + 5 * 8)
        #expect(files.prepared == [0, 1, 2])
    }

    /// The text has to show the same line at the same place however the stack gets
    /// there.
    @Test(arguments: [0, 1, 250, 1_000, 5_321, 7_000]) func theTextIsWhereTheStackIsScrolledTo(_ y: Int) throws {
        let (stack, _) = stack([10, 500, 10])
        stack.scroll(to: CGFloat(y))
        for case let id as Int in stack.idsInView.map(\.base) where !stack.controllers(for: id).isEmpty {
            let controller = stack.controllers(for: id)[0]
            guard !controller.view.superview!.isHidden else { continue }
            let first = try firstLine(stack, id)
            let number = try #require(Int(first.text.split(separator: " ").last!))
            let top = [0, 30 + 8 + 10 * Self.line, 60 + 16 + 510 * Self.line][id]
            #expect(first.y == top + 30 + 4 + CGFloat(number - 1) * Self.line)
        }
    }

    @Test func usesTheSameViewsForFilesThatComeAndGo() {
        let (stack, files) = stack(Array(repeating: 12, count: 200))
        var views: Set<ObjectIdentifier> = []
        for y in stride(from: 0, to: 20_000, by: 130) {
            stack.scroll(to: CGFloat(y))
            stack.idsInView.forEach { id in stack.controllers(for: id).forEach { views.insert(ObjectIdentifier($0)) } }
        }
        #expect(views.count <= 4)
        #expect(files.filled.count <= 4)
    }

    @Test func theLeadScrollsAwayAndTheBarAndTheRowsStay() {
        let (stack, _) = stack([500, 10], lead: 150, bar: 40)
        var held: [Bool] = []
        stack.barHeldChanged = { held.append($0) }
        #expect(stack.bar?.frame.minY == 150)
        stack.scroll(to: 100)
        #expect(stack.bar?.frame.minY == 150)
        #expect(!stack.isBarHeld)
        stack.scroll(to: 400)
        #expect(stack.bar?.frame.minY == 400)
        #expect(stack.isBarHeld)
        stack.scroll(to: 0)
        #expect(held == [true, false])
        // It can take over a little before it's at the top.
        stack.leadFoot = 28
        stack.scroll(to: 121)
        #expect(!stack.isBarHeld)
        stack.scroll(to: 122)
        #expect(stack.isBarHeld)
        #expect(stack.bar?.frame.minY == 150)
        // With no files it has no height, and nothing in it shows.
        #expect(stack.bar?.isHidden == false)
        stack.barHeight = 0
        #expect(stack.bar?.isHidden == true)
    }

    @Test func aMessageThatGrowsOutOfViewLeavesTheFilesWhereTheyAre() throws {
        let (stack, _) = stack([500, 10], lead: 150, bar: 40)
        stack.scroll(to: 1_000)
        let before = try firstLine(stack, 0)
        stack.leadHeight = 190
        let after = try firstLine(stack, 0)
        #expect(before.text == after.text)
        #expect(scrolled(stack) == 1_040)
    }

    @Test func openingAFileLeavesEverythingAsWideAsItWas() {
        let (stack, files) = stack([500, 10], lead: 150, bar: 40)
        // What a Mac with a mouse has, which takes its room from the files.
        stack.scrollView.scrollerStyle = .legacy
        stack.show([files.item(0, isOpen: false), files.item(1, isOpen: false)])
        stack.scrollView.layoutSubtreeIfNeeded()
        let folded = [stack.lead?.frame.width, stack.bar?.frame.width]
        #expect(folded == [stack.scrollView.contentSize.width, stack.scrollView.contentSize.width])
        #expect(stack.scrollView.contentSize.width < 500)
        stack.update(files.item(0, version: 2))
        stack.scrollView.layoutSubtreeIfNeeded()
        #expect(stack.keyView.frame.height > 400)
        #expect([stack.lead?.frame.width, stack.bar?.frame.width] == folded)
    }

    @Test func foldingAFileHeldAtTheTopKeepsItsRowThere() {
        let (stack, files) = stack([10, 500, 10, 500], lead: 100, bar: 40)
        let second = 100 + 40 + 30 + 8 + 10 * Self.line
        stack.scroll(to: second + 3_000)
        stack.update(files.item(1, isOpen: false, version: 2))
        #expect(scrolled(stack) == second - 40)
        #expect(stack.idsInView.first?.base as? Int == 1)
    }

    @Test func filesThatChangeAboveDontMoveTheOnesInView() throws {
        let (stack, files) = stack([10, 10, 500, 10])
        stack.scroll(to: 3_000)
        let before = try firstLine(stack, 2)
        files.lines[0] = 60
        stack.update(files.item(0, version: 2))
        #expect(try firstLine(stack, 2).text == before.text)
        #expect(scrolled(stack) == 3_000 + 50 * Self.line)
        // And when one is gone, and when another comes.
        stack.show([files.item(0, version: 2), files.item(2), files.item(3)])
        #expect(try firstLine(stack, 2).text == before.text)
        // Without the file at the top, the next one is there.
        stack.show([files.item(0, version: 2), files.item(3)])
        #expect(stack.idsInView.last?.base as? Int == 3)
    }

    @Test func buildsLongFilesAwayFromTheMainActor() async throws {
        let files = Files()
        files.lines = [0: 40, 1: 40]
        files.isAtOnce = false
        let stack = DiffStackController()
        stack.source = files
        stack.scrollView.frame = NSRect(x: 0, y: 0, width: 500, height: 400)
        stack.show([files.item(0), files.item(1)])
        #expect(stack.controllers(for: 0).first?.document == nil)
        while stack.controllers(for: 0).first?.document == nil { try await Task.sleep(for: .milliseconds(1)) }
        #expect(try firstLine(stack, 0).text == "file 0 line 1")
        // The next one is near enough to be ready.
        while files.built.count < 2 { try await Task.sleep(for: .milliseconds(1)) }
        #expect(files.built.sorted() == [0, 1])
    }

    @Test func showsTwoSidesThatScrollTogether() throws {
        let (stack, files) = stack([500, 10])
        files.isSideBySide = true
        stack.scroll(to: 1_000)
        stack.show([files.item(0, version: 2), files.item(1, version: 2)])
        let sides = stack.controllers(for: 0)
        #expect(sides.count == 2)
        #expect(sides.map { $0.scrollView.contentView.bounds.minY } == [1_000, 1_000])
        // All but the line between them. A Mac with no trackpad has a scroll bar
        // that takes some of the 500 points.
        #expect(sides[0].view.frame.width + sides[1].view.frame.width == stack.scrollView.contentSize.width - 1)
        sides[0].scrollView.contentView.scroll(to: NSPoint(x: 0, y: 1_100))
        #expect(scrolled(stack) == 1_100)
        #expect(sides.map { $0.scrollView.contentView.bounds.minY } == [1_100, 1_100])
        // Going back to one leaves nothing behind.
        files.isSideBySide = false
        stack.show([files.item(0, version: 3), files.item(1, version: 3)])
        #expect(stack.controllers(for: 0).count == 1)
    }

    /// Finding a word, or selecting with the keyboard, scrolls a text view by
    /// itself, and here it's only as tall as what's in view.
    @Test func theStackFollowsAFileThatScrollsItself() throws {
        let (stack, _) = stack([500, 10])
        let controller = try #require(stack.controllers(for: 0).first)
        controller.scrollView.contentView.scroll(to: NSPoint(x: 0, y: 340))
        #expect(scrolled(stack) == 340)
        #expect(try firstLine(stack, 0).text == "file 0 line 21")
    }

    @Test func bringsARowOfAFileIntoView() throws {
        let (stack, _) = stack([500, 500], lead: 100, bar: 40)
        stack.reveal(textRow: 300, of: 1)
        let controller = try #require(stack.controllers(for: 1).first)
        let clip = controller.scrollView.contentView.bounds
        let top = 4 + 300 * Self.line
        #expect(clip.minY < top && clip.maxY > top)
        // It's there already.
        let y = scrolled(stack)
        stack.reveal(textRow: 301, of: 1)
        #expect(scrolled(stack) == y)
        stack.scroll(to: 0)
        stack.scroll(to: 1 as AnyHashable)
        #expect(stack.idsInView.first?.base as? Int == 1)
    }
}
