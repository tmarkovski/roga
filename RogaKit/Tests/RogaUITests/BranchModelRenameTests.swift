import Foundation
import GitCore
import MenuUI
import RepositoryEngine
import Testing
@testable import RogaUI

/// Renaming a local branch here and nowhere else, from the popover about the
/// checkout, the menu bar or a branch's menu, and pushing it afterwards
/// (decision 120).
extension BranchModelTests {
    /// The work clone on `agent/fix`, pushed, so that it tracks
    /// `origin/agent/fix`, and a model that has looked at it.
    func pushedBranchModel(_ clones: Clones) async throws -> RepositoryModel {
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        try await git("push", "--quiet", "--set-upstream", "origin", "HEAD", in: clones.work)
        return try await measuredModel(clones)
    }

    /// Opens the popover for renaming the worktree's branch, and says what it's for.
    func startRename(_ model: RepositoryModel) throws -> BranchModel.RenameStart {
        model.branch.startRename()
        return try #require(model.branch.renameStart)
    }

    @Test func renamingSaysTheBranchKeepsItsUpstream() async throws {
        let clones = try await clones()
        let model = try await pushedBranchModel(clones)
        let start = try startRename(model)
        #expect(start == BranchModel.RenameStart(branch: "refs/heads/agent/fix", upstream: "refs/remotes/origin/agent/fix", pushesToUpstream: true))
        #expect(model.branch.renamePlace == nil)
        #expect(model.branch.renameNote(for: start) == "This branch still tracks origin/agent/fix. Pushes go to that same remote branch.")
    }

    @Test func aRenamedBranchPushesToItsUpstreamByName() async throws {
        let clones = try await clones()
        let model = try await pushedBranchModel(clones)
        #expect(await model.branch.rename(try startRename(model), to: "fix-login") == nil)
        try await commit("Two", in: clones.work, file: "two.txt", text: "2\n")
        await model.branch.refresh()
        await model.branch.measuring?.value
        #expect(model.branch.status?.branch == "refs/heads/fix-login")
        #expect(model.branch.status?.upstream == "refs/remotes/origin/agent/fix")
        #expect(model.branch.pushToRun == .otherBranch("fix-login", remote: "origin", onRemote: "agent/fix"))
        #expect(model.branch.pushHelp.hasSuffix("git push origin fix-login:agent/fix"))
        #expect(model.branch.undoFinished?.help == "Restore branch name to agent/fix")
    }

    @Test func aRenamedBranchForcePushesToItsUpstreamByName() async throws {
        let clones = try await clones()
        let model = try await pushedBranchModel(clones)
        #expect(await model.branch.rename(try startRename(model), to: "fix-login") == nil)
        let pushed = try await git("rev-parse", "HEAD", in: clones.work)
        try await git("reset", "--quiet", "--hard", "HEAD~1", in: clones.work)
        let mine = try await commit("Again", in: clones.work)
        await model.branch.refresh()
        await model.branch.measuring?.value

        model.branch.askToForcePush()
        try #require(await AgentTestSupport.eventually { model.branch.forcePush != nil })
        let dialog = try dialogContent(model)
        #expect(dialog.message?.plain == "This replaces origin/agent/fix with fix-login, removing 1 commit from the remote branch.")
        #expect(dialog.note?.plain == "Git rejects the force push if origin/agent/fix differs from your local remote-tracking branch.")
        #expect(dialog.terminal == [.command(["push", "--force-with-lease=refs/heads/agent/fix:\(pushed)", "origin", "refs/heads/fix-login:refs/heads/agent/fix"])])

        model.branch.confirmForcePush()
        await model.branch.running?.value
        #expect(model.branch.failure == nil)
        #expect(try await git("rev-parse", "agent/fix", in: clones.remote) == mine)
    }

    @Test func aRenamedBranchSaysWhyItCantForcePushOverCommitsItNeverHad() async throws {
        let clones = try await clones()
        let model = try await pushedBranchModel(clones)
        #expect(await model.branch.rename(try startRename(model), to: "fix-login") == nil)
        try await git("fetch", "--quiet", in: clones.other)
        try await git("switch", "--quiet", "agent/fix", in: clones.other)
        try await commit("From someone else", in: clones.other)
        try await git("push", "--quiet", "origin", "HEAD", in: clones.other)
        try await git("fetch", "--quiet", in: clones.work)
        await model.branch.refresh()
        await model.branch.measuring?.value

        model.branch.askToForcePush()
        try #require(await AgentTestSupport.eventually { model.branch.failure != nil })
        #expect(model.branch.failure?.title == "Can't force push fix-login")
        #expect(model.branch.failure?.message == "origin/agent/fix has commits that aren't in the reflog of fix-login, so they may be someone else's. Pull them first, or if they're yours, force push from a terminal.")
        #expect(model.branch.forcePush == nil)
    }

    /// It has no branch of its own on the remote until it's pushed, and then
    /// that's the one Force Push overwrites (decision 206).
    @Test func aBranchTrackingMainForcePushesOnlyItsOwnRemoteBranch() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/new", "--track", "origin/main", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        let model = try await measuredModel(clones)
        #expect(!model.branch.canForcePush)

        // As a terminal pushes it, which leaves it tracking main.
        try await git("push", "--quiet", "origin", "HEAD", in: clones.work)
        try await git("commit", "--quiet", "--amend", "--message=Again", in: clones.work)
        await model.branch.refresh()
        #expect(model.branch.status?.upstream == "refs/remotes/origin/main")
        #expect(model.branch.canForcePush)
        #expect(model.branch.pushToRun == nil)
        #expect(model.branch.status?.needsForcePush == true)
        #expect(model.branch.pushHelp == "Force push agent/new to origin/agent/new\nReplaces 1 commit that agent/new no longer has")

        let main = try await git("rev-parse", "main", in: clones.remote)
        model.branch.askToForcePush()
        try #require(await AgentTestSupport.eventually { model.branch.forcePush != nil })
        #expect(try dialogContent(model).message?.plain == "This replaces origin/agent/new with agent/new, removing 1 commit from the remote branch.")
        model.branch.confirmForcePush()
        await model.branch.running?.value
        await model.branch.refresh()
        #expect(model.branch.failure == nil)
        let mine = try await git("rev-parse", "HEAD", in: clones.work)
        #expect(try await git("rev-parse", "agent/new", in: clones.remote) == mine)
        #expect(try await git("rev-parse", "main", in: clones.remote) == main)
        #expect(model.branch.status?.upstream == "refs/remotes/origin/agent/new")
    }

    @Test func pushingABranchTheRemoteAlreadyHasDoesntSayItsTheFirstTime() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/new", "--track", "origin/main", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        try await git("push", "--quiet", "origin", "HEAD", in: clones.work)
        let model = try await measuredModel(clones)
        #expect(model.branch.pushHelp == "Push agent/new to origin/agent/new\ngit push --set-upstream origin HEAD")
    }

    /// As `git worktree add -b fix ../fix origin/main` makes it
    /// (decision 205).
    @Test func aBranchTrackingMainPushesUnderItsOwnName() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/new", "--track", "origin/main", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        let model = try await measuredModel(clones)
        #expect(model.branch.renameNote(for: try startRename(model)) == "This branch still tracks origin/main.")
        #expect(model.branch.pushToRun == .firstTime(remote: "origin"))
        #expect(model.branch.pushHelp == "Push agent/new to origin for the first time\ngit push --set-upstream origin HEAD")

        let main = try await git("rev-parse", "main", in: clones.remote)
        model.branch.push()
        await model.branch.running?.value
        await model.branch.refresh()
        #expect(model.branch.failure == nil)
        let mine = try await git("rev-parse", "HEAD", in: clones.work)
        #expect(try await git("rev-parse", "agent/new", in: clones.remote) == mine)
        #expect(try await git("rev-parse", "main", in: clones.remote) == main)
        // It tracks its own branch from here on, so there's nothing left to push.
        #expect(model.branch.status?.upstream == "refs/remotes/origin/agent/new")
        #expect(model.branch.status?.ahead == 0)
    }

    @Test func aNameAnotherBranchHasIsRefusedAndNothingChanges() async throws {
        let clones = try await clones()
        let model = try await pushedBranchModel(clones)
        let start = try startRename(model)
        let refusal = try #require(await model.branch.rename(start, to: "main"))
        #expect(refusal.contains("already exists"))
        await model.branch.refresh()
        #expect(model.branch.status?.branch == "refs/heads/agent/fix")
        #expect(await model.branch.rename(start, to: "-d") == "A branch's name can't start with a hyphen.")
    }

    @Test func aBranchThatWasNeverPushedSaysNothingAboutAnUpstream() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/new", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        let model = try await measuredModel(clones)
        let start = try startRename(model)
        #expect(model.branch.renameNote(for: start) == nil)
        #expect(await model.branch.rename(start, to: "new-idea") == nil)
        await model.branch.refresh()
        #expect(model.branch.status?.branch == "refs/heads/new-idea")
        #expect(model.branch.status?.upstream == nil)
    }

    @Test func anotherBranchIsRenamedFromItsMenu() async throws {
        let clones = try await clones()
        let model = try await pushedBranchModel(clones)
        try await git("branch", "agent/other", in: clones.work)
        let head = try await git("rev-parse", "HEAD", in: clones.work).trimmingCharacters(in: .whitespacesAndNewlines)
        let entries = model.menuEntries(
            forBranch: "refs/heads/agent/other",
            tip: try #require(ObjectID(hex: head)),
            delete: HistoryMenu.Delete(title: "Delete branch", isEnabled: true) {},
            showWorktree: { _, _ in }
        )
        let rename = try #require(entries.lazy.compactMap { entry -> (() -> Void)? in
            if case let .command(title, _, _, _, action) = entry, title.plain == "Rename…" { action } else { nil }
        }.first)
        rename()
        let start = try #require(model.branch.renameStart)
        #expect(start.branch == "refs/heads/agent/other")
        #expect(start.upstream == nil)
        #expect(await model.branch.rename(start, to: "other") == nil)
        let branches = try await git("for-each-ref", "--format=%(refname:short)", "refs/heads/", in: clones.work)
        #expect(branches.split(separator: "\n").map(String.init) == ["agent/fix", "main", "other"])
        model.branch.closeRename()
        #expect(model.branch.renameStart == nil)
    }
}
