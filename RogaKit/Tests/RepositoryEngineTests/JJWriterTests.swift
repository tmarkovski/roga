import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// What jj needs to be told, worked out without running it (decision 142).
@Suite(.timeLimit(.minutes(1)))
struct JJEditTests {
    @Test func aFileIsNamedExactlyWhateverItsNameHasInIt() {
        #expect(JJWriter.fileset("src/a.txt") == #"root-file:"src/a.txt""#)
        #expect(JJWriter.fileset(#"dir "q"/back\slash (1)*.txt"#) == #"root-file:"dir \"q\"/back\\slash (1)*.txt""#)
        #expect(JJWriter.fileset("tab\there") == #"root-file:"tab\x09here""#)
    }

    @Test func aSquashCombinesDescriptionsOnlyWhenBothSaySomething() {
        #expect(JJWriter.combinedDescription(destination: "Parent\n", source: "Work\n\nMore\n") == "Parent\n\nWork\n\nMore")
        #expect(JJWriter.combinedDescription(destination: "", source: "Work\n") == nil)
        #expect(JJWriter.combinedDescription(destination: "Parent\n", source: "  \n") == nil)
    }

    @Test func dialogsShowTheCommandWithoutRogasOwnFlags() {
        #expect(JJEdit.squash(.files(["a b.txt", "c.txt"])).shownCommand == "jj squash --keep-emptied --use-destination-message 'a b.txt' c.txt")
        #expect(JJEdit.split(.hunk(HunkPatch(bytes: [])), message: "Tidy up").shownCommand == "jj split --message 'Tidy up' --interactive")
        #expect(JJEdit.discard(.hunk(HunkPatch(bytes: []))).shownCommand == "jj diffedit --revision @ --interactive")
        #expect(JJEdit.commit("Ship it").shownCommand == "jj commit --message 'Ship it'")
    }

    @Test func aSquashRewritesTheParentAndTheRestRewriteTheWorkingCopy() {
        #expect(JJEdit.squash(.files(["a"])).rewritten == "@-")
        #expect(JJEdit.squashEverything.rewritten == "@-")
        #expect(JJEdit.describe("x").rewritten == "@")
        #expect(JJEdit.discard(.files(["a"])).rewritten == "@")
        #expect(JJEdit.new.rewritten == nil)
    }

    @Test func theDiffEditorsConfigurationQuotesItsPaths() throws {
        let editor = try JJDiffEditor(patch: Array("patch".utf8), mode: .drop, git: #"/opt/my "git"/bin/git"#)
        defer { editor.remove() }
        let configuration = try String(contentsOf: editor.folder.appending(path: "config.toml"), encoding: .utf8)
        #expect(configuration.contains(#"program = "/bin/sh""#))
        #expect(configuration.contains(#""drop""#))
        #expect(configuration.contains(#""/opt/my \"git\"/bin/git", "$left", "$right"]"#))
        #expect(editor.arguments.suffix(2) == ["--tool", "roga"])
        editor.remove()
        #expect(!FileManager.default.fileExists(atPath: editor.folder.path))
    }
}

/// Changing a jj workspace through jj, with the real jj (decision 142).
@Suite(.enabled(if: JJRepository.isAvailable), .timeLimit(.minutes(1)))
struct JJWriterTests {
    func session(_ repository: JJRepository) async throws -> RepositorySession {
        try await RepositorySession.open(containing: repository.main, git: try await TestGit.make())
    }

    func text(_ path: String, in folder: String) throws -> String? {
        try? String(contentsOfFile: folder + "/" + path, encoding: .utf8)
    }

    /// The files a revision changes, by path.
    func files(_ revision: String, in repository: JJRepository, folder: String? = nil) async throws -> [String] {
        try await repository.log(revision, #"diff.files().map(|f| f.path()).join("\n")"#, in: folder)
            .split(separator: "\n").map(String.init).sorted()
    }

    func changeID(_ revision: String, in repository: JJRepository) async throws -> String {
        try await repository.log(revision, "change_id")
    }

    /// One of `f.txt`'s two hunks, cut from the diff the Changes panel shows,
    /// placed as the panel places it for this kind of edit.
    func hunk(_ index: Int, placedOn side: HunkPatch.Side, session: RepositorySession, in repository: JJRepository) async throws -> HunkPatch {
        let changes = try await session.status(in: repository.main)
        let file = try #require(changes.unstaged.first { $0.path == "f.txt" })
        let patch = try await session.patch(of: file, from: .worktree(path: repository.main, group: .unstaged, head: nil))
        let headers = patch.lines.indices.filter { patch.lines[$0].kind == .hunkHeader }
        try #require(headers.count == 2)
        return try #require(patch.hunk(at: headers[index], placedOn: side))
    }

    @Test func squashingAFileMovesItIntoTheParentAndKeepsTheChange() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let before = try await changeID("@", in: repository)

        try await session.run(.squash(.files(["new.txt"])), in: repository.main)

        #expect(try await files("@-", in: repository) == ["new.txt", "p.txt"])
        #expect(try await files("@", in: repository) == ["f.txt"])
        #expect(try await changeID("@", in: repository) == before)
        #expect(try await repository.log("@-", "description") == "parent\n")
        #expect(try text("new.txt", in: repository.main) == "brand new\n")
    }

    @Test func squashingAHunkMovesOnlyThatHunk() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let first = try await hunk(0, placedOn: .old, session: session, in: repository)

        try await session.run(.squash(.hunk(first)), in: repository.main)

        let parentLines = JJRepository.baseLines.replacingOccurrences(of: "line 2\n", with: "line 2 changed\n")
        #expect(try await repository.log("@-", #"self.diff().files().map(|f| f.path()).join(",")"#) == "f.txt,p.txt")
        #expect(try await repository.jj("file", "show", "--ignore-working-copy", "--revision=@-", "f.txt") == parentLines)
        #expect(try await repository.jj("file", "show", "--ignore-working-copy", "--revision=@", "f.txt") == JJRepository.editedLines)
        #expect(try text("f.txt", in: repository.main) == JJRepository.editedLines)
    }

    @Test func splittingAHunkGivesItTheChangeAndLeavesTheRestOnTop() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let before = try await changeID("@", in: repository)
        let second = try await hunk(1, placedOn: .old, session: session, in: repository)

        try await session.run(.split(.hunk(second), message: "The end"), in: repository.main)

        #expect(try await repository.log("@-", "description") == "The end\n")
        #expect(try await changeID("@-", in: repository) == before)
        #expect(try await files("@-", in: repository) == ["f.txt"])
        #expect(try await files("@", in: repository) == ["f.txt", "new.txt"])
        #expect(try await repository.log("@-", "parents.map(|p| p.description()).join(\"\")") == "parent\n")
        #expect(try text("f.txt", in: repository.main) == JJRepository.editedLines)
    }

    @Test func splittingFilesNeedsNoEditor() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)

        try await session.run(.split(.files(["new.txt"]), message: ""), in: repository.main)

        #expect(try await files("@-", in: repository) == ["new.txt"])
        #expect(try await repository.log("@-", "description") == "")
        #expect(try await files("@", in: repository) == ["f.txt"])
    }

    @Test func discardingAHunkTakesItOffTheDisk() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let first = try await hunk(0, placedOn: .new, session: session, in: repository)

        try await session.run(.discard(.hunk(first)), in: repository.main)

        let left = JJRepository.baseLines.replacingOccurrences(of: "line 19\n", with: "line 19 changed\n")
        #expect(try text("f.txt", in: repository.main) == left)
        #expect(try await repository.jj("file", "show", "--ignore-working-copy", "--revision=@", "f.txt") == left)
        #expect(try await files("@", in: repository) == ["f.txt", "new.txt"])
    }

    @Test func discardingAFileTakesItBackToTheParent() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)

        try await session.run(.discard(.files(["new.txt", "f.txt"])), in: repository.main)

        #expect(try text("new.txt", in: repository.main) == nil)
        #expect(try text("f.txt", in: repository.main) == JJRepository.baseLines)
        #expect(try await files("@", in: repository) == [])
    }

    @Test func aHunkThatNoLongerAppliesChangesNothing() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let first = try await hunk(0, placedOn: .old, session: session, in: repository)
        let parent = try await repository.log("@-", "commit_id")

        // The hunk takes out a line the parent doesn't have.
        await #expect(throws: JJError.self) {
            try await session.run(.squash(.hunk(first.replacing(old: "line 2\n", with: "line two\n"))), in: repository.main)
        }

        #expect(try await repository.log("@-", "commit_id") == parent)
        #expect(try await files("@", in: repository) == ["f.txt", "new.txt"])
        #expect(try text("f.txt", in: repository.main) == JJRepository.editedLines)
    }

    @Test func squashingEverythingKeepsBothDescriptions() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        try await session.run(.describe("Work"), in: repository.main)

        try await session.run(.squashEverything, in: repository.main)

        #expect(try await repository.log("@-", "description") == "parent\n\nWork\n")
        #expect(try await files("@-", in: repository) == ["f.txt", "new.txt", "p.txt"])
        #expect(try await files("@", in: repository) == [])
        #expect(try await repository.log("@", "description") == "")
    }

    @Test func describingCommittingAndStartingANewChange() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)

        try await session.run(.describe("First go"), in: repository.main)
        #expect(try await repository.log("@", "description") == "First go\n")

        try await session.run(.commit("Edit f and add new"), in: repository.main)
        #expect(try await repository.log("@-", "description") == "Edit f and add new\n")
        #expect(try await files("@-", in: repository) == ["f.txt", "new.txt"])
        #expect(try await files("@", in: repository) == [])

        let committed = try await changeID("@", in: repository)
        try await session.run(.new, in: repository.main)
        #expect(try await changeID("@-", in: repository) == committed)
    }

    @Test func aSquashIntoTheParentLeavesTheAgentsWorkspaceStale() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)

        #expect(try await session.workspacesLeftStale(by: .squash(.files(["new.txt"])), in: repository.main) == ["agent"])
        #expect(try await session.workspacesLeftStale(by: .describe("x"), in: repository.main) == [])
        #expect(try await session.workspacesLeftStale(by: .new, in: repository.main) == [])

        try await session.run(.squash(.files(["new.txt"])), in: repository.main)
        await #expect(throws: JJRepositoryError.self) {
            try await repository.jj("status", in: repository.agent)
        }

        try await session.run(.updateStale, in: repository.agent)
        try await repository.jj("status", in: repository.agent)
        #expect(try text("new.txt", in: repository.agent) == "brand new\n")
        #expect(try text("h.txt", in: repository.agent) == "from the agent\n")
    }

    @Test func revertingAnOperationPutsItBack() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        try await session.run(.describe("Oops"), in: repository.main)
        let operation = try await repository.jj("operation", "log", "--ignore-working-copy", "--no-graph", "--limit=1", "--template=id")

        try await session.run(.revert(operation: operation), in: repository.main)

        #expect(try await repository.log("@", "description") == "")
    }

    @Test func pushingMovesTheBookmarkFirst() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        try await session.run(.commit("Edit f and add new"), in: repository.main)
        let committed = try await repository.log("@-", "commit_id")

        try await session.push(
            JJPush(bookmark: "feature", remote: "origin", move: .init(commit: ObjectID(hex: committed)!)),
            in: repository.main
        )

        let git = try await TestGit.make()
        let remote = try await git.text(GitCommand(["rev-parse", "refs/heads/feature"], in: repository.origin))
        #expect(remote == committed)
        #expect(try await repository.log("feature", "commit_id") == committed)
    }

    @Test func pushingRunsRogasGitRatherThanTheFirstOnThePath() async throws {
        let repository = try await JJRepository.makeForEditing()
        // The first git on the PATH can't push anything.
        let folder = repository.root + "/old-git"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try "#!/bin/sh\necho 'fatal: the git on the PATH ran' >&2\nexit 1\n".write(toFile: folder + "/git", atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder + "/git")
        var installation = try await TestGit.installation()
        installation.searchPath = folder + ":" + installation.searchPath
        let git = Git(installation: installation, log: CommandLog(), environment: TestGit.isolatedEnvironment)
        let session = try await RepositorySession.open(containing: repository.main, git: git)
        try await session.run(.commit("Edit f and add new"), in: repository.main)
        let committed = try await repository.log("@-", "commit_id")

        try await session.push(
            JJPush(bookmark: "feature", remote: "origin", move: .init(commit: ObjectID(hex: committed)!)),
            in: repository.main
        )

        let remote = try await TestGit.make().text(GitCommand(["rev-parse", "refs/heads/feature"], in: repository.origin))
        #expect(remote == committed)
    }

    @Test func jjRefusesToPushAChangeWithNoDescription() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let workingCopy = try await repository.log("@", "commit_id")

        let error = await #expect(throws: JJError.self) {
            try await session.push(JJPush(bookmark: "feature", remote: "origin", move: .init(commit: ObjectID(hex: workingCopy)!)), in: repository.main)
        }
        #expect(error?.description.contains("no description") == true)
    }

    @Test func showsBothCommandsOfAPushThatMoves() throws {
        let commit = try #require(ObjectID(hex: "0123456789abcdef0123456789abcdef01234567"))
        let push = JJPush(bookmark: "feature", remote: "origin", move: .init(commit: commit, isBackwards: true))
        #expect(push.shownCommands == [
            "jj bookmark set feature -r 0123456789ab --allow-backwards",
            "jj git push --remote origin -b feature",
        ])
    }
}

private extension HunkPatch {
    /// The hunk with one line of its context or removals changed, so that it
    /// no longer matches the file it was cut from.
    func replacing(old: String, with new: String) -> HunkPatch {
        let text = String(decoding: bytes, as: UTF8.self)
        return HunkPatch(bytes: Array(text.replacingOccurrences(of: "-" + old, with: "-" + new).utf8))
    }
}
