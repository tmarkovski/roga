import AppKit
import Foundation
import GitCore
import RepositoryEngine
import SwiftUI
import TestSupport
import Testing
@testable import RogaUI

/// Deleting the merged branches that only remotes have, from the button on the Only
/// on remotes heading (decision 209).
extension BranchModelTests {
    /// Merges branches into `main` on the remote from the clone, each with a commit
    /// by someone, and leaves them only on the remote.
    func mergeOnRemote(_ branches: [(name: String, author: String, email: String)], _ clones: Clones) async throws {
        for branch in branches {
            try await git("switch", "--quiet", "--create", branch.name, "main", in: clones.work)
            try await git(
                "-c", "user.name=" + branch.author, "-c", "user.email=" + branch.email,
                "commit", "--quiet", "--allow-empty", "-m", "On \(branch.name)", in: clones.work
            )
            try await git("push", "--quiet", "origin", branch.name, in: clones.work)
            try await git("switch", "--quiet", "main", in: clones.work)
            try await git("merge", "--quiet", "--no-ff", "--no-edit", branch.name, in: clones.work)
            try await git("branch", "-D", branch.name, in: clones.work)
        }
        try await git("push", "--quiet", "origin", "main", in: clones.work)
    }

    /// Asks about what the button on the heading would, and waits for the dialog.
    func askToDeleteMergedOnRemotes(_ model: RepositoryModel) async throws {
        let details = try await model.session.refDetails(in: model.worktree)
        let merged = RefsModel.deletableMergedOnRemotes(in: details)
        model.branch.askToDelete(mergedOnRemotes: merged.map(\.name), into: "main")
        await model.branch.preparingDeletion?.value
    }

    private var yours: (author: String, email: String) { ("T", "t@example.com") }

    @Test func deletesTheMergedBranchesOnlyTheRemoteHasInOnePush() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email), ("tm/two", yours.author, yours.email)], clones)
        try writeScript("echo push >> '\(clones.folder)/pushes'", to: clones.work + "/.git/hooks/pre-push")
        let model = model(clones, fetches: false)
        await model.appear()

        try await askToDeleteMergedOnRemotes(model)
        let dialog = try choiceDialog(model)
        #expect(dialog.title == "Delete merged branches from origin?")
        #expect(dialog.message?.plain == "Their commits are all in main. The branches will be deleted from origin for everyone.")
        // feature isn't merged, and main is main.
        #expect(dialog.switches.map(\.title.plain) == ["origin/tm/one", "origin/tm/two"])
        #expect(dialog.switches.map(\.isOn) == [true, true])
        #expect(dialog.switches.allSatisfy { $0.detail.plain.hasPrefix("Last commit ") && $0.detail.plain.hasSuffix(" by you") })
        #expect(dialog.cardsAfterSwitches.isEmpty)
        #expect(dialog.terminal.count == 1)
        #expect(dialog.buttons.map(\.kind) == [.secondary, .destructive])
        #expect(dialog.buttons.map(\.title) == ["Cancel", "Delete 2 Branches"])

        model.branch.confirmBranchChoice()
        #expect(model.branch.action == .deletingFromRemote)
        await model.branch.running?.value
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Deleted 2 branches")
        #expect(try await git("for-each-ref", "--format=%(refname:short)", "refs/heads/", in: clones.remote) == "feature\nmain")
        #expect(try String(contentsOfFile: clones.folder + "/pushes", encoding: .utf8) == "push\n")
    }

    /// Yours come first, so that a long list opens on what's going, and the button
    /// says how many are on.
    @Test func aBranchWithSomeoneElsesLastCommitStartsOff() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("dana/fix", "Dana Smith", "dana@example.com"), ("tm/one", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()

        try await askToDeleteMergedOnRemotes(model)
        var dialog = try choiceDialog(model)
        #expect(dialog.message?.plain == "Their commits are all in main. The branches will be deleted from origin for everyone. Branches that may still be in use start switched off.")
        #expect(dialog.switches.map(\.title.plain) == ["origin/tm/one", "origin/dana/fix"])
        #expect(dialog.switches.map(\.isOn) == [true, false])
        #expect(dialog.switches[1].detail.plain.hasSuffix(" by Dana Smith"))
        #expect(dialog.terminal == [.command(try await pushDeleting("tm/one", in: clones.work))])
        #expect(dialog.buttons.last?.title == "Delete 1 Branch")

        try flip(1, model)
        dialog = try choiceDialog(model)
        #expect(dialog.buttons.last?.title == "Delete 2 Branches")
        // What the message says stays true once someone has changed the switches.
        #expect(dialog.message?.plain.hasSuffix("Branches that may still be in use start switched off.") == true)
        try flip(0, model)
        try flip(1, model)
        dialog = try choiceDialog(model)
        #expect(dialog.buttons.last?.title == "Delete")
        #expect(dialog.buttons.last?.isEnabled == false)

        try flip(0, model)
        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.finished == "Deleted")
        #expect(try await exists("refs/heads/dana/fix", in: clones.remote))
        #expect(try await !exists("refs/heads/tm/one", in: clones.remote))
    }

    /// `production` and a branch that a colleague has just started are on commits of
    /// yours, but they have none of their own.
    @Test func aBranchWithNoCommitsOfItsOwnStartsOff() async throws {
        let clones = try await clones()
        try await commit("Mine on main", in: clones.work)
        try await git("push", "--quiet", "origin", "main", "main:refs/heads/dana/just-started", "main:refs/heads/production", in: clones.work)
        try await mergeOnRemote([("tm/one", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()

        try await askToDeleteMergedOnRemotes(model)
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.title.plain) == ["origin/tm/one", "origin/dana/just-started", "origin/production"])
        #expect(dialog.switches.map(\.isOn) == [true, false, false])
        #expect(dialog.switches[0].detail.plain.hasPrefix("Last commit "))
        for item in dialog.switches[1...] {
            #expect(item.detail.plain.hasPrefix("Points to a commit on main from "))
        }
    }

    /// Someone commits to `main` before pulling, and the pull's merge leaves the
    /// commits that were there first off `main`'s own line. They're yours, and the
    /// branches on them still aren't work that you've finished.
    @Test func aBranchOnMainsOwnCommitStaysOffAfterAPullThatMerged() async throws {
        let clones = try await clones()
        for name in ["production", "release/2.2"] {
            try await commit("Mine on main", in: clones.work)
            try await git("push", "--quiet", "origin", "main", "main:refs/heads/" + name, in: clones.work)
        }
        try await commit("Before pulling", in: clones.other)
        try await git("pull", "--quiet", "--no-rebase", "--no-edit", in: clones.other)
        try await git("push", "--quiet", in: clones.other)
        try await git("pull", "--quiet", "--ff-only", in: clones.work)
        try await mergeOnRemote([("tm/one", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()

        try await askToDeleteMergedOnRemotes(model)
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.title.plain) == ["origin/tm/one", "origin/production", "origin/release/2.2"])
        #expect(dialog.switches.map(\.isOn) == [true, false, false])
        #expect(dialog.switches.allSatisfy { $0.detail.plain.hasPrefix("Last commit ") && $0.detail.plain.hasSuffix(" by you") })
        #expect(dialog.message?.plain.hasSuffix("Branches that may still be in use start switched off.") == true)
    }

    /// Pushing `main` to the remote that has the branch is what puts the commits there
    /// for good, whichever other one it has been pushed to.
    @Test(arguments: [false, true]) func aBranchMergedOnlyHereIsntOffered(isDeployed: Bool) async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email)], clones)
        try await git("switch", "--quiet", "--create", "tm/two", "main", in: clones.work)
        try await commit("Only on tm/two", in: clones.work)
        try await git("push", "--quiet", "origin", "tm/two", in: clones.work)
        try await git("switch", "--quiet", "main", in: clones.work)
        try await git("merge", "--quiet", "--no-ff", "--no-edit", "tm/two", in: clones.work)
        try await git("branch", "-D", "tm/two", in: clones.work)
        if isDeployed {
            try await git("init", "--quiet", "--bare", "-b", "main", clones.folder + "/server.git", in: clones.folder)
            try await git("remote", "add", "server", clones.folder + "/server.git", in: clones.work)
            try await git("push", "--quiet", "server", "main", in: clones.work)
        }
        let model = model(clones, fetches: false)
        await model.appear()

        try await askToDeleteMergedOnRemotes(model)
        #expect(try choiceDialog(model).switches.map(\.title.plain) == ["origin/tm/one"])
    }

    /// The remote's main branch is `develop`, and a release has fast-forwarded `main`.
    @Test func noMainBranchIsOffered() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email)], clones)
        try await git("switch", "--quiet", "--create", "develop", "main", in: clones.work)
        try await commit("Next", in: clones.work)
        try await git("push", "--quiet", "--set-upstream", "origin", "develop", in: clones.work)
        try await git("remote", "set-head", "origin", "develop", in: clones.work)
        try await git("branch", "-D", "main", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        try await askToDeleteMergedOnRemotes(model)
        #expect(try choiceDialog(model).switches.map(\.title.plain) == ["origin/tm/one"])
    }

    /// The card can be showing a list from before a fetch, so the dialog looks again.
    @Test func aBranchThatMovedSinceTheCardListedItIsLeftOut() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email), ("tm/two", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await moveOnRemote("tm/one", clones)
        try await git("fetch", "--quiet", in: clones.work)

        model.branch.askToDelete(mergedOnRemotes: ["refs/remotes/origin/tm/one", "refs/remotes/origin/tm/two"], into: "main")
        await model.branch.preparingDeletion?.value
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.title.plain) == ["origin/tm/two"])
        #expect(dialog.message?.plain == "Their commits are all in main. The branches will be deleted from origin for everyone.")
        model.branch.branchChoice = nil

        model.branch.askToDelete(mergedOnRemotes: ["refs/remotes/origin/tm/one"], into: "main")
        await model.branch.preparingDeletion?.value
        #expect(model.branch.branchChoice == nil)
        #expect(model.branch.failure?.title == "Nothing to delete")
        #expect(model.branch.failure?.message == "The merged branches have changed since they were listed.")
    }

    /// The card keeps the list while it's open, and reads it again after a deletion.
    @Test func theButtonCountsWhatsLeft() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email), ("tm/two", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.refs.load()
        #expect(model.refs.deletableMergedOnRemotes.map(\.name) == ["refs/remotes/origin/tm/one", "refs/remotes/origin/tm/two"])
        try await git("push", "--quiet", "--delete", "origin", "tm/one", in: clones.work)
        await model.refs.load()
        #expect(model.refs.deletableMergedOnRemotes.map(\.name) == ["refs/remotes/origin/tm/two"])
    }

    /// Commits to a branch from the other clone and pushes it.
    @discardableResult
    func moveOnRemote(_ name: String, _ clones: Clones) async throws -> String {
        try await git("fetch", "--quiet", in: clones.other)
        try await git("switch", "--quiet", name, in: clones.other)
        let moved = try await commit("More", in: clones.other)
        try await git("push", "--quiet", in: clones.other)
        return moved
    }

    @Test func saysWhichBranchesMovedOnTheRemote() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email), ("tm/two", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        let moved = try await moveOnRemote("tm/one", clones)

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        let failure = try #require(model.branch.failure)
        #expect(failure.title == "Can't delete origin/tm/one")
        #expect(failure.summary?.plain == "Deleted origin/tm/two. Could not delete origin/tm/one.")
        #expect(failure.message == "origin/tm/one has changed on the remote. Fetch, then try again.")
        #expect(failure.command == nil)
        #expect(try await git("rev-parse", "refs/heads/tm/one", in: clones.remote) == moved)
        #expect(try await !exists("refs/heads/tm/two", in: clones.remote))
    }

    /// The commits are here already, so there's nothing to fetch.
    @Test func saysWhichBranchesMovedSinceTheDialogOpened() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email), ("tm/two", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        for name in ["tm/one", "tm/two"] { try await moveOnRemote(name, clones) }
        try await git("fetch", "--quiet", in: clones.work)

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.failure?.title == "Can't delete 2 branches")
        #expect(model.branch.failure?.message == "2 branches have changed since they were listed. Try again.")
        #expect(model.branch.failure?.summary == nil)
    }

    /// One push can come out four ways.
    @Test func saysWhatBecameOfEachBranch() async throws {
        let clones = try await clones()
        try await mergeOnRemote(["tm/goes", "tm/locked", "tm/moved", "tm/refused"].map { ($0, yours.author, yours.email) }, clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        try await moveOnRemote("tm/moved", clones)
        try "".write(toFile: clones.work + "/.git/refs/remotes/origin/tm/locked.lock", atomically: true, encoding: .utf8)
        try writeScript("case $1 in */tm/refused) echo 'tm/refused is protected' >&2; exit 1;; esac", to: clones.remote + "/hooks/update")

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        let failure = try #require(model.branch.failure)
        #expect(failure.title == "Can't delete 3 branches")
        #expect(failure.summary?.plain == """
            Deleted origin/tm/goes. Could not delete origin/tm/refused. \
            origin/tm/locked is gone from the remote, but its local remote-tracking branch could not be deleted. \
            origin/tm/moved has changed on the remote. Fetch, then try again. See the Git output below.
            """)
        #expect(failure.message.contains("tm/refused is protected"))
        #expect(!failure.changedNothing)
        #expect(try await git("for-each-ref", "--format=%(refname:short)", "refs/heads/tm/", in: clones.remote) == "tm/moved\ntm/refused")
    }

    /// Nothing went in either of these, and git's words alone wouldn't say why.
    @Test func saysWhyBranchesAreLeftWhenNoneWentNow() async throws {
        let clones = try await clones()
        try await mergeOnRemote(["tm/locked", "tm/moved", "tm/refused"].map { ($0, yours.author, yours.email) }, clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        for name in ["tm/moved", "tm/refused"] { model.branch.branchChoice?.picked.remove("refs/remotes/origin/" + name) }
        try await git("branch", "-D", "tm/locked", in: clones.remote)
        try "".write(toFile: clones.work + "/.git/refs/remotes/origin/tm/locked.lock", atomically: true, encoding: .utf8)
        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.failure?.title == "Can't delete origin/tm/locked")
        #expect(model.branch.failure?.summary?.plain == """
            origin/tm/locked is gone from the remote, but its local remote-tracking branch could not be deleted. \
            See the Git output below.
            """)
        model.branch.failure = nil

        try await askToDeleteMergedOnRemotes(model)
        model.branch.branchChoice?.picked.remove("refs/remotes/origin/tm/locked")
        try await moveOnRemote("tm/moved", clones)
        try writeScript("echo 'Protected' >&2; exit 1", to: clones.remote + "/hooks/update")
        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.failure?.title == "Can't delete 2 branches")
        #expect(model.branch.failure?.summary?.plain == """
            Could not delete origin/tm/refused. origin/tm/moved has changed on the remote. Fetch, then try again. \
            See the Git output below.
            """)
    }

    /// A remote that can't be reached may have done as the push said before it went.
    @Test func doesntSayThatNothingChangedWhenItCantTell() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        try await git("remote", "set-url", "origin", clones.folder + "/gone.git", in: clones.work)

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.failure?.title == "Can't delete origin/tm/one")
        #expect(model.branch.failure?.summary == nil)
        #expect(model.branch.failure?.changedNothing == false)
    }

    /// The dialog isn't about whichever branch comes first when none could go.
    @Test func aTitleCountsTheBranchesThatAreLeft() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email), ("tm/two", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        try writeScript("echo 'tm/two is protected' >&2; exit 1", to: clones.remote + "/hooks/pre-receive")

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        let failure = try #require(model.branch.failure)
        #expect(failure.title == "Can't delete 2 branches")
        #expect(failure.message.contains("tm/two is protected"))
        #expect(failure.command?.first == "push")
        #expect(failure.changedNothing)
        #expect(failure.summary == nil)
    }

    /// The names would be a wall of text once there are more than a few.
    @Test func countsTheBranchesOnceThereAreTooManyToName() async throws {
        let clones = try await clones()
        let names = (1...DialogContent.listLimit + 2).map { "tm/\($0)" }
        try await mergeOnRemote(names.map { ($0, yours.author, yours.email) }, clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        try await moveOnRemote("tm/3", clones)

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.failure?.summary?.plain == "Deleted 6 branches. Could not delete origin/tm/3.")
    }

    /// Roga's own fetch would hold the remote's refs while the push deletes them.
    @Test func deletingStopsAQuietFetchRatherThanWaitingForIt() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        // Without `exec`, the shell can be starting `sleep` as git is stopped, and
        // that one then keeps git's output open.
        let script = clones.folder + "/slow-upload-pack"
        try writeScript("touch '\(clones.folder)/started'\nexec sleep 30", to: script)
        try await git("config", "remote.origin.uploadpack", script, in: clones.work)
        let session = clones.session
        let fetch = Task { await session.fetchQuietly(from: "origin") }
        try await waitForFile(clones.folder + "/started")

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.failure == nil)
        #expect(try await !exists("refs/heads/tm/one", in: clones.remote))
        // One that ran to its end would say that the remote never answered.
        #expect(await fetch.value.failure == nil)
    }

    enum CameOfTheFirst: CaseIterable {
        /// It asked, and its push stopped when someone cancelled.
        case stopped
        /// It asked, and its push went ahead anyway, as with another SSH key.
        case wentAhead
        /// It deleted its branch, and then the second one asked.
        case deleted
        /// It refused to, and then the second one asked.
        case refused
    }

    /// Someone who cancels git's question knows why the branches it was about are
    /// left, but not what came of the ones before them. Nothing goes after that.
    @Test(arguments: CameOfTheFirst.allCases) func cancellingGitsQuestionStopsTheRestAndSaysWhatCameBefore(first: CameOfTheFirst) async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email)], clones)
        let second = clones.folder + "/second.git"
        try await git("clone", "--quiet", "--bare", clones.remote, second, in: clones.folder)
        try await git("remote", "add", "second", second, in: clones.work)
        try await git("fetch", "--quiet", "second", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        #expect(try choiceDialog(model).title == "Delete merged branches from remotes?")
        #expect(try choiceDialog(model).message?.plain == "Their commits are all in main. The branches will be deleted from their remotes for everyone.")
        #expect(try choiceDialog(model).switches.map(\.title.plain) == ["origin/tm/one", "second/tm/one"])
        // It stands for the question, which stays until someone cancels.
        let asking = first == .stopped || first == .wentAhead ? "origin" : "second"
        try writeScript(
            """
            [ "$1" = \(asking) ] || exit 0
            touch '\(clones.folder)/asking'
            while [ ! -e '\(clones.folder)/cancelled' ]; do sleep 0.05; done
            exit \(first == .wentAhead ? 0 : 1)
            """,
            to: clones.work + "/.git/hooks/pre-push"
        )
        if first == .refused { try writeScript("echo 'Protected' >&2; exit 1", to: clones.remote + "/hooks/pre-receive") }

        model.branch.confirmBranchChoice()
        try await waitForFile(clones.folder + "/asking")
        model.branch.promptWasCancelled = true
        try "".write(toFile: clones.folder + "/cancelled", atomically: true, encoding: .utf8)
        await model.branch.running?.value
        #expect(try await exists("refs/heads/tm/one", in: clones.remote) == (first == .stopped || first == .refused))
        #expect(try await exists("refs/heads/tm/one", in: second))
        #expect(model.branch.finished == (first == .wentAhead ? "Deleted 1 branch" : nil))
        let failure = model.branch.failure
        switch first {
        case .stopped, .wentAhead:
            #expect(failure == nil)
        case .deleted:
            #expect(failure?.title == "Can't delete second/tm/one")
            #expect(failure?.summary?.plain == "Deleted origin/tm/one. Could not delete second/tm/one. See the Git output below.")
        case .refused:
            #expect(failure?.title == "Can't delete 2 branches")
            #expect(failure?.summary == nil)
            #expect(failure?.changedNothing == true)
            #expect(failure?.message.contains("Protected") == true)
        }
    }

    private func writeScript(_ lines: String, to path: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try ("#!/bin/sh\n" + lines + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    }

    private func waitForFile(_ path: String) async throws {
        while !FileManager.default.fileExists(atPath: path) { try await Task.sleep(for: .milliseconds(10)) }
    }

    /// One push for several branches is one long command, which a sheet that can't
    /// change size needs room for from the start.
    @MainActor
    @Test func keepsItsHeightWhileBranchesOfOnePushFlip() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email), ("tm/two", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        func height() throws -> CGFloat {
            NSHostingView(rootView: DialogSheet(content: try choiceDialog(model))).fittingSize.height
        }
        let opening = try height()
        #expect(opening > 0)
        for index in [0, 1, 0, 1] {
            try flip(index, model)
            #expect(try height() == opening)
        }
    }
}
