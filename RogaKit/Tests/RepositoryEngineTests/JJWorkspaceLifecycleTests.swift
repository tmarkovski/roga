import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// What making a jj workspace and pushing under a new bookmark run, worked
/// out without jj (decision 146).
@Suite(.timeLimit(.minutes(1)))
struct NewWorkspaceTests {
    @Test func aWorkspaceGoesNextToTheOneJJRunsInWithSlashesAsDashes() {
        #expect(NewWorkspace(name: "review").arguments == ["workspace", "add", "--name", "review", "../review"])
        #expect(NewWorkspace(name: "tm/fix").arguments == ["workspace", "add", "--name", "tm/fix", "../tm-fix"])
    }

    /// From a git worktree, a workspace starts on its branch (decision 147).
    @Test func aWorkspaceCanStartOnABranch() {
        #expect(NewWorkspace(name: "review", revision: "tm/fix-login").arguments == ["workspace", "add", "--name", "review", "-r", "tm/fix-login", "../review"])
    }

    @Test func aBranchNameIsQuotedOnlyWhenJJWouldReadItAsARevset() {
        #expect(NewWorkspace.revision(naming: "tm/jj-migration-dogfooding-fb44e2") == "tm/jj-migration-dogfooding-fb44e2")
        #expect(NewWorkspace.revision(naming: "feature/v1.2+rc_3") == "feature/v1.2+rc_3")
        #expect(NewWorkspace.revision(naming: "weird@at") == #""weird@at""#)
        #expect(NewWorkspace.revision(naming: "ends-") == #""ends-""#)
        #expect(NewWorkspace.revision(naming: "café") == #""café""#)
        #expect(NewWorkspace.revision(naming: #"say"hi\"#) == #""say\"hi\\""#)
    }

    @Test func aNewBookmarkIsCreatedRatherThanSet() throws {
        let commit = try #require(ObjectID(hex: "0123456789abcdef0123456789abcdef01234567"))
        let push = JJPush(bookmark: "review", remote: "origin", move: .init(commit: commit), createsBookmark: true)
        #expect(push.shownCommands == [
            "jj bookmark create review -r 0123456789ab",
            "jj git push --remote origin -b review",
        ])
    }

    @Test func namesWhatAWorkspaceWouldStartOnByItsFirstBookmark() throws {
        let command = ProgramCommand("jj", ["log"])
        #expect(try JJStateParser.workspaceStart("kmzwtuqr\tmain\n", command: command) == ["main"])
        #expect(try JJStateParser.workspaceStart("kmzwtuqr\tmain trunk\nzzxyqvwn\t\n", command: command) == ["main", "zzxyqvwn"])
        #expect(try JJStateParser.workspaceStart("", command: command) == [])
        #expect(throws: JJError.self) { try JJStateParser.workspaceStart("no tab here\n", command: command) }
    }
}

/// Making and deleting jj workspaces with the real jj (decision 146).
@Suite(.enabled(if: JJRepository.isAvailable), .timeLimit(.minutes(1)))
struct JJWorkspaceLifecycleTests {
    func session(_ repository: JJRepository) async throws -> RepositorySession {
        try await RepositorySession.open(containing: repository.main, git: try await TestGit.make())
    }

    func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    /// The worktree at `folder`, as git lists it.
    func worktree(at folder: String, in session: RepositorySession) async throws -> Worktree? {
        try await session.worktrees().first { resolved($0.path) == resolved(folder) }
    }

    @Test func makesAWorkspaceNextToTheOneItStartsFromOnTheNewestImmutableChange() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        #expect(await session.newWorkspaceStart(from: repository.main) == ["main"])

        let folder = try await session.create(NewWorkspace(name: "review"), from: repository.main)

        #expect(resolved(folder) == resolved(repository.root + "/review"))
        #expect(RepositoryLocation.isJJWorkspace(folder))
        #expect(try await worktree(at: folder, in: session) != nil)
        #expect(try await repository.log("parents(review@)", "commit_id") == repository.commits["base"])
    }

    @Test func theStartFollowsJJsSetting() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("config", "set", "--repo", "revsets.workspace-add", "feature")
        let session = try await session(repository)
        #expect(await session.newWorkspaceStart(from: repository.main) == ["feature"])

        _ = try await session.create(NewWorkspace(name: "review"), from: repository.main)

        #expect(try await repository.log("parents(review@)", "commit_id") == repository.commits["parent"])
    }

    @Test func aGitWorktreeMakesItsWorkspaceBesideTheFirstWorkspace() async throws {
        let repository = try await JJRepository.makeForEditing()
        let plain = repository.root + "/elsewhere/plain"
        _ = try await TestGit.make().text(GitCommand(["worktree", "add", "--quiet", "-b", "plain", plain, "main"], in: repository.main))
        let session = try await session(repository)

        let folder = try await session.create(NewWorkspace(name: "review"), from: plain)

        #expect(resolved(folder) == resolved(repository.root + "/review"))
        #expect(RepositoryLocation.isJJWorkspace(folder))
    }

    /// The new workspace's working copy is a change on top of the git
    /// worktree's branch, and the worktree keeps its files (decision 147).
    @Test func aWorkspaceFromAGitWorktreeStartsOnItsBranch() async throws {
        let repository = try await JJRepository.makeForEditing()
        let git = try await TestGit.make()
        let plain = repository.root + "/elsewhere/tm-fix@home"
        _ = try await git.text(GitCommand(["worktree", "add", "--quiet", "-b", "tm/fix@home", plain, "main"], in: repository.main))
        try repository.write("fixed\n", to: "fix.txt", in: plain)
        _ = try await git.text(GitCommand(["add", "fix.txt"], in: plain))
        _ = try await git.text(GitCommand(["-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "--quiet", "-m", "Fix"], in: plain))
        let fixed = try await git.text(GitCommand(["rev-parse", "HEAD"], in: plain))
        try repository.write("not yet\n", to: "wip.txt", in: plain)
        let session = try await session(repository)

        let folder = try await session.create(NewWorkspace(name: "fix", revision: NewWorkspace.revision(naming: "tm/fix@home")), from: plain)

        #expect(resolved(folder) == resolved(repository.root + "/fix"))
        #expect(try await repository.log("parents(fix@)", "commit_id") == fixed)
        #expect(try String(contentsOfFile: folder + "/fix.txt", encoding: .utf8) == "fixed\n")
        #expect(!FileManager.default.fileExists(atPath: folder + "/wip.txt"))
        #expect(FileManager.default.fileExists(atPath: plain + "/wip.txt"))
        #expect(try await git.text(GitCommand(["symbolic-ref", "--short", "HEAD"], in: plain)) == "tm/fix@home")
    }

    @Test func aTakenNameIsRefused() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)

        await #expect(throws: JJError.self) {
            _ = try await session.create(NewWorkspace(name: "agent"), from: repository.main)
        }
    }

    @Test func deletingAWorkspaceKeepsItsChangedFilesInItsChange() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let folder = try await session.create(NewWorkspace(name: "review"), from: repository.main)
        try repository.write("kept\n", to: "kept.txt", in: folder)
        let listed = try #require(try await worktree(at: folder, in: session))

        let choice = try await session.prepareToDelete(worktree: listed.path, limit: 10)
        let deletion = choice.deletion(for: choice.startingScope)
        #expect(deletion.jjWorkspace?.name == "review")
        #expect(choice.branch == nil)
        #expect(deletion.keptFiles == 1)
        #expect(deletion.uncommittedFiles == 0)
        // jj's own folder isn't among the files that go with it.
        #expect(deletion.ignoredCount == 0)
        #expect(!choice.asksFirst)
        #expect(deletion.steps == [.jj(["workspace", "update-stale"]), .jj(["workspace", "remove", "review"])])

        try await session.delete(deletion)

        #expect(!FileManager.default.fileExists(atPath: folder))
        #expect(try await worktree(at: folder, in: session) == nil)
        #expect(!(try await repository.jj("workspace", "list")).contains("review"))
        #expect(!(try await repository.log(#"files("kept.txt")"#, "change_id")).isEmpty)
    }

    @Test func aLockedWorkspaceAsksAndLeavesNoWorktreeBehind() async throws {
        let repository = try await JJRepository.makeForEditing()
        let session = try await session(repository)
        let folder = try await session.create(NewWorkspace(name: "review"), from: repository.main)
        let listed = try #require(try await worktree(at: folder, in: session))
        _ = try await TestGit.make().text(GitCommand(["worktree", "lock", "--reason", "agent", listed.path], in: repository.main))

        let choice = try await session.prepareToDelete(worktree: listed.path, limit: 10)
        let deletion = choice.deletion(for: choice.startingScope)
        #expect(deletion.isLocked)
        #expect(choice.asksFirst)
        #expect(deletion.steps == [
            .jj(["workspace", "update-stale"]),
            .jj(["workspace", "remove", "review"]),
            .git(["worktree", "remove", "--force", "--force", listed.path]),
        ])

        try await session.delete(deletion)

        #expect(!FileManager.default.fileExists(atPath: folder))
        #expect(try await worktree(at: folder, in: session) == nil)
    }

    @Test func aStaleWorkspaceIsUpdatedBeforeItsRemoved() async throws {
        let repository = try await JJRepository.makeForEditing()
        // Rewriting the agent's parent from the first workspace leaves the
        // agent's working copy stale.
        try await repository.jj("describe", "feature", "--message=parent, again")
        let session = try await session(repository)
        let listed = try #require(try await worktree(at: repository.agent, in: session))

        let choice = try await session.prepareToDelete(worktree: listed.path, limit: 10)
        let deletion = choice.deletion(for: choice.startingScope)
        #expect(deletion.jjWorkspace?.updatesFirst == true)
        #expect(deletion.steps == [.jj(["workspace", "update-stale"]), .jj(["workspace", "remove", "agent"])])

        try await session.delete(deletion)

        #expect(!FileManager.default.fileExists(atPath: repository.agent))
        #expect(!(try await repository.log(#"files("h.txt")"#, "change_id")).isEmpty)
    }

    /// Abandoning the agent's working copy from the first workspace gives the
    /// agent a new one on the same parent, so git's `HEAD` there stays as it
    /// was and Roga can't tell it's stale. jj still updates it before
    /// removing it, which keeps even a file it hadn't recorded (decision 152).
    @Test func aWorkspaceLeftStaleOnTheSameParentIsUpdatedBeforeItsRemoved() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("abandon", "agent@")
        try repository.write("not recorded yet\n", to: "late.txt", in: repository.agent)
        let session = try await session(repository)
        // What Roga goes by ahead of time: git's HEAD is still the parent.
        #expect(JJWorkspace.gitHead(inWorktree: repository.agent) == ObjectID(hex: try await repository.log("agent@-", "commit_id")))
        let listed = try #require(try await worktree(at: repository.agent, in: session))

        let choice = try await session.prepareToDelete(worktree: listed.path, limit: 10)
        let deletion = choice.deletion(for: choice.startingScope)
        #expect(deletion.steps == [.jj(["workspace", "update-stale"]), .jj(["workspace", "remove", "agent"])])

        try await session.delete(deletion)

        #expect(!FileManager.default.fileExists(atPath: repository.agent))
        #expect(!(try await repository.log(#"files("h.txt") & files("late.txt")"#, "change_id")).isEmpty)
    }

    @Test func jjsStaleRefusalIsToldApart() {
        let command = ProgramCommand("jj", ["describe", "--message=x"])
        // As jj 0.48 says it.
        let stale = JJError.failed(command, message: """
            Error: The working copy is stale (not updated since operation 7fa5ecc22da5).
            Hint: Run `jj workspace update-stale` to update it.
            See https://docs.jj-vcs.dev/latest/working-copy/#stale-working-copy for more information.
            """)
        #expect(stale.saysWorkingCopyIsStale)
        #expect(!JJError.failed(command, message: "Error: Revision `nope` doesn't exist").saysWorkingCopyIsStale)
        #expect(!JJError.unexpectedOutput(command, "The working copy is stale").saysWorkingCopyIsStale)
    }
}
