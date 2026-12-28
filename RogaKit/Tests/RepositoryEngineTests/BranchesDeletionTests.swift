import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// Deleting several branches together, and what a remote does with the ones that
/// aren't as this repository last saw them (decision 209).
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

        await #expect(throws: RepositoryError.moved(["refs/remotes/origin/feature"], needsFetch: true)) {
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

        await #expect(throws: RepositoryError.moved(["refs/remotes/origin/feature"], needsFetch: false)) {
            try await clone.session.delete(deletion, in: clone.work)
        }
        #expect(try await runGit("for-each-ref", in: clone.remote) == before)
        #expect(try await runGit("rev-parse", "refs/remotes/origin/feature", in: clone.work) == moved)
    }

    @Test func deletesARemotesBranchesInOnePush() async throws {
        let clone = try await clone()
        try await pushBranches(["one", "two"], in: clone)
        try await runGit("branch", "here", in: clone.work)
        try countPushes(in: clone)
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
        #expect(try pushes(in: clone) == 1)
    }

    /// Writes a script that git can run.
    @discardableResult
    func script(_ lines: String, to path: String) throws -> String {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try ("#!/bin/sh\n" + lines + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    /// Runs a script in place of a hook of a repository's.
    func hook(_ name: String, in gitDirectory: String, _ lines: String) throws {
        try script(lines, to: gitDirectory + "/hooks/" + name)
    }

    /// Has the clone keep count of its pushes, for `pushes(in:)`.
    func countPushes(in clone: Clone) throws {
        try hook("pre-push", in: clone.work + "/.git", "echo push >> '\(clone.folder)/pushes'")
    }

    func pushes(in clone: Clone) throws -> Int {
        try String(contentsOfFile: clone.folder + "/pushes", encoding: .utf8).split(separator: "\n").count
    }

    /// Has the remote run a script where git would have it take pushes, or say what
    /// it has.
    func serve(_ service: String, with lines: String, in clone: Clone) async throws {
        try await runGit("config", "remote.origin." + service, try script(lines, to: clone.folder + "/" + service), in: clone.work)
    }

    func branches(on remote: String) async throws -> [String] {
        try await runGit("for-each-ref", "--format=%(refname:short)", "refs/heads/", in: remote).split(separator: "\n").map(String.init)
    }

    /// The host deleted a pull request's branch as it was merged, and Roga's fetches
    /// don't prune. One push is enough, and the copy goes.
    @Test func aBranchThatsGoneDoesntKeepTheOthersFromGoing() async throws {
        let clone = try await clone()
        try await pushBranches(["gone", "one", "two"], in: clone)
        try countPushes(in: clone)
        let deletion = try await prepare(apart: remoteNames(["gone", "one", "two"]), in: clone)
        try await runGit("branch", "-D", "gone", in: clone.remote)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error == nil)
        #expect(result.deleted.count == 3)
        #expect(try await branches(on: clone.remote) == ["feature", "main"])
        for name in remoteNames(["gone", "one", "two"]) { #expect(try await !exists(name, in: clone.work)) }
        #expect(try pushes(in: clone) == 1)
    }

    @Test func deletesAllButTheOneThatMoved() async throws {
        let clone = try await clone()
        try await pushBranches(["gone", "moved", "one"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["gone", "moved", "one"]), in: clone)
        try await runGit("branch", "-D", "gone", in: clone.remote)
        let moved = try await moveOnRemote("moved", in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error as? RepositoryError == .moved(remoteNames(["moved"]), needsFetch: true))
        #expect(result.deleted.map(\.ref) == remoteNames(["gone", "one"]))
        #expect(result.left.map(\.ref) == remoteNames(["moved"]))
        #expect(result.moved.map(\.ref) == remoteNames(["moved"]))
        #expect(result.refused.isEmpty)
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
        #expect(result.changedSomething == true)
        #expect(try await exists("refs/heads/main", in: clone.remote))
        #expect(try await exists("refs/remotes/origin/main", in: clone.work))
        #expect(try await !exists("refs/heads/one", in: clone.remote))
    }

    /// A host can refuse every branch in a push over a protected one, and says so for
    /// each. git says nothing about the branches when a hook here refuses, which looks
    /// the same as a remote that's still busy with them.
    @Test(arguments: [("pre-receive", false), ("pre-push", nil)] as [(String, Bool?)])
    func onlyARemotesRefusalSaysThatNothingChanged(name: String, changedSomething: Bool?) async throws {
        let clone = try await clone()
        try await pushBranches(["one"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["feature", "one"]), in: clone)
        try hook(name, in: name == "pre-push" ? clone.work + "/.git" : clone.remote, "echo 'Not on a Friday' >&2; exit 1")

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("Not on a Friday") == true)
        #expect(result.left.map(\.ref) == remoteNames(["feature", "one"]))
        #expect(result.changedSomething == changedSomething)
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

    /// It fetches from one repository and pushes to another, a fork that has moved on
    /// with `two` and never had `three`. The copies are of what the first one has, and
    /// that still has all of them.
    @Test func keepsTheCopiesOfBranchesThatOnlyTheRepositoryItPushesToLacks() async throws {
        let clone = try await clone()
        try await pushBranches(["one", "three", "two"], in: clone)
        let fork = clone.folder + "/fork.git"
        try await runGit("clone", "--quiet", "--bare", clone.remote, fork, in: clone.folder)
        try await runGit("branch", "-D", "three", in: fork)
        try await runGit("update-ref", "refs/heads/two", "refs/heads/main", in: fork)
        try await runGit("remote", "set-url", "--push", "origin", fork, in: clone.work)
        let deletion = try await prepare(apart: remoteNames(["one", "three", "two"]), in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        // A fetch wouldn't help, so this has git's own words.
        #expect((result.error as? GitError)?.message.contains("stale info") == true)
        #expect(result.deleted.map(\.ref) == remoteNames(["one"]))
        #expect(result.refused.map(\.ref) == remoteNames(["three", "two"]))
        #expect(try await branches(on: fork) == ["feature", "main", "two"])
        #expect(try await branches(on: clone.remote) == ["feature", "main", "one", "three", "two"])
        for name in remoteNames(["three", "two"]) { #expect(try await exists(name, in: clone.work)) }
    }

    /// `receive.hideRefs` keeps a branch out of what a push sees, so git takes it for
    /// one that's gone.
    @Test func aBranchThatPushesCantSeeIsntGone() async throws {
        let clone = try await clone()
        try await pushBranches(["one"], in: clone)
        try await runGit("config", "receive.hideRefs", "refs/heads/one", in: clone.remote)
        let deletion = try await prepare(apart: remoteNames(["one"]), in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error is GitError)
        #expect(result.refused.map(\.ref) == remoteNames(["one"]))
        #expect(result.changedSomething == false)
        #expect(try await exists("refs/remotes/origin/one", in: clone.work))
    }

    /// The remote spells the name with a separate accent, which git on a Mac puts
    /// together, so the push names a branch that isn't there.
    @Test func aBranchWhoseNameIsSpelledAnotherWayIsntGone() async throws {
        let clone = try await clone()
        try await runGit("config", "core.precomposeunicode", "false", in: clone.remote)
        try await runGit("update-ref", "refs/heads/cafe\u{301}", "main~1", in: clone.remote)
        try await runGit("pack-refs", "--all", in: clone.remote)
        try await runGit("fetch", "--quiet", in: clone.work)
        let deletion = try await prepare("refs/remotes/origin/caf\u{E9}", in: clone)

        let result = await clone.session.delete([deletion], in: clone.work)
        #expect(result.error is GitError)
        #expect(result.refused == [deletion])
        #expect(try await branches(on: clone.remote).contains("caf\u{E9}"))
        #expect(try await exists("refs/remotes/origin/caf\u{E9}", in: clone.work))
    }

    /// Does as a push says, and then the connection drops before the remote can say so.
    static let losingTheAnswer = """
        git receive-pack --advertise-refs "$1"
        git receive-pack --stateless-rpc "$1" > /dev/null
        """

    @Test func asksWhatsThereWhenTheRemotesAnswerGetsLost() async throws {
        let clone = try await clone()
        try await pushBranches(["one", "refused"], in: clone)
        try hook("update", in: clone.remote, "case $1 in refs/heads/refused) exit 1;; esac")
        let deletion = try await prepare(apart: remoteNames(["one", "refused"]), in: clone)
        try await serve("receivepack", with: Self.losingTheAnswer, in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("hung up") == true)
        #expect(result.deleted.map(\.ref) == remoteNames(["one"]))
        #expect(result.refused.map(\.ref) == remoteNames(["refused"]))
        #expect(try await branches(on: clone.remote) == ["feature", "main", "refused"])
        #expect(try await !exists("refs/remotes/origin/one", in: clone.work))
    }

    /// Roga's fetches don't prune, so this is how the copy of a branch that's gone from
    /// someone else's repository goes.
    @Test(arguments: ["denied", "no_push"]) func deletesTheCopyOfABranchThatsGoneFromARemoteItCantPushTo(how: String) async throws {
        let clone = try await clone()
        try await pushBranches(["gone"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["feature", "gone"]), in: clone)
        try await runGit("branch", "-D", "gone", in: clone.remote)
        if how == "denied" {
            try await serve("receivepack", with: "echo 'ERROR: Permission to acme/app denied to you.' >&2; exit 1", in: clone)
        } else {
            try await runGit("remote", "set-url", "--push", "origin", how, in: clone.work)
        }

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.error is GitError)
        #expect(result.deleted.map(\.ref) == remoteNames(["gone"]))
        #expect(result.refused.map(\.ref) == remoteNames(["feature"]))
        #expect(try await !exists("refs/remotes/origin/gone", in: clone.work))
        #expect(try await exists("refs/remotes/origin/feature", in: clone.work))
    }

    /// git drops the copies of what the remote deleted, so those don't take asking.
    @Test func knowsWhatWentWhenTheRemoteStopsAnswering() async throws {
        let clone = try await clone()
        try await pushBranches(["one", "refused"], in: clone)
        try hook("update", in: clone.remote, "case $1 in refs/heads/refused) echo 'Protected' >&2; exit 1;; esac")
        let deletion = try await prepare(apart: remoteNames(["one", "refused"]), in: clone)
        try await serve("uploadpack", with: "exit 1", in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("Protected") == true)
        #expect(result.deleted.map(\.ref) == remoteNames(["one"]))
        #expect(result.refused.map(\.ref) == remoteNames(["refused"]))
    }

    /// The remote never answers the push, and then doesn't say what it has either,
    /// which nobody should have to wait for. git exits with status 1 when that happens
    /// over HTTP, as it does after a hook here refuses.
    @Test(arguments: [1, 128]) func doesntWaitForARemoteThatStoppedAnswering(status: Int32) async throws {
        let clone = try await clone()
        let deletion = try await prepare(apart: remoteNames(["feature"]), in: clone)
        if status == 1 {
            try hook("pre-push", in: clone.work + "/.git", "exit 1")
        } else {
            try await serve("receivepack", with: Self.losingTheAnswer, in: clone)
        }
        try await serve("uploadpack", with: "exec sleep 50", in: clone)

        let clock = ContinuousClock()
        let start = clock.now
        let result = await BranchDeletion.run(deletion.branches, in: clone.work, git: try await TestGit.make(), timeToAnswer: .milliseconds(100))
        #expect(clock.now - start < .seconds(40))
        guard case .failed(_, .exited(status), _) = result.error as? GitError else {
            Issue.record("git exited in another way: \(String(describing: result.error))")
            return
        }
        #expect(result.refused.map(\.ref) == remoteNames(["feature"]))
        // It can have gone, but nothing here says so.
        #expect(result.changedSomething == nil)
        #expect(try await exists("refs/remotes/origin/feature", in: clone.work))
    }

    enum PushFailure: CaseIterable { case gone, goneFromOneURL, refusedByRemote, refusedHere, unanswered }

    /// Someone who has just been asked for a password in vain isn't asked again, and
    /// nor is anyone when the remote's answer already says what became of the branch.
    @Test(arguments: PushFailure.allCases) func onlyAsksForAPasswordAgainWhenABranchMayBeGone(why: PushFailure) async throws {
        let clone = try await clone()
        try await pushBranches(["refused"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["feature", "refused"]), in: clone)
        switch why {
        case .gone, .goneFromOneURL:
            try await runGit("branch", "-D", "feature", in: clone.remote)
            try hook("update", in: clone.remote, "exit 1")
            guard why == .goneFromOneURL else { break }
            // The second one doesn't answer.
            for url in [clone.remote, clone.folder + "/missing.git"] {
                try await runGit("remote", "set-url", "--add", "--push", "origin", url, in: clone.work)
            }
        case .refusedByRemote: try hook("pre-receive", in: clone.remote, "exit 1")
        case .refusedHere: try hook("pre-push", in: clone.work + "/.git", "exit 1")
        case .unanswered: try await serve("receivepack", with: "exit 1", in: clone)
        }
        try await serve("uploadpack", with: "echo \"$SSH_ASKPASS_REQUIRE\" > '\(clone.folder)/asks'; exec git-upload-pack \"$1\"", in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect(result.deleted.map(\.ref) == ([.gone, .goneFromOneURL].contains(why) ? remoteNames(["feature"]) : []))
        #expect((try String(contentsOfFile: clone.folder + "/asks", encoding: .utf8) != "never\n") == (why == .gone))
    }

    /// git can print what it says about each branch in color.
    @Test func readsWhatWasRefusedWhateverTheColors() async throws {
        let clone = try await clone()
        try await runGit("config", "color.transport", "always", in: clone.work)
        let deletion = try await prepare(apart: remoteNames(["feature"]), in: clone)
        try hook("pre-receive", in: clone.remote, "exit 1")
        #expect(await clone.session.delete(deletion.branches, in: clone.work).changedSomething == false)
    }

    // MARK: Cancelling what git asks

    enum Cancelled: CaseIterable {
        /// It was the push that asked.
        case thePush
        /// It asked for one key and went through with another.
        case aKeyItDidWithout
        /// The same, but then the remote refused.
        case aKeyBeforeARefusal
        /// It was the question about which branches the remote has.
        case theList
    }

    /// Cancel is the only way to stop a deletion that's running.
    @Test(arguments: Cancelled.allCases) func cancellingWhatGitAsksKeepsTheOtherRemotesBranches(what: Cancelled) async throws {
        let clone = try await clone()
        try await pushBranches(["one"], in: clone)
        let second = clone.folder + "/second.git"
        try await runGit("clone", "--quiet", "--bare", clone.remote, second, in: clone.folder)
        try await runGit("remote", "add", "second", second, in: clone.work)
        try await runGit("fetch", "--quiet", "second", in: clone.work)
        let deletion = try await prepare(apart: remoteNames(["one"]) + ["refs/remotes/second/one"], in: clone)
        let cancelled = clone.folder + "/cancelled"
        switch what {
        case .thePush: try await serve("receivepack", with: "touch '\(cancelled)'; exit 1", in: clone)
        case .aKeyItDidWithout: try hook("pre-receive", in: clone.remote, "touch '\(cancelled)'")
        case .aKeyBeforeARefusal: try hook("pre-receive", in: clone.remote, "touch '\(cancelled)'; echo 'Protected' >&2; exit 1")
        case .theList: try await runGit("branch", "-D", "one", in: clone.remote)
        }
        try await serve("uploadpack", with: "touch '\(clone.folder)/listed' '\(cancelled)'; exit 1", in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work) { FileManager.default.fileExists(atPath: cancelled) }
        #expect(try await branches(on: second) == ["feature", "main", "one"])
        #expect(result.deleted.map(\.ref) == (what == .aKeyItDidWithout ? remoteNames(["one"]) : []))
        #expect(result.cancelled.map(\.ref) == (what == .thePush ? remoteNames(["one"]) : []) + ["refs/remotes/second/one"])
        #expect(result.changedSomething == (what == .aKeyItDidWithout))
        #expect((result.error == nil) == (what == .aKeyItDidWithout))
        #expect(((result.error as? GitError)?.message.contains("Protected") == true) == (what == .aKeyBeforeARefusal))
        // Nobody who cancelled is asked anything else.
        #expect(FileManager.default.fileExists(atPath: clone.folder + "/listed") == (what == .theList))
    }

    /// `push.recurseSubmodules` can be set to push nothing but submodules.
    @Test func deletesFromTheRemoteWhenPushesOnlyTakeSubmodules() async throws {
        let clone = try await clone()
        try await runGit("config", "push.recurseSubmodules", "only", in: clone.work)
        try await clone.session.delete(try await prepare("refs/remotes/origin/feature", in: clone), in: clone.work)
        #expect(try await branches(on: clone.remote) == ["main"])
    }

    /// One has moved here already, and the remote refuses the other. Neither is a sign
    /// that anything has changed.
    @Test func tellsWhatWasRefusedFromWhatMoved() async throws {
        let clone = try await clone()
        try await pushBranches(["fetched", "moved", "refused"], in: clone)
        let deletion = try await prepare(apart: remoteNames(["fetched", "moved", "refused"]), in: clone)
        _ = try await moveOnRemote("fetched", in: clone)
        try await runGit("fetch", "--quiet", in: clone.work)
        var result = await clone.session.delete(deletion.branches.filter { $0.shortName == "origin/fetched" }, in: clone.work)
        #expect(result.error as? RepositoryError == .moved(remoteNames(["fetched"]), needsFetch: false))

        _ = try await moveOnRemote("moved", in: clone)
        try hook("update", in: clone.remote, "case $1 in refs/heads/refused) echo 'Protected' >&2; exit 1;; esac")
        result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("Protected") == true)
        #expect(result.moved.map(\.ref) == remoteNames(["fetched", "moved"]))
        #expect(result.needsFetch)
        #expect(result.refused.map(\.ref) == remoteNames(["refused"]))
        #expect(result.changedSomething == false)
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
        #expect(result.refused.map(\.ref) == remoteNames(["feature"]))
        #expect(result.changedSomething == true)
        #expect(try await branches(on: clone.remote) == ["main"])
        #expect(try await branches(on: mirror) == ["feature", "main"])
    }

    /// One URL refuses, which says nothing about what the other one did.
    @Test func doesntSpeakForAURLThatDidntAnswer() async throws {
        let clone = try await clone()
        try await runGit("remote", "set-url", "--add", "--push", "origin", clone.remote, in: clone.work)
        try await runGit("remote", "set-url", "--add", "--push", "origin", clone.folder + "/gone.git", in: clone.work)
        try hook("update", in: clone.remote, "echo 'Read only' >&2; exit 1")
        let deletion = try await prepare(apart: remoteNames(["feature"]), in: clone)

        let result = await clone.session.delete(deletion.branches, in: clone.work)
        #expect((result.error as? GitError)?.message.contains("Read only") == true)
        #expect(result.refused.map(\.ref) == remoteNames(["feature"]))
        #expect(result.changedSomething == nil)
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
        #expect(result.copiesLeft.map(\.ref) == remoteNames(["gone"]))
        #expect(result.refused.isEmpty)
        #expect(try await exists("refs/remotes/origin/gone", in: clone.work))
        #expect(try await !exists("refs/remotes/origin/also-gone", in: clone.work))
    }

    /// The remote let the branch go, which git doesn't take back when it can't delete
    /// the copy.
    @Test func aBranchWhoseCopyIsLockedIsStillGoneFromTheRemote() async throws {
        let clone = try await clone()
        let deletion = try await prepare("refs/remotes/origin/feature", in: clone)
        try "".write(toFile: clone.work + "/.git/refs/remotes/origin/feature.lock", atomically: true, encoding: .utf8)

        let result = await clone.session.delete([deletion], in: clone.work)
        #expect((result.error as? GitError)?.message.contains("feature.lock") == true)
        #expect(result.copiesLeft == [deletion])
        #expect(result.changedSomething == true)
        #expect(try await branches(on: clone.remote) == ["main"])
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
        #expect(result.copiesLeft.map(\.ref) == remoteNames(["feature"]))
        #expect(result.changedSomething != true)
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
        // As far as anything here can tell, the remote could have deleted them.
        #expect(result.changedSomething == nil)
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
        #expect(asked.branches.map(\.lastCommit?.wasMerged) == [true, true])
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
        #expect(asked.branches.map(\.lastCommit?.wasMerged) == [true, false, true, false])
    }

    /// Someone commits to `main` and then pulls, and the merge that git makes puts
    /// their commit on `main`'s own line, and the ones it had with what was merged.
    @Test func aPullThatMergesDoesntMakeMainsOwnCommitsMerged() async throws {
        let clone = try await clone()
        for name in ["production", "staging"] {
            try await commit("On main", in: clone.work)
            try await runGit("push", "--quiet", "origin", "main", "main:refs/heads/" + name, in: clone.work)
        }
        let other = clone.folder + "/other"
        try await runGit("clone", "--quiet", clone.remote, other, in: clone.folder)
        try await runGit("reset", "--quiet", "--hard", "HEAD~2", in: other)
        try await commit("Before pulling", in: other)
        try await runGit("-c", "user.name=T", "-c", "user.email=t@example.com", "pull", "--quiet", "--no-rebase", "--no-edit", in: other)
        try await runGit("push", "--quiet", in: other)
        try await runGit("pull", "--quiet", "--ff-only", in: clone.work)

        // staging is on the very commit that the pull merged.
        #expect(try await runGit("rev-parse", "origin/main^2", in: clone.work) == runGit("rev-parse", "origin/staging", in: clone.work))
        let asked = try await prepare(mergedOnRemotes: remoteNames(["production", "staging"]), in: clone)
        #expect(asked.branches.map(\.ref) == remoteNames(["production", "staging"]))
        #expect(asked.branches.map(\.lastCommit?.wasMerged) == [false, false])
    }

    /// `first` came in along with `second`, which was made from it and starts with a
    /// merge of its own, and `third` was merged on its own before `fourth`, which was
    /// made from that, was.
    @Test func onlyWhatWasMergedItselfCountsAsMerged() async throws {
        let clone = try await clone()
        func add(_ name: String, from start: String, merging other: String? = nil) async throws {
            try await runGit("switch", "--quiet", "--create", name, start, in: clone.work)
            if let other {
                try await runGit("-c", "user.name=T", "-c", "user.email=t@example.com", "merge", "--quiet", "--no-ff", "--no-edit", other, in: clone.work)
            }
            try await commit("On " + name, in: clone.work)
            try await runGit("push", "--quiet", "origin", name, in: clone.work)
        }
        func merge(_ name: String) async throws {
            try await runGit("switch", "--quiet", "main", in: clone.work)
            try await runGit("-c", "user.name=T", "-c", "user.email=t@example.com", "merge", "--quiet", "--no-ff", "-m", "Merge pull request #1 from acme/" + name, name, in: clone.work)
        }
        try await add("first", from: "main")
        try await add("second", from: "first", merging: "origin/feature")
        try await merge("second")
        try await add("third", from: "main")
        try await add("fourth", from: "third")
        try await merge("third")
        try await merge("fourth")
        try await runGit("push", "--quiet", "origin", "main", in: clone.work)

        let names = remoteNames(["first", "fourth", "second", "third"])
        let asked = try await prepare(mergedOnRemotes: names, in: clone)
        #expect(asked.branches.map(\.ref) == names)
        #expect(asked.branches.map(\.lastCommit?.wasMerged) == [false, true, true, true])
        #expect(asked.branches.map(\.lastCommit?.isOnMain) == [false, false, false, false])
    }

    /// A server that ran the branch has its commits on a `main` of its own, which says
    /// nothing about the one that it was merged into, even while the server has a
    /// merged branch too.
    @Test(arguments: [false, true]) func onlyMainOnTheSameRemoteSaysWhatWasMerged(serverHasOne: Bool) async throws {
        let clone = try await clone()
        try await mergeOnRemote(["fix"], in: clone)
        let server = clone.folder + "/server.git"
        try await runGit("init", "--quiet", "--bare", server, in: clone.folder)
        try await runGit("remote", "add", "server", server, in: clone.work)
        try await runGit("switch", "--quiet", "--detach", "origin/fix", in: clone.work)
        try await commit("Only on the server", in: clone.work)
        try await runGit("push", "--quiet", "server", "HEAD:refs/heads/main", in: clone.work)
        if serverHasOne { try await runGit("push", "--quiet", "server", "HEAD~2:refs/heads/old", in: clone.work) }
        try await runGit("switch", "--quiet", "main", in: clone.work)

        let asked = try await prepare(mergedOnRemotes: remoteNames(["fix"]) + ["refs/remotes/server/old"], in: clone)
        #expect(asked.branches.map(\.ref) == remoteNames(["fix"]) + (serverHasOne ? ["refs/remotes/server/old"] : []))
        #expect(asked.branches.map(\.lastCommit?.isOnMain) == (serverHasOne ? [false, true] : [false]))
        #expect(asked.branches.map(\.lastCommit?.wasMerged) == (serverHasOne ? [true, false] : [true]))
    }

    /// The clock was an hour behind where it was merged.
    @Test func aMergeCanBeOlderThanWhatItMerged() async throws {
        let clone = try await clone()
        try await makeBranch("fix", commits: 1, in: clone.work)
        try await runGit("push", "--quiet", "origin", "fix", in: clone.work)
        var merge = GitCommand(["-c", "user.name=T", "-c", "user.email=t@example.com", "merge", "--quiet", "--no-ff", "--no-edit", "fix"], in: clone.work)
        merge.environment["GIT_COMMITTER_DATE"] = "@\(Int(Date().timeIntervalSince1970) - 3600) +0000"
        _ = try await TestGit.make().run(merge)
        try await runGit("push", "--quiet", "origin", "main", in: clone.work)

        let asked = try await prepare(mergedOnRemotes: remoteNames(["fix"]), in: clone)
        #expect(asked.branches.map(\.lastCommit?.wasMerged) == [true])
    }

    /// Makes a branch off the commit before `main`'s with one of its own, and merges
    /// others into it, with git's words for that or with someone's own.
    func makeBranch(_ name: String, merging others: [(name: String, words: String?)], in clone: Clone) async throws {
        try await runGit("switch", "--quiet", "--create", name, "main~1", in: clone.work)
        try await commit("On " + name, in: clone.work)
        for other in others {
            let words = other.words.map { ["-m", $0] } ?? ["--no-edit"]
            _ = try await TestGit.make().run(GitCommand(["-c", "user.name=T", "-c", "user.email=t@example.com", "merge", "--quiet"] + words + [other.name], in: clone.work))
        }
        try await runGit("switch", "--quiet", "main", in: clone.work)
    }

    /// Someone merged `main` into their branch and then made that the new `main`, so
    /// only what the merge says tells that `main` has been on the commit. Another
    /// merge of the same commit that says something else doesn't change that.
    @Test func aCommitThatMainWasOnWhenItWasMergedIntoABranchIsntMerged() async throws {
        let clone = try await clone()
        try await commit("On main", in: clone.work)
        try await runGit("push", "--quiet", "origin", "main:refs/heads/production", in: clone.work)
        try await makeBranch("other", merging: [("main", "Catch up")], in: clone)
        try await makeBranch("fix", merging: [("main", nil), ("other", nil)], in: clone)
        try await runGit("push", "--quiet", "origin", "fix:refs/heads/main", in: clone.work)
        try await runGit("pull", "--quiet", "--ff-only", in: clone.work)

        let asked = try await prepare(mergedOnRemotes: remoteNames(["production"]), in: clone)
        #expect(asked.branches.map(\.ref) == remoteNames(["production"]))
        #expect(asked.branches.map(\.lastCommit?.isOnMain) == [false])
        #expect(asked.branches.map(\.lastCommit?.wasMerged) == [false])
    }

    /// `main` is still on its own line here, whatever a merge says it brought in.
    @Test func aCommitOnMainsOwnLineIsntMerged() async throws {
        let clone = try await clone()
        try await commit("On main", in: clone.work)
        try await runGit("push", "--quiet", "origin", "main:refs/heads/production", in: clone.work)
        try await makeBranch("fix", merging: [("main", "Catch up")], in: clone)
        try await runGit("-c", "user.name=T", "-c", "user.email=t@example.com", "merge", "--quiet", "--no-ff", "--no-edit", "fix", in: clone.work)
        try await runGit("push", "--quiet", "origin", "main", in: clone.work)

        let asked = try await prepare(mergedOnRemotes: remoteNames(["production"]), in: clone)
        #expect(asked.branches.map(\.lastCommit?.isOnMain) == [true])
        #expect(asked.branches.map(\.lastCommit?.wasMerged) == [false])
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
