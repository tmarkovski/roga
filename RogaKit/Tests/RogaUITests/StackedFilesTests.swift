import AppKit
import GitCore
import GitRunner
import Observation
import RepositoryEngine
import TestSupport
import Testing
@testable import DiffUI
@testable import RogaUI

/// Every file of what's selected in one scroll, with the discarding tests'
/// worktrees.
extension DiscardTests {
    /// Shows the files as a window with room for them beside history does.
    func showStack(of work: Worktree) async {
        let files = work.model.stackedFiles
        files.stack.scrollView.frame = NSRect(x: 0, y: 0, width: 700, height: 900)
        work.selectedFile.stack = files
        await followed(work)
    }

    /// What the pane does as the lists change, and then waits for the patches.
    func followed(_ work: Worktree) async {
        await work.settled()
        work.model.stackedFiles.follow()
        await work.model.stackedFiles.reading?.value
    }

    func row(_ path: String, _ part: StackedFiles.Key.Part = .file, in work: Worktree) throws -> StackedFiles.Row {
        try #require(work.model.stackedFiles.row(StackedFiles.Key(path: path, part: part)))
    }

    @Test func everyFileIsInOneListWithWhatsStagedChecked() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        try work.write(numbers(replacing: [3: "three"]), to: "a.txt")
        try await work.git("add", "a.txt")
        try work.write(numbers(replacing: [3: "three", 30: "thirty"]), to: "a.txt")
        try work.write("changed\n", to: "b.txt")
        try await work.git("add", "b.txt")
        try work.write("new\n", to: "new.txt")
        try await work.git("rm", "--quiet", "--cached", "src/d.txt")
        try FileManager.default.removeItem(atPath: work.path + "/src/d.txt")
        await work.open()
        await showStack(of: work)

        #expect(files.rows.map(\.file.path) == ["a.txt", "a.txt", "b.txt", "new.txt", "src/d.txt"])
        #expect(files.rows.map(\.check) == [.partly, .on, .on, .off, .on])
        #expect(files.rows.map(\.isStagedPart) == [false, true, false, false, false])
        // What's staged is done with, so it's folded.
        #expect(files.rows.map(files.isOpen) == [true, false, false, true, false])
        #expect(files.checkOfAll == .partly)
    }

    /// The views of the rows are used again, so one can be given the file that it
    /// had when the file went away.
    @Test func aViewOfAFileThatsGoneHearsWhenItsBack() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        try work.write("changed\n", to: "b.txt")
        await work.open()
        await showStack(of: work)
        let key = StackedFiles.Key(path: "new.txt")

        let heard = Heard()
        let shown = withObservationTracking { files.row(key) } onChange: { heard.hasChange = true }
        #expect(shown == nil)
        try work.write("new\n", to: "new.txt")
        await work.open()
        await followed(work)
        #expect(files.row(key) != nil)
        #expect(heard.hasChange)
    }

    private nonisolated final class Heard: @unchecked Sendable {
        var hasChange = false
    }

    @Test func checkingAFileFoldsItWhereItIs() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        for file in ["a.txt", "b.txt", "src/c.txt"] { try work.write("changed\n", to: file) }
        await work.open()
        await showStack(of: work)
        #expect(files.selectedKey?.path == "a.txt")

        files.toggleCheck(StackedFiles.Key(path: "b.txt"))
        files.follow()
        // At once, before git has staged it.
        #expect(try row("b.txt", in: work).check == .on)
        #expect(files.rows.map(\.file.path) == ["a.txt", "b.txt", "src/c.txt"])
        #expect(files.rows.map(files.isOpen) == [true, false, true])
        #expect(files.selectedKey?.path == "b.txt")
        await followed(work)
        #expect(try await work.short() == [" M a.txt", "M  b.txt", " M src/c.txt"])

        files.toggleCheck(StackedFiles.Key(path: "b.txt"))
        await followed(work)
        #expect(try await work.short() == [" M a.txt", " M b.txt", " M src/c.txt"])
        #expect(files.rows.map(files.isOpen) == [true, true, true])
    }

    @Test func stagingTheSelectedFileGoesOnToTheNext() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        try work.write(numbers(replacing: [3: "three"]), to: "a.txt")
        try await work.git("add", "a.txt")
        try work.write(numbers(replacing: [3: "three", 30: "thirty"]), to: "a.txt")
        for file in ["b.txt", "src/c.txt"] { try work.write("changed\n", to: file) }
        await work.open()
        await showStack(of: work)
        files.select(StackedFiles.Key(path: "a.txt"))

        work.changes.toggleSelectedFile()
        #expect(work.selectedFile.file?.path == "b.txt")
        files.follow()
        work.changes.toggleSelectedFile()
        #expect(work.selectedFile.file?.path == "src/c.txt")
        await followed(work)
        #expect(try await work.short() == ["M  a.txt", "M  b.txt", " M src/c.txt"])
        #expect(files.selectedKey?.path == "src/c.txt")
    }

    @Test func aHunkIsStagedFromWhereItShows() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        let changed = numbers(replacing: [3: "three", 30: "thirty"])
        try work.write(changed, to: "a.txt")
        await work.open()
        await showStack(of: work)
        let key = StackedFiles.Key(path: "a.txt")
        let controller = DiffTextController()
        files.prepare(controller, for: key)
        #expect(controller.unstageHunk == nil)
        let document = try #require(files.shortText(for: key)?.documents.first)
        let second = try #require(document.hunkBands.last).line
        #expect(document.hunkBands.count == 2)

        let stage = try #require(controller.stageHunk)
        stage(second)
        // The button stays until the next patch is read, and does nothing.
        controller.stageHunk?(second)
        await followed(work)
        #expect(work.branch.failure == nil)
        #expect(try await staged("a.txt", in: work) == numbers(replacing: [30: "thirty"]))
        #expect(files.rows.map(\.check) == [.partly, .on])
        #expect(files.shortText(for: key)?.documents.first?.hunkBands.count == 1)
        let part = StackedFiles.Key(path: "a.txt", part: .staged)
        files.prepare(controller, for: part)
        #expect(controller.stageHunk == nil)
        let stagedPart = try #require(files.shortText(for: part)?.documents.first)
        let unstage = try #require(controller.unstageHunk)
        unstage(stagedPart.hunkBands[0].line)
        await followed(work)
        #expect(files.rows.map(\.check) == [.off])
        #expect(try work.read("a.txt") == changed)
    }

    @Test func theLinesBetweenHunksOpenAndStayOpen() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        try work.write(numbers(replacing: [3: "three", 30: "thirty"]), to: "a.txt")
        await work.open()
        await showStack(of: work)
        let key = StackedFiles.Key(path: "a.txt")
        func lines() throws -> Int { try #require(files.shortText(for: key)?.documents.first).lines.count }
        let folded = try lines()
        let controller = DiffTextController()
        files.prepare(controller, for: key)
        // From line 7, after the first hunk, to line 26, before the second.
        let toggle = try #require(controller.toggleGap)
        toggle(1)
        while try lines() == folded { try await Task.sleep(for: .milliseconds(5)) }
        #expect(try lines() == folded + 20)

        // Another file changing reads them all again, and this one's stay.
        try work.write("changed\n", to: "b.txt")
        work.model.becameActive()
        await followed(work)
        #expect(files.rows.count == 2)
        #expect(try lines() == folded + 20)
        controller.toggleGap?(1)
        while try lines() != folded { try await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func oneFileCanShowWholeWhileTheRestShowTheirHunks() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        try work.write(numbers(replacing: [3: "three", 30: "thirty"]), to: "a.txt")
        try work.write("changed\n", to: "b.txt")
        await work.open()
        await showStack(of: work)
        let key = StackedFiles.Key(path: "a.txt")
        let other = StackedFiles.Key(path: "b.txt")
        func document(_ key: StackedFiles.Key) throws -> DiffDocument { try #require(files.shortText(for: key)?.documents.first) }
        #expect(try document(key).hunkBands.count == 2)
        let folded = try document(key).lines.count

        // Asking for all of a file that's folded opens it.
        files.toggleOpen(key)
        files.toggleWholeFile(key)
        #expect(files.showsWholeFile(key))
        #expect(!files.showsWholeFile(other))
        #expect(files.isOpen(try row("a.txt", in: work)))
        while try document(key).lines.count == folded { try await Task.sleep(for: .milliseconds(5)) }
        // Every line, with the old ones of the two that changed.
        let all = numbers(replacing: [:]).split(separator: "\n").count
        #expect(try document(key).lines.count == all + 2)
        #expect(try document(key).hunkBands.isEmpty)
        // There are no hunks to open or stage in it.
        let controller = DiffTextController()
        files.prepare(controller, for: key)
        #expect(controller.toggleGap == nil)
        #expect(controller.stageHunk == nil)

        files.toggleWholeFile(key)
        while try document(key).lines.count != folded { try await Task.sleep(for: .milliseconds(5)) }
        #expect(try document(key).hunkBands.count == 2)
    }

    @Test func longLinesWrapToTheListOnceAsked() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        let long = Array(repeating: "word", count: 60).joined(separator: " ")
        try work.write(numbers(replacing: [3: long]), to: "a.txt")
        await work.open()
        await showStack(of: work)
        let key = StackedFiles.Key(path: "a.txt")
        func document() throws -> DiffDocument { try #require(files.shortText(for: key)?.documents.first) }
        let rows = try document().lines.count
        #expect(try document().visualLineCount == rows)

        func follow(wrapsLines: Bool) {
            files.follow(layout: .hunks, isSideBySide: false, wrapsLines: wrapsLines, font: files.stack.font)
        }
        follow(wrapsLines: true)
        #expect(try document().lines.count == rows)
        #expect(try document().visualLineCount > rows)
        #expect(try #require(files.estimatedLines(for: key)) > rows)

        follow(wrapsLines: false)
        #expect(try document().visualLineCount == rows)
    }

    @Test func findingTextGoesThroughEveryFile() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        try work.write(numbers(replacing: [3: "Needle needle", 30: "thirty"]), to: "a.txt")
        try work.write("a needle\n", to: "b.txt")
        await work.open()
        await showStack(of: work)
        work.selectedFile.find()
        work.selectedFile.findText = "needle"
        await files.searching?.value
        #expect(files.matches.map(\.key.path) == ["a.txt", "a.txt", "b.txt"])
        #expect(work.selectedFile.matchesNote == "1 of 3")
        files.toggleOpen(StackedFiles.Key(path: "b.txt"))
        #expect(!files.isOpen(try row("b.txt", in: work)))
        work.selectedFile.findPrevious()
        #expect(work.selectedFile.matchesNote == "3 of 3")
        // The file it's in opens.
        #expect(files.isOpen(try row("b.txt", in: work)))
        work.selectedFile.findText = "nothing like it"
        await files.searching?.value
        #expect(work.selectedFile.matchesNote == "No matches")
        #expect(!work.selectedFile.hasMatches)
    }

    /// A worktree that's stopped merging a change to the same lines of `src/c.txt`,
    /// with `b.txt` changed too.
    private func merging(ours: String = "ours\n", theirs: String = "theirs\n", from base: String? = nil) async throws -> Worktree {
        let work = try await worktree()
        if let base {
            try work.write(base, to: "src/c.txt")
            try await work.git("commit", "--quiet", "--all", "--message=Base")
        }
        try await work.git("switch", "--quiet", "--create", "other")
        try work.write(theirs, to: "src/c.txt")
        try await work.git("commit", "--quiet", "--all", "--message=Theirs")
        try await work.git("switch", "--quiet", "main")
        try work.write(ours, to: "src/c.txt")
        try await work.git("commit", "--quiet", "--all", "--message=Ours")
        try? await work.git("merge", "other")
        try work.write("changed\n", to: "b.txt")
        await work.open()
        await showStack(of: work)
        return work
    }

    /// Waits for what was asked for on a card to be written, staged and shown.
    private func resolved(_ work: Worktree) async {
        await work.model.selectedChanges.resolving?.value
        await followed(work)
        await work.model.stackedFiles.reader(StackedFiles.Key(path: "src/c.txt"))?.loading?.value
    }

    @Test func conflictsComeFirstAndAreCheckedByResolvingThem() async throws {
        let work = try await merging()
        let files = work.model.stackedFiles, changes = work.model.selectedChanges
        #expect(files.rows.map(\.file.path) == ["src/c.txt", "b.txt"])
        #expect(files.rows.map(\.check) == [.unavailable, .off])
        #expect(files.hasConflicts)
        let key = StackedFiles.Key(path: "src/c.txt")
        let reader = try #require(files.reader(key))
        await reader.loading?.value
        #expect(reader.shown?.conflicts?.left == 1)
        #expect(files.shortText(for: key) != nil)
        // There's nothing to check until its conflict has an answer.
        files.toggleCheck(key)
        #expect(changes.loaded?.conflicted.count == 1)

        changes.resolve(.toggle(0, .theirs), in: reader)
        await resolved(work)
        // It stays where it was, open, with its card.
        #expect(files.rows.map(\.file.path) == ["src/c.txt", "b.txt"])
        #expect(files.rows.map(\.check) == [.on, .off])
        #expect(files.isOpen(try row("src/c.txt", in: work)))
        #expect(files.reader(key)?.document?.hasConflicts == true)
        #expect(changes.conflictsLeft == 0)

        // Its check puts the conflict back.
        files.toggleCheck(key)
        await resolved(work)
        #expect(files.rows.map(\.check) == [.unavailable, .off])
        #expect(changes.conflictsLeft == 1)
    }

    /// The list isn't as long as it was for a moment while a file is read again,
    /// which would scroll it back.
    @Test func puttingConflictsBackDoesNotScroll() async throws {
        func text(_ word: String) -> String {
            (1...60).map { $0 % 20 == 10 ? "\(word) \($0)" : "line \($0)" }.joined(separator: "\n") + "\n"
        }
        let work = try await merging(ours: text("ours"), theirs: text("theirs"), from: text("base"))
        let files = work.model.stackedFiles, changes = work.model.selectedChanges
        let key = StackedFiles.Key(path: "src/c.txt")
        await files.reader(key)?.loading?.value
        for conflict in 0..<3 {
            changes.resolve(.toggle(conflict, .theirs), in: files.reader(key))
            await resolved(work)
        }
        #expect(changes.conflictsLeft == 0)

        let clip = files.stack.scrollView.contentView
        files.stack.scroll(to: 100_000)
        let y = clip.bounds.minY
        try #require(y > 100)
        var places: [CGFloat] = []
        let watching = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { _ in
            MainActor.assumeIsolated { places.append(clip.bounds.minY) }
        }
        defer { NotificationCenter.default.removeObserver(watching) }
        files.toggleCheck(key)
        await resolved(work)
        #expect(changes.conflictsLeft == 3)
        #expect(clip.bounds.minY == y)
        #expect(places.allSatisfy { $0 == y }, "\(places)")
    }

    @Test func theArrowsGoToTheConflictsThatAreLeft() async throws {
        let lines = (1...12).map { "\($0)" }
        func text(_ word: String) -> String {
            var lines = lines
            lines[1] = word
            lines[10] = word
            return lines.joined(separator: "\n") + "\n"
        }
        let work = try await merging(ours: text("ours"), theirs: text("theirs"), from: lines.joined(separator: "\n") + "\n")
        let files = work.model.stackedFiles, changes = work.model.selectedChanges
        let key = StackedFiles.Key(path: "src/c.txt")
        await files.reader(key)?.loading?.value
        files.select(key)
        #expect(changes.currentConflict(in: key.path) == 0)
        files.goToConflict(by: 1)
        #expect(changes.currentConflict(in: key.path) == 1)
        // Around to the first.
        files.goToConflict(by: 1)
        #expect(changes.currentConflict(in: key.path) == 0)
        changes.resolve(.toggle(0, .ours), in: files.reader(key))
        await resolved(work)
        #expect(changes.conflictsLeft == 1)
        // Only the second is left.
        files.goToConflict(by: 1)
        #expect(changes.currentConflict(in: key.path) == 1)
        files.goToConflict(by: 1)
        #expect(changes.currentConflict(in: key.path) == 1)
        changes.resolve(.toggle(1, .theirs), in: files.reader(key))
        await resolved(work)
        // With none left, they go through all of them.
        files.goToConflict(by: 1)
        #expect(changes.currentConflict(in: key.path) == 0)
    }

    @Test func aCommitsFilesHaveNoChecks() async throws {
        let work = try await worktree()
        let files = work.model.stackedFiles
        await work.model.appear()
        work.selectedFile.stack = files
        files.stack.scrollView.frame = NSRect(x: 0, y: 0, width: 700, height: 900)
        work.model.selectRow(0)
        await work.model.selectedCommit.loading?.value
        files.follow()
        await files.reading?.value
        #expect(files.rows.map(\.file.path) == ["a.txt", "b.txt", "src/c.txt", "src/d.txt"])
        #expect(files.rows.allSatisfy { $0.check == nil })
        #expect(files.checkOfAll == nil)
        #expect(files.shortText(for: StackedFiles.Key(path: "b.txt")) != nil)
        // It only says which file is selected, and reads none itself.
        #expect(work.selectedFile.file?.path == "a.txt")
        #expect(work.selectedFile.shown == nil)
        // Without the one scroll, the diff panel reads the file after all.
        work.selectedFile.stack = nil
        await work.selectedFile.loading?.value
        #expect(work.selectedFile.shownPatch != nil)
    }

    @Test func filesStartFoldedUntilEveryFileIsOpened() async throws {
        let name = "StackedFilesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let work = try await worktree()
        let files = work.model.stackedFiles
        files.defaults = defaults
        try work.write("second\n", to: "b.txt")
        try FileManager.default.removeItem(atPath: work.path + "/src/d.txt")
        try await work.git("commit", "--quiet", "--all", "--message=Second")
        try work.write("changed\n", to: "a.txt")
        try work.write("changed\n", to: "src/c.txt")
        await work.open()
        await showStack(of: work)
        func select(_ row: Int) async {
            work.model.selectRow(row)
            await work.model.selectedCommit.loading?.value
            files.follow()
        }
        let (changes, second, first) = (0, 1, 2)

        // For someone who hasn't pressed either button, every file starts folded,
        // and opening one is only for what's selected.
        #expect(files.rows.map(\.file.path) == ["a.txt", "src/c.txt"])
        #expect(files.rows.map(files.isOpen) == [false, false])
        files.toggleOpen(StackedFiles.Key(path: "a.txt"))
        #expect(files.rows.map(files.isOpen) == [true, false])
        await select(first)
        #expect(files.rows.map(files.isOpen) == [false, false, false, false])

        // Opening them all lasts, other than the ones that always start folded.
        files.setAllOpen(true)
        #expect(files.rows.map(files.isOpen) == [true, true, true, true])
        await select(second)
        #expect(files.rows.map(\.file.path) == ["b.txt", "src/d.txt"])
        #expect(files.rows.map(files.isOpen) == [true, false])
        // Folding one file is only for what's selected.
        files.toggleOpen(StackedFiles.Key(path: "b.txt"))
        await select(first)
        #expect(files.rows.map(files.isOpen) == [true, true, true, true])

        // So does folding them all.
        files.setAllOpen(false)
        #expect(files.rows.map(files.isOpen) == [false, false, false, false])
        await select(second)
        #expect(files.rows.map(files.isOpen) == [false, false])
        await select(changes)
        #expect(files.rows.map(files.isOpen) == [false, false])
    }

    @Test func aFileWhoseHistoryShowsOpensWhileTheOthersStartFolded() async throws {
        let name = "StackedFilesTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: DiffSettings.startsFolded)
        let work = try await worktree()
        let files = work.model.stackedFiles
        files.defaults = defaults
        work.selectedFile.stack = files
        files.stack.scrollView.frame = NSRect(x: 0, y: 0, width: 700, height: 900)
        await work.model.appear()
        work.model.showHistory(ofFile: "b.txt", showing: .diff)
        await work.model.fileScope?.loading?.value
        await work.model.selectedCommit.loading?.value
        files.follow()
        #expect(files.rows.map(\.file.path) == ["a.txt", "b.txt", "src/c.txt", "src/d.txt"])
        #expect(files.rows.map(files.isOpen) == [false, true, false, false])
    }
}
