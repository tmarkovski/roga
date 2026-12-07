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
        #expect(deletion.steps == [.jj(["workspace", "remove", "review"])])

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
        #expect(deletion.jjWorkspace?.isStale == true)
        #expect(deletion.steps == [.jj(["workspace", "update-stale"]), .jj(["workspace", "remove", "agent"])])

        try await session.delete(deletion)

        #expect(!FileManager.default.fileExists(atPath: repository.agent))
        #expect(!(try await repository.log(#"files("h.txt")"#, "change_id")).isEmpty)
    }
}
