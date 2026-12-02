import Foundation
import GitCore
import GitRunner
import RepositoryEngine
import TestSupport
import Testing
@testable import RogaUI

/// Ignoring from the uncommitted files: what the dialog says, the rule it adds,
/// and the tracked files it takes out of the index (decision 131).
@Suite(.timeLimit(.minutes(1)))
struct IgnoreTests {
    struct Worktree {
        var model: RepositoryModel
        var path: String
        var changes: SelectedChanges { model.selectedChanges }
        var branch: BranchModel { model.branch }

        func read(_ file: String) throws -> String {
            try String(contentsOfFile: path + "/" + file, encoding: .utf8)
        }

        func write(_ text: String, to file: String) throws {
            let url = URL(filePath: path + "/" + file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }

        func short() async throws -> [String] {
            try await TestGit.make().text(GitCommand("status", "--short", "--untracked-files=all", in: path))
                .split(separator: "\n").map(String.init)
        }

        @discardableResult
        func git(_ arguments: String...) async throws -> String {
            try await TestGit.make().text(GitCommand(arguments, in: path))
        }

        /// Lets everything that's been started finish.
        func settled() async {
            await changes.preparingIgnore?.value
            await changes.applyingIndexChanges?.value
            await model.check?.value
            await changes.applyingIndexChanges?.value
            await changes.loading?.value
        }

        /// Loads the worktree with its row for uncommitted changes selected.
        func open() async {
            await model.appear()
            model.selectRow(0)
            await settled()
        }

        /// Asks to ignore a path, and returns what the dialog asks.
        func ask(_ path: String, isFolder: Bool = false) async throws -> PendingIgnore {
            changes.askToIgnore(path, isFolder: isFolder)
            await changes.preparingIgnore?.value
            return try #require(changes.pendingIgnore)
        }

        var dialog: DialogContent? {
            changes.pendingIgnore.map(changes.dialog(for:))
        }
    }

    func worktree(files: [String: String] = ["a.txt": "a\n", "src/c.txt": "c\n", "src/d.txt": "d\n"]) async throws -> Worktree {
        let path = try makeTemporaryFolder() + "/work"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let git = try await TestGit.make()
        _ = try await git.run(GitCommand("init", "--quiet", "--initial-branch=main", in: path))
        _ = try await git.run(GitCommand("config", "user.name", "T", in: path))
        _ = try await git.run(GitCommand("config", "user.email", "t@example.com", in: path))
        let session = try await RepositorySession.open(containing: path, git: git)
        let model = RepositoryModel(session: session, worktree: path, fetchesByItself: { false }, drafts: .none)
        model.branch.timeToPlayHouse = { _ in .zero }
        model.branch.timeToShowFinished = { _ in .seconds(600) }
        let work = Worktree(model: model, path: path)
        for (file, text) in files { try work.write(text, to: file) }
        try await work.git("add", "--all")
        try await work.git("commit", "--quiet", "--message=First")
        return work
    }

    @Test func anUntrackedFileIsIgnoredWithTheRulePicked() async throws {
        let work = try await worktree()
        try work.write("log\n", to: "logs/run.log")
        await work.open()

        let pending = try await work.ask("logs/run.log")
        #expect(pending.ignoring.patterns.map(\.rule) == ["/logs/run.log", "run.log", "*.log", "/logs/"])
        #expect(pending.pattern?.rule == "/logs/run.log")
        guard case .ignore = work.model.dialog else {
            Issue.record("The window isn't asking to ignore it")
            return
        }
        var dialog = try #require(work.dialog)
        #expect(dialog.title == "Ignore run.log?")
        #expect(dialog.buttons.map(\.title) == ["Cancel", "Ignore"])
        #expect(dialog.buttons[1].kind == .primary)
        #expect(dialog.terminal == [.comment("Adds /logs/run.log to .gitignore")])

        // Down twice picks the extension, and the switch sends it to the exclude file.
        work.changes.pendingIgnore?.move(by: 2)
        work.changes.destinationSwitch(for: try #require(work.changes.pendingIgnore)).flip()
        dialog = try #require(work.dialog)
        #expect(dialog.terminal == [.comment("Adds *.log to .git/info/exclude")])
        work.changes.destinationSwitch(for: try #require(work.changes.pendingIgnore)).flip()

        work.changes.confirmIgnore()
        #expect(work.changes.pendingIgnore == nil)
        await work.settled()
        #expect(try work.read(".gitignore") == "*.log\n")
        #expect(try await work.short() == ["?? .gitignore"])
        #expect(work.branch.finished == "Ignored run.log")
        // The row for uncommitted changes stayed, with .gitignore in its list.
        #expect(work.changes.isSelected)
        #expect(work.changes.loaded?.untracked.map(\.path) == [".gitignore"])
    }

    @Test func aTrackedFileLeavesTheIndexWithItsRuleStaged() async throws {
        let work = try await worktree(files: ["a.txt": "a\n", ".env": "secret\n"])
        try work.write("other\n", to: ".env")
        await work.open()

        let pending = try await work.ask(".env")
        #expect(pending.ignoring.tracked == [".env"])
        var dialog = try #require(work.dialog)
        #expect(dialog.title == "Stop tracking and ignore .env?")
        #expect(dialog.buttons.map(\.title) == ["Cancel", "Stop Tracking and Ignore"])
        #expect(dialog.buttons[1].kind == .primary)
        #expect(dialog.terminal == [
            .command(["rm", "--cached", "--", ".env"]),
            .comment("Adds /.env to .gitignore"),
            .command(["add", "--", ".gitignore"]),
        ])
        #expect(dialog.message?.plain.contains("anyone who pulls it loses the file") == true)

        // Only in this clone, there's nothing to stage, and the line keeps its room.
        work.changes.destinationSwitch(for: pending).flip()
        dialog = try #require(work.dialog)
        #expect(dialog.terminal == [
            .command(["rm", "--cached", "--", ".env"]),
            .comment("Adds /.env to .git/info/exclude"),
            .room(["add", "--", ".gitignore"]),
        ])
        work.changes.destinationSwitch(for: try #require(work.changes.pendingIgnore)).flip()

        work.changes.confirmIgnore()
        await work.settled()
        #expect(try await work.short() == ["D  .env", "A  .gitignore"])
        #expect(try work.read(".env") == "other\n")
        #expect(work.branch.finished == "Stopped tracking and ignored .env")
    }

    @Test func losingStagedChangesTurnsTheButtonRed() async throws {
        let work = try await worktree()
        try work.write("staged\n", to: "a.txt")
        try await work.git("add", "a.txt")
        try work.write("on disk\n", to: "a.txt")
        await work.open()

        _ = try await work.ask("a.txt")
        let dialog = try #require(work.dialog)
        #expect(dialog.buttons[1].kind == .destructive)
        #expect(dialog.terminal.first == .command(["rm", "--cached", "--force", "--", "a.txt"]))
        #expect(dialog.message?.plain.contains("they'll be lost") == true)
    }

    @Test func aFolderListsItsTrackedFiles() async throws {
        let work = try await worktree()
        try work.write("changed\n", to: "src/c.txt")
        await work.open()

        _ = try await work.ask("src", isFolder: true)
        let dialog = try #require(work.dialog)
        #expect(dialog.title == "Stop tracking and ignore the src folder?")
        #expect(dialog.cards == [[.name("src/c.txt"), .name("src/d.txt")]])
        #expect(dialog.terminal.first == .command(["rm", "--cached", "-r", "--", "src"]))
    }

    @Test func aRuleThatAlreadyIgnoresTheFileIsSaid() async throws {
        let work = try await worktree(files: ["a.txt": "a\n", "build/out.o": "o\n"])
        try work.write("build/\n", to: ".gitignore")
        try await work.git("add", ".gitignore")
        try await work.git("commit", "--quiet", "--message=Ignore")
        try work.write("changed\n", to: "build/out.o")
        await work.open()

        let pending = try await work.ask("build/out.o")
        #expect(pending.pattern == nil)
        let dialog = try #require(work.dialog)
        #expect(dialog.terminal == [.command(["rm", "--cached", "--", "build/out.o"])])
        #expect(dialog.buttons[1].isEnabled)
        #expect(dialog.message?.plain.contains("build/ on line 1 of .gitignore already ignores it") == true)

        work.changes.confirmIgnore()
        await work.settled()
        #expect(try await work.short() == ["D  build/out.o"])
    }

    @Test func theMenuBarIgnoresTheSelectedFile() async throws {
        let work = try await worktree()
        try work.write("x\n", to: "scratch.txt")
        await work.open()
        let file = try #require(work.changes.loaded?.untracked.first)
        work.changes.select(file, in: .untracked)
        #expect(work.changes.canIgnoreSelectedFile)

        work.changes.ignoreSelectedFile()
        await work.changes.preparingIgnore?.value
        #expect(work.changes.pendingIgnore?.ignoring.path == "scratch.txt")
    }

    @Test func aConflictAndASubmoduleArentOffered() {
        let file = DiffFile(status: .modified, path: "a.txt", oldMode: 0o100644, newMode: 0o100644)
        #expect(SelectedChanges.canIgnore(file, in: .unstaged))
        #expect(SelectedChanges.canIgnore(file, in: .staged))
        #expect(!SelectedChanges.canIgnore(file, in: .conflicted))
        var module = file
        module.newMode = DiffFile.submoduleMode
        #expect(!SelectedChanges.canIgnore(module, in: .unstaged))
    }

    @Test func whatCantBeIgnoredSaysWhy() async throws {
        let work = try await worktree()
        let head = try await work.git("rev-parse", "HEAD")
        try await work.git("update-index", "--add", "--cacheinfo", "160000,\(head),lib/module")
        await work.open()

        work.changes.askToIgnore("lib", isFolder: true)
        await work.changes.preparingIgnore?.value
        #expect(work.changes.pendingIgnore == nil)
        #expect(work.branch.failure?.title == "Can't ignore lib")
    }
}
