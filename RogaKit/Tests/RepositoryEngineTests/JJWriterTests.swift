import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// The trunk and what `↓` runs, worked out without running jj (decision 148).
@Suite(.timeLimit(.minutes(1)))
struct JJTrunkTests {
    let command = ProgramCommand("/opt/homebrew/bin/jj", ["log"])
    let first = String(repeating: "a", count: 40)
    let second = String(repeating: "b", count: 40)

    @Test func theTrunkComesFirstAndNamesItselfAsJJsTrunkWould() throws {
        let text = """
            \(first)\t0\t0\t[["other","origin"],["main","git"],["main","upstream"],["main","origin"]]
            \(second)\t0\t0\t[]

            """
        let trunk = try #require(try JJStateParser.trunk(text, command: command))
        #expect(trunk.commit == ObjectID(hex: first))
        #expect(trunk.name == "main@origin")
        #expect(trunk.revision == "main@origin")
        #expect(trunk.missing == [ObjectID(hex: first)!, ObjectID(hex: second)!])
        #expect(!trunk.hasWorkingCopy)
    }

    @Test func aTrunkTheWorkingCopyHasBringsNothing() throws {
        let trunk = try #require(try JJStateParser.trunk("\(first)\t1\t0\t[[\"main\",\"origin\"]]\n", command: command))
        #expect(trunk.missing.isEmpty)
    }

    /// As once a pull request with the working copy's change merges
    /// (decision 148).
    @Test func aTrunkCanHaveTheWorkingCopy() throws {
        let trunk = try #require(try JJStateParser.trunk("\(first)\t0\t1\t[[\"main\",\"origin\"]]\n", command: command))
        #expect(trunk.hasWorkingCopy)
        #expect(trunk.missing == [ObjectID(hex: first)!])
        #expect(JJEdit.newOn([trunk.revision]).shownCommand == "jj new main@origin")
    }

    @Test func aTrunkWithNoRemoteBookmarkIsItsCommit() throws {
        let trunk = try #require(try JJStateParser.trunk("\(first)\t0\t0\t[[\"main\",\"git\"]]\n", command: command))
        #expect(trunk.name == nil)
        #expect(trunk.revision == first)
    }

    @Test func jjsRootIsNoTrunk() throws {
        #expect(try JJStateParser.trunk(String(repeating: "0", count: 40) + "\t1\t0\t[]\n", command: command) == nil)
        #expect(try JJStateParser.trunk("", command: command) == nil)
    }

    @Test func aNameThatNeedsQuotingIsQuotedInTheRevision() throws {
        let trunk = try #require(try JJStateParser.trunk("\(first)\t0\t0\t[[\"release-\",\"origin\"]]\n", command: command))
        #expect(trunk.name == "release-@origin")
        #expect(trunk.revision == #""release-"@origin"#)
    }

    @Test func somethingElseIsUnexpected() {
        #expect(throws: JJError.self) { try JJStateParser.trunk("\(first)\tmaybe\t0\t[]\n", command: command) }
        #expect(throws: JJError.self) { try JJStateParser.trunk("\(first)\t0\tmaybe\t[]\n", command: command) }
        #expect(throws: JJError.self) { try JJStateParser.trunk("\(first)\t0\t[]\n", command: command) }
    }

    @Test func trackingAndRebasingSayWhatTheyRun() {
        #expect(JJEdit.track(bookmark: "main", remote: "origin").shownCommand == "jj bookmark track main --remote origin")
        // A name jj would read as a glob matches only itself.
        #expect(JJEdit.track(bookmark: "odd{one}", remote: "origin").shownArguments == ["bookmark", "track", "exact:odd{one}", "--remote", "origin"])
        #expect(JJEdit.track(bookmark: "main", remote: "origin").rewritten == nil)
        let rebase = JJEdit.rebase(onto: "main@origin")
        #expect(rebase.shownArguments == ["rebase", "--branch", "@", "--destination", "main@origin"])
        #expect(rebase.rewritten == "roots(main@origin..@)")
    }

    /// Deleting a bookmark and pushing it rewrite no change, and each names
    /// only the bookmark it's about (decision 151).
    @Test func deletingAndPushingABookmarkSayWhatTheyRun() {
        #expect(JJEdit.deleteBookmark("feature").shownCommand == "jj bookmark delete feature")
        #expect(JJEdit.deleteBookmark("odd{one}").shownArguments == ["bookmark", "delete", "exact:odd{one}"])
        #expect(JJEdit.push(bookmark: "feature", remote: "origin").shownCommand == "jj git push --remote origin --bookmark exact:feature")
        #expect(JJEdit.deleteBookmark("feature").rewritten == nil)
        #expect(JJEdit.push(bookmark: "feature", remote: "origin").rewritten == nil)
    }

    /// Making and moving a bookmark from a change's menu rewrite no change,
    /// and name it as jj reads one name, which isn't a pattern: as it is,
    /// unless it has something else in it, such as `@` (decision 158).
    @Test func makingAndMovingABookmarkSayWhatTheyRun() {
        let change = "0123456789abcdef0123456789abcdef01234567"
        #expect(JJEdit.createBookmark("tm/fix-1.2", at: change).shownCommand == "jj bookmark create tm/fix-1.2 --revision \(change)")
        #expect(JJEdit.moveBookmark("main", to: change).shownCommand == "jj bookmark set main --revision \(change)")
        #expect(JJEdit.createBookmark("me@home", at: change).shownArguments == ["bookmark", "create", #""me@home""#, "--revision", change])
        #expect(JJEdit.moveBookmark("-dash", to: change).shownArguments == ["bookmark", "set", #""-dash""#, "--revision", change])
        #expect(JJEdit.createBookmark("main", at: change).rewritten == nil)
        #expect(JJEdit.moveBookmark("main", to: change).rewritten == nil)
        // As the new bookmark `↑` pushes is (decision 146).
        let commit = ObjectID(hex: change)!
        #expect(JJPush(bookmark: "me@home", remote: "origin", move: .init(commit: commit), createsBookmark: true).shownArguments[0] == ["bookmark", "create", #""me@home""#, "-r", "0123456789ab"])
    }

    @Test func aFetchNamesItsRemoteAsJJReadsOne() {
        #expect(JJWriter.fetchArguments(from: "origin") == [["git", "fetch", "--remote", "origin"], ["git", "export"]])
        #expect(RepositorySession.jjFetchCommand(from: "origin") == "jj git fetch --remote origin")
    }
}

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

    /// What an agent reads to describe the working copy: jj records the files
    /// on disk first, a new one included, and git reads the change from its
    /// parent, or from the empty tree for a change on jj's root
    /// (decision 157).
    @Test func readingTheWorkingCopyForAnAgentRecordsItFirst() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        try repository.write("not seen yet\n", to: "later.txt", in: repository.main)

        let (change, read) = try await session.jjWorkingCopyChanges(in: repository.main)
        #expect(change == (try await repository.log("@", "change_id")))
        #expect(read.files.map(\.path) == ["f.txt", "later.txt", "new.txt"])
        #expect(read.patch.contains("+not seen yet"))
        #expect(!read.patch.contains("from the parent"))

        try await session.run(.describeChange(change, message: "Read by an agent"), in: repository.main)
        #expect(try await repository.log("@", "description") == "Read by an agent\n")

        try await repository.jj("new", "root()")
        try repository.write("first\n", to: "first.txt", in: repository.main)
        let (_, onRoot) = try await session.jjWorkingCopyChanges(in: repository.main)
        #expect(onRoot.files.map(\.path) == ["first.txt"])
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

        let moved = try await session.workspacesLeftStale(by: .squash(.files(["new.txt"])), in: repository.main)
        #expect(moved.map(\.name) == ["agent"])
        #expect(moved.map { ExecutableSearch.realPath($0.root) } == [ExecutableSearch.realPath(repository.agent)])
        #expect(try await session.workspacesLeftStale(by: .describe("x"), in: repository.main).map(\.name) == [])
        #expect(try await session.workspacesLeftStale(by: .new, in: repository.main).isEmpty)

        try await session.run(.squash(.files(["new.txt"])), in: repository.main)
        await #expect(throws: JJRepositoryError.self) {
            try await repository.jj("status", in: repository.agent)
        }
        // A workspace that's stale already isn't recorded, and nor is one
        // whose folder is gone.
        #expect(await session.recordFiles(in: moved).isEmpty)
        #expect(await session.recordFiles(in: [JJWorkspaceFolder(name: "gone", root: repository.agent + "-gone")]).isEmpty)

        try await session.run(.updateStale, in: repository.agent)
        try await repository.jj("status", in: repository.agent)
        #expect(try text("new.txt", in: repository.agent) == "brand new\n")
        #expect(try text("h.txt", in: repository.agent) == "from the agent\n")
    }

    /// Recording the agent's files before the squash and updating them after
    /// keeps a file jj hadn't recorded on disk, in the one version of the
    /// agent's change (decision 163). Updating without recording first would
    /// put that file into the change as it was before the squash, which would
    /// then have two versions, and take it off the disk.
    @Test func recordingAWorkspaceFirstKeepsItsFilesThroughTheUpdate() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        try repository.write("not recorded yet\n", to: "late.txt", in: repository.agent)
        let moved = try await session.workspacesLeftStale(by: .squash(.files(["new.txt"])), in: repository.main)
        #expect(await session.recordFiles(in: moved) == moved)

        try await session.run(.squash(.files(["new.txt"])), in: repository.main)
        await session.updateFiles(in: moved)
        try await repository.jj("status", in: repository.agent)
        #expect(try text("late.txt", in: repository.agent) == "not recorded yet\n")
        #expect(try text("new.txt", in: repository.agent) == "brand new\n")
        #expect(try await repository.jj("log", "--no-graph", "--revisions=divergent()", "--template=change_id") == "")
        // Updating a workspace that isn't stale changes nothing.
        let operations = try repository.operationCount()
        await session.updateFiles(in: moved)
        #expect(try repository.operationCount() == operations)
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

    @Test func aFetchMovesOnlyTrackedBookmarksAndRecordsNoFiles() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let base = try await repository.log("main", "commit_id")
        let pushed = try await repository.pushToOrigin("from elsewhere")
        // A file written since jj last looked, which a fetch has no need to record.
        try repository.write("not recorded yet\n", to: "later.txt", in: repository.main)

        try await session.fetch(from: "origin", in: repository.main)

        #expect(try await repository.log("main@origin", "commit_id") == pushed)
        // `jj git init` leaves the bookmarks untracked, so this one stays.
        #expect(try await repository.log("main", "commit_id") == base)
        #expect(try await files("@", in: repository).contains("later.txt") == false)

        // Tracking moves it up to where the remote has it, in git too.
        try await session.run(.track(bookmark: "main", remote: "origin"), in: repository.main)
        #expect(try await repository.log("main", "commit_id") == pushed)
        let git = try await TestGit.make()
        #expect(try await git.text(GitCommand("rev-parse", "refs/heads/main", in: repository.main)) == pushed)
    }

    @Test func aFetchMovesATrackedBookmarkAndGitsBranchAtOnce() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        try await session.run(.track(bookmark: "main", remote: "origin"), in: repository.main)
        let pushed = try await repository.pushToOrigin("from elsewhere")

        let record = await session.fetchQuietly(from: "origin", minimumInterval: .zero)

        #expect(record.failure == nil)
        #expect(try await repository.log("main", "commit_id") == pushed)
        let git = try await TestGit.make()
        #expect(try await git.text(GitCommand("rev-parse", "refs/heads/main", in: repository.main)) == pushed)
        // A fetch that brings nothing adds nothing to jj's log.
        let operations = try repository.operationCount()
        try await session.fetch(from: "origin", in: repository.main)
        #expect(try repository.operationCount() == operations)
    }

    @Test func rebasingOntoTheTrunkBringsTheWorkingCopyUpToIt() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let pushed = try await repository.pushToOrigin("from elsewhere")
        let reader = try #require(await session.jjAccess?.reader(in: repository.main))
        #expect(await reader.trunk()?.missing == [])
        try await session.fetch(from: "origin", in: repository.main)

        let trunk = try #require(await reader.trunk())
        #expect(trunk.name == "main@origin")
        #expect(trunk.revision == "main@origin")
        #expect(trunk.missing == [ObjectID(hex: pushed)!])
        let edit = JJEdit.rebase(onto: trunk.revision)
        // The agent's working copy is on the parent, which moves too.
        #expect(try await session.workspacesLeftStale(by: edit, in: repository.main).map(\.name) == ["agent"])

        try await session.run(edit, in: repository.main)

        #expect(try await repository.log("feature-", "commit_id") == pushed)
        #expect(try await repository.log("@-", "description") == "parent\n")
        #expect(try await files("@", in: repository) == ["f.txt", "new.txt"])
        #expect(await reader.trunk()?.missing == [])
        // A folder that isn't a workspace has no working copy to compare.
        #expect(await JJReader(jj: reader.jj, programs: reader.programs, workspace: repository.root).trunk() == nil)
    }

    /// Once the working copy's change merges into the trunk, a rebase would
    /// move nothing, so ↓ starts a new change on the trunk (decision 148).
    @Test func aNewChangeOnATrunkThatHasTheWorkingCopyBringsItUpToIt() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        try await repository.jj("describe", "--message=work")
        let work = try await repository.log("@", "commit_id")
        _ = try await TestGit.make().run(GitCommand("push", "--quiet", "origin", work + ":refs/heads/work", in: repository.main))
        let merge = try await repository.mergeOnOrigin("work", message: "Merge work")
        // The agent fetches in its own workspace. jj starts a new change on
        // top of a working copy that becomes immutable only in the workspace
        // whose command made it so, and leaves this one where it was.
        try await session.fetch(from: "origin", in: repository.agent)

        let reader = try #require(await session.jjAccess?.reader(in: repository.main))
        let trunk = try #require(await reader.trunk())
        #expect(trunk.hasWorkingCopy)
        #expect(trunk.missing == [ObjectID(hex: merge)!])
        // The working copy is still the change that merged.
        #expect(try await repository.log("@", "commit_id") == work)

        try await session.run(.newOn([trunk.revision]), in: repository.main)

        #expect(try await repository.log("@-", "commit_id") == merge)
        #expect(try await files("@", in: repository) == [])
        let after = try #require(await reader.trunk())
        #expect(after.missing.isEmpty)
        #expect(!after.hasWorkingCopy)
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
