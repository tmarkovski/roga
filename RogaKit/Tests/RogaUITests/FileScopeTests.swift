import AgentEngine
import CommitGraph
import DiffUI
import Foundation
import GitCore
import GitRunner
import HistoryUI
import RepositoryEngine
import TestSupport
import Testing
@testable import RogaUI

/// A file's history in place of all of history, and its blame.
@Suite(.timeLimit(.minutes(1)))
struct FileScopeTests {
    /// A repository where `Login/View.swift` is added, changed, moved to
    /// `Auth/View.swift` and changed again, with a commit between them that
    /// changes only another file. It returns the commits that changed the view,
    /// newest first.
    func makeRepository() async throws -> (String, [ObjectID]) {
        let repository = FileManager.default.temporaryDirectory.appending(path: "roga-tests-\(UUID().uuidString)/repository").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: repository, withIntermediateDirectories: true)
        try await runGit("init", "--quiet", "--initial-branch=main", in: repository)
        try await runGit("config", "user.name", "Ana", in: repository)
        try await runGit("config", "user.email", "ana@example.com", in: repository)
        try write("one\ntwo\nthree\n", to: "Login/View.swift", in: repository)
        let added = try await commit("Add the view", in: repository)
        try write("one\nTWO\nthree\nfour\n", to: "Login/View.swift", in: repository)
        let changed = try await commit("Change two", in: repository)
        try write("elsewhere\n", to: "other.txt", in: repository)
        try await commit("Change another file", in: repository)
        try await runGit("mv", "Login", "Auth", in: repository)
        let moved = try await commit("Move it", in: repository)
        try write("zero\none\nTWO\nthree\nfour\n", to: "Auth/View.swift", in: repository)
        let zero = try await commit("Add zero\n\nCo-Authored-By: Claude <noreply@anthropic.com>", in: repository)
        return (repository, [zero, moved, changed, added])
    }

    func loadedModel(_ repository: String) async throws -> RepositoryModel {
        let session = try await RepositorySession.open(containing: repository, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: try await runGit("rev-parse", "--show-toplevel", in: repository))
        await model.load()
        return model
    }

    @discardableResult
    func runGit(_ arguments: String..., in folder: String) async throws -> String {
        try await TestGit.make().text(GitCommand(arguments, in: folder))
    }

    func write(_ text: String, to path: String, in repository: String) throws {
        let file = URL(filePath: repository + "/" + path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    /// Commits everything, a day after the commit before, so that each is newer.
    @discardableResult
    func commit(_ message: String, in repository: String) async throws -> ObjectID {
        try await runGit("add", "--all", in: repository)
        let count = Int(try await runGit("rev-list", "--count", "--all", in: repository)) ?? 0
        try await runGit("commit", "--quiet", "--date=2026-01-\(String(format: "%02d", count + 1))T12:00:00Z", "--message=" + message, in: repository)
        return try #require(ObjectID(hex: try await runGit("rev-parse", "HEAD", in: repository)))
    }

    /// Shows a file's history and waits for it, and for the version it selects.
    func show(_ path: String, _ showing: FileScope.Showing, in model: RepositoryModel) async throws -> FileScope {
        model.showHistory(ofFile: path, showing: showing)
        let scope = try #require(model.fileScope)
        await scope.loading?.value
        await model.selectedCommit.loading?.value
        await model.selectedFile.loading?.value
        await scope.blame.loading?.value
        return scope
    }

    @Test func listsOnlyTheFilesVersionsAndSelectsTheFileInEach() async throws {
        let (repository, commits) = try await makeRepository()
        let model = try await loadedModel(repository)
        #expect(model.rowCount == 5)

        let scope = try await show("Auth/View.swift", .diff, in: model)
        #expect(model.rowCount == 4)
        #expect((0..<4).map { model.commit(atRow: $0) } == commits)
        #expect(scope.firstPath == "Login/View.swift")
        #expect(scope.command == "git log --follow -- Auth/View.swift")
        // The newest version is selected, with the file in its diff.
        #expect(model.selectedRows == [0])
        #expect(model.selectedFile.file?.path == "Auth/View.swift")

        // An older version selects the file by the path it had then.
        model.selectRow(2)
        await model.selectedCommit.loading?.value
        #expect(model.selectedCommit.id == commits[2])
        #expect(model.selectedFile.file?.path == "Login/View.swift")
        // A row of a file's history is one straight line.
        #expect(model.rowContent(2).lanes?.column == 0)
        #expect(model.rowContent(2).lanes?.lines.count == 2)
        #expect(model.rowContent(3).lanes?.lines.count == 1)
    }

    @Test func keepsTheSelectedCommitWhenItChangedTheFile() async throws {
        let (repository, commits) = try await makeRepository()
        let model = try await loadedModel(repository)
        model.select(commit: commits[2])
        await model.selectedCommit.loading?.value

        _ = try await show("Auth/View.swift", .diff, in: model)
        #expect(model.selectedCommit.id == commits[2])
        #expect(model.selectedRows == [2])
        #expect(model.selectedFile.file?.path == "Login/View.swift")

        // Going back to all of history keeps it, in its row there.
        model.leaveFileScope()
        #expect(model.fileScope == nil)
        #expect(model.rowCount == 5)
        #expect(model.selectedCommit.id == commits[2])
        #expect(model.selectedRows == [3])
    }

    @Test func blamesTheSelectedVersion() async throws {
        let (repository, commits) = try await makeRepository()
        let model = try await loadedModel(repository)
        let scope = try await show("Auth/View.swift", .blame, in: model)

        let blame = scope.blame
        #expect(blame.version?.commit == commits[0])
        #expect(blame.document?.rowCount == 5)
        #expect(blame.isComplete)
        #expect(blame.blocks.map(\.rows) == [0..<1, 1..<2, 2..<3, 3..<4, 4..<5])
        #expect(blame.blocks.map(\.commit) == [commits[0], commits[3], commits[2], commits[3], commits[2]])
        #expect(blame.blocks[0].subject == "Add zero")
        #expect(blame.blocks[0].author == "Ana")
        // The newest commit is the darkest.
        #expect(blame.blocks[0].age == 0)
        #expect(blame.blocks[1].age > blame.blocks[2].age)
        await blame.findingAgents?.value
        #expect(blame.agents[commits[0]] == .claude)
        #expect(blame.blocks[0].mark != nil)
        #expect(blame.blocks[1].mark == nil)

        // Blaming before Add zero goes to the version below it, the move.
        let row = try #require(model.rowBefore(blame.blocks[0]))
        #expect(row == 1)
        model.blameBefore(blame.blocks[0], topRow: 0)
        await scope.blame.loading?.value
        #expect(blame.version?.commit == commits[1])
        #expect(blame.version?.file.path == "Auth/View.swift")
        #expect(blame.document?.rowCount == 4)
        // The commit that added the file has nothing before it.
        #expect(model.rowBefore(try #require(blame.blocks.first { $0.commit == commits[3] })) == nil)
    }

    @Test func startsWithTheUncommittedRowWhenTheFileHasChanges() async throws {
        let (repository, commits) = try await makeRepository()
        try write("zero\none\nTWO\nthree\nfour\nfive\n", to: "Auth/View.swift", in: repository)
        try write("more\n", to: "other.txt", in: repository)
        let model = try await loadedModel(repository)
        await model.appear()

        // A file that hasn't changed leaves the row out.
        model.showHistory(ofFile: "Login/View.swift", showing: .diff)
        await model.fileScope?.loading?.value
        #expect(model.showsWorkingTreeRow == false)

        model.goToChanges()
        let scope = try await show("Auth/View.swift", .blame, in: model)
        #expect(model.showsWorkingTreeRow)
        #expect(model.rowCount == 5)
        #expect(model.selectedRows == [0])
        #expect(scope.blame.version?.commit == nil)
        #expect(scope.blame.blocks.last?.isUncommitted == true)
        #expect(scope.blame.blocks.last?.rows == 5..<6)
        #expect(model.commit(atRow: 1) == commits[0])
    }

    @Test func findsTheAgentInACoAuthoredByTrailer() {
        #expect(FileBlame.agent(in: "Fix it\n\nCo-Authored-By: Claude Opus <noreply@anthropic.com>") == .claude)
        #expect(FileBlame.agent(in: "Fix it\n\nco-authored-by: Codex <codex@openai.com>") == .codex)
        #expect(FileBlame.agent(in: "Fix it\n\nCo-Authored-By: Priya <priya@example.com>") == nil)
        #expect(FileBlame.agent(in: "Claude fixed it") == nil)
    }

    @Test func joinsTheLinesOfAMessagesParagraphs() {
        let body = "Settings' text fields had a line around them,\nand a popup was words.\n\n- One item\n- Another\n\nThe end."
        #expect(BlamePopover.unwrapped(body) == "Settings' text fields had a line around them, and a popup was words.\n\n- One item\n- Another\n\nThe end.")
    }

    @Test func quotesAPathTheShellWouldSplit() {
        #expect(FileScope.quoted("Sources/Auth/View.swift") == "Sources/Auth/View.swift")
        #expect(FileScope.quoted("My Files/it's.txt") == "'My Files/it'\\''s.txt'")
    }
}
