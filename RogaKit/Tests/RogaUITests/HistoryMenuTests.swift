import GitCore
import MenuUI
import Testing
@testable import RogaUI

/// Which rows right-clicking offers, for each kind of thing that can be clicked
/// (decision 65).
@Suite
struct HistoryMenuTests {
    let commit = ObjectID(hex: String(repeating: "1", count: 40))!
    let head = ObjectID(hex: String(repeating: "2", count: 40))!
    let main = "refs/heads/main"
    let feature = "refs/heads/feature"

    /// The rows' titles. A submenu has a `▸` after its title, and a line is `-`.
    func titles(_ entries: [RefMenu.Entry]) -> [String] {
        entries.map { entry in
            switch entry {
            case let .header(title): "# " + title.plain
            case let .command(title, _, _, _, _): title.plain
            case let .option(title, _, _): title.plain
            case let .choice(choice): choice.title
            case let .submenu(title, _, _, _): title.plain + " ▸"
            case .divider: "-"
            }
        }
    }

    func submenu(_ title: String, in entries: [RefMenu.Entry]) -> [RefMenu.Entry]? {
        for case let .submenu(name, _, _, inner) in entries where name.plain == title { return inner }
        return nil
    }

    func isEnabled(_ title: String, in entries: [RefMenu.Entry]) -> Bool? {
        for case let .command(name, _, enabled, _, _) in entries where name.plain == title { return enabled }
        return nil
    }

    // MARK: Set upstream

    func upstreamRow(_ entries: [RefMenu.Entry]) -> (value: String?, isEnabled: Bool, inner: [RefMenu.Entry])? {
        for case let .submenu(name, value, enabled, inner) in entries where name.plain == "Set upstream" { return (value, enabled, inner) }
        return nil
    }

    func upstream(on remote: String) -> RefRelation.Upstream {
        .init(name: "refs/remotes/\(remote)/feature", remote: remote, branchOnRemote: "feature")
    }

    @Test func aBranchChoosesFromTheRemotesAndSaysWhichItUses() throws {
        var situation = situation
        situation.remotes = ["fork", "origin"]
        situation.relation = RefRelation(ahead: 1, behind: 1, upstream: upstream(on: "origin"))
        var chosen: [String] = []
        var actions = HistoryMenu.Actions()
        actions.setUpstream = { chosen.append($0) }
        let row = try #require(upstreamRow(HistoryMenu.entries(for: target(ref: feature), in: situation, actions: actions)))
        #expect(row.value == "origin")
        #expect(titles(row.inner) == ["fork", "origin"])
        for case let .option(title, isChecked, action) in row.inner {
            #expect(isChecked == (title.plain == "origin"))
            action()
        }
        #expect(chosen == ["fork", "origin"])
    }

    @Test func theCurrentBranchHasTheRowWithItsPullAndPush() throws {
        var situation = situation
        situation.status = BranchStatus(branch: main, remote: "origin", pushRemote: "origin")
        situation.remotes = ["fork", "origin"]
        situation.relation = RefRelation(ahead: 0, behind: 0)
        let rows = titles(entries(target(ref: main), situation))
        #expect(Array(rows.prefix(5)) == ["# main", "Pull", "Push", "Fetch", "Set upstream ▸"])
    }

    @Test func aBranchThatIsntSetUpYetSaysSoOrWhereItsFirstPushGoes() throws {
        var situation = situation
        situation.remotes = ["fork", "origin"]
        situation.relation = RefRelation(ahead: 1, behind: 0)
        #expect(upstreamRow(entries(target(ref: feature), situation))?.value == "None")
        situation.relation = RefRelation(ahead: 1, behind: 0, pushRemote: "fork")
        #expect(upstreamRow(entries(target(ref: feature), situation))?.value == "fork")
    }

    @Test func thereIsNoChoiceWithOneRemoteOrForWhatIsntALocalBranch() {
        var situation = situation
        situation.relation = RefRelation(ahead: 1, behind: 0)
        situation.remotes = ["origin"]
        #expect(upstreamRow(entries(target(ref: feature), situation)) == nil)
        situation.remotes = ["fork", "origin"]
        #expect(upstreamRow(entries(target(ref: "refs/remotes/origin/feature"), situation)) == nil)
        #expect(upstreamRow(entries(target(ref: "refs/tags/v1"), situation)) == nil)
        #expect(upstreamRow(entries(target(), situation)) == nil)
    }

    @Test func aBranchNameInARowIsKeptApartFromTheWords() throws {
        var situation = situation
        situation.relation = RefRelation(ahead: 1, behind: 1)
        let all = entries(target(ref: feature), situation)
        guard case let .header(heading) = try #require(all.first) else { throw TestFailure() }
        #expect(heading.parts == [.branch("feature")])
        let merge = try #require(all.compactMap { entry -> RefMenu.Title? in
            if case let .command(title, _, _, _, _) = entry, title.plain.hasPrefix("Merge") { title } else { nil }
        }.first)
        #expect(merge.parts == [.text("Merge "), .branch("feature"), .text(" into "), .branch("main"), .text("…")])
    }

    @Test func hEADIsntABranchSoItIsntBold() throws {
        var situation = situation
        situation.currentBranch = nil
        let all = entries(target(), situation)
        let pick = try #require(all.compactMap { entry -> RefMenu.Title? in
            if case let .command(title, _, _, _, _) = entry, title.plain.hasPrefix("Cherry") { title } else { nil }
        }.first)
        #expect(pick.plain == "Cherry-pick into HEAD")
        #expect(!pick.parts.contains { if case .branch = $0 { true } else { false } })
    }

    struct TestFailure: Error {}

    var situation: HistoryMenu.Situation {
        HistoryMenu.Situation(currentBranch: main, head: head)
    }

    func target(ref: String? = nil, commit: ObjectID? = nil) -> HistoryMenu.Target {
        HistoryMenu.Target(commit: commit ?? self.commit, shortID: "11111111", subject: "A subject", ref: ref)
    }

    func entries(_ target: HistoryMenu.Target, _ situation: HistoryMenu.Situation, actions: HistoryMenu.Actions = HistoryMenu.Actions()) -> [RefMenu.Entry] {
        HistoryMenu.entries(for: target, in: situation, actions: actions)
    }

    // MARK: A branch that isn't checked out

    @Test func anotherBranchThatHasMovedApartCanBeMergedOrRebased() {
        var situation = situation
        situation.relation = RefRelation(ahead: 2, behind: 3)
        situation.headContains = false
        #expect(titles(entries(target(ref: feature), situation)) == [
            "# feature",
            "Check out",
            "Merge feature into main…",
            "Rebase main onto feature…",
            "Cherry-pick into main",
            "-",
            "Reset main to here…",
            "Revert…",
            "-",
            "Create ▸",
            "Copy ▸",
        ])
    }

    @Test func aBranchAheadOfHeadOffersAFastForwardOrAMerge() throws {
        var situation = situation
        situation.relation = RefRelation(ahead: 2, behind: 0)
        let rows = titles(entries(target(ref: feature), situation))
        let fastForward = try #require(rows.firstIndex(of: "Fast-forward main to feature"))
        #expect(rows.dropFirst(fastForward + 1).first == "Merge feature into main…")
        #expect(!rows.contains { $0.hasPrefix("Rebase") })
    }

    @Test func aBranchHeadAlreadyHasHasNothingToBringIn() {
        var situation = situation
        situation.relation = RefRelation(ahead: 0, behind: 4)
        situation.headContains = true
        let rows = titles(entries(target(ref: feature), situation))
        #expect(!rows.contains { $0.hasPrefix("Merge") || $0.hasPrefix("Rebase") || $0.hasPrefix("Fast-forward") || $0.hasPrefix("Cherry-Pick") })
        #expect(rows.contains("Reset main to here…"))
    }

    @Test func untilTheRelationIsReadItOffersBothWays() {
        let rows = titles(entries(target(ref: feature), situation))
        #expect(rows.contains("Merge feature into main…"))
        #expect(rows.contains("Rebase main onto feature…"))
    }

    @Test func aRemoteCopyOfTheCurrentBranchHasNothingToCheckOut() {
        var situation = situation
        situation.isRemoteCopyOfCurrentBranch = true
        situation.relation = RefRelation(ahead: 1, behind: 0)
        let rows = titles(entries(target(ref: "refs/remotes/origin/main"), situation))
        #expect(rows[0] == "# origin/main")
        #expect(!rows.contains("Check out"))
        #expect(rows.contains("Fast-forward main to origin/main"))
    }

    @Test func aBranchInAnotherWorktreeGoesThere() {
        var actions = HistoryMenu.Actions()
        actions.showOtherWorktree = {}
        let rows = titles(entries(target(ref: feature), situation, actions: actions))
        #expect(rows.contains("Show worktree"))
        #expect(!rows.contains("Check out"))
    }

    @Test func aBranchCanBePushedOrFastForwardedFromItsUpstream() throws {
        var situation = situation
        situation.relation = RefRelation(ahead: 1, behind: 1, upstream: .init(name: "refs/remotes/origin/feature", ahead: 0, behind: 2))
        var actions = HistoryMenu.Actions()
        actions.pushBranch = {}
        let all = entries(target(ref: feature), situation, actions: actions)
        let remote = try #require(submenu("Remote", in: all))
        #expect(titles(remote) == ["Push feature", "Fast-forward from origin/feature"])
        // It's behind, so git would reject a push.
        #expect(isEnabled("Push feature", in: remote) == false)
        #expect(isEnabled("Fast-forward from origin/feature", in: remote) == true)

        situation.push = .otherBranch("feature", remote: "origin", onRemote: nil)
        let pushable = try #require(submenu("Remote", in: entries(target(ref: feature), situation, actions: actions)))
        #expect(isEnabled("Push feature", in: pushable) == true)
    }

    @Test func aRemoteBranchHasNothingToPush() {
        var situation = situation
        situation.relation = RefRelation(ahead: 1, behind: 1)
        var actions = HistoryMenu.Actions()
        actions.pushBranch = {}
        #expect(submenu("Remote", in: entries(target(ref: "refs/remotes/origin/feature"), situation, actions: actions)) == nil)
    }

    // MARK: The current branch

    @Test func theCurrentBranchHasPullPushAndFetch() {
        var situation = situation
        situation.status = BranchStatus(branch: main, upstream: "refs/remotes/origin/main", ahead: 1, behind: 0, remote: "origin")
        situation.push = .toUpstream
        let all = entries(target(ref: main, commit: head), situation)
        #expect(titles(all) == ["# main", "Pull", "Push", "Fetch", "-", "Create ▸", "Copy ▸"])
        #expect(isEnabled("Pull", in: all) == false)
        #expect(isEnabled("Push", in: all) == true)
        #expect(isEnabled("Fetch", in: all) == true)
    }

    @Test func aPullThatHasToAskSaysSo() {
        var situation = situation
        situation.status = BranchStatus(branch: main, upstream: "refs/remotes/origin/main", ahead: 1, behind: 1, remote: "origin")
        let all = entries(target(ref: main, commit: head), situation)
        #expect(isEnabled("Pull…", in: all) == true)
    }

    /// Either way on is there to choose, and a rewritten branch has no plain push
    /// (decision 207).
    @Test func aDivergedBranchCanBeForcePushed() {
        var situation = situation
        var status = BranchStatus(
            branch: main, upstream: "refs/remotes/origin/main", ahead: 1, behind: 1, remote: "origin", pushRemote: "origin",
            upstreamOnRemote: "refs/heads/main"
        )
        situation.status = status
        var all = entries(target(ref: main, commit: head), situation)
        #expect(titles(all).prefix(5) == ["# main", "Pull…", "Push", "Force push with lease…", "Fetch"])
        #expect(isEnabled("Push", in: all) == false)
        #expect(isEnabled("Force push with lease…", in: all) == true)

        status.hasHadRemoteCommits = true
        situation.status = status
        all = entries(target(ref: main, commit: head), situation)
        #expect(titles(all).prefix(4) == ["# main", "Pull…", "Force push with lease…", "Fetch"])
    }

    // MARK: A commit

    @Test func aPlainCommitCanBeGoneToAppliedResetToOrReverted() {
        var situation = situation
        situation.headContains = false
        #expect(titles(entries(target(), situation)) == [
            "# 11111111",
            "Check out this commit",
            "Cherry-pick into main",
            "-",
            "Reset main to here…",
            "Revert…",
            "-",
            "Create ▸",
            "Copy ▸",
        ])
    }

    @Test func aCommitHeadHasHasNothingToCherryPick() {
        var situation = situation
        situation.headContains = true
        #expect(!titles(entries(target(), situation)).contains("Cherry-pick into main"))
    }

    @Test func theCommitHeadIsOnHasNowhereToGo() {
        let rows = titles(entries(target(commit: head), situation))
        #expect(!rows.contains("Check out this commit"))
        #expect(!rows.contains("Reset main to here…"))
        #expect(rows.contains("Revert…"))
    }

    @Test func aDetachedHeadHasNoBranchToReset() {
        var situation = situation
        situation.currentBranch = nil
        situation.headContains = false
        let rows = titles(entries(target(), situation))
        #expect(rows.contains("Cherry-pick into HEAD"))
        #expect(!rows.contains { $0.hasPrefix("Reset") })
    }

    @Test func aTagActsOnItsCommitAndCanCopyItsName() throws {
        var situation = situation
        situation.headContains = false
        let all = entries(target(ref: "refs/tags/v1"), situation)
        #expect(titles(all).first == "# v1")
        #expect(titles(all).contains("Check out this commit"))
        #expect(!titles(all).contains { $0.hasPrefix("Merge") })
        #expect(titles(try #require(submenu("Copy", in: all))) == ["Hash", "Subject", "Tag name"])
    }

    @Test func aTagIsPushedFromRemoteToWhereItWouldGo() throws {
        var situation = situation
        situation.tagRemote = "origin"
        var pushed = 0
        var actions = HistoryMenu.Actions()
        actions.pushTag = { pushed += 1 }
        let all = entries(target(ref: "refs/tags/v1"), situation, actions: actions)
        #expect(titles(all).suffix(3) == ["Create ▸", "Remote ▸", "Copy ▸"])
        let remote = try #require(submenu("Remote", in: all))
        #expect(titles(remote) == ["Push to origin"])
        for case let .command(_, _, _, _, action) in remote { action() }
        #expect(pushed == 1)
    }

    @Test func aTagWithNoRemoteToGoToHasNoRemoteRow() {
        #expect(submenu("Remote", in: entries(target(ref: "refs/tags/v1"), situation)) == nil)
    }

    @Test func onlyATagIsPushedAsATag() {
        var situation = situation
        situation.tagRemote = "origin"
        #expect(submenu("Remote", in: entries(target(), situation)) == nil)
        #expect(submenu("Remote", in: entries(target(ref: "refs/remotes/origin/feature"), situation)) == nil)
    }

    @Test func aTagsRemoteRowWaitsForWhatsRunning() {
        var situation = situation
        situation.tagRemote = "origin"
        situation.isBusy = true
        let all = entries(target(ref: "refs/tags/v1"), situation)
        let isEnabled = all.compactMap { entry -> Bool? in
            if case let .submenu(title, _, enabled, _) = entry, title.plain == "Remote" { enabled } else { nil }
        }
        #expect(isEnabled == [false])
    }

    // MARK: What's in the groups

    @Test func createOffersABranchAWorktreeAndATag() throws {
        let all = entries(target(), situation)
        #expect(titles(try #require(submenu("Create", in: all))) == ["Branch here…", "Worktree here…", "Tag here…"])
    }

    /// In a repository jj shares, a new folder is a jj workspace, made from
    /// the sidebar or the tabs (decision 146).
    @Test func aGitWorktreeInARepositoryJJSharesCantMakeAWorktree() throws {
        var situation = situation
        situation.makesJJWorkspaces = true
        let all = entries(target(), situation)
        #expect(titles(try #require(submenu("Create", in: all))) == ["Branch here…", "Tag here…"])
    }

    @Test func copyHasTheFullHash() throws {
        var copied: [String] = []
        var actions = HistoryMenu.Actions()
        actions.copy = { copied.append($0) }
        let all = entries(target(ref: feature), situation, actions: actions)
        let copy = try #require(submenu("Copy", in: all))
        #expect(titles(copy) == ["Hash", "Subject", "Branch name"])
        for case let .command(_, _, _, _, action) in copy { action() }
        #expect(copied == [commit.hex, "A subject", "feature"])
    }

    @Test func replayHasAGroupOfItsOwnBetweenReviewAndDelete() {
        var situation = situation
        situation.reviewBase = "main"
        var actions = HistoryMenu.Actions()
        actions.replay = {}
        actions.delete = HistoryMenu.Delete(title: "Delete…", isEnabled: true) {}
        let rows = titles(entries(target(ref: feature), situation, actions: actions))
        #expect(rows.suffix(7) == ["Create ▸", "Copy ▸", "Review against main", "-", "Replay history", "-", "Delete…"])
    }

    @Test func withNothingToDeleteReplayIsTheLastGroup() {
        var situation = HistoryMenu.Situation(currentBranch: feature, head: head)
        situation.reviewBase = "main"
        situation.status = BranchStatus(branch: feature, upstream: "refs/remotes/origin/feature", ahead: 1, behind: 0, remote: "origin")
        var actions = HistoryMenu.Actions()
        actions.replay = {}
        let rows = titles(entries(target(ref: feature, commit: head), situation, actions: actions))
        #expect(rows == ["# feature", "Pull", "Push", "Fetch", "-", "Create ▸", "Copy ▸", "Review against main", "-", "Replay history"])
    }

    @Test func withoutAReplayThereIsNoGroupForIt() {
        var actions = HistoryMenu.Actions()
        actions.delete = HistoryMenu.Delete(title: "Delete…", isEnabled: true) {}
        let rows = titles(entries(target(ref: feature), situation, actions: actions))
        #expect(rows.suffix(4) == ["Create ▸", "Copy ▸", "-", "Delete…"])
    }

    @Test func aLocalBranchCanBeRenamedNextToDeletingIt() {
        var renamed = 0
        var actions = HistoryMenu.Actions()
        actions.rename = { renamed += 1 }
        actions.delete = HistoryMenu.Delete(title: "Delete…", isEnabled: true) {}
        let all = entries(target(ref: feature), situation, actions: actions)
        #expect(titles(all).suffix(4) == ["Copy ▸", "-", "Rename…", "Delete…"])
        for case let .command(name, _, _, _, action) in all where name.plain == "Rename…" { action() }
        #expect(renamed == 1)
    }

    @Test func renamingWaitsForWhatsRunning() {
        var situation = situation
        situation.isBusy = true
        var actions = HistoryMenu.Actions()
        actions.rename = {}
        #expect(isEnabled("Rename…", in: entries(target(ref: feature), situation, actions: actions)) == false)
    }

    // MARK: A row that stands for remotes' copies too (decision 135)

    @Test func eachRemotesCopyIsDeletedFromARowOfItsOwnAfterTheBranch() {
        var deleted: [String] = []
        var actions = HistoryMenu.Actions()
        actions.delete = HistoryMenu.Delete(title: "Delete branch", isEnabled: true) {}
        actions.deleteFromRemotes = ["origin", "upstream"].map { remote in
            HistoryMenu.Delete(title: "Delete from \(remote)…", isEnabled: true) { deleted.append(remote) }
        }
        let all = entries(target(ref: feature), situation, actions: actions)
        #expect(titles(all).suffix(4) == ["-", "Delete branch", "Delete from origin…", "Delete from upstream…"])
        for case let .command(name, isDestructive, _, _, action) in all where name.plain.hasPrefix("Delete from") {
            #expect(isDestructive)
            action()
        }
        #expect(deleted == ["origin", "upstream"])
    }

    @Test func aBranchOnTwoRemotesAsksWhichToCheckOutFrom() throws {
        var checkedOut: [String] = []
        var actions = HistoryMenu.Actions()
        actions.checkOutFrom = ["origin/release", "upstream/release"].map { name in
            HistoryMenu.Choice(title: name) { checkedOut.append(name) }
        }
        let all = entries(target(ref: "refs/remotes/origin/release"), situation, actions: actions)
        #expect(!titles(all).contains("Check out"))
        let choices = try #require(all.compactMap { entry -> [RefMenu.Entry]? in
            if case let .submenu(title, _, isEnabled, entries) = entry, title.plain == "Check out from", isEnabled { entries } else { nil }
        }.first)
        #expect(titles(choices) == ["origin/release", "upstream/release"])
        for case let .command(_, _, _, _, action) in choices { action() }
        #expect(checkedOut == ["origin/release", "upstream/release"])
    }

    @Test func checkingOutFromARemoteWaitsLikeCheckingOut() {
        var situation = situation
        situation.canChange = false
        var actions = HistoryMenu.Actions()
        actions.checkOutFrom = [HistoryMenu.Choice(title: "origin/release") {}, HistoryMenu.Choice(title: "upstream/release") {}]
        let all = entries(target(ref: "refs/remotes/origin/release"), situation, actions: actions)
        let isEnabled = all.compactMap { entry -> Bool? in
            if case let .submenu(title, _, isEnabled, _) = entry, title.plain == "Check out from" { isEnabled } else { nil }
        }
        #expect(isEnabled == [false])
    }

    @Test func onlyALocalBranchCanBeRenamed() {
        var actions = HistoryMenu.Actions()
        actions.rename = {}
        for ref in ["refs/remotes/origin/feature", "refs/tags/v1"] {
            #expect(!titles(entries(target(ref: ref), situation, actions: actions)).contains("Rename…"), "\(ref)")
        }
    }

    @Test func whatMovesHeadWaitsForWhatsRunningButCopyDoesnt() {
        var situation = situation
        situation.canChange = false
        situation.isBusy = true
        situation.headContains = false
        let all = entries(target(ref: feature), situation)
        for title in ["Check out", "Merge feature into main…", "Rebase main onto feature…", "Cherry-pick into main", "Reset main to here…", "Revert…"] {
            #expect(isEnabled(title, in: all) == false, "\(title)")
        }
        var copyIsEnabled = false
        for case let .submenu(name, _, enabled, _) in all where name.plain == "Copy" { copyIsEnabled = enabled }
        #expect(copyIsEnabled)
    }

    @Test func nothingRunsForAPartwayWorktreeButCreateStillDoes() {
        var situation = situation
        situation.canChange = false
        situation.headContains = false
        let all = entries(target(), situation)
        #expect(isEnabled("Cherry-pick into main", in: all) == false)
        var createIsEnabled = false
        for case let .submenu(name, _, enabled, _) in all where name.plain == "Create" { createIsEnabled = enabled }
        #expect(createIsEnabled)
    }

    // MARK: A jj workspace

    var jjSituation: HistoryMenu.Situation {
        HistoryMenu.Situation(head: head, isJJ: true)
    }

    /// Where git's menu has Check out, a change in a jj workspace has a new
    /// change on it and editing it, each only where the model says it can
    /// (decision 149).
    @Test func aJJChangeStartsANewChangeOrIsEdited() {
        var ran: [String] = []
        var actions = HistoryMenu.Actions()
        actions.newChange = { ran.append("new") }
        actions.editChange = { ran.append("edit") }
        actions.canRunJJ = true
        let all = entries(target(), jjSituation, actions: actions)
        #expect(titles(all) == ["# 11111111", "New change here", "Edit this change", "-", "Copy ▸"])
        for case let .command(_, _, _, _, action) in all { action() }
        #expect(ran == ["new", "edit"])

        actions.editChange = nil
        #expect(titles(entries(target(), jjSituation, actions: actions)) == ["# 11111111", "New change here", "-", "Copy ▸"])
        actions.newChange = nil
        #expect(titles(entries(target(), jjSituation, actions: actions)) == ["# 11111111", "Copy ▸"])
    }

    /// On a bookmark, the new change is on the bookmark, by jj's name for it,
    /// before tracking it.
    @Test func aJJBookmarkStartsANewChangeOnItByName() throws {
        var actions = HistoryMenu.Actions()
        actions.newChange = {}
        actions.track = [HistoryMenu.Choice(title: "main@origin") {}]
        actions.canRunJJ = true
        let all = entries(target(ref: "refs/remotes/origin/main"), jjSituation, actions: actions)
        #expect(titles(all) == ["# main@origin", "New change on main@origin", "-", "Track main@origin", "-", "Copy ▸"])
        let row = try #require(all.compactMap { entry -> RefMenu.Title? in
            if case let .command(title, _, _, _, _) = entry, title.plain.hasPrefix("New") { title } else { nil }
        }.first)
        #expect(row.parts.contains(.branch("main@origin")))
        // A tag's is on its commit.
        #expect(titles(entries(target(ref: "refs/tags/v1"), jjSituation, actions: actions)).contains("New change here"))
    }

    /// A change makes a bookmark on it or moves one there, after tracking a
    /// remote's bookmark, each bookmark by its name in bold (decision 158).
    @Test func aJJChangeMakesOrMovesABookmark() throws {
        var ran: [String] = []
        var actions = HistoryMenu.Actions()
        actions.newChange = {}
        actions.track = [HistoryMenu.Choice(title: "main@origin") { ran.append("track") }]
        actions.newBookmark = { ran.append("new") }
        actions.moveBookmark = ["feature", "main"].map { name in HistoryMenu.Choice(title: name) { ran.append("move " + name) } }
        actions.canRunJJ = true
        let all = entries(target(ref: "refs/remotes/origin/main"), jjSituation, actions: actions)
        #expect(titles(all) == [
            "# main@origin", "New change on main@origin", "-",
            "Track main@origin", "New bookmark here…", "Move bookmark here ▸", "-",
            "Copy ▸",
        ])
        let move = try #require(submenu("Move bookmark here", in: all))
        #expect(titles(move) == ["feature", "main"])
        for case let .command(title, _, isEnabled, _, action) in move {
            #expect(title.parts == [.branch(title.plain)])
            #expect(isEnabled)
            action()
        }
        for case let .command(title, _, _, _, action) in all where title.plain != "New change on main@origin" { action() }
        #expect(ran == ["move feature", "move main", "track", "new"])

        // Nothing to move leaves only New bookmark here….
        actions.track = []
        actions.moveBookmark = []
        #expect(titles(entries(target(), jjSituation, actions: actions)) == ["# 11111111", "New change here", "-", "New bookmark here…", "-", "Copy ▸"])

        // Both wait for what's running.
        actions.canRunJJ = false
        actions.moveBookmark = [HistoryMenu.Choice(title: "feature") {}]
        let waiting = entries(target(), jjSituation, actions: actions)
        #expect(isEnabled("New bookmark here…", in: waiting) == false)
        var moveIsEnabled: Bool?
        for case let .submenu(name, _, enabled, _) in waiting where name.plain == "Move bookmark here" { moveIsEnabled = enabled }
        #expect(moveIsEnabled == false)
    }

    @Test func jjsRowsWaitForWhatsRunning() {
        var actions = HistoryMenu.Actions()
        actions.newChange = {}
        actions.editChange = {}
        let all = entries(target(), jjSituation, actions: actions)
        #expect(isEnabled("New change here", in: all) == false)
        #expect(isEnabled("Edit this change", in: all) == false)
        actions.rebaseOnto = {}
        actions.deleteBookmark = {}
        let bookmark = entries(target(ref: "refs/heads/feature"), jjSituation, actions: actions)
        #expect(isEnabled("Rebase onto feature", in: bookmark) == false)
        #expect(isEnabled("Delete bookmark…", in: bookmark) == false)
    }

    /// Rebasing onto a change goes with the rows that move the working copy,
    /// named by the bookmark it's on, and deleting the bookmark is last, as
    /// git's Delete is (decision 151).
    @Test func aJJBookmarkRebasesOntoItOrIsDeleted() throws {
        var ran: [String] = []
        var actions = HistoryMenu.Actions()
        actions.newChange = { ran.append("new") }
        actions.rebaseOnto = { ran.append("rebase") }
        actions.deleteBookmark = { ran.append("delete") }
        actions.replay = {}
        actions.canRunJJ = true
        let all = entries(target(ref: "refs/heads/feature"), jjSituation, actions: actions)
        #expect(titles(all) == ["# feature", "New change on feature", "Rebase onto feature", "-", "Copy ▸", "-", "Replay history", "-", "Delete bookmark…"])
        let rebase = try #require(all.compactMap { entry -> RefMenu.Title? in
            if case let .command(title, _, _, _, _) = entry, title.plain.hasPrefix("Rebase") { title } else { nil }
        }.first)
        #expect(rebase.parts.contains(.branch("feature")))
        for case let .command(title, isDestructive, _, _, action) in all where title.plain != "Replay history" {
            #expect(isDestructive == (title.plain == "Delete bookmark…"))
            action()
        }
        #expect(ran == ["new", "rebase", "delete"])

        // A change with no bookmark is rebased onto by itself.
        actions.deleteBookmark = nil
        #expect(titles(entries(target(), jjSituation, actions: actions)).contains("Rebase onto this change"))
    }
}
