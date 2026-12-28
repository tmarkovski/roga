import Foundation
import GitCore
import GitRunner
import MenuUI
import RepositoryEngine
import SwiftUI
import TestSupport
import Testing
@testable import RogaUI

/// How the refs card orders and narrows its lists, and how selecting a ref
/// reaches history.
@Suite(.timeLimit(.minutes(1)))
struct RefsModelTests {
    let id = ObjectID(hex: "da9ff97390adfc8a4a4b4c0f0a1481c9084145d5")!

    func branch(_ name: String, date: Int64? = nil) -> BranchDetails {
        BranchDetails(name: "refs/heads/" + name, tip: id, date: date)
    }

    func tag(_ name: String, date: Int64? = nil) -> TagDetails {
        TagDetails(name: "refs/tags/" + name, commit: id, date: date)
    }

    func remoteBranch(_ name: String, on remote: String = "origin", date: Int64? = nil) -> RemoteBranchDetails {
        RemoteBranchDetails(name: "refs/remotes/\(remote)/" + name, shortName: name, tip: id, date: date)
    }

    @Test func byNameTheCurrentBranchComesFirstAndNumbersCountAsNumbers() {
        let details = RefDetails(
            currentBranch: "refs/heads/main",
            branches: [branch("agent-10"), branch("agent-9"), branch("main"), branch("Zed"), branch("apple")]
        )
        #expect(RefsModel.sorted(details, by: .name).branches.map(\.shortName) == ["main", "agent-9", "agent-10", "apple", "Zed"])
    }

    @Test func byNameTagsGoFromTheLatestVersion() {
        let details = RefDetails(tags: [tag("v0.9"), tag("v0.10"), tag("v0.1")])
        #expect(RefsModel.sorted(details, by: .name).tags.map(\.shortName) == ["v0.10", "v0.9", "v0.1"])
    }

    @Test func byDateEverythingGoesFromTheLatest() {
        let details = RefDetails(
            currentBranch: "refs/heads/old",
            branches: [branch("new", date: 3), branch("old", date: 1), branch("middle", date: 2), branch("unknown")],
            remotes: [RemoteDetails(name: "origin", branches: [remoteBranch("a", date: 1), remoteBranch("b", date: 2)])],
            tags: [tag("v1", date: 1), tag("v2", date: 2), tag("undated")]
        )
        let sorted = RefsModel.sorted(details, by: .date)
        #expect(sorted.branches.map(\.shortName) == ["old", "new", "middle", "unknown"])
        #expect(sorted.remotes[0].branches.map(\.shortName) == ["b", "a"])
        #expect(sorted.tags.map(\.shortName) == ["v2", "v1", "undated"])
    }

    /// Only branches whose row under Only on remotes says `merged` go with the
    /// button on its heading (decision 209).
    @Test func deletesMergedBranchesOnlyFromRemotesThatHaveThemAlone() {
        func merged(_ name: String, on remote: String = "origin", onlyHere: Bool = false) -> RemoteBranchDetails {
            var branch = remoteBranch(name, on: remote)
            branch.isMerged = true
            branch.isMergedOnRemote = !onlyHere
            return branch
        }
        var tracking = branch("tracking")
        tracking.upstream = "refs/remotes/origin/tracked"
        let details = RefDetails(
            branches: [tracking, branch("same")],
            remotes: [
                RemoteDetails(name: "fork", address: "fork.example.com", branches: [merged("both", on: "fork"), remoteBranch("one-of-two", on: "fork")]),
                RemoteDetails(name: "origin", address: "origin.example.com", branches: [
                    merged("zed"), merged("both"), merged("one-of-two"), merged("same"), merged("tracked"), remoteBranch("open"),
                    merged("not-pushed", onlyHere: true),
                ]),
            ]
        )
        #expect(RefsModel.deletableMergedOnRemotes(in: details).map(\.name) == [
            "refs/remotes/fork/both", "refs/remotes/origin/both", "refs/remotes/origin/zed",
        ])
    }

    @Test func tagsAndStashesGoAwayWhenThereAreNoneAndAFilterHidesAnyEmptySection() {
        for section in [RefsModel.Section.tags, .stashes] {
            #expect(!section.isShown(count: 0, isFiltering: false))
            #expect(section.isShown(count: 1, isFiltering: false))
        }
        #expect(RefsModel.Section.branches.isShown(count: 0, isFiltering: false))
        for section in RefsModel.Section.allCases {
            #expect(!section.isShown(count: 0, isFiltering: true))
            #expect(section.isShown(count: 1, isFiltering: true))
        }
    }

    @Test func aHeadersTooltipSaysHowManyInWords() {
        #expect(RefsModel.Section.branches.counted(1) == "1 branch")
        #expect(RefsModel.Section.branches.counted(1_200) == "1,200 branches")
        #expect(RefsModel.Section.stashes.counted(2) == "2 stashes")
        #expect(RefsModel.Section.tags.counted(0) == "0 tags")
        #expect(RefsModel.Section.submodules.counted(3) == "3 submodules")
    }

    @Test func theMoreMenuSaysHowRefsAreSortedInASubmenu() {
        var sorted: [RefsModel.Sort] = []
        let entries = RefsCard.moreMenu(sort: .date, setSort: { sorted.append($0) }, collapseAll: {}, expandAll: {})
        guard case let .submenu(title, value, _, options) = entries.first else {
            Issue.record("Sorting comes first, in a submenu.")
            return
        }
        #expect(title.plain == "Sort by")
        #expect(value == "Date")
        let choices = options.compactMap { entry -> (String, Bool)? in
            if case let .option(title, isChecked, _) = entry { (title.plain, isChecked) } else { nil }
        }
        #expect(choices.map { $0.0 } == ["Name", "Date"])
        #expect(choices.map { $0.1 } == [false, true])
        if case let .option(_, _, action) = options[0] { action() }
        #expect(sorted == [.name])
    }

    @Test func theRemotesMenuHasEachRemoteWithItsAddress() {
        var edited: [String] = []
        var removed: [String] = []
        let remotes = [
            RemoteDetails(name: "origin", address: "example.com/tide/line.git", place: "example.com", branches: []),
            RemoteDetails(name: "old", address: nil, branches: []),
        ]
        let entries = RefsCard.remoteEntries(remotes, isBusy: false, add: {}, edit: { edited.append($0.name) }, remove: { removed.append($0.name) })
        guard case let .submenu(title, place, isEnabled, commands) = entries[0],
              case let .header(address) = commands[0],
              case let .command(edit, _, editIsEnabled, _, editAction) = commands[1],
              case let .command(remove, isDestructive, _, _, action) = commands[2]
        else {
            Issue.record("A remote opens its own menu.")
            return
        }
        #expect(title.plain == "origin")
        #expect(place == "example.com")
        #expect(isEnabled)
        #expect(address.plain == "example.com/tide/line.git")
        #expect(edit.plain == "Edit…")
        #expect(editIsEnabled)
        editAction()
        #expect(edited == ["origin"])
        #expect(remove.plain == "Remove…")
        #expect(isDestructive)
        action()
        #expect(removed == ["origin"])
        // Neither works while git is busy.
        let busy = RefsCard.remoteEntries(remotes, isBusy: true, add: {}, edit: { _ in }, remove: { _ in })
        if case let .submenu(_, _, _, commands) = busy[0] {
            #expect(commands.dropFirst().allSatisfy { if case let .command(_, _, isEnabled, _, _) = $0 { !isEnabled } else { false } })
        }
        // git can't remove one that only has branches left.
        guard case let .submenu(_, value, isEnabled, _) = entries[1] else {
            Issue.record("A remote that isn't configured has a row too.")
            return
        }
        #expect(value == "Configuration missing")
        #expect(!isEnabled)
        guard case let .command(add, _, _, _, _) = entries.last else {
            Issue.record("Adding a remote comes last.")
            return
        }
        #expect(add.plain == "Add remote…")
        #expect(RefsCard.remoteEntries([], isBusy: false, add: {}, edit: { _ in }, remove: { _ in }).count == 1)
    }

    @Test(arguments: [
        (1, 0, "1 ahead of main"),
        (0, 2, "2 behind main"),
        (3, 2, "3 ahead, 2 behind main"),
        (0, 0, "up to date with main"),
    ])
    func describesHowFarABranchIs(ahead: Int, behind: Int, summary: String) {
        #expect(BranchComparison(other: "main", ahead: ahead, behind: behind).summary == summary)
    }

    @Test func closingTheCardListsEverythingAgainTheNextTime() async throws {
        let (model, _) = try await makeModel()
        #expect(model.refs.card == nil)

        model.openRefs()
        #expect(model.refs.card == .branch)

        model.refs.filter = "login"
        model.refs.closeCard()
        #expect(model.refs.card == nil)
        #expect(model.refs.filter.isEmpty)
    }

    // MARK: Worktrees (decision 176)

    private func worktree(_ name: String, branch: String? = nil, isMain: Bool = false, files: Int = 0, agent: AgentLine? = nil) -> LiveWorktree {
        let worktree = Worktree(path: "/code/\(name)", head: ObjectID(hex: String(repeating: "a", count: 40)), branch: branch.map { "refs/heads/" + $0 }, isMain: isMain)
        return LiveWorktree(facts: WorktreeFacts(worktree: worktree, uncommittedFiles: files), agent: agent)
    }

    @Test func worktreesThatNeedSomeoneComeFirst() {
        let worktrees = [
            worktree("tideline", branch: "main", isMain: true),
            worktree("maps", branch: "offline-maps", files: 2),
            worktree("review"),
        ]
        #expect(RefsModel.worktreeRows(worktrees, in: nil).map(\.id) == ["/code/maps", "/code/tideline", "/code/review"])
        // Its branch's name finds it, and so does its folder's.
        #expect(RefsModel.worktreeRows(worktrees, in: nil, filter: "OFFLINE").map(\.id) == ["/code/maps"])
        #expect(RefsModel.worktreeRows(worktrees, in: nil, filter: "revi").map(\.id) == ["/code/review"])
    }

    @Test func aRepositoryWithOneWorktreeListsItsBranchAmongTheBranches() {
        #expect(RefsModel.worktreeRows([worktree("tideline", branch: "main", isMain: true)], in: nil).isEmpty)
        #expect(RefsModel.Section.branches.title(isJJ: false) == "Branches")
        #expect(RefsModel.Section.branches.title(isJJ: false, besideWorktrees: true) == "Not in a worktree")
        #expect(RefsModel.Section.branches.title(isJJ: true, besideWorktrees: true) == "Bookmarks")
    }

    @Test func aWorktreesBranchHasNoRowAmongTheOthers() async throws {
        let (model, _) = try await makeModel()
        await model.refs.load()
        let rows = try #require(model.refs.branchRows(sort: .name, collapsed: [], besides: ["refs/heads/main"]))
        #expect(rows.localLines.map(\.name) == ["refs/heads/feature"])
        // With every branch in a worktree, the heading goes.
        #expect(!RefsModel.Section.branches.isShown(count: 0, isFiltering: false, besideWorktrees: true))
        #expect(RefsModel.Section.branches.isShown(count: 0, isFiltering: false))
    }

    func makeModel() async throws -> (RepositoryModel, String) {
        let repository = try await Fixture.repository("basic")
        let session = try await RepositorySession.open(containing: repository, git: try await TestGit.make())
        return (RepositoryModel(session: session, worktree: repository, keepsCommitGraphCurrent: { false }), repository)
    }

    @Test func loadsTheListsAndKeepsThemWhileReadingThemAgain() async throws {
        let (model, _) = try await makeModel()
        #expect(model.refs.content == .loading)
        #expect(model.refs.shown(sort: .name) == nil)

        await model.refs.load()
        let details = try #require(model.refs.shown(sort: .name))
        #expect(!details.branches.isEmpty)

        // Sorting again gives the same, and another order doesn't lose it.
        #expect(model.refs.shown(sort: .name) == details)
        #expect(model.refs.shown(sort: .date) != nil)
        await model.refs.load()
        #expect(model.refs.shown(sort: .name) == details)
    }

    @Test func aFailureSaysSoRatherThanShowingNoRefs() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "roga-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let repository = folder.path(percentEncoded: false)
        TemporaryFolders.forThisTest.add(repository)
        let git = try await TestGit.make()
        try await git.run(GitCommand("init", "--quiet", in: repository))
        let session = try await RepositorySession.open(containing: repository, git: git)
        let refs = RefsModel(session: session, worktree: repository + "/not-a-folder")

        await refs.load()
        guard case .failed(let message) = refs.content else {
            Issue.record("Expected a failure, got \(refs.content)")
            return
        }
        #expect(!message.isEmpty)
        #expect(refs.shown(sort: .name) == nil)
    }

    // MARK: Picking branches (decision 121)

    @Test func commandClickPicksTheSelectedBranchAlongWithTheOneClicked() async throws {
        let (model, _) = try await makeModel()
        let refs = model.refs
        refs.select(ref: "refs/heads/a")
        #expect(refs.pick(toggling: "refs/heads/b", selected: "refs/heads/a"))
        #expect(refs.picked == ["refs/heads/a", "refs/heads/b"])
        #expect(refs.selectedRef == "refs/heads/b")

        #expect(refs.pick(toggling: "refs/heads/c", selected: nil))
        #expect(refs.picked == ["refs/heads/a", "refs/heads/b", "refs/heads/c"])

        // Leaving one out, then another, leaves one selected row and nothing picked.
        #expect(!refs.pick(toggling: "refs/heads/c", selected: nil))
        #expect(refs.picked == ["refs/heads/a", "refs/heads/b"])
        #expect(!refs.pick(toggling: "refs/heads/b", selected: nil))
        #expect(refs.picked.isEmpty)
        #expect(refs.selectedRef == "refs/heads/a")
    }

    @Test func shiftClickPicksTheRowsFromTheLastOneClicked() async throws {
        let (model, _) = try await makeModel()
        let refs = model.refs
        let rows = ["refs/heads/a", "refs/heads/b", "refs/heads/c", "refs/heads/d"]
        refs.select(ref: "refs/heads/b")
        refs.pick(through: "refs/heads/d", in: rows, selected: "refs/heads/b")
        #expect(refs.picked == ["refs/heads/b", "refs/heads/c", "refs/heads/d"])
        #expect(refs.selectedRef == "refs/heads/d")

        // Another Shift-click goes from the same place.
        refs.pick(through: "refs/heads/a", in: rows, selected: nil)
        #expect(refs.picked == ["refs/heads/a", "refs/heads/b"])
    }

    @Test func aPlainClickTheKeyboardOrTheFilterLetGoOfWhatsPicked() async throws {
        let (model, _) = try await makeModel()
        let refs = model.refs
        let pickTwo = {
            refs.select(ref: "refs/heads/a")
            refs.pick(toggling: "refs/heads/b", selected: "refs/heads/a")
            #expect(refs.picked.count == 2)
        }
        pickTwo()
        refs.select(ref: "refs/heads/c")
        #expect(refs.picked.isEmpty)
        pickTwo()
        refs.step(to: "refs/heads/c")
        #expect(refs.picked.isEmpty)
        pickTwo()
        refs.filter = "a"
        #expect(refs.picked.isEmpty)
        #expect(refs.selectedRef == "refs/heads/b")
    }

    /// The `basic` repository has `main` and `feature`.
    @Test func aPickedBranchThatsGoneIsLetGo() async throws {
        let (model, _) = try await makeModel()
        let refs = model.refs
        refs.select(ref: "refs/heads/main")
        refs.pick(toggling: "refs/heads/feature", selected: "refs/heads/main")
        refs.pick(toggling: "refs/heads/gone", selected: nil)
        #expect(refs.picked.count == 3)
        await refs.load()
        #expect(refs.picked == ["refs/heads/main", "refs/heads/feature"])
    }

    @Test func selectingARefSelectsItsCommitInHistory() async throws {
        let (model, _) = try await makeModel()
        await model.load()
        await model.refs.load()
        let details = try #require(model.refs.shown(sort: .name))
        let branch = try #require(details.branches.first)

        model.select(ref: branch.name, commit: branch.tip)
        #expect(model.refs.selectedRef == branch.name)
        #expect(model.selectedCommit.id == branch.tip)
        #expect(model.selectedRow != nil)

        // Stepping with the keyboard says so, for scrolling to the row.
        let steps = model.refs.selectionSteps
        model.refs.step(to: branch.name)
        #expect(model.refs.selectionSteps == steps + 1)
    }

    @Test func readsTheListsAgainWhenRogaBecomesActiveOrOnReload() async throws {
        let (model, _) = try await makeModel()
        let checks = model.refsChecks
        model.becameActive()
        #expect(model.refsChecks == checks + 1)
        model.check?.cancel()
        model.reload()
        #expect(model.refsChecks == checks + 2)
    }
}
