import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// Deleting several branches together, and what a remote does with the ones that
/// aren't as this repository last saw them (decision 207).
extension BranchDeletionTests {
    /// Pushes branches from `main` with a commit of their own each, which the clone
    /// then has only as remote branches.
    func pushBranches(_ names: [String], in clone: Clone) async throws {
        for name in names {
            try await makeBranch(name, commits: 1, in: clone.work)
            try await runGit("push", "--quiet", "origin", name, in: clone.work)
            try await runGit("branch", "--quiet", "-D", name, in: clone.work)
        }
    }

    /// Commits to a branch from another clone, which this one doesn't fetch.
    func moveOnRemote(_ name: String, in clone: Clone) async throws -> String {
        let other = clone.folder + "/other-" + name
        try await runGit("clone", "--quiet", "--branch", name, clone.remote, other, in: clone.folder)
        let commit = try await commit("From someone else", in: other)
        try await runGit("push", "--quiet", in: other)
        return commit
    }

    func remoteNames(_ names: [String]) -> [String] { names.map { "refs/remotes/origin/" + $0 } }

    @Test func leavesABranchThatMovedOnTheRemoteSinceTheLastFetch() async throws {
        let clone = try await clone()
        let deletion = try await prepare("refs/remotes/origin/feature", in: clone)
        let moved = try await moveOnRemote("feature", in: clone)

        await #expect(throws: RepositoryError.movedOnRemote(["refs/remotes/origin/feature"])) {
            try await clone.session.delete(deletion, in: clone.work)
        }
        #expect(try await runGit("rev-parse", "refs/heads/feature", in: clone.remote) == moved)
        #expect(try await exists("refs/remotes/origin/feature", in: clone.work))
    }

    /// A fetch between the question and the answer brings the commits in, but
    /// nobody was told about them.
    @Test func leavesABranchThatMovedWhileSomeoneWasAsked() async throws {
        let clone = try await clone()
        let deletion = try await prepare("refs/remotes/origin/feature", in: clone)
        let moved = try await moveOnRemote("feature", in: clone)
        try await runGit("fetch", "--quiet", in: clone.work)

        await #expect(throws: RepositoryError.movedOnRemote(["refs/remotes/origin/feature"])) {
            try await clone.session.delete(deletion, in: clone.work)
        }
        #expect(try await runGit("rev-parse", "refs/heads/feature", in: clone.remote) == moved)
    }

    @Test func deletesARemotesBranchesInOnePush() async throws {
        let clone = try await clone()
        try await pushBranches(["one", "two"], in: clone)
        try await runGit("branch", "here", in: clone.work)
        let deletion = try await prepare(apart: remoteNames(["one", "two"]) + ["refs/heads/here"], in: clone)
        let one = try await runGit("rev-parse", "origin/one", in: clone.work)
        let two = try await runGit("rev-parse", "origin/two", in: clone.work)
        #expect(BranchDeletion.commands(deleting: deletion.branches) == [
            ["branch", "-D", "here"],
            [
                "push", "--delete", "--force-with-lease=refs/heads/one:\(one)", "--force-with-lease=refs/heads/two:\(two)",
                "origin", "refs/heads/one", "refs/heads/two",
            ],
        ])

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error == nil)
        #expect(result.left.isEmpty)
        #expect(result.deleted.map(\.ref) == remoteNames(["one", "two"]) + ["refs/heads/here"])
        #expect(try await runGit("for-each-ref", "--format=%(refname:short)", "refs/heads/", in: clone.remote) == "feature\nmain")
        #expect(try await !exists("refs/remotes/origin/one", in: clone.work))
        #expect(try await !exists("refs/remotes/origin/two", in: clone.work))
    }

    /// git gives up on the whole push over the one that's gone, which happens
    /// whenever a pull request's branch was deleted on the host.
    @Test func aBranchThatsGoneDoesntKeepTheOthersFromGoing() async throws {
        let clone = try await clone()
        try await pushBranches(["gone", "one", "two"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["gone", "one", "two"]), in: clone)
        try await runGit("branch", "-D", "gone", in: clone.remote)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error == nil)
        #expect(result.deleted.count == 3)
        #expect(try await runGit("for-each-ref", "--format=%(refname:short)", "refs/heads/", in: clone.remote) == "feature\nmain")
        for name in remoteNames(["gone", "one", "two"]) { #expect(try await !exists(name, in: clone.work)) }
    }

    @Test func deletesAllButTheOneThatMoved() async throws {
        let clone = try await clone()
        try await pushBranches(["gone", "moved", "one"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["gone", "moved", "one"]), in: clone)
        try await runGit("branch", "-D", "gone", in: clone.remote)
        let moved = try await moveOnRemote("moved", in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error as? RepositoryError == .movedOnRemote(remoteNames(["moved"])))
        #expect(result.deleted.map(\.ref) == remoteNames(["gone", "one"]))
        #expect(result.left.map(\.ref) == remoteNames(["moved"]))
        #expect(try await runGit("rev-parse", "refs/heads/moved", in: clone.remote) == moved)
        #expect(try await !exists("refs/heads/one", in: clone.remote))
    }

    @Test func saysWhatARemoteRefusedAndDeletesTheRest() async throws {
        let clone = try await clone()
        try await pushBranches(["one"], in: clone)
        // The remote's `HEAD` points to main, so it won't delete that.
        let deletion = try await prepare(apart: remoteNames(["main", "one"]), in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("refusing to delete the current branch") == true)
        #expect(result.deleted.map(\.ref) == remoteNames(["one"]))
        #expect(result.left.map(\.ref) == remoteNames(["main"]))
        #expect(try await exists("refs/heads/main", in: clone.remote))
        #expect(try await exists("refs/remotes/origin/main", in: clone.work))
        #expect(try await !exists("refs/heads/one", in: clone.remote))
    }

    @Test func aRefusalHereStopsBeforeTheRemote() async throws {
        let clone = try await clone()
        try await runGit("branch", "here", in: clone.work)
        let deletion = try await prepare(apart: ["refs/heads/here"] + remoteNames(["feature"]), in: clone)
        try await runGit("switch", "--quiet", "here", in: clone.work)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error is GitError)
        #expect(result.deleted.isEmpty)
        #expect(result.left.count == 2)
        #expect(try await exists("refs/heads/feature", in: clone.remote))
    }

    @Test func deletesNothingWhenTheRemoteCantBeReached() async throws {
        let clone = try await clone()
        try await pushBranches(["one"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["feature", "one"]), in: clone)
        try await runGit("remote", "set-url", "origin", clone.folder + "/gone.git", in: clone.work)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error is GitError)
        #expect(result.deleted.isEmpty)
        for name in remoteNames(["feature", "one"]) { #expect(try await exists(name, in: clone.work)) }
    }

    @Test func saysWhoseTheLatestCommitIsWhenAsked() async throws {
        let clone = try await clone()
        try await pushBranches(["yours"], in: clone)
        try await runGit("switch", "--quiet", "--create", "theirs", in: clone.work)
        try await runGit("-c", "user.name=Dana Smith", "-c", "user.email=dana@example.com", "commit", "--quiet", "--allow-empty", "-m", "Theirs", in: clone.work)
        try await runGit("push", "--quiet", "origin", "theirs", in: clone.work)
        try await runGit("switch", "--quiet", "main", in: clone.work)
        // Emails don't differ by case.
        try await runGit("config", "user.email", "T@Example.com", in: clone.work)

        let names = remoteNames(["theirs", "yours"])
        let asked = try await clone.session.prepareToDelete(branches: names, on: nil, namingAuthors: true, limit: 5, in: clone.work)
        #expect(asked.branches.map(\.lastCommit?.author) == ["Dana Smith", "T"])
        #expect(asked.branches.map(\.lastCommit?.isYours) == [false, true])
        #expect(asked.branches.allSatisfy { $0.lastCommit?.date != nil })
        #expect(try await prepare(apart: names, in: clone).branches.allSatisfy { $0.lastCommit == nil })
    }
}
