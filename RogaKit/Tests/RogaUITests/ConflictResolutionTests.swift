import AgentEngine
import Foundation
import GitCore
import GitRunner
import RepositoryEngine
import TestSupport
import Testing
@testable import DiffUI
@testable import RogaUI

/// Resolving conflicts in the panels, against real git (decisions 60 and 203).
@Suite(.timeLimit(.minutes(1)))
struct ConflictResolutionTests {
    struct Worktree {
        var model: RepositoryModel
        var path: String
        var changes: SelectedChanges { model.selectedChanges }
        var selectedFile: SelectedFile { model.selectedFile }

        func read(_ file: String) throws -> String {
            try String(contentsOfFile: path + "/" + file, encoding: .utf8)
        }

        func write(_ text: String, to file: String) throws {
            try Data(text.utf8).write(to: URL(filePath: path + "/" + file))
        }

        func git(_ arguments: String..., stops: Bool = false) async throws {
            var command = GitCommand(arguments, in: path)
            if stops { command.successStatuses = [1] }
            _ = try await TestGit.make().run(command)
        }

        func settled() async {
            await changes.resolving?.value
            await changes.applyingIndexChanges?.value
            await model.check?.value
            await changes.loading?.value
            await selectedFile.loading?.value
        }

        /// Its card for the only conflict.
        var card: ConflictCard? { changes.conflicts.progress(of: "a.txt")?.cards.first }

        /// What git says about its files, a line each.
        func status() async throws -> [String] {
            let status = try await TestGit.make().text(GitCommand("status", "--porcelain", in: path))
            return status.split(separator: "\n").map(String.init)
        }

        func open() async {
            await model.appear()
            model.selectRow(0)
            await settled()
        }

        var summary: ConflictSummary? { selectedFile.shown?.conflicts }

        var document: DiffDocument? {
            if case .patch(let document) = selectedFile.shown?.content { document } else { nil }
        }

        /// What the diff panel shows, one row a line.
        var rows: [String] {
            document?.storage.string.split(separator: "\n").map(String.init) ?? []
        }
    }

    /// A worktree on `main` partway through merging `other`, which changed the
    /// same line of `a.txt`.
    ///
    /// - Parameter newline: How the file's lines end.
    func merging(newline: String = "\n") async throws -> Worktree {
        let path = try makeTemporaryFolder() + "/work"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let git = try await TestGit.make()
        func run(_ arguments: String...) async throws {
            _ = try await git.run(GitCommand(arguments, in: path))
        }
        func write(_ text: String) throws {
            try Data(text.replacing("\n", with: newline).utf8).write(to: URL(filePath: path + "/a.txt"))
        }
        try await run("init", "--quiet", "--initial-branch=main")
        try await run("config", "user.name", "T")
        try await run("config", "user.email", "t@example.com")
        try write("one\ntwo\nthree\n")
        try await run("add", "a.txt")
        try await run("commit", "--quiet", "--message=First")
        try await run("switch", "--quiet", "-c", "other")
        try write("one\nTHEIRS\nthree\n")
        try await run("commit", "--quiet", "--all", "--message=Theirs")
        try await run("switch", "--quiet", "main")
        try write("one\nOURS\nthree\n")
        try await run("commit", "--quiet", "--all", "--message=Ours")
        let session = try await RepositorySession.open(containing: path, git: git)
        let model = RepositoryModel(session: session, worktree: path, fetchesByItself: { false }, drafts: .none)
        let worktree = Worktree(model: model, path: path)
        try await worktree.git("merge", "other", stops: true)
        await worktree.open()
        return worktree
    }

    @Test func showsAConflictedFilesConflictsWithItsSidesNamed() async throws {
        let work = try await merging()
        #expect(work.selectedFile.group == .conflicted)
        #expect(work.summary?.total == 1)
        #expect(work.summary?.left == 1)
        #expect(work.summary?.sides.ours.name == "main")
        #expect(work.summary?.sides.ours.detail.hasSuffix("· Ours") == true)
        #expect(work.summary?.sides.theirs.name == "other")
        #expect(work.document?.hasConflicts == true)
        // What both started from, for marking the words each changed.
        #expect(work.card?.base == Array("two\n".utf8))
        #expect(work.changes.conflictResolve(asking: nil) != nil)
        #expect(work.changes.conflictsLeft == 1)
        #expect(work.changes.currentConflict(in: "a.txt") == 0)
        #expect(!work.changes.canToggle(try #require(work.selectedFile.file), in: .conflicted))
    }

    @Test func checkingASideWritesAndStagesItAndUncheckingPutsTheConflictBack() async throws {
        let work = try await merging()
        let conflicted = try work.read("a.txt")
        work.changes.resolve(.toggle(0, .theirs))
        await work.settled()
        #expect(try work.read("a.txt") == "one\nTHEIRS\nthree\n")
        #expect(try await work.status() == ["M  a.txt"])
        #expect(work.changes.loaded?.staged.map(\.path) == ["a.txt"])
        // Its card stays, for a change of mind.
        #expect(work.selectedFile.group == .staged)
        #expect(work.summary?.left == 0)
        #expect(work.card?.kept == .theirs)
        #expect(work.changes.conflictsLeft == 0)
        #expect(work.changes.hasConflicts)
        #expect(work.changes.conflictResolve(asking: nil) != nil)

        work.changes.resolve(.toggle(0, .theirs))
        await work.settled()
        #expect(try work.read("a.txt") == conflicted)
        #expect(try await work.status() == ["UU a.txt"])
        #expect(work.selectedFile.group == .conflicted)
        #expect(work.summary?.left == 1)
        #expect(work.changes.conflictsLeft == 1)
    }

    @Test func bothSidesStayInEitherOrder() async throws {
        let work = try await merging()
        work.changes.resolve(.toggle(0, .ours))
        work.changes.resolve(.toggle(0, .theirs))
        await work.settled()
        #expect(try work.read("a.txt") == "one\nOURS\nTHEIRS\nthree\n")
        work.changes.resolve(.swap(0))
        await work.settled()
        #expect(try work.read("a.txt") == "one\nTHEIRS\nOURS\nthree\n")
        // What's staged follows each answer.
        #expect(try await work.status() == ["M  a.txt"])
        #expect(try await TestGit.make().text(GitCommand("show", ":a.txt", in: work.path)) + "\n" == "one\nTHEIRS\nOURS\nthree\n")
    }

    @Test func anAnswerThatChangesNothingCanStillBeTakenBack() async throws {
        let work = try await merging()
        // The file is as it is in HEAD, so git doesn't list it any more.
        work.changes.resolve(.toggle(0, .ours))
        await work.settled()
        #expect(try await work.status().isEmpty)
        work.changes.refresh()
        await work.settled()
        #expect(work.changes.loaded?.staged.map(\.path) == ["a.txt"])
        #expect(work.card?.kept == .ours)

        work.changes.toggle(try #require(work.changes.loaded?.staged.first), in: .staged)
        await work.settled()
        #expect(try await work.status() == ["UU a.txt"])
        #expect(work.card?.kept == nil)
        #expect(work.changes.loaded?.conflicted.map(\.path) == ["a.txt"])
        #expect(work.changes.loaded?.staged.isEmpty == true)
    }

    @Test func linesWrittenByHandReplaceTheConflict() async throws {
        let work = try await merging()
        let conflicted = try work.read("a.txt")
        work.changes.resolve(.edit(0))
        await work.settled()
        // They start from both sides, and nothing is written until they're kept.
        let draft = try #require(work.card?.draft)
        #expect(draft.text == "OURS\nTHEIRS")
        #expect(try work.read("a.txt") == conflicted)
        draft.text = "OURS and THEIRS"
        work.changes.resolve(.keepDraft(0))
        await work.settled()
        #expect(try work.read("a.txt") == "one\nOURS and THEIRS\nthree\n")
        #expect(work.card?.kept == .own)
        #expect(work.card?.draft == nil)

        // Editing again starts from them, and Cancel leaves them kept.
        work.changes.resolve(.edit(0))
        await work.settled()
        #expect(work.card?.draft?.text == "OURS and THEIRS")
        work.changes.resolve(.cancelDraft(0))
        await work.settled()
        #expect(work.card?.kept == .own)
        #expect(try work.read("a.txt") == "one\nOURS and THEIRS\nthree\n")
    }

    @Test func keysCheckTheCurrentConflict() async throws {
        let work = try await merging()
        #expect(work.changes.pressConflictKey("2", in: work.selectedFile, asking: nil))
        await work.settled()
        #expect(work.card?.kept == .theirs)
        #expect(work.changes.pressConflictKey("3", in: work.selectedFile, asking: nil))
        await work.settled()
        #expect(work.card?.kept == .both)
        #expect(!work.changes.pressConflictKey("4", in: work.selectedFile, asking: nil))
        // There's no agent to ask.
        #expect(!work.changes.pressConflictKey("c", in: work.selectedFile, asking: nil))
        #expect(work.changes.pressConflictKey("e", in: work.selectedFile, asking: nil))
        await work.settled()
        // While someone writes, the keys are what they type.
        #expect(!work.changes.pressConflictKey("1", in: work.selectedFile, asking: nil))
    }

    @Test func aFileThatChangedMeanwhileIsntWrittenOver() async throws {
        let work = try await merging()
        try work.write("<<<<<<< HEAD\nan agent\n=======\nwrote this\n>>>>>>> other\n", to: "a.txt")
        work.changes.resolve(.toggle(0, .ours))
        await work.settled()
        #expect(try work.read("a.txt") == "<<<<<<< HEAD\nan agent\n=======\nwrote this\n>>>>>>> other\n")
        #expect(work.model.branch.failure?.title == "Can't resolve the conflict in a.txt")
        // It shows the file as it is now.
        #expect(work.rows.contains("an agent"))
    }

    @Test func aFileResolvedOutsideRogaCanBeStaged() async throws {
        let work = try await merging()
        try work.write("one\nedited by hand\nthree\n", to: "a.txt")
        work.changes.refresh()
        await work.settled()
        await work.changes.readingConflicts?.value
        let file = try #require(work.changes.loaded?.conflicted.first)
        #expect(work.changes.canToggle(file, in: .conflicted))
        // Commit still waits for it to be staged.
        #expect(work.changes.conflictsLeft == 1)
        work.changes.toggle(file, in: .conflicted)
        await work.settled()
        #expect(try await work.status() == ["M  a.txt"])
        #expect(work.changes.conflictsLeft == 0)
        // Taking it out again says it's conflicted, with what's in it left alone.
        work.changes.toggle(try #require(work.changes.loaded?.staged.first), in: .staged)
        await work.settled()
        #expect(try await work.status() == ["UU a.txt"])
        #expect(try work.read("a.txt") == "one\nedited by hand\nthree\n")
    }

    @Test func committingForgetsWhatWasKept() async throws {
        let work = try await merging()
        work.changes.resolve(.toggle(0, .theirs))
        await work.settled()
        try await work.git("commit", "--quiet", "--no-edit")
        work.changes.refresh()
        await work.settled()
        #expect(work.changes.conflicts.progress(of: "a.txt") == nil)
        #expect(!work.changes.hasConflicts)
    }

    @Test func keepingAVersionTakesTheWholeFileAndStagesIt() async throws {
        let work = try await merging()
        let file = try #require(work.changes.loaded?.conflicted.first)
        work.changes.keep(.theirs, of: file)
        await work.settled()
        await work.settled()
        #expect(try work.read("a.txt") == "one\nTHEIRS\nthree\n")
        #expect(work.changes.loaded?.conflicted.isEmpty == true)
    }

    /// A worktree on `main` partway through merging `other`, which deleted the
    /// `a.txt` that `main` changed.
    func mergingADeletedFile() async throws -> Worktree {
        let work = try await merging()
        try await work.git("merge", "--abort")
        try await work.git("switch", "--quiet", "other")
        try await work.git("rm", "--quiet", "a.txt")
        try await work.git("commit", "--quiet", "--message=Delete it")
        try await work.git("switch", "--quiet", "main")
        try await work.git("merge", "other", stops: true)
        work.model.becameActive()
        await work.settled()
        await work.settled()
        return work
    }

    @Test func aFileThatOneSideDeletedHasTheSameTwoChecks() async throws {
        let work = try await mergingADeletedFile()
        #expect(try await work.status() == ["UD a.txt"])
        #expect(work.selectedFile.file?.path == "a.txt")
        #expect(work.card?.isWholeFile == true)
        #expect(work.card?.theirsNote == "This side deleted the file")
        #expect(work.rows.contains("OURS"))
        #expect(work.changes.conflictsLeft == 1)

        work.changes.resolve(.toggle(0, .theirs))
        await work.settled()
        #expect(try await work.status() == ["D  a.txt"])
        #expect(work.changes.conflictsLeft == 0)
        #expect(work.card?.kept == .theirs)

        work.changes.resolve(.toggle(0, .ours))
        await work.settled()
        #expect(try await work.status().isEmpty)
        #expect(try work.read("a.txt") == "one\nOURS\nthree\n")
        #expect(work.card?.kept == .ours)

        work.changes.resolve(.toggle(0, .ours))
        await work.settled()
        #expect(try await work.status() == ["UD a.txt"])
        #expect(work.card?.kept == nil)
        #expect(work.changes.conflictsLeft == 1)
    }

    // MARK: Asking an agent

    func setup() -> GenerationSetup {
        GenerationSetup(
            id: .known(.claude),
            agent: CommitMessageAgent(kind: .claude, executable: "/usr/local/bin/claude"),
            programs: Programs(searchPath: "/usr/bin"),
            style: "",
            matchesStyle: false,
            label: "Claude Code"
        )
    }

    /// An agent that answers with Claude Code's JSON around `reply`, after `delay`.
    func agent(_ reply: String, delay: Duration = .zero) -> @Sendable (ProgramCommand, [UInt8]) async throws -> ProgramResult {
        { _, _ in
            try await Task.sleep(for: delay)
            let json = #"{"type":"result","is_error":false,"result":\#(String(reflecting: reply))}"#
            return ProgramResult(status: .exited(0), output: Array(json.utf8), errorOutput: "", duration: .seconds(9))
        }
    }

    func settledAgent(_ work: Worktree) async {
        for _ in 0..<200 where !work.changes.agentWork.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        await work.settled()
    }

    @Test func anAgentsLinesAreAVersionToCheck() async throws {
        let work = try await merging()
        let conflicted = try work.read("a.txt")
        work.changes.runAgent = agent("<conflict n=\"1\">\n<why>Both changed line two, so both stay.</why>\n<lines>\nOURS\nTHEIRS\n</lines>\n</conflict>")
        work.changes.resolve(.askAgent(0), asking: setup())
        #expect(work.changes.conflictStatus(of: "a.txt", asking: setup()).working == [0: "Claude Code is reading both sides…"])
        #expect(work.changes.conflictsToAskAbout(in: "a.txt").isEmpty)
        await settledAgent(work)
        // It's there to check, and the file is as it was until someone does.
        let suggestion = try #require(work.card?.suggestion)
        #expect(suggestion.name == "Suggested by Claude Code")
        #expect(suggestion.reason == "Both changed line two, so both stay.")
        #expect(work.card?.kept == nil)
        #expect(try work.read("a.txt") == conflicted)
        #expect(try await work.status() == ["UU a.txt"])
        #expect(work.changes.conflictsToAskAbout(in: "a.txt").isEmpty)

        work.changes.resolve(.toggle(0, .suggestion))
        await work.settled()
        #expect(try work.read("a.txt") == "one\nOURS\nTHEIRS\nthree\n")
        #expect(try await work.status() == ["M  a.txt"])

        work.changes.putConflictsBack(in: try #require(work.selectedFile.file))
        await work.settled()
        #expect(try work.read("a.txt") == conflicted)
        #expect(work.summary?.left == 1)
        // What the agent wrote is still there to check.
        #expect(work.card?.suggestion == suggestion)
    }

    @Test func linesWrittenHereEndAsTheFilesDo() async throws {
        let work = try await merging(newline: "\r\n")
        work.changes.runAgent = agent("<conflict n=\"1\">\n<why>Both changed line two.</why>\n<lines>\nOURS\nTHEIRS\n</lines>\n</conflict>")
        work.changes.askAgent(setup())
        await settledAgent(work)
        work.changes.resolve(.toggle(0, .suggestion))
        await work.settled()
        #expect(try work.read("a.txt") == "one\r\nOURS\r\nTHEIRS\r\nthree\r\n")

        // The box has them with a newline alone, as what someone types in it does.
        work.changes.resolve(.edit(0))
        await work.settled()
        let draft = try #require(work.card?.draft)
        #expect(draft.text == "OURS\nTHEIRS")
        draft.text = "OURS\nand mine"
        work.changes.resolve(.keepDraft(0))
        await work.settled()
        #expect(try work.read("a.txt") == "one\r\nOURS\r\nand mine\r\nthree\r\n")
        #expect(try await work.status() == ["M  a.txt"])
    }

    @Test(arguments: ["<unsure/>", "<lines>\n<unsure/>\n</lines>"])
    func anAgentThatCantTellSaysWhatsMissing(_ mark: String) async throws {
        let work = try await merging()
        work.changes.runAgent = agent("<conflict n=\"1\"><why>Nothing says which one is right.</why>\(mark)</conflict>")
        work.changes.askAgent(setup())
        await settledAgent(work)
        #expect(work.card?.suggestion == nil)
        let note = try #require(work.changes.conflictStatus(of: "a.txt", asking: setup()).notes[0])
        #expect(note.words == "Nothing says which one is right.")
        // It would say the same again.
        #expect(!note.canAskAgain)
        #expect(work.changes.conflictsToAskAbout(in: "a.txt").isEmpty)
    }

    @Test func anAgentThatAnswersNothingCanBeAskedAgain() async throws {
        let work = try await merging()
        let conflicted = try work.read("a.txt")
        work.changes.runAgent = agent("Better not.")
        work.changes.askAgent(setup())
        await settledAgent(work)
        let note = try #require(work.changes.conflictStatus(of: "a.txt", asking: setup()).notes[0])
        #expect(note.words.hasPrefix("Claude Code replied without an answer."))
        #expect(note.canAskAgain)
        #expect(work.changes.conflictsToAskAbout(in: "a.txt") == [0])
        #expect(try work.read("a.txt") == conflicted)
    }

    @Test func stoppingTheAgentChangesNothing() async throws {
        let work = try await merging()
        let conflicted = try work.read("a.txt")
        work.changes.runAgent = agent("<conflict n=\"1\"><lines>\nx\n</lines></conflict>", delay: .seconds(30))
        work.changes.askAgent(setup())
        work.changes.resolve(.stopAgent(0))
        await work.settled()
        #expect(work.changes.agentWork.isEmpty)
        #expect(work.card?.suggestion == nil)
        #expect(work.changes.conflictsToAskAbout(in: "a.txt") == [0])
        #expect(try work.read("a.txt") == conflicted)
    }

    @Test func putsBackConflictsResolvedOutsideRoga() async throws {
        let work = try await merging()
        try work.write("one\nedited by hand\nthree\n", to: "a.txt")
        work.changes.refresh()
        await work.settled()
        work.changes.putConflictsBack(in: try #require(work.selectedFile.file))
        await work.settled()
        #expect(try work.read("a.txt").contains("<<<<<<< ours"))
    }

    @Test func sendsAFewLinesAroundEachConflictButNotTheNextOne() throws {
        let numbers = (1...20).map { "\($0)\n" }.joined()
        let conflict = "<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> other\n"
        let file = ConflictedFile.parse(Array((numbers + conflict + "x\n" + conflict + numbers).utf8))
        let first = SelectedChanges.agentConflict(0, of: file)
        #expect(first.before == (13...20).map { "\($0)\n" }.joined())
        #expect(first.ours == "ours\n")
        #expect(first.after == "x\n")
        let second = SelectedChanges.agentConflict(1, of: file)
        #expect(second.before == "x\n")
        #expect(second.after == (1...8).map { "\($0)\n" }.joined())
        let top = SelectedChanges.agentConflict(0, of: ConflictedFile.parse(Array(conflict.utf8)))
        #expect(top.before.isEmpty && top.after.isEmpty)
    }
}
