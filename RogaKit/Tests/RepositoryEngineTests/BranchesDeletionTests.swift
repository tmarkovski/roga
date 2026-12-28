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
    /// nobody was told about them. Once the remote doesn't have the branch any more,
    /// or has it back where it was, the copy here is all that leads to them.
    @Test(arguments: [["fetch"], ["fetch", "delete"], ["fetch", "rewind"]])
    func leavesABranchThatMovedWhileSomeoneWasAsked(steps: [String]) async throws {
        let clone = try await clone()
        let deletion = try await prepare("refs/remotes/origin/feature", in: clone)
        let moved = try await moveOnRemote("feature", in: clone)
        try await runGit("fetch", "--quiet", in: clone.work)
        if steps.contains("delete") { try await runGit("branch", "-D", "feature", in: clone.remote) }
        if steps.contains("rewind") { try await runGit("update-ref", "refs/heads/feature", deletion.tip.hex, in: clone.remote) }
        let before = try await runGit("for-each-ref", in: clone.remote)

        await #expect(throws: RepositoryError.movedOnRemote(["refs/remotes/origin/feature"])) {
            try await clone.session.delete(deletion, in: clone.work)
        }
        #expect(try await runGit("for-each-ref", in: clone.remote) == before)
        #expect(try await runGit("rev-parse", "refs/remotes/origin/feature", in: clone.work) == moved)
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

    /// Runs a script in place of a hook of a repository's.
    func hook(_ name: String, in gitDirectory: String, _ script: String) throws {
        let hook = gitDirectory + "/hooks/" + name
        try FileManager.default.createDirectory(atPath: gitDirectory + "/hooks", withIntermediateDirectories: true)
        try ("#!/bin/sh\n" + script + "\n").write(toFile: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook)
    }

    func branches(on remote: String) async throws -> [String] {
        try await runGit("for-each-ref", "--format=%(refname:short)", "refs/heads/", in: remote).split(separator: "\n").map(String.init)
    }

    /// The host deleted a pull request's branch as it was merged, and Roga's fetches
    /// don't prune. One push is enough, and the copy goes.
    @Test func aBranchThatsGoneDoesntKeepTheOthersFromGoing() async throws {
        let clone = try await clone()
        try await pushBranches(["gone", "one", "two"], in: clone)
        try hook("pre-push", in: clone.work + "/.git", "echo push >> '\(clone.folder)/pushes'")
        let deletion = try await prepare(apart: remoteNames(["gone", "one", "two"]), in: clone)
        try await runGit("branch", "-D", "gone", in: clone.remote)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error == nil)
        #expect(result.deleted.count == 3)
        #expect(try await branches(on: clone.remote) == ["feature", "main"])
        for name in remoteNames(["gone", "one", "two"]) { #expect(try await !exists(name, in: clone.work)) }
        #expect(try String(contentsOfFile: clone.folder + "/pushes", encoding: .utf8) == "push\n")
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
        #expect(result.changedSomething)
        #expect(try await exists("refs/heads/main", in: clone.remote))
        #expect(try await exists("refs/remotes/origin/main", in: clone.work))
        #expect(try await !exists("refs/heads/one", in: clone.remote))
    }

    /// A host can refuse every branch in a push over a protected one.
    @Test(arguments: ["pre-receive", "pre-push"]) func nothingHasChangedWhenAHookRefusesThePush(name: String) async throws {
        let clone = try await clone()
        try await pushBranches(["one"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["feature", "one"]), in: clone)
        try hook(name, in: name == "pre-push" ? clone.work + "/.git" : clone.remote, "echo 'Not on a Friday' >&2; exit 1")

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("Not on a Friday") == true)
        #expect(result.left.map(\.ref) == remoteNames(["feature", "one"]))
        #expect(!result.changedSomething)
        #expect(try await branches(on: clone.remote) == ["feature", "main", "one"])
        for name in remoteNames(["feature", "one"]) { #expect(try await exists(name, in: clone.work)) }
    }

    @Test func aRemoteThatRefusesDoesntStopTheNext() async throws {
        let clone = try await clone()
        try await pushBranches(["one"], in: clone)
        let second = clone.folder + "/second.git"
        try await runGit("clone", "--quiet", "--bare", clone.remote, second, in: clone.folder)
        try await runGit("remote", "add", "second", second, in: clone.work)
        try await runGit("fetch", "--quiet", "second", in: clone.work)
        let deletion = try await prepare(apart: remoteNames(["main", "one"]) + ["refs/remotes/second/one"], in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("refusing to delete the current branch") == true)
        #expect(result.deleted.map(\.ref) == remoteNames(["one"]) + ["refs/remotes/second/one"])
        #expect(try await branches(on: second) == ["feature", "main"])
    }

    /// The remote it fetches from has both branches where they were, but the one it
    /// pushes to has moved on with `two`, and never had `three`.
    @Test func asksTheRepositoryItPushesToWhatsStillThere() async throws {
        let clone = try await clone()
        try await pushBranches(["one", "three", "two"], in: clone)
        let fork = clone.folder + "/fork.git"
        try await runGit("clone", "--quiet", "--bare", clone.remote, fork, in: clone.folder)
        try await runGit("branch", "-D", "three", in: fork)
        try await runGit("update-ref", "refs/heads/two", "refs/heads/main", in: fork)
        try await runGit("remote", "set-url", "--push", "origin", fork, in: clone.work)
        let deletion = try await prepare(apart: remoteNames(["one", "three", "two"]), in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error as? RepositoryError == .movedOnRemote(remoteNames(["two"])))
        #expect(result.deleted.map(\.ref) == remoteNames(["one", "three"]))
        #expect(try await branches(on: fork) == ["feature", "main", "two"])
        #expect(try await branches(on: clone.remote) == ["feature", "main", "one", "three", "two"])
        #expect(try await !exists("refs/remotes/origin/three", in: clone.work))
        #expect(try await exists("refs/remotes/origin/two", in: clone.work))
    }

    /// The first URL deletes the branch and git drops the copy here, but the second
    /// still has the branch.
    @Test func aBranchThatOneOfTwoURLsKeepsIsntDeleted() async throws {
        let clone = try await clone()
        let mirror = clone.folder + "/mirror.git"
        try await runGit("clone", "--quiet", "--bare", clone.remote, mirror, in: clone.folder)
        try hook("update", in: mirror, "echo 'Read only' >&2; exit 1")
        try await runGit("remote", "set-url", "--add", "--push", "origin", clone.remote, in: clone.work)
        try await runGit("remote", "set-url", "--add", "--push", "origin", mirror, in: clone.work)
        let deletion = try await prepare(apart: remoteNames(["feature"]), in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("Read only") == true)
        #expect(result.deleted.isEmpty)
        #expect(result.left.map(\.ref) == remoteNames(["feature"]))
        #expect(result.changedSomething)
        #expect(try await branches(on: clone.remote) == ["main"])
        #expect(try await branches(on: mirror) == ["feature", "main"])
    }

    /// git deletes what it can of the rest, and says which copy is locked.
    @Test func saysWhichCopyCantBeDeleted() async throws {
        let clone = try await clone()
        try await pushBranches(["also-gone", "gone", "one"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["also-gone", "gone", "one"]), in: clone)
        try await runGit("branch", "-D", "also-gone", "gone", in: clone.remote)
        try "".write(toFile: clone.work + "/.git/refs/remotes/origin/gone.lock", atomically: true, encoding: .utf8)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("gone.lock") == true)
        #expect(result.deleted.map(\.ref) == remoteNames(["also-gone", "one"]))
        #expect(result.left.map(\.ref) == remoteNames(["gone"]))
        #expect(try await exists("refs/remotes/origin/gone", in: clone.work))
        #expect(try await !exists("refs/remotes/origin/also-gone", in: clone.work))
    }

    /// Someone's own `git fetch` can bring commits in while the push runs.
    @Test func leavesACopyThatMovesDuringThePush() async throws {
        let clone = try await clone()
        let deletion = try await prepare("refs/remotes/origin/feature", in: clone)
        try await runGit("branch", "-D", "feature", in: clone.remote)
        let moved = try await runGit("rev-parse", "main", in: clone.work)
        try hook("pre-push", in: clone.work + "/.git", "git update-ref refs/remotes/origin/feature " + moved)

        let result = await clone.session.delete([deletion], in: clone.work)
        #expect((result.error as? GitError)?.message.contains("is at \(moved)") == true)
        #expect(result.left.map(\.ref) == remoteNames(["feature"]))
        #expect(!result.changedSomething)
        #expect(try await runGit("rev-parse", "refs/remotes/origin/feature", in: clone.work) == moved)
    }

    @Test func doesntPushTagsAlongWithTheDeletion() async throws {
        let clone = try await clone()
        try await runGit("config", "push.followTags", "true", in: clone.work)
        try await runGit("-c", "user.name=T", "-c", "user.email=t@example.com", "tag", "-a", "-m", "Not pushed", "mine", "main", in: clone.work)
        let deletion = try await prepare("refs/remotes/origin/feature", in: clone)
        let tags = try await runGit("tag", in: clone.remote)
        try await clone.session.delete(deletion, in: clone.work)
        #expect(try await branches(on: clone.remote) == ["main"])
        #expect(try await runGit("tag", in: clone.remote) == tags)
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

    // MARK: Branches merged on their remotes

    /// Pushes branches with a commit by someone each, merges them into `main` and
    /// pushes that, and leaves them only on the remote.
    func mergeOnRemote(_ names: [String], by author: String = "T", email: String = "t@example.com", in clone: Clone) async throws {
        for name in names {
            try await runGit("switch", "--quiet", "--create", name, "main", in: clone.work)
            try await runGit("-c", "user.name=" + author, "-c", "user.email=" + email, "commit", "--quiet", "--allow-empty", "-m", "On " + name, in: clone.work)
            try await runGit("push", "--quiet", "origin", name, in: clone.work)
            try await runGit("switch", "--quiet", "main", in: clone.work)
            try await runGit("-c", "user.name=T", "-c", "user.email=t@example.com", "merge", "--quiet", "--no-ff", "--no-edit", name, in: clone.work)
            try await runGit("branch", "--quiet", "-D", name, in: clone.work)
        }
        try await runGit("push", "--quiet", "origin", "main", in: clone.work)
    }

    func prepare(mergedOnRemotes names: [String], in clone: Clone) async throws -> CommitBranchesDeletion {
        try await clone.session.prepareToDelete(mergedOnRemotes: names, in: clone.work)
    }

    @Test func saysWhoseTheLatestCommitOnAMergedBranchIs() async throws {
        let clone = try await clone()
        try await mergeOnRemote(["yours"], in: clone)
        try await mergeOnRemote(["theirs"], by: "Dana Smith", email: "dana@example.com", in: clone)
        // Emails don't differ by case.
        try await runGit("config", "user.email", "T@Example.com", in: clone.work)

        let asked = try await prepare(mergedOnRemotes: remoteNames(["theirs", "yours"]), in: clone)
        #expect(asked.branches.map(\.ref) == remoteNames(["theirs", "yours"]))
        #expect(asked.branches.map(\.lastCommit?.author) == ["Dana Smith", "T"])
        #expect(asked.branches.map(\.lastCommit?.isYours) == [false, true])
        #expect(asked.branches.map(\.lastCommit?.isOnMain) == [false, false])
        #expect(asked.branches.allSatisfy { $0.lastCommit?.date != nil && $0.lostCount == 0 })
        #expect(asked.lostCount == 0)
        #expect(try await prepare(apart: remoteNames(["yours"]), in: clone).branches.allSatisfy { $0.lastCommit == nil })
    }

    /// `production` and a branch that a colleague has just started have no commits of
    /// their own, so the latest one says nothing about whose they are.
    @Test func saysWhichBranchesPointToACommitOfMains() async throws {
        let clone = try await clone()
        try await mergeOnRemote(["fix"], in: clone)
        try await runGit("push", "--quiet", "origin", "main:refs/heads/production", in: clone.work)
        try await mergeOnRemote(["next"], in: clone)
        try await runGit("push", "--quiet", "origin", "main~1:refs/heads/just-started", in: clone.work)
        try await runGit("config", "user.email", "t@example.com", in: clone.work)

        let names = remoteNames(["fix", "just-started", "next", "production"])
        let asked = try await prepare(mergedOnRemotes: names, in: clone)
        #expect(asked.branches.map(\.ref) == names)
        #expect(asked.branches.map(\.lastCommit?.isYours) == [true, true, true, true])
        #expect(asked.branches.map(\.lastCommit?.isOnMain) == [false, true, false, true])
    }

    /// The card can be showing a list from before a fetch.
    @Test func leavesOutBranchesThatArentMergedThereAnyMore() async throws {
        let clone = try await clone()
        try await mergeOnRemote(["gone", "kept", "moved"], in: clone)
        try await runGit("push", "--quiet", "origin", "main:refs/heads/just-started", "main~1:refs/heads/master", in: clone.work)
        _ = try await moveOnRemote("moved", in: clone)
        try await runGit("branch", "-D", "gone", in: clone.remote)
        try await runGit("fetch", "--quiet", "--prune", in: clone.work)
        let names = remoteNames(["feature", "gone", "just-started", "kept", "main", "master", "moved"])
        let asked = try await prepare(mergedOnRemotes: names, in: clone)
        #expect(asked.branches.map(\.ref) == remoteNames(["kept"]))
        #expect(asked.branches.map(\.place) == [.remote("origin", branch: "kept")])
    }
}
