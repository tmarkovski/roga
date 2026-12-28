import AppKit
import CommitGraph
import Foundation
import GitCore
import GitRunner
import HistoryUI
import MenuUI
import RepositoryEngine
import SwiftUI
import TestSupport
import Testing
@testable import RogaUI

/// The branch in the title row, between clones of a bare copy of the `basic`
/// repository. `other` stands for someone else pushing to the remote.
@Suite(.timeLimit(.minutes(1)))
struct BranchModelTests {
    struct Clones {
        var folder: String
        var remote: String
        var work: String
        var other: String
        var session: RepositorySession
    }

    @discardableResult
    func git(_ arguments: String..., in folder: String) async throws -> String {
        try await TestGit.make().text(GitCommand(arguments, in: folder))
    }

    func clones() async throws -> Clones {
        let fixture = try await Fixture.repository("basic")
        let folder = FileManager.default.temporaryDirectory.appending(path: "roga-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = try #require(realpath(folder.path(percentEncoded: false), nil))
        defer { free(path) }
        let root = String(cString: path)
        TemporaryFolders.forThisTest.add(root)
        try await git("clone", "--quiet", "--bare", "--no-local", fixture, root + "/remote.git", in: fixture)
        try await git("clone", "--quiet", root + "/remote.git", root + "/work", in: root)
        try await git("clone", "--quiet", root + "/remote.git", root + "/other", in: root)
        for clone in ["work", "other"] {
            try await git("config", "user.name", "T", in: root + "/" + clone)
            try await git("config", "user.email", "t@example.com", in: root + "/" + clone)
        }
        let session = try await RepositorySession.open(containing: root + "/work", git: try await TestGit.make())
        return Clones(folder: root, remote: root + "/remote.git", work: root + "/work", other: root + "/other", session: session)
    }

    func model(_ clones: Clones, fetches: Bool = true) -> RepositoryModel {
        let model = RepositoryModel(session: clones.session, worktree: clones.work, fetchesByItself: { fetches })
        // Most tests have no reason to wait for the house, and on a slow run
        // what happened mustn't go from the title row before they look.
        model.branch.timeToPlayHouse = { _ in .zero }
        model.branch.timeToShowFinished = { _ in .seconds(600) }
        return model
    }

    @discardableResult
    func commit(_ message: String, in folder: String, file: String? = nil, text: String = "") async throws -> String {
        if let file { try text.write(toFile: folder + "/" + file, atomically: true, encoding: .utf8) }
        try await git("add", "--all", in: folder)
        try await git("commit", "--quiet", "--allow-empty", "-m", message, in: folder)
        return try await git("rev-parse", "HEAD", in: folder)
    }

    func pushFromOther(_ clones: Clones, file: String? = nil, text: String = "") async throws {
        try await commit("From someone else", in: clones.other, file: file, text: text)
        try await git("push", "--quiet", in: clones.other)
    }

    // MARK: Fetching by itself

    @Test func fetchingByItselfBringsInACountAndTheCommits() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        await model.check?.value
        #expect(model.branch.status?.behind == 1)
        #expect(model.branch.fetchRecord.lastFetched != nil)
        // A remote branch moved, so history loads again to show its commit.
        await model.load()
        #expect(model.history?.refs.refs.contains { $0.name == "refs/remotes/origin/main" } == true)
        #expect(model.rowCount == model.history?.rows.count)
    }

    @Test func doesntFetchWhenItsTurnedOff() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(model.branch.quietFetch == nil)
        model.becameActive()
        #expect(model.branch.quietFetch == nil)
        await model.check?.value
        #expect(model.branch.status?.behind == 0)
    }

    @Test func doesntFetchWithoutARemote() async throws {
        let clones = try await clones()
        try await git("remote", "remove", "origin", in: clones.work)
        let model = model(clones)
        await model.appear()
        #expect(model.branch.status?.remote == nil)
        #expect(model.branch.quietFetch == nil)
    }

    @Test func aFailedFetchInterruptsNobody() async throws {
        let clones = try await clones()
        try await git("remote", "set-url", "origin", clones.folder + "/gone.git", in: clones.work)
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        #expect(model.branch.failure == nil)
        #expect(model.branch.fetchRecord.failure != nil)
        #expect(model.branch.summary().hasPrefix("couldn't reach origin"))
    }

    // MARK: The Fetch button

    @Test func fetchingByItselfShowsOnTheFetchButton() async throws {
        nonisolated final class Changes: @unchecked Sendable { var count = 0 }
        let clones = try await clones()
        let model = model(clones)
        let turned = Changes()
        withObservationTracking {
            _ = model.branch.isFetching
        } onChange: {
            turned.count += 1
        }
        await model.appear()
        #expect(model.branch.quietFetch != nil)
        await model.branch.quietFetch?.value
        #expect(turned.count == 1)
        #expect(!model.branch.isFetching)
    }

    /// Within a minute of the last fetch, the session doesn't fetch again, so
    /// the button mustn't play a drop as if it had (decision 20).
    @Test func becomingActiveSoonAfterAFetchLeavesTheFetchButtonStill() async throws {
        nonisolated final class Changes: @unchecked Sendable { var count = 0 }
        let clones = try await clones()
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        let fetched = model.branch.fetchRecord
        let turned = Changes()
        withObservationTracking {
            _ = model.branch.isFetching
        } onChange: {
            turned.count += 1
        }
        model.becameActive()
        await model.branch.quietFetch?.value
        #expect(turned.count == 0)
        #expect(model.branch.quietFetch == nil)
        #expect(model.branch.fetchRecord == fetched)
    }

    /// The house drops through the button while it runs, and the counts say
    /// what it found, so nothing takes their place (decisions 45 and 57).
    @Test func aFetchSomeoneAsksForSaysNothingInTheRow() async throws {
        let clones = try await clones()
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        try await pushFromOther(clones)

        model.branch.fetch()
        #expect(model.branch.action == .fetching)
        #expect(model.branch.isFetching)
        await model.branch.running?.value
        #expect(!model.branch.isFetching)
        #expect(model.branch.finished == nil)
        await model.check?.value
        #expect(model.branch.status?.behind == 1)
    }

    @Test func theFetchButtonSaysWhereWhenAndHow() async throws {
        let clones = try await clones()
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        let fetched = try #require(model.branch.fetchRecord.lastFetched)
        #expect(model.branch.fetchHelp(now: fetched.addingTimeInterval(4 * 60)) == """
            Fetch from origin
            Last fetched 4 min ago
            git fetch origin
            """)
    }

    @Test func theFetchButtonSaysWhenItCouldntReachTheRemote() async throws {
        let clones = try await clones()
        try await git("remote", "set-url", "origin", clones.folder + "/gone.git", in: clones.work)
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        #expect(model.branch.fetchHelp().hasPrefix("Fetch from origin\nCouldn't reach origin"))
        #expect(model.branch.fetchHelp().hasSuffix("\ngit fetch origin"))
    }

    @Test func theFetchButtonSaysWhenThereIsNoRemote() async throws {
        let clones = try await clones()
        try await git("remote", "remove", "origin", in: clones.work)
        let model = model(clones)
        await model.appear()
        #expect(model.branch.fetchHelp() == "No remote to fetch from")
    }

    // MARK: Pulling

    @Test func pullsAndSaysSo() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        await model.check?.value

        model.branch.pull()
        #expect(model.branch.action == .pulling)
        await model.branch.running?.value
        #expect(model.branch.action == nil)
        #expect(model.branch.finished == "Pulled")
        await model.check?.value
        #expect(model.branch.status?.behind == 0)
    }

    @Test func nothingElseRunsUntilItFinishes() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        await model.check?.value

        model.branch.pull()
        let running = model.branch.running
        model.branch.fetch()
        #expect(model.branch.action == .pulling)
        #expect(model.branch.running == running)
        await running?.value
    }

    @Test func refusesToPullWhileCheckingOut() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        await model.check?.value
        model.branch.isCheckingOut = { true }
        model.branch.pull()
        #expect(model.branch.action == nil)
    }

    @Test func offersToUndoAPullThatHitAConflict() async throws {
        let clones = try await clones()
        try await pushFromOther(clones, file: "conflict.txt", text: "theirs\n")
        let mine = try await commit("Mine", in: clones.work, file: "conflict.txt", text: "mine\n")
        let model = model(clones)
        await model.appear()

        model.branch.pull(.merge)
        await model.branch.running?.value
        #expect(model.branch.failure == nil)
        #expect(model.branch.conflict == BranchModel.Conflict(work: .merge, files: ["conflict.txt"], ran: ["pull", "--no-rebase", "--ff"]))

        model.branch.undoConflict()
        await model.branch.running?.value
        #expect(model.branch.conflict == nil)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == mine)
        #expect(try await clones.session.stoppedWork(in: clones.work) == nil)
    }

    // MARK: Choosing how to pull

    /// Clones where `main` and `origin/main` have moved apart, as Roga knows it.
    private func divergedModel(_ clones: Clones) async throws -> RepositoryModel {
        try await pushFromOther(clones, file: "theirs.txt", text: "theirs\n")
        try await commit("Mine", in: clones.work, file: "mine.txt", text: "mine\n")
        try await git("fetch", "--quiet", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(model.branch.status?.hasDiverged == true)
        return model
    }

    func dialogContent(_ model: RepositoryModel) throws -> DialogContent {
        guard case .message(let content) = try #require(model.dialog) else {
            Issue.record("Expected a dialog with a message")
            throw CancellationError()
        }
        return content
    }

    @Test func asksHowToPullWhenTheConfigDoesntSay() async throws {
        let clones = try await clones()
        let model = try await divergedModel(clones)
        model.branch.pull()
        #expect(model.branch.action == nil)
        #expect(model.branch.pullChoice == PullChoice(branch: "main", upstream: "origin/main", behind: 1, ahead: 1))
        #expect(model.dialog?.id == "pull")

        model.dialog?.dismiss()
        #expect(model.branch.pullChoice == nil)
        #expect(model.dialog == nil)
        #expect(model.branch.status?.hasDiverged == true)
    }

    @Test func doesntAskWhenTheConfigSays() async throws {
        let clones = try await clones()
        try await git("config", "pull.rebase", "true", in: clones.work)
        let model = try await divergedModel(clones)
        model.branch.pull()
        #expect(model.branch.pullChoice == nil)
        await model.branch.running?.value
        #expect(model.branch.finished == "Pulled")
    }

    @Test func theCommandAndTheButtonFollowWhatsPicked() async throws {
        let clones = try await clones()
        let model = try await divergedModel(clones)
        var choice = PullChoice(branch: "main", upstream: "origin/main", behind: 3, ahead: 1)

        let rebase = model.branch.dialog(for: choice)
        #expect(rebase.title == "Pull 3 commits into main")
        // The empty line is room for the one that remembering adds.
        #expect(rebase.terminal == [.command(["pull", "--rebase"]), .blank])
        #expect(CommandBlock.copied(rebase.terminal) == "git pull --rebase")
        #expect(rebase.buttons.last?.title == "Rebase")
        #expect(rebase.buttons.last?.kind == .primary)

        choice.pick = .merge
        choice.remembers = true
        let merge = model.branch.dialog(for: choice)
        #expect(merge.terminal == [.command(["config", "pull.rebase", "false"]), .command(["pull", "--no-rebase", "--ff"])])
        #expect(merge.buttons.last?.title == "Merge")
    }

    /// A keyboard shortcut can hold on to a button's older action, so the action
    /// has to read what's picked when it runs, rather than when it was made.
    @Test func aButtonMadeBeforeTheToggleChangedStillRemembers() async throws {
        let clones = try await clones()
        let model = try await divergedModel(clones)
        model.branch.pull()
        let choice = try #require(model.branch.pullChoice)
        let stale = try #require(model.branch.dialog(for: choice).buttons.last)
        model.branch.pullChoice?.pick = .merge
        model.branch.pullChoice?.remembers = true
        stale.action()
        await model.branch.running?.value
        #expect(try await git("config", "--get", "pull.rebase", in: clones.work) == "false")
    }

    @Test func oneCommitIsSaidAsOne() async throws {
        let clones = try await clones()
        let model = try await divergedModel(clones)
        let choice = PullChoice(branch: "main", upstream: "origin/main", behind: 1, ahead: 1)
        let dialog = model.branch.dialog(for: choice)
        #expect(dialog.title == "Pull 1 commit into main")
        #expect(dialog.message?.plain == "main is 1 ahead and 1 behind origin/main. Choose how to combine their commits.")
    }

    @Test func pullingWithoutRememberingLeavesTheConfigAlone() async throws {
        let clones = try await clones()
        let model = try await divergedModel(clones)
        model.branch.pull()
        model.branch.confirmPull()
        #expect(model.branch.pullChoice == nil)
        await model.branch.running?.value
        #expect(model.branch.finished == "Pulled")
        await model.check?.value
        #expect(model.branch.status?.behind == 0)
        #expect(model.branch.status?.pullRebase == nil)
    }

    @Test func rememberingWritesTheConfigSoItDoesntAskAgain() async throws {
        let clones = try await clones()
        let model = try await divergedModel(clones)
        model.branch.pull()
        model.branch.pullChoice?.pick = .merge
        model.branch.pullChoice?.remembers = true
        model.branch.confirmPull()
        await model.branch.running?.value
        #expect(model.branch.finished == "Pulled")
        #expect(try await git("config", "--get", "pull.rebase", in: clones.work) == "false")
        #expect(try await git("rev-list", "--count", "--merges", "HEAD~1..HEAD", in: clones.work) == "1")

        // Moving apart again now goes straight to what was remembered.
        try await pushFromOther(clones, file: "theirs2.txt", text: "theirs\n")
        try await commit("Mine again", in: clones.work, file: "mine2.txt", text: "mine\n")
        try await git("fetch", "--quiet", in: clones.work)
        await model.branch.refresh()
        #expect(model.branch.status?.hasDiverged == true)
        model.branch.pull()
        #expect(model.branch.pullChoice == nil)
        #expect(model.branch.action == .pulling)
        await model.branch.running?.value
    }

    @Test func aPullThatCantWriteTheConfigSaysSo() async throws {
        let clones = try await clones()
        let model = try await divergedModel(clones)
        // git writes its config by renaming a lock file, which this gets in the way of.
        try "".write(toFile: clones.work + "/.git/config.lock", atomically: true, encoding: .utf8)
        model.branch.pull()
        model.branch.pullChoice?.remembers = true
        model.branch.confirmPull()
        await model.branch.running?.value
        #expect(model.branch.failure?.title == "Can't pull main")
        #expect(model.branch.failure?.command == ["config", "pull.rebase", "true"])
        #expect(model.branch.status?.hasDiverged == true)
        try FileManager.default.removeItem(atPath: clones.work + "/.git/config.lock")
    }

    // MARK: What the dialogs say

    @Test func aFailureShowsWhatRanAndWhatGitSaid() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        let model = model(clones)
        await model.appear()
        model.branch.pull(.fastForward)
        await model.branch.running?.value
        let dialog = try dialogContent(model)
        #expect(dialog.title == "Can't pull main")
        #expect(dialog.message?.plain == "Nothing changed. Git output is shown below.")
        #expect(dialog.terminal.first == .ran(["pull", "--ff-only"]))
        guard case .output(let said) = dialog.terminal.last else {
            Issue.record("Expected what git said")
            return
        }
        #expect(said == model.branch.failure?.message)
        #expect(dialog.buttons.map(\.title) == ["OK"])
        dialog.buttons[0].action()
        #expect(model.branch.failure == nil)
    }

    /// Other code can say something went wrong with only words.
    @Test func aFailureWithOnlyWordsShowsNoTerminal() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        model.branch.failure = BranchModel.Failure(title: "Can't stage", message: "Something happened.")
        let dialog = try dialogContent(model)
        #expect(dialog.terminal.isEmpty)
        #expect(dialog.message?.plain == "Something happened.")
    }

    @Test func aConflictListsItsFilesAndShowsWhatUndoingRuns() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        let files = (1...7).map { "file\($0).txt" }
        model.branch.conflict = BranchModel.Conflict(work: .rebase(branch: "refs/heads/main"), files: files, ran: ["pull", "--rebase"])
        let dialog = try dialogContent(model)
        #expect(dialog.title == "The pull stopped on a conflict")
        #expect(dialog.message?.plain.hasPrefix("main is partway through a rebase, with 7 files in conflict.") == true)
        #expect(dialog.cards.first?.count == 6)
        #expect(dialog.cards.first?.last == .more("and 2 more"))
        #expect(dialog.terminal == [
            .ran(["pull", "--rebase"]),
            .gap,
            .comment("Undo Pull runs"),
            .command(["rebase", "--abort"]),
        ])
        #expect(CommandBlock.copied(dialog.terminal) == "git rebase --abort")
        #expect(dialog.buttons.map(\.title) == ["Undo Pull", "Resolve"])
        #expect(dialog.buttons.map(\.kind) == [.secondary, .primary])
        dialog.dismiss()
        #expect(model.branch.conflict == nil)
    }

    @Test func abortingSaysWhatItLosesAndTheCommand() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        model.branch.pendingAbort = .merge
        let dialog = try dialogContent(model)
        #expect(dialog.title == "Abort the merge?")
        #expect(dialog.terminal == [.command(["merge", "--abort"])])
        #expect(dialog.buttons.map(\.title) == ["Cancel", "Abort merge"])
        #expect(dialog.buttons.last?.kind == .destructive)
        dialog.dismiss()
        #expect(model.branch.pendingAbort == nil)
    }

    @Test func aForcePushSaysWhatItOverwritesWithHashes() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        let commits = [ListedCommit(hash: "8f3c1d20", subject: "First try")]
        model.branch.forcePush = BranchModel.ForcePush(branch: "main", remoteBranch: "origin/main", count: 3, commits: commits, push: .forceOwnName("main", remote: "origin", setsUpstream: false))
        let dialog = try dialogContent(model)
        #expect(dialog.title == "Force push main?")
        #expect(dialog.message?.plain == "This replaces origin/main with main, removing 3 commits from the remote branch.")
        #expect(dialog.cards == [[.commit(hash: "8f3c1d20", subject: "First try"), .more("and 2 more")]])
        #expect(dialog.note?.plain == "Git rejects the force push if origin/main has commits that main has never contained.")
        #expect(dialog.terminal == [.command(["push", "--force-with-lease", "--force-if-includes", "origin", "refs/heads/main:refs/heads/main"])])
        #expect(dialog.buttons.last?.kind == .destructive)
    }

    @Test func aForcePushThatLosesNothingSaysSo() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        model.branch.forcePush = BranchModel.ForcePush(branch: "main", remoteBranch: "origin/main", count: 0, commits: [], push: .forceOwnName("main", remote: "origin", setsUpstream: false))
        let dialog = try dialogContent(model)
        #expect(dialog.message?.plain.hasSuffix("All remote commits are already in main.") == true)
        #expect(dialog.cards.isEmpty)
    }

    @Test func deletingABranchSaysWhatItLosesAndShowsItsCommand() async throws {
        let clones = try await clones()
        _ = try await makeBranchWithACommit("other", clones)
        let model = model(clones, fetches: false)
        await model.appear()
        await askToDelete("refs/heads/other", model)
        let dialog = try dialogContent(model)
        #expect(dialog.title == "Delete other?")
        #expect(dialog.message?.plain == "Deleting this branch leaves 1 commit without a branch or tag.")
        #expect(dialog.terminal == [.command(["branch", "-D", "other"])])
        #expect(dialog.cards.first?.count == 1)
        dialog.dismiss()
        #expect(model.branch.pendingDeletion == nil)
        #expect(try await exists("refs/heads/other", in: clones.work))
    }

    @Test func deletingFromARemoteSaysWhoItAffects() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        await askToDelete("refs/remotes/origin/feature", model)
        let push = try await pushDeleting("feature", in: clones.work)
        let dialog = try dialogContent(model)
        #expect(dialog.title == "Delete feature from origin?")
        #expect(dialog.message?.plain == "The branch will be deleted from origin for everyone. Its commits are all on other branches or tags, so none are lost.")
        #expect(dialog.terminal == [.command(push)])
    }

    // MARK: Going to a commit

    /// A loaded model of `work`, whose branch has all the commits on it pushed, and
    /// then `unpushed` more.
    private func modelToGoBack(_ clones: Clones, unpushed: Int = 0) async throws -> RepositoryModel {
        for number in 0..<unpushed { try await commit("Unpushed \(number)", in: clones.work) }
        let model = model(clones, fetches: false)
        await model.appear()
        return model
    }

    /// The row of a commit, by a revision that leads to it.
    private func row(_ revision: String, in clones: Clones, of model: RepositoryModel) async throws -> Int {
        let id = try #require(ObjectID(hex: try await git("rev-parse", revision, in: clones.work)))
        let history = try #require(model.history)
        let position = try #require(history.graph.position(of: id))
        return try #require(history.rows.firstIndex(of: position))
    }

    private func finishGoing(_ model: RepositoryModel) async {
        await model.checkout?.value
        await model.branch.running?.value
        await model.check?.value
        await model.load()
    }

    private func notInAnotherWorktree(_ folder: String, _ commit: ObjectID?) {
        Issue.record("It's not in another worktree.")
    }

    @Test func goesBackStraightAwayWhenEverythingIsPushed() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones)
        let target = try await git("rev-parse", "HEAD~1", in: clones.work)

        model.goToRow(try await row("HEAD~1", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await finishGoing(model)

        #expect(model.dialog == nil)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == target)
        #expect(model.headDescription == "main")
        #expect(model.branch.status?.behind == 1)
        #expect(model.selectedCommit.id?.hex == target)
    }

    @Test func asksBeforeLosingCommitsThatArentPushed() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones, unpushed: 2)
        let tip = try await git("rev-parse", "HEAD", in: clones.work)
        let target = try await git("rev-parse", "origin/main", in: clones.work)

        model.goToRow(try await row("origin/main", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value

        let dialog = try dialogContent(model)
        let short = String(target.prefix(8))
        #expect(dialog.title == "Reset main to \(short)?")
        #expect(dialog.message?.plain == "main moves to \(short). 2 commits aren't on a remote, another branch or a tag, so they would be lost.")
        #expect(dialog.cards.first?.count == 2)
        #expect(dialog.buttons.map(\.title) == ["Cancel", "Reset Anyway", "Keep Changes", "Push, Then Reset"])
        #expect(dialog.buttons[1].kind == .destructive)
        #expect(dialog.buttons[2].kind == .partlyDestructive)
        #expect(dialog.buttons[3].kind == .primary)
        #expect(dialog.terminal == [.command(["push"]), .command(["reset", "--keep", target])])
        // Each button's own command shows while the pointer is on it, in the same room.
        #expect(dialog.terminal(pointingAt: nil) == dialog.terminal)
        #expect(dialog.terminal(pointingAt: 0) == dialog.terminal)
        #expect(dialog.terminal(pointingAt: 1) == [.command(["reset", "--keep", target]), .blank])
        #expect(dialog.terminal(pointingAt: 2) == [.command(["reset", "--soft", target]), .blank])
        #expect(dialog.terminal(pointingAt: 3) == dialog.terminal)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == tip)
        #expect(CommandBlock.copied(dialog.terminal) == "git push\ngit reset --keep \(target)")

        dialog.dismiss()
        #expect(model.dialog == nil)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == tip)
    }

    @Test func saysOneCommitIsLost() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones, unpushed: 1)
        model.goToRow(try await row("origin/main", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value
        let dialog = try dialogContent(model)
        #expect(dialog.message?.plain.hasSuffix("1 commit isn't on a remote, another branch or a tag, so it would be lost.") == true)
        let short = try await git("rev-parse", "origin/main", in: clones.work).prefix(8)
        #expect(dialog.note?.plain == "You can recover the commit with git reflog for a limited time. Keep Changes leaves everything since \(short) staged.")
    }

    @Test func resetsAndKeepsTheChangesWhenAsked() async throws {
        let clones = try await clones()
        let target = try await git("rev-parse", "HEAD", in: clones.work)
        try await commit("Mine", in: clones.work, file: "mine.txt", text: "One\n")
        let model = try await modelToGoBack(clones)
        model.goToRow(try await row("origin/main", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value

        try dialogContent(model).buttons[2].action()
        #expect(model.dialog == nil)
        await finishGoing(model)

        #expect(model.dialog == nil)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == target)
        #expect(try await git("diff", "--cached", "--name-only", in: clones.work) == "mine.txt")
        #expect(try String(contentsOfFile: clones.work + "/mine.txt", encoding: .utf8) == "One\n")
        #expect(model.branch.status?.ahead == 0)
        #expect(model.selectedCommit.id?.hex == target)
        // What the commit changed is back in the row for uncommitted changes.
        #expect(model.hasWorkingTreeRow)
    }

    @Test func showsWhatKeepingTheChangesRunsWithoutARemote() async throws {
        let clones = try await clones()
        try await git("remote", "remove", "origin", in: clones.work)
        let model = try await modelToGoBack(clones, unpushed: 1)
        let target = try await git("rev-parse", "HEAD~1", in: clones.work)
        model.goToRow(try await row("HEAD~1", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value

        let dialog = try dialogContent(model)
        #expect(dialog.terminal == [.command(["reset", "--keep", target])])
        #expect(dialog.terminal(pointingAt: 2) == [.command(["reset", "--soft", target])])
    }

    @Test func resetsAnywayWhenAsked() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones, unpushed: 2)
        let target = try await git("rev-parse", "origin/main", in: clones.work)
        model.goToRow(try await row("origin/main", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value

        try dialogContent(model).buttons[1].action()
        #expect(model.dialog == nil)
        await finishGoing(model)

        #expect(try await git("rev-parse", "HEAD", in: clones.work) == target)
        #expect(model.branch.status?.ahead == 0)
        // Nothing leads to them any more, so history has let them go.
        #expect(model.history?.rows.count == 4)
    }

    @Test func pushesThenResetsWhenAsked() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones, unpushed: 2)
        let tip = try await git("rev-parse", "HEAD", in: clones.work)
        let target = try await git("rev-parse", "origin/main", in: clones.work)
        model.goToRow(try await row("origin/main", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value

        try dialogContent(model).buttons[3].action()
        #expect(model.branch.action == .pushing)
        await finishGoing(model)

        #expect(model.dialog == nil)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == target)
        #expect(try await git("rev-parse", "main", in: clones.remote) == tip)
        #expect(model.branch.status?.behind == 2)
        #expect(model.branch.status?.ahead == 0)
    }

    @Test func aRefusedPushLeavesTheBranchWhereItWas() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones, unpushed: 1)
        let tip = try await git("rev-parse", "HEAD", in: clones.work)
        model.goToRow(try await row("origin/main", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value
        // Someone pushes after the counts were read, so the remote rejects this.
        try await pushFromOther(clones)

        try dialogContent(model).buttons[3].action()
        await finishGoing(model)

        let dialog = try dialogContent(model)
        #expect(dialog.title == "Can't push main")
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == tip)
    }

    @Test func saysThePushWentThroughWhenTheResetDoesnt() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones, unpushed: 1)
        model.goToRow(try await row("HEAD~1", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value
        // A commit made while the dialog waits.
        let new = try await commit("Made meanwhile", in: clones.work)

        try dialogContent(model).buttons[3].action()
        await finishGoing(model)

        let dialog = try dialogContent(model)
        #expect(dialog.title.hasPrefix("Can't reset main to"))
        #expect(dialog.message?.plain == "The push went through, but main is still where it was. Something else moved HEAD in the meantime, so it was left alone.")
        #expect(dialog.terminal.isEmpty)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == new)
    }

    @Test func saysWhatGitSaidWhenItRefusesTheResetAfterThePush() async throws {
        let clones = try await clones()
        let tip = try await commit("Mine", in: clones.work, file: "mine.txt", text: "One\n")
        let model = try await modelToGoBack(clones)
        let target = try await git("rev-parse", "HEAD~1", in: clones.work)
        model.goToRow(try await row("HEAD~1", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value
        // Another git holding the index, which the reset needs. A change the reset
        // would overwrite doesn't stop it any more, because it goes aside.
        try "".write(toFile: clones.work + "/.git/index.lock", atomically: false, encoding: .utf8)

        try dialogContent(model).buttons[3].action()
        await finishGoing(model)

        let dialog = try dialogContent(model)
        #expect(dialog.title == "Can't reset main to \(target.prefix(8))")
        #expect(dialog.message?.plain == "The push went through, but main is still where it was. Git output is shown below.")
        #expect(dialog.terminal.first == .ran(["reset", "--keep", target]))
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == tip)
        #expect(try await git("rev-parse", "main", in: clones.remote) == tip)
    }

    @Test func doesntOfferAPushGitWouldReject() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        try await git("fetch", "--quiet", in: clones.work)
        let model = try await modelToGoBack(clones, unpushed: 1)
        #expect(model.branch.status?.hasDiverged == true)

        model.goToRow(try await row("origin/main", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value

        let dialog = try dialogContent(model)
        #expect(dialog.buttons.map(\.title) == ["Cancel", "Reset Anyway"])
        #expect(dialog.note?.plain.contains("You can't push before resetting because origin/main has commits that main is missing.") == true)
        #expect(dialog.terminal.count == 1)
    }

    @Test func doesntOfferAPushWithoutARemote() async throws {
        let clones = try await clones()
        try await git("remote", "remove", "origin", in: clones.work)
        let model = try await modelToGoBack(clones, unpushed: 1)
        model.goToRow(try await row("HEAD~1", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value
        #expect(try dialogContent(model).buttons.map(\.title) == ["Cancel", "Reset Anyway", "Keep Changes"])
    }

    @Test func aRowWithAnotherBranchGoesToThatBranch() async throws {
        let clones = try await clones()
        try await git("branch", "older", "HEAD~1", in: clones.work)
        let model = try await modelToGoBack(clones, unpushed: 1)
        let tip = try await git("rev-parse", "main", in: clones.work)

        model.goToRow(try await row("older", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await finishGoing(model)

        #expect(model.dialog == nil)
        #expect(model.headDescription == "older")
        #expect(try await git("rev-parse", "main", in: clones.work) == tip)
    }

    @Test func aCommitOnAnotherLineDetachesAndLeavesTheBranch() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "side", "HEAD~1", in: clones.work)
        let onSide = try await commit("On side", in: clones.work)
        try await commit("Further on side", in: clones.work)
        try await git("switch", "--quiet", "main", in: clones.work)
        let tip = try await git("rev-parse", "main", in: clones.work)
        let model = try await modelToGoBack(clones, unpushed: 1)

        model.goToRow(try await row(onSide, in: clones, of: model), showWorktree: notInAnotherWorktree)
        await finishGoing(model)

        #expect(model.dialog == nil)
        #expect(model.headDescription == "detached at " + onSide.prefix(8))
        #expect(try await git("rev-parse", "main~1", in: clones.work) == tip)
    }

    @Test func asksBeforeLeavingCommitsOnADetachedHead() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--detach", in: clones.work)
        let model = try await modelToGoBack(clones, unpushed: 1)
        let target = try await git("rev-parse", "HEAD~2", in: clones.work)

        model.goToRow(try await row("HEAD~2", in: clones, of: model), showWorktree: notInAnotherWorktree)
        await model.checkout?.value

        let dialog = try dialogContent(model)
        #expect(dialog.title == "Switch to \(target.prefix(8))?")
        #expect(dialog.message?.plain == "You're in detached HEAD state. 1 commit isn't on a remote, a branch or a tag, so it would be lost.")
        #expect(dialog.buttons.map(\.title) == ["Cancel", "Switch Anyway"])
        #expect(dialog.terminal == [.command(["switch", "--detach", target])])

        dialog.buttons[1].action()
        await finishGoing(model)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == target)
    }

    @Test func asksBeforeABranchLeavesCommitsOnADetachedHeadBehind() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--detach", in: clones.work)
        let model = try await modelToGoBack(clones, unpushed: 1)
        let stray = try await git("rev-parse", "HEAD", in: clones.work)
        let badge = CommitRowContent.Badge(title: "main", kind: .branch, refName: "refs/heads/main")

        model.checkOut(badge, showWorktree: notInAnotherWorktree)
        await model.checkout?.value

        let dialog = try dialogContent(model)
        #expect(dialog.title == "Switch to main?")
        #expect(dialog.terminal == [.command(["switch", "main"])])
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == stray)

        dialog.buttons[1].action()
        await finishGoing(model)
        #expect(model.headDescription == "main")
    }

    @Test func aBranchChecksOutFromADetachedHeadWhenNothingIsLeftBehind() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--detach", in: clones.work)
        let model = try await modelToGoBack(clones)
        let badge = CommitRowContent.Badge(title: "main", kind: .branch, refName: "refs/heads/main")
        model.checkOut(badge, showWorktree: notInAnotherWorktree)
        await finishGoing(model)
        #expect(model.dialog == nil)
        #expect(model.headDescription == "main")
    }

    @Test func theCurrentCommitsRowGoesNowhere() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones)
        model.goToRow(try await row("HEAD", in: clones, of: model), showWorktree: notInAnotherWorktree)
        #expect(model.checkout == nil)
    }

    @Test func theRowForUncommittedChangesGoesNowhere() async throws {
        let clones = try await clones()
        try "Mine\n".write(toFile: clones.work + "/new.txt", atomically: true, encoding: .utf8)
        let model = try await modelToGoBack(clones)
        #expect(model.hasWorkingTreeRow)
        model.goToRow(try #require(model.workingTreeRow), showWorktree: notInAnotherWorktree)
        #expect(model.checkout == nil)
    }

    @Test func doesNothingWhileStuckPartway() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones)
        model.branch.unfinished = UnfinishedWork(work: .merge, conflicts: 0)
        model.goToRow(try await row("HEAD~1", in: clones, of: model), showWorktree: notInAnotherWorktree)
        #expect(model.checkout == nil)
    }

    @Test func theUpstreamsBadgeGoesToItsCommit() async throws {
        let clones = try await clones()
        let model = try await modelToGoBack(clones, unpushed: 1)
        let badge = CommitRowContent.Badge(title: "origin/main", kind: .remoteBranch, refName: "refs/remotes/origin/main")
        model.checkOut(badge, showWorktree: notInAnotherWorktree)
        await model.checkout?.value
        #expect(try dialogContent(model).title.hasPrefix("Reset main to"))
    }

    @Test func aFailedCheckoutComesFirst() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        model.branch.pendingAbort = .merge
        model.checkoutFailure = RepositoryModel.CheckoutFailure(branch: "main", message: "error: no", command: ["switch", "main"])
        let dialog = try dialogContent(model)
        #expect(dialog.title == "Can't check out main")
        #expect(dialog.terminal == [.ran(["switch", "main"]), .output("error: no")])
        dialog.dismiss()
        #expect(model.checkoutFailure == nil)
        #expect(model.dialog?.id == "abort")
    }

    // MARK: Changes in the way

    /// Clones that both have `notes.txt`, with `origin/main` changing its first line,
    /// and `work` fetched but not pulled, and with this uncommitted in `notes.txt`.
    private func clonesWithChangesInTheWay(_ mine: String) async throws -> Clones {
        let clones = try await clones()
        try await commit("Notes", in: clones.work, file: "notes.txt", text: "1\n2\n3\n4\n5\n")
        try await git("push", "--quiet", in: clones.work)
        try await git("pull", "--quiet", in: clones.other)
        try await pushFromOther(clones, file: "notes.txt", text: "theirs\n2\n3\n4\n5\n")
        try await git("fetch", "--quiet", in: clones.work)
        try mine.write(toFile: clones.work + "/notes.txt", atomically: true, encoding: .utf8)
        return clones
    }

    private func notes(_ clones: Clones) throws -> String {
        try String(contentsOfFile: clones.work + "/notes.txt", encoding: .utf8)
    }

    @Test func pullsWithChangesInTheWayAndPutsThemBack() async throws {
        let clones = try await clonesWithChangesInTheWay("1\n2\n3\n4\nmine\n")
        let model = model(clones, fetches: false)
        await model.appear()

        model.branch.pull()
        await model.branch.running?.value
        #expect(model.branch.failure == nil)
        #expect(model.branch.putBackConflict == nil)
        #expect(model.branch.finished == "Pulled · uncommitted changes restored")
        #expect(try notes(clones) == "theirs\n2\n3\n4\nmine\n")
        #expect(try await git("stash", "list", in: clones.work).isEmpty)
    }

    @Test func changesThatComeBackWithAConflictOfferToUndoThePull() async throws {
        let clones = try await clonesWithChangesInTheWay("mine\n2\n3\n4\n5\n")
        let before = try await git("rev-parse", "HEAD", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        model.branch.pull()
        await model.branch.running?.value
        #expect(model.branch.failure == nil)
        #expect(model.branch.putBackConflict?.files == ["notes.txt"])
        let dialog = try dialogContent(model)
        #expect(dialog.title == "Putting your changes back stopped on a conflict")
        #expect(dialog.message?.plain == "Restoring your uncommitted changes after pulling into main caused conflicts in 1 file. You can resolve them here, or undo the pull.")
        #expect(dialog.cards == [[.name("notes.txt")]])
        #expect(dialog.buttons.map(\.title) == ["Undo Pull", "Resolve"])
        #expect(dialog.buttons.map(\.kind) == [.secondary, .primary])
        #expect(dialog.terminal == [
            .ran(["stash", "push", "--message", "Roga: before pulling main"]),
            .ran(["pull", "--ff-only"]),
            .ran(["stash", "pop", "--index"]),
            .gap,
            .comment("Undo Pull runs"),
            .command(["reset", "--hard", before]),
            .command(["stash", "pop", "--index"]),
        ])

        dialog.buttons[0].action()
        await model.branch.running?.value
        #expect(model.branch.putBackConflict == nil)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Undid the pull")
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == before)
        #expect(try notes(clones) == "mine\n2\n3\n4\n5\n")
        #expect(try await git("stash", "list", in: clones.work).isEmpty)
    }

    @Test func resolvingChangesThatConflictLeavesTheConflictInTheTitleRow() async throws {
        let clones = try await clonesWithChangesInTheWay("mine\n2\n3\n4\n5\n")
        let model = model(clones, fetches: false)
        await model.appear()

        model.branch.pull()
        await model.branch.running?.value
        // Resolve leaves the conflicts where they are, to resolve in the panels.
        try dialogContent(model).buttons[1].action()
        #expect(model.dialog == nil)
        await look(model)
        #expect(model.branch.unfinished?.title == "1 file conflicts")
        #expect(try await git("stash", "list", "--format=%s", in: clones.work) == "On main: Roga: before pulling main")
    }

    @Test func aPullThatStopsWithChangesAsideUndoesBoth() async throws {
        let clones = try await clonesWithChangesInTheWay("1\n2\n3\n4\nuncommitted\n")
        let uncommitted = try notes(clones)
        try "unchanged\n".write(toFile: clones.work + "/notes.txt", atomically: true, encoding: .utf8)
        let mine = try await commit("Mine", in: clones.work, file: "notes.txt", text: "mine\n2\n3\n4\n5\n")
        try uncommitted.write(toFile: clones.work + "/notes.txt", atomically: true, encoding: .utf8)
        let model = model(clones, fetches: false)
        await model.appear()

        model.branch.pull(.merge)
        await model.branch.running?.value
        let conflict = try #require(model.branch.conflict)
        #expect(conflict.aside?.message == "Roga: before pulling main")
        let dialog = try dialogContent(model)
        #expect(dialog.message?.plain.hasSuffix("Your uncommitted changes are in the stash Roga: before pulling main. Undoing the pull puts them back, and so does git stash pop --index once you've finished.") == true)
        #expect(Array(dialog.terminal.suffix(3)) == [
            .command(["merge", "--abort"]),
            .command(["reset", "--hard", mine]),
            .command(["stash", "pop", "--index"]),
        ])

        model.branch.undoConflict()
        await model.branch.running?.value
        #expect(model.branch.finished == "Undid the pull")
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == mine)
        #expect(try notes(clones) == uncommitted)
        #expect(try await clones.session.stoppedWork(in: clones.work) == nil)
    }

    @Test func goingToACommitPutsBackChangesThatWereInTheWay() async throws {
        let clones = try await clonesWithChangesInTheWay("1\n2\n3\n4\nmine\n")
        let target = try await git("rev-parse", "origin/main", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        model.goTo(commit: try #require(ObjectID(hex: target)))
        await finishGoing(model)
        #expect(model.dialog == nil)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == target)
        #expect(model.branch.finished == "Uncommitted changes restored")
        #expect(try notes(clones) == "theirs\n2\n3\n4\nmine\n")
    }

    @Test func changesNotInTheWayStayPutWithoutAStash() async throws {
        let clones = try await clonesWithChangesInTheWay("1\n2\n3\n4\n5\n")
        try "mine\n".write(toFile: clones.work + "/elsewhere.txt", atomically: true, encoding: .utf8)
        try await git("add", "elsewhere.txt", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        model.branch.pull()
        await model.branch.running?.value
        #expect(model.branch.finished == "Pulled")
        #expect(try await git("status", "--porcelain", in: clones.work) == "A  elsewhere.txt")
    }

    // MARK: Unfinished work

    /// Clones with a conflict waiting in `conflict.txt`, once `origin/main` is merged.
    private func clonesAboutToConflict() async throws -> (Clones, mine: String) {
        let clones = try await clones()
        try await pushFromOther(clones, file: "conflict.txt", text: "theirs\n")
        let mine = try await commit("Mine", in: clones.work, file: "conflict.txt", text: "mine\n")
        _ = try await git("fetch", "--quiet", in: clones.work)
        return (clones, mine)
    }

    /// Looks at the worktree again and waits until that's done. A fetch from
    /// `appear` may still be running, and when it ends it starts this over.
    private func look(_ model: RepositoryModel) async {
        await model.branch.quietFetch?.value
        model.refsChanged()
        await model.check?.value
    }

    @Test func showsAMergeStartedSomewhereElse() async throws {
        let (clones, mine) = try await clonesAboutToConflict()
        let model = model(clones)
        await model.appear()
        #expect(model.branch.unfinished == nil)

        _ = try? await git("merge", "origin/main", in: clones.work)
        await look(model)
        #expect(model.branch.unfinished == UnfinishedWork(work: .merge, conflicts: 1))
        #expect(model.branch.conflict == nil)
        var row = model.rowContent(0)
        #expect(row.subject == "Merging · 1 file conflicts")
        #expect(row.body == "· 1 changed file")
        #expect(row.isWarning)

        // With no conflicts left it's still unfinished, but nothing is wrong.
        try "both\n".write(toFile: clones.work + "/conflict.txt", atomically: true, encoding: .utf8)
        _ = try await git("add", "conflict.txt", in: clones.work)
        await look(model)
        #expect(model.branch.unfinished == UnfinishedWork(work: .merge, conflicts: 0))
        #expect(model.branch.unfinished?.hasConflicts == false)
        row = model.rowContent(0)
        #expect(row.subject == "Merging · 1 changed file")
        #expect(row.body == nil)
        #expect(!row.isWarning)

        model.branch.askToAbort()
        #expect(model.branch.pendingAbort == .merge)
        model.branch.confirmAbort()
        #expect(model.branch.pendingAbort == nil)
        #expect(model.branch.action == .aborting)
        await model.branch.running?.value
        await look(model)
        #expect(model.branch.finished == "Aborted the merge")
        #expect(model.branch.unfinished == nil)
        #expect(try await git("rev-parse", "HEAD", in: clones.work) == mine)
    }

    @Test func showsARebaseWithTheBranchItsRebasing() async throws {
        let (clones, _) = try await clonesAboutToConflict()
        let model = model(clones)
        await model.appear()

        _ = try? await git("rebase", "origin/main", in: clones.work)
        await look(model)
        let unfinished = try #require(model.branch.unfinished)
        #expect(unfinished.work == .rebase(branch: "refs/heads/main"))
        #expect(unfinished.title == "Rebasing main · 1 file conflicts")
        // A rebase stops with `HEAD` detached, so there's no branch to have counts.
        #expect(model.branch.status == nil)

        model.branch.askToAbort()
        model.branch.confirmAbort()
        await model.branch.running?.value
        await look(model)
        #expect(model.branch.finished == "Aborted the rebase")
        #expect(model.branch.unfinished == nil)
    }

    @Test func conflictsWithoutAMergeOrARebaseHaveNothingToAbort() async throws {
        let clones = try await clones()
        try await commit("Base", in: clones.work, file: "conflict.txt", text: "base\n")
        try "stashed\n".write(toFile: clones.work + "/conflict.txt", atomically: true, encoding: .utf8)
        _ = try await git("stash", "--quiet", in: clones.work)
        try await commit("Mine", in: clones.work, file: "conflict.txt", text: "mine\n")
        _ = try? await git("stash", "pop", "--quiet", in: clones.work)
        let model = model(clones)
        await model.appear()
        await look(model)

        #expect(model.branch.unfinished == UnfinishedWork(work: nil, conflicts: 1))
        #expect(model.branch.unfinished?.title == "1 file conflicts")
        model.branch.askToAbort()
        #expect(model.branch.pendingAbort == nil)
    }

    @Test func resolvingConflictsSelectsTheRowForUncommittedChanges() async throws {
        let (clones, _) = try await clonesAboutToConflict()
        let model = model(clones)
        await model.appear()
        _ = try? await git("merge", "origin/main", in: clones.work)
        await look(model)
        #expect(model.selectedRow != 0)

        model.branch.showConflicts()
        #expect(model.selectedRow == 0)
    }

    @Test func aWorktreeThatsFineSaysNothing() async throws {
        let clones = try await clones()
        let model = model(clones)
        await model.appear()
        await look(model)
        #expect(model.branch.unfinished == nil)
    }

    @Test func aPullThatFailsForAnotherReasonSaysWhatGitSaid() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        let model = model(clones)
        await model.appear()
        model.branch.pull(.fastForward)
        await model.branch.running?.value
        #expect(model.branch.conflict == nil)
        #expect(model.branch.failure?.title == "Can't pull main")
        #expect(model.branch.failure?.message.isEmpty == false)
    }

    // MARK: Letting the house play

    @Test func aQuickPullWaitsForTheHouseToPlayOnce() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let model = model(clones)
        await model.appear()
        // The fetch it started by itself would clash with this one over the ref.
        await model.branch.quietFetch?.value
        try await git("fetch", "--quiet", in: clones.work)
        await model.branch.refresh()
        model.branch.timeToPlayHouse = { action in
            #expect(action == .pulling)
            return .milliseconds(700)
        }

        let started = ContinuousClock.now
        model.branch.pull()
        #expect(model.branch.action == .pulling)
        await model.branch.running?.value
        #expect(ContinuousClock.now - started >= .milliseconds(700))
        #expect(model.branch.action == nil)
        #expect(model.branch.finished == "Pulled")
    }

    /// With the house off in Settings as a pull starts, there's no house to
    /// wait for, even once it's turned back on partway through, and the next
    /// action has its house again (decision 112). This would wait for ten
    /// minutes if it waited at all.
    @Test func aPullWithTheHouseOffDoesntWaitForIt() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        try await git("fetch", "--quiet", in: clones.work)
        await model.branch.refresh()
        model.branch.timeToPlayHouse = { _ in .seconds(600) }
        var animatesHouse = false
        model.branch.animatesHouse = { animatesHouse }

        model.branch.pull()
        #expect(model.branch.action == .pulling)
        #expect(!model.branch.playsHouse)
        animatesHouse = true
        await model.branch.running?.value
        #expect(model.branch.finished == "Pulled")
        #expect(!model.branch.playsHouse)

        model.branch.timeToPlayHouse = { _ in .zero }
        model.branch.fetch()
        #expect(model.branch.playsHouse)
        await model.branch.running?.value
    }

    /// Turning the house off partway through a pull takes it away for the
    /// rest of the pull, even once it's turned back on, so the house doesn't
    /// come back partway through and the pull doesn't wait for it.
    @Test func theHouseTurnedOffDuringAPullSitsOutTheRestOfIt() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        try await git("fetch", "--quiet", in: clones.work)
        await model.branch.refresh()
        model.branch.timeToPlayHouse = { _ in .seconds(600) }
        var animatesHouse = true
        model.branch.animatesHouse = { animatesHouse }

        model.branch.pull()
        #expect(model.branch.playsHouse)
        animatesHouse = false
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        #expect(await AgentTestSupport.eventually { !model.branch.playsHouse })
        animatesHouse = true
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: UserDefaults.standard)
        model.branch.houseSettingMayHaveChanged()
        #expect(!model.branch.playsHouse)
        await model.branch.running?.value
        #expect(model.branch.finished == "Pulled")
    }

    /// These would wait for ten minutes if they waited at all, and the suite's
    /// time limit would fail them.
    @Test func aRefusalDoesntWaitForTheHouse() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        let model = model(clones)
        await model.appear()
        model.branch.timeToPlayHouse = { _ in .seconds(600) }
        model.branch.pull(.fastForward)
        await model.branch.running?.value
        #expect(model.branch.failure != nil)
        #expect(model.branch.action == nil)
    }

    @Test func aConflictDoesntWaitForTheHouse() async throws {
        let clones = try await clones()
        try await pushFromOther(clones, file: "conflict.txt", text: "theirs\n")
        try await commit("Mine", in: clones.work, file: "conflict.txt", text: "mine\n")
        let model = model(clones)
        await model.appear()
        model.branch.timeToPlayHouse = { _ in .seconds(600) }
        model.branch.pull(.merge)
        await model.branch.running?.value
        #expect(model.branch.conflict != nil)
        #expect(model.branch.action == nil)
    }

    // MARK: Pushing

    @Test func pushesAndSaysSo() async throws {
        let clones = try await clones()
        let mine = try await commit("Mine", in: clones.work)
        let model = model(clones)
        await model.appear()
        #expect(model.branch.status?.ahead == 1)

        model.branch.push()
        await model.branch.running?.value
        #expect(model.branch.finished == "Pushed")
        // So that the house keeps pushing beside the words (decision 93).
        #expect(model.branch.finishedAction == .pushing)
        #expect(try await git("rev-parse", "main", in: clones.remote) == mine)

        // Words announced by something else aren't the push's, so they don't
        // keep its house.
        model.branch.announce("Discarded README.md", undo: nil)
        #expect(model.branch.finishedAction == nil)
    }

    @Test func aRejectedPushFetchesWhichCorrectsTheCounts() async throws {
        let clones = try await clones()
        try await commit("Mine", in: clones.work)
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        await model.check?.value
        // Someone pushes after Roga fetched, so the count hasn't noticed.
        try await pushFromOther(clones)
        #expect(model.branch.status?.push == .toUpstream)

        model.branch.push()
        await model.branch.running?.value
        #expect(model.branch.failure?.title == "Can't push main")
        await model.check?.value
        #expect(model.branch.status?.behind == 1)
        #expect(model.branch.status?.ahead == 1)
    }

    @Test func aForcePushAsksFirstAndSaysWhatItOverwrites() async throws {
        let clones = try await clones()
        try await commit("First try", in: clones.work)
        try await git("push", "--quiet", in: clones.work)
        try await git("reset", "--quiet", "--hard", "HEAD~1", in: clones.work)
        let mine = try await commit("Second try", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        model.branch.askToForcePush()
        // A loop of Task.yield() never ends if the main actor is stuck, and the
        // time limit can't stop it, so this gives up instead.
        try #require(await AgentTestSupport.eventually { model.branch.forcePush != nil })
        #expect(model.branch.forcePush?.count == 1)
        #expect(model.branch.forcePush?.commits.map(\.subject) == ["First try"])
        #expect(model.branch.forcePush?.branch == "main")
        #expect(model.branch.forcePush?.remoteBranch == "origin/main")
        #expect(try await git("rev-parse", "main", in: clones.remote) != mine)

        model.branch.confirmForcePush()
        await model.branch.running?.value
        #expect(model.branch.forcePush == nil)
        #expect(try await git("rev-parse", "main", in: clones.remote) == mine)
    }

    /// Pulling would bring back the commit the rebase replaced (decision 207).
    @Test func aRebasedBranchOffersTheForcePushFirst() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "fix", in: clones.work)
        try await commit("Fix", in: clones.work, file: "fix.txt", text: "fix\n")
        try await git("push", "--quiet", "--set-upstream", "origin", "HEAD", in: clones.work)
        try await pushFromOther(clones, file: "theirs.txt", text: "theirs\n")
        try await git("fetch", "--quiet", in: clones.work)
        try await git("rebase", "--quiet", "origin/main", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        #expect(model.branch.status?.needsForcePush == true)
        #expect(model.branch.pushToRun == nil)
        #expect(model.branch.pushHelp == "Force push fix to origin/fix\nReplaces 1 commit that fix no longer has")
        #expect(model.branch.pullHelp == "origin/fix has 1 commit that fix no longer has. Click for pull and push options.")
    }

    @Test func aBranchBehindSomeoneElsesCommitsStillPullsFirst() async throws {
        let clones = try await clones()
        let model = try await divergedModel(clones)
        #expect(model.branch.status?.canChooseForcePush == true)
        #expect(model.branch.status?.needsForcePush == false)
        #expect(model.branch.pushHelp == "main is behind origin/main. Click for pull and push options.")
        #expect(model.branch.pullHelp == "main has diverged from origin/main. Click to choose whether to rebase or merge.")
    }

    // MARK: Pushing a tag

    /// Puts `v0.0.1` on the remote from `other`, on a commit `work` hasn't got.
    func pushTagFromOther(_ clones: Clones) async throws {
        try await commit("Theirs", in: clones.other)
        try await git("tag", "v0.0.1", in: clones.other)
        try await git("push", "--quiet", "origin", "refs/tags/v0.0.1", in: clones.other)
    }

    /// A command in a menu, by the titles of the submenus it's in and its own.
    func command(_ path: String..., in entries: [RefMenu.Entry]) -> (() -> Void)? {
        var entries = entries
        for title in path.dropLast() {
            guard let inner = entries.lazy.compactMap({ entry -> [RefMenu.Entry]? in
                if case let .submenu(name, _, _, inner) = entry, name.plain == title { inner } else { nil }
            }).first else { return nil }
            entries = inner
        }
        return entries.lazy.compactMap { entry -> (() -> Void)? in
            if case let .command(name, _, _, _, action) = entry, name.plain == path.last { action } else { nil }
        }.first
    }

    @Test func pushesATagFromItsMenuInTheRefsCardAndSaysSo() async throws {
        let clones = try await clones()
        try await git("tag", "v0.0.1", in: clones.work)
        let tip = try await git("rev-parse", "HEAD", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        let entries = model.menuEntries(forTag: "refs/tags/v0.0.1", commit: try #require(ObjectID(hex: tip))) { _, _ in }
        let push = try #require(command("Remote", "Push to origin", in: entries))
        push()
        #expect(model.branch.action == .pushing)
        await model.branch.running?.value
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Pushed v0.0.1")
        #expect(try await git("rev-parse", "refs/tags/v0.0.1", in: clones.remote) == tip)
    }

    @Test func withHeadDetachedATagStillGoesToOrigin() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--detach", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        await model.refRelationsUpdate?.value
        #expect(model.branch.status == nil)
        #expect(model.branch.tagRemote == "origin")
    }

    @Test func aRefusedTagPushShowsWhatRanAndWhatGitSaid() async throws {
        let clones = try await clones()
        try await pushTagFromOther(clones)
        try await git("tag", "v0.0.1", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        model.branch.push(tag: "v0.0.1", to: "origin")
        await model.branch.running?.value
        let dialog = try dialogContent(model)
        #expect(dialog.title == "Can't push v0.0.1")
        #expect(dialog.message?.plain == "Nothing changed. Git output is shown below.")
        #expect(dialog.terminal.first == .ran(["push", "origin", "refs/tags/v0.0.1"]))
        guard case .output(let said) = dialog.terminal.last else {
            Issue.record("Expected what git said")
            return
        }
        #expect(said.contains("already exists"))
    }

    @Test func makesATagAndPushesItWhenAsked() async throws {
        let clones = try await clones()
        let tip = try await git("rev-parse", "HEAD", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        model.branch.startNewTag(at: try #require(ObjectID(hex: tip)), named: "main")

        let refusal = await model.branch.create(NewTag(name: "v0.0.1", commit: try #require(ObjectID(hex: tip))), pushingTo: "origin")
        #expect(refusal == nil)
        #expect(model.branch.newTagStart == nil)
        await model.branch.running?.value
        #expect(model.branch.finished == "Pushed v0.0.1")
        #expect(try await git("rev-parse", "refs/tags/v0.0.1", in: clones.remote) == tip)
    }

    @Test func makesATagWithoutPushingItUnlessAsked() async throws {
        let clones = try await clones()
        let tip = try await git("rev-parse", "HEAD", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        #expect(await model.branch.create(NewTag(name: "v0.0.1", commit: try #require(ObjectID(hex: tip)))) == nil)
        #expect(model.branch.running == nil)
        #expect(try await git("rev-parse", "refs/tags/v0.0.1", in: clones.work) == tip)
        #expect(try await git("for-each-ref", "refs/tags/v0.0.1", in: clones.remote).isEmpty)
    }

    @Test func saysTheTagIsMadeWhenItsPushIsRefused() async throws {
        let clones = try await clones()
        try await pushTagFromOther(clones)
        let tip = try await git("rev-parse", "HEAD", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        let refusal = await model.branch.create(NewTag(name: "v0.0.1", commit: try #require(ObjectID(hex: tip))), pushingTo: "origin")
        #expect(refusal == nil)
        await model.branch.running?.value
        let dialog = try dialogContent(model)
        #expect(dialog.title == "Made v0.0.1, but can't push it")
        #expect(dialog.message?.plain == "Git output is shown below.")
        #expect(try await git("rev-parse", "refs/tags/v0.0.1", in: clones.work) == tip)
    }

    // MARK: Deleting branches

    func exists(_ ref: String, in folder: String) async throws -> Bool {
        try await !git("for-each-ref", "--format=%(refname)", ref, in: folder).isEmpty
    }

    /// Asks to delete a branch, and waits for that to run or to ask about it.
    func askToDelete(_ ref: String, _ model: RepositoryModel) async {
        model.branch.askToDelete(ref: ref)
        await model.branch.preparingDeletion?.value
        await model.branch.running?.value
    }

    /// Makes a branch with a commit that nothing else has, and goes back to `main`.
    func makeBranchWithACommit(_ name: String, _ clones: Clones) async throws -> String {
        try await git("switch", "--quiet", "--create", name, in: clones.work)
        let id = try await commit("Only on \(name)", in: clones.work)
        try await git("switch", "--quiet", "main", in: clones.work)
        return id
    }

    /// The suite's time limit would fail this if it waited for the house.
    @Test func deletesABranchThatLosesNothingStraightAway() async throws {
        let clones = try await clones()
        try await git("branch", "other", in: clones.work)
        let model = model(clones, fetches: false)
        model.branch.timeToPlayHouse = { _ in .seconds(600) }
        await model.appear()

        await askToDelete("refs/heads/other", model)
        #expect(model.branch.pendingDeletion == nil)
        #expect(model.branch.action == nil)
        #expect(!model.branch.isBusy)
        #expect(model.branch.finished == "Deleted")
        #expect(try await !exists("refs/heads/other", in: clones.work))

        // History loads again, without the branch's badge.
        await model.check?.value
        await model.load()
        #expect(model.history?.refs.refs.contains { $0.name == "refs/heads/other" } == false)
    }

    @Test func asksBeforeLosingCommitsAndSaysWhichOnes() async throws {
        let clones = try await clones()
        _ = try await makeBranchWithACommit("other", clones)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete("refs/heads/other", model)
        #expect(model.branch.pendingDeletion?.deletion.lostCount == 1)
        #expect(model.branch.pendingDeletion?.commits.map(\.subject) == ["Only on other"])
        #expect(try await exists("refs/heads/other", in: clones.work))

        model.branch.confirmDeletion()
        await model.branch.running?.value
        #expect(model.branch.pendingDeletion == nil)
        #expect(model.branch.finished == "Deleted")
        #expect(try await !exists("refs/heads/other", in: clones.work))
    }

    // MARK: The branches on a commit

    /// Asks about the branches on a commit, as history's menu does, and waits for that
    /// to ask or to run.
    func askToDelete(branches names: String..., model: RepositoryModel) async {
        model.askToDeleteBranches(names.map { $0.hasPrefix("origin/") || $0.hasPrefix("fork/") ? "refs/remotes/" + $0 : "refs/heads/" + $0 })
        await model.branch.preparingDeletion?.value
        await model.branch.running?.value
    }

    /// Flips a switch the way the dialog does, by its place in the list.
    func flip(_ index: Int, _ model: RepositoryModel) throws {
        model.branch.dialog(for: try #require(model.branch.branchChoice)).switches[index].flip()
    }

    func choiceDialog(_ model: RepositoryModel) throws -> DialogContent {
        model.branch.dialog(for: try #require(model.branch.branchChoice))
    }

    @Test func startsWithTheBranchAndNotItsUpstream() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "feature", "origin/feature", model: model)
        let push = try await pushDeleting("feature", in: clones.work)
        let dialog = try choiceDialog(model)
        #expect(dialog.title == "Choose branches to delete")
        #expect(dialog.switches.map(\.isOn) == [true, false])
        #expect(dialog.switches.map(\.title.plain) == ["feature", "origin/feature"])
        #expect(dialog.switches.last?.detail.plain == "The branch will be deleted from origin for everyone.")
        #expect(dialog.terminal == [.command(["branch", "-D", "feature"])])
        #expect(dialog.terminalRoom == [.command(["branch", "-D", "feature"]), .command(push)])
        #expect(dialog.buttons.map(\.kind) == [.secondary, .primary])
        #expect(try await exists("refs/heads/feature", in: clones.work))

        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.finished == "Deleted")
        #expect(try await !exists("refs/heads/feature", in: clones.work))
        #expect(try await exists("refs/heads/feature", in: clones.remote))
    }

    @Test func deletesBothOnceTheUpstreamsSwitchIsOn() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "feature", "origin/feature", model: model)
        try flip(1, model)
        let push = try await pushDeleting("feature", in: clones.work)
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.isOn) == [true, true])
        #expect(dialog.terminal == [.command(["branch", "-D", "feature"]), .command(push)])
        #expect(dialog.buttons.map(\.kind) == [.secondary, .destructive])

        model.branch.confirmBranchChoice()
        #expect(model.branch.action == .deletingFromRemote)
        await model.branch.running?.value
        #expect(model.branch.finished == "Deleted 2 branches")
        #expect(try await !exists("refs/heads/feature", in: clones.work))
        #expect(try await !exists("refs/heads/feature", in: clones.remote))
    }

    @Test func deletesOnlyTheUpstreamWhenTheBranchsSwitchIsOff() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "feature", "origin/feature", model: model)
        try flip(0, model)
        try flip(1, model)
        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        #expect(model.branch.finished == "Deleted")
        #expect(try await exists("refs/heads/feature", in: clones.work))
        #expect(try await !exists("refs/heads/feature", in: clones.remote))
    }

    @Test func hasNothingToDeleteWithEverySwitchOff() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "feature", "origin/feature", model: model)
        try flip(0, model)
        let dialog = try choiceDialog(model)
        #expect(dialog.buttons.map(\.isEnabled) == [true, false])
        #expect(dialog.terminal.isEmpty)
        #expect(CommandBlock.copied(dialog.terminal).trimmingCharacters(in: .newlines).isEmpty)
        model.branch.confirmBranchChoice()
        #expect(model.branch.branchChoice != nil)
        #expect(model.branch.running == nil)
    }

    @Test func listsAnyMixOfLocalAndRemoteBranchesAndKeepsItsSize() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        try await git("branch", "--no-track", "copy", "origin/feature", in: clones.work)
        try await git("remote", "add", "fork", clones.remote, in: clones.work)
        try await git("update-ref", "refs/remotes/fork/feature", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "feature", "copy", "fork/feature", "origin/feature", model: model)
        var dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.title.plain) == ["feature", "copy", "fork/feature", "origin/feature"])
        #expect(dialog.switches.map(\.isOn) == [true, true, false, false])
        #expect(dialog.switches.map(\.key) == ["1", "2", "3", "4"])
        #expect(dialog.switches[2].detail.plain == "The branch will be deleted from fork for everyone.")
        #expect(dialog.terminal == [.command(["branch", "-D", "feature"]), .command(["branch", "-D", "copy"])])
        // The block always has room for every switch's command, because a sheet can't grow.
        let fork = try await pushDeleting("feature", from: "fork", in: clones.work)
        let origin = try await pushDeleting("feature", in: clones.work)
        let everything: [TerminalLine] = [
            .command(["branch", "-D", "feature"]),
            .command(["branch", "-D", "copy"]),
            .command(fork),
            .command(origin),
        ]
        #expect(dialog.terminalRoom == everything)
        #expect(dialog.buttons.last?.kind == .primary)

        try flip(3, model)
        dialog = try choiceDialog(model)
        #expect(dialog.terminal == [
            .command(["branch", "-D", "feature"]),
            .command(["branch", "-D", "copy"]),
            .command(origin),
        ])
        #expect(dialog.terminalRoom == everything)
        #expect(dialog.buttons.last?.kind == .destructive)

        try flip(0, model)
        dialog = try choiceDialog(model)
        #expect(dialog.terminal == [.command(["branch", "-D", "copy"]), .command(origin)])
        #expect(CommandBlock.copied(dialog.terminal) == "git branch -D copy\ngit " + origin.joined(separator: " "))
        #expect(dialog.switches.map(\.title.plain) == ["feature", "copy", "fork/feature", "origin/feature"])
    }

    /// A sheet can't change size once it has opened. This has a name long enough to
    /// take two lines in the block, which an empty line wouldn't leave room for.
    @MainActor
    @Test func keepsItsHeightWhileTheSwitchesFlip() async throws {
        let clones = try await clones()
        let long = "tm/a-branch-with-a-name-long-enough-to-wrap-in-the-block"
        try await git("branch", "--no-track", long, "origin/feature", in: clones.work)
        try await git("update-ref", "refs/remotes/origin/" + long, "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        model.askToDeleteBranches(["refs/heads/" + long, "refs/remotes/origin/feature", "refs/remotes/origin/" + long])
        await model.branch.preparingDeletion?.value
        func height() throws -> CGFloat {
            NSHostingView(rootView: DialogSheet(content: try choiceDialog(model))).fittingSize.height
        }
        let opening = try height()
        #expect(opening > 0)
        for index in [2, 1, 0, 2, 1] {
            try flip(index, model)
            #expect(try height() == opening)
        }
    }

    @MainActor
    @Test func scrollsThroughManyBranchesRatherThanGrowing() async throws {
        let clones = try await clones()
        func names(_ count: Int) -> [String] { (1...count).map { "refs/heads/copy\($0)" } }
        for name in names(30) { try await git("branch", "--no-track", String(name.dropFirst("refs/heads/".count)), "origin/feature", in: clones.work) }
        let model = model(clones, fetches: false)
        await model.appear()

        func height(_ count: Int) async throws -> CGFloat {
            model.askToDeleteBranches(names(count))
            await model.branch.preparingDeletion?.value
            defer { model.branch.branchChoice = nil }
            return NSHostingView(rootView: DialogSheet(content: try choiceDialog(model))).fittingSize.height
        }
        let many = try await height(30)
        #expect(try await height(20) == many)
        #expect(try await height(4) < many)
    }

    @Test func aFlipIsSeenByTheButtonThatAlreadyExists() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "feature", "origin/feature", model: model)
        let stale = try #require(try choiceDialog(model).buttons.last)
        try flip(0, model)
        try flip(1, model)
        stale.action()
        await model.branch.running?.value
        #expect(try await exists("refs/heads/feature", in: clones.work))
        #expect(try await !exists("refs/heads/feature", in: clones.remote))
    }

    @Test func givesOnlyTheFirstNineSwitchesAKey() async throws {
        let clones = try await clones()
        let names = (1...10).map { "copy\($0)" }
        for name in names { try await git("branch", "--no-track", name, "origin/feature", in: clones.work) }
        let model = model(clones, fetches: false)
        await model.appear()

        model.askToDeleteBranches(names.map { "refs/heads/" + $0 })
        await model.branch.preparingDeletion?.value
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.key) == ["1", "2", "3", "4", "5", "6", "7", "8", "9", nil])
        #expect(dialog.terminal.count == 10)
    }

    @Test func saysWhatDeletingEveryBranchLosesWithoutMovingAnything() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "pushed", in: clones.work)
        try await commit("Only on pushed", in: clones.work)
        try await git("push", "--quiet", "--set-upstream", "origin", "pushed", in: clones.work)
        try await git("switch", "--quiet", "main", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "pushed", "origin/pushed", model: model)
        var dialog = try choiceDialog(model)
        #expect(dialog.switches.first?.detail.plain == "Its commits are also on origin/pushed.")
        #expect(dialog.cardsAfterSwitches.first?.first == .heading("1 commit stays on origin/pushed", isLost: false))
        #expect(dialog.cardsAfterSwitches.first?.count == 2)

        try flip(1, model)
        dialog = try choiceDialog(model)
        #expect(dialog.cardsAfterSwitches.first?.first == .heading("This commit would become unreachable", isLost: true))
        #expect(dialog.cardsAfterSwitches.first?.count == 2)
        #expect(dialog.buttons.last?.kind == .destructive)

        // Either one staying keeps the commit, whichever it is.
        try flip(0, model)
        dialog = try choiceDialog(model)
        #expect(dialog.cardsAfterSwitches.first?.first == .heading("1 commit stays on pushed", isLost: false))
        #expect(dialog.cardsAfterSwitches.first?.count == 2)
    }

    /// Nothing says which of two names for the same commits to keep, and going ahead
    /// with both would lose them.
    @Test func startsWithNothingOnWhenLocalBranchesAloneWouldLoseCommits() async throws {
        let clones = try await clones()
        try await makeBranchWithACommit("one", clones)
        try await git("branch", "two", "one", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "one", "two", model: model)
        var dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.isOn) == [false, false])
        #expect(dialog.buttons.last?.isEnabled == false)
        #expect(dialog.cardsAfterSwitches.first?.first == .heading("1 commit stays on one", isLost: false))

        try flip(0, model)
        dialog = try choiceDialog(model)
        #expect(dialog.buttons.last?.kind == .primary)
        #expect(dialog.cardsAfterSwitches.first?.first == .heading("1 commit stays on two", isLost: false))

        try flip(1, model)
        dialog = try choiceDialog(model)
        #expect(dialog.buttons.last?.kind == .destructive)
        #expect(dialog.cardsAfterSwitches.first?.first == .heading("This commit would become unreachable", isLost: true))
    }

    @Test func startsWithLocalBranchesOnWhenAnotherRefKeepsTheirCommits() async throws {
        let clones = try await clones()
        try await makeBranchWithACommit("one", clones)
        try await git("branch", "two", "one", in: clones.work)
        try await git("tag", "kept", "one", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "one", "two", model: model)
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.isOn) == [true, true])
        #expect(dialog.cardsAfterSwitches.isEmpty)
        #expect(dialog.buttons.last?.kind == .primary)
        #expect(dialog.switches.first?.detail.plain == "Its commits are all on other branches or tags.")
    }

    @Test func leavesTheCurrentBranchOutAndSaysWhy() async throws {
        let clones = try await clones()
        try await git("branch", "copy", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "main", "copy", "origin/main", model: model)
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.title.plain) == ["copy", "origin/main"])
        #expect(dialog.switches.map(\.isOn) == [true, false])
        #expect(dialog.note?.plain == "main is checked out and will be kept.")
        #expect(dialog.terminal == [.command(["branch", "-D", "copy"])])
        #expect(dialog.terminalRoom == [.command(["branch", "-D", "copy"]), .command(try await pushDeleting("main", in: clones.work))])
        // The current branch keeps the commits, whatever the switches say.
        #expect(dialog.cardsAfterSwitches.isEmpty)
    }

    @Test func namesEveryBranchThatsStayingBecauseItsCheckedOut() async throws {
        let clones = try await clones()
        try await git("worktree", "add", "--quiet", "-b", "linked", clones.folder + "/linked", in: clones.work)
        try await git("worktree", "add", "--quiet", "-b", "another", clones.folder + "/another", in: clones.work)
        try await git("branch", "copy", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "main", "linked", "another", "copy", "origin/main", model: model)
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.title.plain) == ["copy", "origin/main"])
        #expect(dialog.note?.plain == "main, linked and another are checked out and will be kept.")
    }

    @Test func asksOnlyAboutTheUpstreamWhenAWorktreeHasTheBranchCheckedOut() async throws {
        let clones = try await clones()
        try await git("worktree", "add", "--quiet", "--track", "-b", "feature", clones.folder + "/linked", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "feature", "origin/feature", model: model)
        #expect(model.branch.branchChoice == nil)
        let pending = try #require(model.branch.pendingDeletion)
        #expect(pending.deletion.ref == "refs/remotes/origin/feature")
        #expect(pending.checkedOut == ["feature"])
    }

    @Test func aLoneBranchThatLosesNothingHasNoSwitchAndAnInkButton() async throws {
        let clones = try await clones()
        try await git("tag", "kept", "origin/feature", in: clones.work)
        try await git("branch", "--no-track", "alone", "origin/feature", in: clones.work)
        try await git("update-ref", "-d", "refs/remotes/origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "alone", model: model)
        #expect(model.branch.branchChoice == nil)
        // Even though it would lose nothing, because Delete… promises a dialog.
        #expect(try await exists("refs/heads/alone", in: clones.work))
        guard case .message(let dialog)? = model.branch.dialog else {
            Issue.record("It should ask.")
            return
        }
        #expect(dialog.title == "Delete alone?")
        #expect(dialog.switches.isEmpty)
        #expect(dialog.note == nil)
        #expect(dialog.terminal == [.command(["branch", "-D", "alone"])])
        #expect(dialog.buttons.map(\.kind) == [.secondary, .primary])

        model.branch.confirmDeletion()
        await model.branch.running?.value
        #expect(model.branch.finished == "Deleted")
        #expect(try await !exists("refs/heads/alone", in: clones.work))
    }

    @Test func aLoneBranchThatLosesCommitsListsThemAndHasARedButton() async throws {
        let clones = try await clones()
        try await makeBranchWithACommit("alone", clones)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "alone", model: model)
        guard case .message(let dialog)? = model.branch.dialog else {
            Issue.record("It should ask.")
            return
        }
        #expect(model.branch.pendingDeletion?.commits.map(\.subject) == ["Only on alone"])
        #expect(dialog.switches.isEmpty)
        #expect(dialog.buttons.map(\.kind) == [.secondary, .destructive])
    }

    @Test func aLoneRemoteBranchAsksAboutTheRemote() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "origin/feature", model: model)
        guard case .message(let dialog)? = model.branch.dialog else {
            Issue.record("It should ask.")
            return
        }
        #expect(dialog.title == "Delete feature from origin?")
        #expect(dialog.switches.isEmpty)
        #expect(dialog.buttons.map(\.kind) == [.secondary, .destructive])
        #expect(dialog.terminal == [.command(try await pushDeleting("feature", in: clones.work))])
    }

    @Test func letsGitSayWhoHasTheOnlyBranchCheckedOut() async throws {
        let clones = try await clones()
        let folder = clones.folder + "/linked"
        try await git("worktree", "add", "--quiet", "-b", "linked", folder, in: clones.work)
        try await commit("Only on linked", in: folder)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "linked", model: model)
        #expect(model.branch.pendingDeletion == nil)
        let failure = try #require(model.branch.failure)
        #expect(failure.title == "Can't delete linked")
        #expect(failure.message.contains(folder))
    }

    @Test func leavesOutABranchThatMovedSinceHistoryLooked() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        try await git("branch", "--no-track", "copy", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        // An agent commits to one of them while history still shows it here.
        try await git("switch", "--quiet", "feature", in: clones.work)
        try await commit("Only on feature", in: clones.work)
        try await git("switch", "--quiet", "main", in: clones.work)

        await askToDelete(branches: "feature", "copy", "origin/feature", model: model)
        let dialog = try choiceDialog(model)
        #expect(dialog.switches.map(\.title.plain) == ["copy", "origin/feature"])
        #expect(dialog.terminal == [.command(["branch", "-D", "copy"])])
    }

    @Test func saysSoWhenEveryBranchHasGone() async throws {
        let clones = try await clones()
        try await git("branch", "--no-track", "copy", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        try await git("branch", "-D", "copy", in: clones.work)
        await askToDelete(branches: "copy", model: model)
        #expect(model.branch.pendingDeletion == nil)
        #expect(model.branch.failure?.title == "Nothing to delete")
    }

    @Test func runsWhatStaysLocalFirstAndStopsAtWhatARemoteRefuses() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        try await git("branch", "--no-track", "copy", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "feature", "copy", "origin/feature", model: model)
        try flip(2, model)
        try FileManager.default.moveItem(atPath: clones.remote, toPath: clones.remote + ".moved")
        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        let failure = try #require(model.branch.failure)
        #expect(failure.title == "Can't delete origin/feature")
        #expect(failure.summary?.plain == "Deleted feature and copy. Could not delete origin/feature. See the Git output below.")
        #expect(model.branch.finished == nil)
        #expect(try await !exists("refs/heads/feature", in: clones.work))
        #expect(try await !exists("refs/heads/copy", in: clones.work))
    }

    @Test func saysWhatsLeftWhenTheUpstreamCantBeDeleted() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete(branches: "feature", "origin/feature", model: model)
        try flip(1, model)
        try FileManager.default.moveItem(atPath: clones.remote, toPath: clones.remote + ".moved")
        model.branch.confirmBranchChoice()
        await model.branch.running?.value
        let failure = try #require(model.branch.failure)
        #expect(failure.title == "Can't delete origin/feature")
        #expect(failure.summary?.plain == "Deleted feature. Could not delete origin/feature. See the Git output below.")
        #expect(model.branch.finished == nil)
    }

    @Test func goesBackToNoSelectionWhenDeletingLosesTheSelectedCommit() async throws {
        let clones = try await clones()
        let id = try await makeBranchWithACommit("other", clones)
        let model = model(clones, fetches: false)
        await model.appear()
        model.select(commit: try #require(ObjectID(hex: id)))
        #expect(model.selectedCommit.id?.hex == id)

        await askToDelete("refs/heads/other", model)
        model.branch.confirmDeletion()
        await model.branch.running?.value
        await model.check?.value
        await model.load()
        #expect(model.selectedCommit.id == nil)
    }

    @Test func alwaysAsksBeforeDeletingFromARemote() async throws {
        let clones = try await clones()
        try await git("branch", "--track", "feature", "origin/feature", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete("refs/remotes/origin/feature", model)
        #expect(model.branch.pendingDeletion?.deletion.lostCount == 0)
        #expect(try await exists("refs/heads/feature", in: clones.remote))

        model.branch.confirmDeletion()
        #expect(model.branch.action == .deletingFromRemote)
        await model.branch.running?.value
        #expect(model.branch.action == nil)
        #expect(model.branch.finished == "Deleted")
        #expect(try await !exists("refs/heads/feature", in: clones.remote))
    }

    @Test func sayingNoLeavesTheBranch() async throws {
        let clones = try await clones()
        _ = try await makeBranchWithACommit("other", clones)
        let model = model(clones, fetches: false)
        await model.appear()
        await askToDelete("refs/heads/other", model)
        // What the dialog's Cancel button does.
        model.branch.pendingDeletion = nil
        model.branch.confirmDeletion()
        #expect(model.branch.running == nil)
        #expect(try await exists("refs/heads/other", in: clones.work))
    }

    @Test func aBranchInAnotherWorktreeSaysWhatGitSaid() async throws {
        let clones = try await clones()
        let folder = clones.folder + "/notes"
        try await git("worktree", "add", "--quiet", folder, "-b", "notes", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()

        await askToDelete("refs/heads/notes", model)
        #expect(model.branch.pendingDeletion == nil)
        #expect(model.branch.failure?.title == "Can't delete notes")
        #expect(model.branch.failure?.message.contains(folder) == true)
        #expect(try await exists("refs/heads/notes", in: clones.work))
    }

    @Test func aBranchThatsAlreadyGoneSaysWhatGitSaid() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        await model.appear()
        await askToDelete("refs/heads/nothing", model)
        #expect(model.branch.failure?.title == "Can't delete nothing")
    }

    @Test func refusesToDeleteWhileSomethingRuns() async throws {
        let clones = try await clones()
        try await git("branch", "other", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        model.branch.isCheckingOut = { true }
        await askToDelete("refs/heads/other", model)
        #expect(try await exists("refs/heads/other", in: clones.work))
    }

    @Test func shortensALongNameForTheTitleRow() {
        #expect(BranchModel.shortened("fix-retry") == "fix-retry")
        let long = "claude/fix-the-login-regression-in-the-session-store"
        #expect(BranchModel.shortened(long) == "claude/fix-the-…he-session-store")
    }

    // MARK: New branches

    @Test func createsABranchAndClosesThePopover() async throws {
        let clones = try await clones()
        let model = model(clones)
        await model.appear()
        model.branch.isCreatingBranch = true
        let refusal = await model.branch.create(NewBranch(name: "fix-retry")) { _, _ in Issue.record("It stays in this worktree.") }
        #expect(refusal == nil)
        #expect(!model.branch.isCreatingBranch)
        #expect(try await git("symbolic-ref", "HEAD", in: clones.work) == "refs/heads/fix-retry")
    }

    @Test func showsTheWorktreeOfANewBranch() async throws {
        let clones = try await clones()
        var reported = 0
        var shown: String?
        let model = RepositoryModel(session: clones.session, worktree: clones.work, reportBranchChange: { reported += 1 })
        await model.appear()
        _ = await model.branch.create(NewBranch(name: "tm/fix", inNewWorktree: true)) { folder, _ in
            // The sidebar has to know about it first.
            #expect(reported == 1)
            shown = folder
        }
        #expect(shown == clones.folder + "/tm-fix")
    }

    @Test func keepsThePopoverOpenWhenGitRefuses() async throws {
        let clones = try await clones()
        try await git("branch", "taken", in: clones.work)
        let model = model(clones)
        await model.appear()
        model.branch.isCreatingBranch = true
        let refusal = await model.branch.create(NewBranch(name: "taken")) { _, _ in }
        #expect(refusal?.contains("taken") == true)
        #expect(model.branch.isCreatingBranch)
    }

    // MARK: Previewing

    @Test func tintsTheCommitsACountWouldMove() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let mine = try await commit("Mine", in: clones.work)
        try await git("fetch", "--quiet", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        let row = try #require(model.history.flatMap { history in
            history.rows.firstIndex { history.graph.id(at: $0).hex == mine }
        })
        #expect(!model.rowContent(row).isPreviewed)

        model.branch.preview(.push)
        await model.branch.previewing?.value
        #expect(model.rowContent(row).isPreviewed)
        #expect((0..<model.rowCount).filter { model.rowContent($0).isPreviewed } == [row])

        model.branch.preview(.pull)
        await model.branch.previewing?.value
        #expect(!model.rowContent(row).isPreviewed)
        #expect((0..<model.rowCount).filter { model.rowContent($0).isPreviewed }.count == 1)

        model.branch.preview(nil)
        #expect((0..<model.rowCount).allSatisfy { !model.rowContent($0).isPreviewed })
    }

    /// The rows of the commits whose subjects are given, as history shows them.
    func rows(_ subjects: [String], in model: RepositoryModel, clones: Clones) async throws -> [Int] {
        var rows: [Int] = []
        for subject in subjects {
            let id = try await git("log", "--all", "--format=%H", "--grep=^\(subject)$", in: clones.work)
            let row = try #require(model.history.flatMap { history in
                history.rows.firstIndex { history.graph.id(at: $0).hex == id }
            })
            rows.append(row + (model.hasWorkingTreeRow ? 1 : 0))
        }
        return rows
    }

    func fadedRows(_ model: RepositoryModel) -> [Int] {
        (0..<model.rowCount).filter { model.rowContent($0).isFaded }
    }

    func rowsWithFadedLines(_ model: RepositoryModel) -> [Int] {
        (0..<model.rowCount).filter { model.rowContent($0).lanes?.lines.contains(where: \.isFaded) == true }
    }

    @Test func fadesTheCommitsTheBranchIsMissing() async throws {
        let clones = try await clones()
        try await commit("First from someone else", in: clones.other)
        try await pushFromOther(clones)
        try await git("fetch", "--quiet", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(model.branch.status?.behind == 2)
        let missing = try await rows(["From someone else", "First from someone else"], in: model, clones: clones)
        #expect(fadedRows(model) == missing)
        // Their lines are faded down to the branch's own commit, which isn't.
        let head = try #require(model.history.flatMap { history in history.rows.firstIndex { $0 == history.head } })
        #expect(rowsWithFadedLines(model) == missing + [head])
        #expect(!model.rowContent(head).isFaded)
        #expect(model.rowContent(head).lanes?.lines.filter(\.isFaded).count == 1)
    }

    @Test func lightsUpTheMissingCommitsWhileThePointerIsOnThePullCount() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let mine = try await commit("Mine", in: clones.work)
        try await git("fetch", "--quiet", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        let theirs = try await rows(["From someone else"], in: model, clones: clones)
        #expect(fadedRows(model) == theirs)

        model.branch.preview(.pull)
        await model.branch.previewing?.value
        #expect(fadedRows(model).isEmpty)
        #expect(rowsWithFadedLines(model).isEmpty)
        #expect(model.rowContent(theirs[0]).isPreviewed)

        // `↑` tints the branch's own commit, and the missing one stays faded.
        model.branch.preview(.push)
        await model.branch.previewing?.value
        #expect(fadedRows(model) == theirs)
        #expect(!rowsWithFadedLines(model).isEmpty)
        let row = try #require(model.history.flatMap { history in
            history.rows.firstIndex { history.graph.id(at: $0).hex == mine }
        })
        #expect(model.rowContent(row).isPreviewed)
        #expect(!model.rowContent(row).isFaded)

        model.branch.preview(nil)
        #expect(fadedRows(model) == theirs)
    }

    @Test func aPullBringsTheFadedCommitsBackToNormal() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        try await git("fetch", "--quiet", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(fadedRows(model).count == 1)

        model.branch.pull()
        await model.branch.running?.value
        await model.check?.value
        await model.load()
        #expect(model.branch.status?.behind == 0)
        #expect(fadedRows(model).isEmpty)
        #expect(rowsWithFadedLines(model).isEmpty)
    }

    /// The fetch moves `origin/main` after history has loaded, so the missing
    /// commit is listed before history has it.
    @Test func fadesACommitAFetchBringsIn() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(fadedRows(model).isEmpty)

        try await pushFromOther(clones)
        model.branch.fetch()
        await model.branch.running?.value
        await model.check?.value
        await model.load()
        #expect(model.branch.status?.behind == 1)
        #expect(fadedRows(model) == (try await rows(["From someone else"], in: model, clones: clones)))
    }

    func rowsWithDashedLines(_ model: RepositoryModel) -> [Int] {
        (0..<model.rowCount).filter { model.rowContent($0).lanes?.lines.contains(where: \.isDashed) == true }
    }

    @Test func dashesTheLinesOfCommitsUntilTheyrePushed() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(rowsWithDashedLines(model).isEmpty)

        try await commit("First of mine", in: clones.work)
        try await commit("Second of mine", in: clones.work)
        model.refsChanged()
        await model.check?.value
        await model.load()
        // Down to the commit the remote has, whose own line isn't dashed.
        #expect(rowsWithDashedLines(model) == [0, 1, 2])
        #expect(model.rowContent(2).lanes?.lines.filter(\.isDashed).map(\.bottom) == [.commit])

        model.branch.push()
        await model.branch.running?.value
        await model.check?.value
        await model.load()
        #expect(model.branch.status?.ahead == 0)
        #expect(rowsWithDashedLines(model).isEmpty)
    }

    @Test func dashesTheLineOfUncommittedChanges() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        await model.appear()
        try "changed".write(toFile: clones.work + "/README.md", atomically: true, encoding: .utf8)
        model.refsChanged()
        await model.check?.value
        #expect(model.hasWorkingTreeRow)
        // Into the commit it's on, right below it, which the remote has.
        let row = try #require(model.workingTreeRow)
        let head = row + 1
        #expect(model.commit(atRow: head) == model.history?.refs.head)
        #expect(rowsWithDashedLines(model) == [row, head])
        #expect(model.rowContent(head).lanes?.lines.filter(\.isDashed).map(\.bottom) == [.commit])
    }

    @Test func fadesNothingThatIsntMissing() async throws {
        let clones = try await clones()
        // Up to date.
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(fadedRows(model).isEmpty)

        // Only ahead, with uncommitted changes, whose line passes no faded row.
        try await commit("Mine", in: clones.work)
        try "changed".write(toFile: clones.work + "/README.md", atomically: true, encoding: .utf8)
        model.refsChanged()
        await model.check?.value
        await model.load()
        #expect(model.branch.status?.ahead == 1)
        #expect(model.hasWorkingTreeRow)
        #expect(fadedRows(model).isEmpty)
        #expect(rowsWithFadedLines(model).isEmpty)
    }

    @Test func fadesNothingWithoutAnUpstreamOrABranch() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        try await git("fetch", "--quiet", in: clones.work)
        try await git("branch", "--unset-upstream", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(model.branch.status?.upstream == nil)
        #expect(fadedRows(model).isEmpty)

        try await git("switch", "--quiet", "--detach", in: clones.work)
        model.refsChanged()
        await model.check?.value
        await model.load()
        #expect(model.branch.status == nil)
        #expect(fadedRows(model).isEmpty)
    }

    /// The count goes away under the pointer, so nothing else would end the tint.
    @Test func clickingACountEndsTheTint() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        try await git("fetch", "--quiet", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        model.branch.preview(.push)
        await model.branch.previewing?.value
        #expect((0..<model.rowCount).contains { model.rowContent($0).isPreviewed })

        // git refuses this one, so history doesn't load again and clear it.
        model.branch.pull(.fastForward)
        #expect((0..<model.rowCount).allSatisfy { !model.rowContent($0).isPreviewed })
        await model.branch.running?.value
    }

    @Test func leavingTheBranchForgetsWhereItStood() async throws {
        let clones = try await clones()
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(model.branch.status != nil)
        try await git("switch", "--quiet", "--detach", in: clones.work)
        await model.branch.refresh()
        #expect(model.branch.status == nil)
    }

    // MARK: What the title row says

    @Test func saysWhereTheBranchStands() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        try await git("fetch", "--quiet", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(model.branch.summary().hasPrefix("origin/main · 1 behind, 1 ahead"))
        #expect(model.branch.pullHelp.hasPrefix("main has diverged from origin/main."))
        #expect(model.branch.pushHelp == "main is behind origin/main. Click for pull and push options.")
    }

    @Test func tooltipsNameTheBranchTheRemoteAndTheCommand() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        try await git("fetch", "--quiet", in: clones.work)
        let model = model(clones, fetches: false)
        await model.appear()
        #expect(model.branch.pullHelp == "Pull 1 commit from origin/main into main\ngit pull --ff-only")

        try await git("pull", "--quiet", in: clones.work)
        try await commit("Mine", in: clones.work)
        try await commit("Mine too", in: clones.work)
        await model.branch.refresh()
        #expect(model.branch.pushHelp == "Push 2 commits from main to origin/main\ngit push")
    }

    @Test func saysHowLongAgoSomethingWas() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(BranchModel.age(of: now.addingTimeInterval(-10), now: now) == "just now")
        #expect(BranchModel.age(of: now.addingTimeInterval(-240), now: now) == "4 min ago")
        #expect(BranchModel.age(of: now.addingTimeInterval(-7200), now: now) == "2 h ago")
        #expect(BranchModel.age(of: now.addingTimeInterval(-172_800), now: now) == "2 d ago")
    }
}
