import AppKit
import Foundation
import GitCore
import RepositoryEngine
import SwiftUI
import TestSupport
import Testing
@testable import RogaUI

/// Deleting the merged branches that only remotes have, from the button on the Only
/// on remotes heading (decision 207).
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

        model.branch.confirmBranchChoice()
        #expect(model.branch.action == .deletingFromRemote)
        await model.branch.running?.value
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Deleted 2 branches")
        #expect(try await git("for-each-ref", "--format=%(refname:short)", "refs/heads/", in: clones.remote) == "feature\nmain")
    }

    @Test func aBranchWithSomeoneElsesLastCommitStartsOff() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("develop", "Dana Smith", "dana@example.com"), ("tm/one", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()

        try await askToDeleteMergedOnRemotes(model)
        let dialog = try choiceDialog(model)
        #expect(dialog.message?.plain == "Their commits are all in main. The branches will be deleted from origin for everyone. Branches whose last commit isn't yours start switched off.")
        #expect(dialog.switches.map(\.title.plain) == ["origin/develop", "origin/tm/one"])
        #expect(dialog.switches.map(\.isOn) == [false, true])
        #expect(dialog.switches[0].detail.plain.hasSuffix(" by Dana Smith"))
        #expect(dialog.terminal == [.command(try await pushDeleting("tm/one", in: clones.work))])

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.finished == "Deleted")
        #expect(try await exists("refs/heads/develop", in: clones.remote))
        #expect(try await !exists("refs/heads/tm/one", in: clones.remote))
    }

    /// The card can be showing a list from before a fetch, so the dialog looks again.
    @Test func aBranchThatMovedSinceTheCardListedItStartsOff() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await git("fetch", "--quiet", in: clones.other)
        try await git("switch", "--quiet", "tm/one", in: clones.other)
        try await commit("More", in: clones.other)
        try await git("push", "--quiet", in: clones.other)
        try await git("fetch", "--quiet", in: clones.work)

        model.branch.askToDelete(mergedOnRemotes: ["refs/remotes/origin/tm/one"], into: "main")
        await model.branch.preparingDeletion?.value
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.isOn) == [false])
        #expect(dialog.switches[0].detail.plain.hasPrefix("1 commit isn't on any other branch or tag. Last commit "))
        #expect(dialog.message?.plain == "The branches will be deleted from origin for everyone.")
    }

    @Test func saysWhichBranchesMovedOnTheRemote() async throws {
        let clones = try await clones()
        try await mergeOnRemote([("tm/one", yours.author, yours.email), ("tm/two", yours.author, yours.email)], clones)
        let model = model(clones, fetches: false)
        await model.appear()
        try await askToDeleteMergedOnRemotes(model)
        try await git("fetch", "--quiet", in: clones.other)
        try await git("switch", "--quiet", "tm/one", in: clones.other)
        let moved = try await commit("More", in: clones.other)
        try await git("push", "--quiet", in: clones.other)

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        let failure = try #require(model.branch.failure)
        #expect(failure.title == "Can't delete origin/tm/one")
        #expect(failure.summary?.plain == "Deleted origin/tm/two. Could not delete origin/tm/one.")
        #expect(failure.message == "origin/tm/one has changed on the remote since the last fetch. Fetch, then try again.")
        #expect(failure.command == nil)
        #expect(try await git("rev-parse", "refs/heads/tm/one", in: clones.remote) == moved)
        #expect(try await !exists("refs/heads/tm/two", in: clones.remote))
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
