import Foundation
import GitCore
import GitRunner
import MenuUI
import RepositoryEngine
import SwiftUI
import TestSupport
import Testing
@testable import RogaUI

/// How the refs panel orders and narrows its lists, and how selecting a ref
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

    @Test func tagsAndStashesGoAwayWhenThereAreNoneAndAFilterHidesAnyEmptySection() {
        for section in [RefsModel.Section.tags, .stashes] {
            #expect(!section.isShown(count: 0, isFiltering: false))
            #expect(section.isShown(count: 1, isFiltering: false))
        }
        for section in [RefsModel.Section.branches, .remotes] {
            #expect(section.isShown(count: 0, isFiltering: false))
        }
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

    @Test func thePanelsMenuSaysHowRefsAreSortedInASubmenu() {
        var sorted: [RefsModel.Sort] = []
        var isHidden = false
        let entries = RefsPanel.panelMenu(sort: .date, setSort: { sorted.append($0) }, filter: {}, collapseAll: {}, expandAll: {}, hide: { isHidden = true })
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
        for case let .command(title, _, _, shortcut, action) in entries where title.plain == "Hide refs" {
            #expect(shortcut == RefMenu.Shortcut("i", modifiers: [.control, .command]))
            action()
        }
        #expect(isHidden)
    }

    @Test func aFilterNarrowsEverySectionAndIgnoresCase() {
        let details = RefDetails(
            branches: [branch("agent/fix-login"), branch("main")],
            remotes: [
                RemoteDetails(name: "origin", branches: [remoteBranch("main"), remoteBranch("agent/LOGIN")]),
                RemoteDetails(name: "login-mirror", branches: [remoteBranch("main")]),
                RemoteDetails(name: "fork", branches: [remoteBranch("main")]),
            ],
            tags: [tag("login-1.0"), tag("v2")],
            stashes: [
                StashDetails(position: 0, commit: id, message: "On main: Try another LOGIN flow"),
                StashDetails(position: 1, commit: id, message: "WIP on main"),
            ]
        )
        let filtered = RefsModel.filtered(details, by: "login")
        // The branches all stay, since their rows match by their copies'
        // names too, which `branchRows` sees to (decision 135).
        #expect(filtered.branches == details.branches)
        // A remote's row has no branches under it any more, so it stays only
        // when its own name matches.
        #expect(filtered.remotes.map(\.name) == ["login-mirror"])
        #expect(filtered.tags.map(\.shortName) == ["login-1.0"])
        #expect(filtered.stashes.map(\.position) == [0])

        #expect(RefsModel.filtered(details, by: "") == details)
    }

    /// Branch rows as text: a folder as its name with a slash, how many
    /// branches are under it and whether it's closed, and a branch as its
    /// title, each indented by how many folders it's in.
    func outline<Branch>(_ rows: [BranchRow<Branch>]) -> [String] {
        rows.map { row in
            let indent = String(repeating: "  ", count: row.depth)
            switch row.content {
            case .folder(_, let name, let count, let isCollapsed):
                return indent + name + "/ \(count)" + (isCollapsed ? " closed" : "")
            case .branch(_, let title):
                return indent + title
            }
        }
    }

    func rows(_ branches: [BranchDetails], current: String? = nil, sort: RefsModel.Sort = .name, collapsed: Set<String> = []) -> [BranchRow<BranchDetails>] {
        RefsModel.rows(of: branches, under: Ref.branchPrefix, current: current, sort: sort, collapsed: collapsed)
    }

    @Test func eachPartOfANameBeforeASlashIsAFolder() {
        let rows = rows([branch("tm/sidebar-second-line"), branch("tm/commit-experience"), branch("main"), branch("a/b/c"), branch("fix/login")])
        // By name, folders come before the other branches.
        #expect(outline(rows) == [
            "a/ 1",
            "  b/ 1",
            "    c",
            "fix/ 1",
            "  login",
            "tm/ 2",
            "  commit-experience",
            "  sidebar-second-line",
            "main",
        ])
        // A folder goes by what the full names in it start with, which no
        // branch's name can be.
        #expect(rows.map(\.id) == [
            "refs/heads/a/",
            "refs/heads/a/b/",
            "refs/heads/a/b/c",
            "refs/heads/fix/",
            "refs/heads/fix/login",
            "refs/heads/tm/",
            "refs/heads/tm/commit-experience",
            "refs/heads/tm/sidebar-second-line",
            "refs/heads/main",
        ])
    }

    @Test func theCurrentBranchComesFirstBesideItsNeighbors() {
        let branches = [branch("tm/a"), branch("tm/b"), branch("main"), branch("develop")]
        #expect(outline(rows(branches, current: "refs/heads/tm/b")) == ["tm/ 2", "  b", "  a", "develop", "main"])
        #expect(outline(rows(branches, current: "refs/heads/main")) == ["main", "tm/ 2", "  a", "  b", "develop"])
        #expect(outline(rows(branches, current: "refs/heads/main", sort: .date)) == ["main", "develop", "tm/ 2", "  a", "  b"])
    }

    @Test func byDateAFolderGoesAtTheDateOfItsLatestBranch() {
        let branches = [
            branch("tm/old", date: 1),
            branch("tm/new", date: 5),
            branch("develop", date: 3),
            branch("fix/login", date: 2),
            branch("undated"),
            branch("wip/undated"),
        ]
        #expect(outline(rows(branches, sort: .date)) == [
            "tm/ 2",
            "  new",
            "  old",
            "develop",
            "fix/ 1",
            "  login",
            "undated",
            "wip/ 1",
            "  undated",
        ])
    }

    @Test func aClosedFolderHidesWhatsInIt() {
        let rows = rows(
            [branch("a/b/c"), branch("a/d"), branch("tm/x"), branch("main")],
            collapsed: ["refs/heads/a/b/", "refs/heads/tm/"]
        )
        #expect(outline(rows) == ["a/ 2", "  b/ 1 closed", "  d", "tm/ 1 closed", "main"])
        // So the arrow keys go past what's in it, as they go past the folders.
        #expect(rows.compactMap(\.branch).map(\.shortName) == ["a/d", "main"])
    }

    // MARK: One row per branch (decision 135)

    /// A fork of tideline, as the boards draw it: `origin` is the fork,
    /// `upstream` the original, and `backup` comes before origin from A to Z
    /// but after it in the remotes' colors.
    var fork: RefDetails {
        var main = branch("main")
        main.upstream = "refs/remotes/upstream/main"
        var fix = branch("fix")
        fix.upstream = "refs/remotes/origin/tm/fix"
        var done = branch("done")
        done.goneUpstream = "refs/remotes/origin/done"
        return RefDetails(
            currentBranch: main.name,
            branches: [main, fix, done, branch("noor/local")],
            remotes: [
                RemoteDetails(name: "backup", branches: [remoteBranch("release", on: "backup")]),
                RemoteDetails(name: "origin", branches: [remoteBranch("main"), remoteBranch("tm/fix"), remoteBranch("fix"), remoteBranch("release")]),
                RemoteDetails(name: "upstream", branches: [
                    remoteBranch("main", on: "upstream"),
                    remoteBranch("release", on: "upstream"),
                    remoteBranch("noor/x", on: "upstream"),
                ]),
            ]
        )
    }

    /// A row's clouds as text: each copy's remote and name, filled for the
    /// upstream, dashed for one that's gone and outlined for the rest.
    func clouds(_ line: BranchLine) -> [String] {
        line.copies.map { copy in
            let look = switch copy.kind {
            case .upstream, .alsoTracked: "filled"
            case .gone: "dashed"
            case .untracked: "outlined"
            }
            return "\(copy.remote)/\(copy.shortName) \(look)"
        }
    }

    @Test func aBranchHereTakesInItsUpstreamAndTheCopiesNothingTracks() throws {
        let (local, _) = BranchLine.lines(of: fork)
        let rows = Dictionary(uniqueKeysWithValues: local.map { ($0.shortName, $0) })
        // Its upstream first, then the other remotes' branches of its name.
        #expect(clouds(try #require(rows["main"])) == ["upstream/main filled", "origin/main outlined"])
        // An upstream with another name says it after the clouds, and a
        // branch of the branch's own name on the same remote is a copy too.
        let fix = try #require(rows["fix"])
        #expect(clouds(fix) == ["origin/tm/fix filled", "origin/fix outlined"])
        #expect(fix.upstreamName == "tm/fix")
        #expect(rows["main"]?.upstreamName == nil)
        #expect(clouds(try #require(rows["done"])) == ["origin/done dashed"])
        #expect(clouds(try #require(rows["noor/local"])) == [])
        // The row is the branch's, and in the order the lists had them.
        #expect(local.map(\.name) == fork.branches.map(\.name))
        #expect(local.map(\.tip) == fork.branches.map(\.tip))
    }

    @Test func aBranchNothingHereHasIsOneRowForEveryRemoteThatHasIt() throws {
        let (_, onlyOnRemotes) = BranchLine.lines(of: fork)
        let rows = Dictionary(uniqueKeysWithValues: onlyOnRemotes.map { ($0.shortName, $0) })
        #expect(Set(rows.keys) == ["release", "noor/x"])
        // In the remotes' colors' order, origin first.
        let release = try #require(rows["release"])
        #expect(clouds(release) == ["origin/release outlined", "backup/release outlined", "upstream/release outlined"])
        // Clicking it selects the first copy.
        #expect(release.name == "refs/remotes/origin/release")
        #expect(release.local == nil)
    }

    @Test func theBranchesOnlyOnRemotesHaveFoldersOfTheirOwn() {
        let rows = RefsModel.branchRows(fork, sort: .name, collapsed: [])
        #expect(outline(rows.local) == ["main", "noor/ 1", "  local", "done", "fix"])
        #expect(outline(rows.onlyOnRemotes) == ["noor/ 1", "  x", "release"])
        #expect(rows.onlyOnRemotes.first?.id == "refs/remotes/*/noor/")
        #expect(RefsModel.folderPath("refs/remotes/*/noor/") == "noor/")
        #expect(RefsModel.folderPath("refs/heads/noor/") == "noor/")
        #expect(rows.localLines.count == 4)
        #expect(rows.onlyOnRemotesCount == 2)
        // Closing one leaves the folder of the same name under Branches open.
        let closed = RefsModel.branchRows(fork, sort: .name, collapsed: ["refs/remotes/*/noor/"])
        #expect(outline(closed.onlyOnRemotes) == ["noor/ 1 closed", "release"])
        #expect(outline(closed.local) == outline(rows.local))
    }

    @Test func aFilterMatchesABranchOrACopysNameWithItsRemote() {
        // upstream/ finds what upstream has, whether a branch here tracks it
        // or not.
        let upstream = RefsModel.branchRows(fork, filter: "upstream/", sort: .name, collapsed: [])
        #expect(upstream.localLines.map(\.shortName) == ["main"])
        #expect(outline(upstream.onlyOnRemotes) == ["noor/ 1", "  x", "release"])
        // An upstream's own name finds the branch that tracks it.
        let tm = RefsModel.branchRows(fork, filter: "TM/", sort: .name, collapsed: [])
        #expect(tm.localLines.map(\.shortName) == ["fix"])
        #expect(tm.onlyOnRemotesCount == 0)
        let noor = RefsModel.branchRows(fork, filter: "noor", sort: .name, collapsed: [])
        #expect(outline(noor.local) == ["noor/ 1", "  local"])
        #expect(outline(noor.onlyOnRemotes) == ["noor/ 1", "  x"])
    }

    @Test func eachCloudsTooltipSaysWhoTracksItsCopy() {
        let now = Date(timeIntervalSince1970: 1_000 + 7_200)
        var main = branch("main")
        main.upstream = "refs/remotes/upstream/main"
        main.comparison = BranchComparison(other: "upstream/main", ahead: 1, behind: 2)
        let upstream = RemoteCopy(kind: .upstream, remote: "upstream", name: "refs/remotes/upstream/main", branch: remoteBranch("main", on: "upstream", date: 1_000))
        #expect(upstream.details(of: main, now: now).dropLast() == ["main tracks it, and is 1 ahead and 2 behind it"])
        #expect(upstream.details(of: main, now: now).last?.contains("2 hours ago") == true)
        main.comparison = BranchComparison(other: "upstream/main", ahead: 0, behind: 0)
        #expect(upstream.details(of: main, now: now).first == "main tracks it, and is in step with it")
        let gone = RemoteCopy(kind: .gone, remote: "origin", name: "refs/remotes/origin/done", branch: nil)
        #expect(gone.shortName == "done")
        #expect(gone.details(of: branch("done"), now: now) == ["done tracked it, and it's gone from origin"])
        var merged = remoteBranch("main", date: 1_000)
        merged.isMerged = true
        merged.main = BranchComparison(other: "main", ahead: 0, behind: 3)
        let untracked = RemoteCopy(kind: .untracked, remote: "origin", name: merged.name, branch: merged)
        #expect(untracked.details(of: main, now: now).dropLast() == ["No branch here tracks it", "Merged into main"])
    }

    @Test func aRowsTooltipNamesTheRemotesThatHaveIt() throws {
        let now = Date(timeIntervalSince1970: 1_000 + 7_200)
        let (local, onlyOnRemotes) = BranchLine.lines(of: fork)
        let release = try #require(onlyOnRemotes.first { $0.shortName == "release" })
        #expect(release.detailsOnlyOnRemotes(now: now) == ["Only on origin, backup and upstream, and no branch here tracks it"])
        #expect(!release.isMerged)
        let main = try #require(local.first { $0.shortName == "main" })
        #expect(main.untrackedCopiesDetails == ["origin has a branch of this name too, which it doesn't track"])
        #expect(BranchLine.listed(["origin"]) == "origin")
        #expect(BranchLine.listed(["origin", "upstream"]) == "origin and upstream")
    }

    // MARK: jj's tracking (decision 150)

    /// In a jj workspace, a remote's copy that no bookmark tracks is a
    /// bookmark of its own, as `jj bookmark list --all-remotes` lists it, so
    /// it's under Only on remotes even when a bookmark here has its name.
    @Test func inAJJWorkspaceACopyNothingTracksIsOnlyOnRemotes() throws {
        var details = fork
        details.followsJJ = true
        let (local, onlyOnRemotes) = BranchLine.lines(of: details)
        let rows = Dictionary(uniqueKeysWithValues: local.map { ($0.shortName, $0) })
        #expect(clouds(try #require(rows["main"])) == ["upstream/main filled"])
        #expect(clouds(try #require(rows["fix"])) == ["origin/tm/fix filled"])
        #expect(clouds(try #require(rows["done"])) == ["origin/done dashed"])
        #expect(try #require(rows["main"]).untrackedCopiesDetails.isEmpty)
        let remoteRows = Dictionary(uniqueKeysWithValues: onlyOnRemotes.map { ($0.shortName, $0) })
        #expect(Set(remoteRows.keys) == ["main", "fix", "release", "noor/x"])
        #expect(clouds(try #require(remoteRows["main"])) == ["origin/main outlined"])
        #expect(clouds(try #require(remoteRows["fix"])) == ["origin/fix outlined"])

        // jj can track a bookmark's copy on another remote besides its
        // upstream, which stays on the bookmark's row.
        details.jjTracked = ["refs/remotes/upstream/main", "refs/remotes/origin/main"]
        let (alsoLocal, alsoOnRemotes) = BranchLine.lines(of: details)
        let main = try #require(alsoLocal.first { $0.shortName == "main" })
        #expect(clouds(main) == ["upstream/main filled", "origin/main filled"])
        #expect(main.copies[1].details(of: main.local, isJJ: true) == ["main tracks it too"])
        #expect(!alsoOnRemotes.contains { $0.shortName == "main" })
    }

    @Test func inAJJWorkspaceTooltipsSayWhatJJTracks() {
        let now = Date(timeIntervalSince1970: 1_000 + 7_200)
        var main = branch("main")
        main.main = BranchComparison(other: "main", ahead: 0, behind: 0)
        #expect(main.details(isCurrent: false, isJJ: true, now: now) == ["Tracks no remote bookmark"])
        #expect(main.details(isCurrent: false, now: now) == ["No upstream"])
        main.upstream = "refs/remotes/origin/main"
        main.comparison = BranchComparison(other: "main@origin", ahead: 0, behind: 0)
        #expect(main.details(isCurrent: false, isJJ: true, now: now).first == "Up to date with main@origin")
        main.upstream = nil
        main.goneUpstream = "refs/remotes/origin/main"
        #expect(main.details(isCurrent: false, isJJ: true, now: now).first == "Tracks main@origin, which origin doesn't have")
        #expect(main.details(isCurrent: false, now: now).first == "Upstream branch origin/main is missing")

        let gone = RemoteCopy(kind: .gone, remote: "origin", name: "refs/remotes/origin/done", branch: nil)
        #expect(gone.details(of: branch("done"), isJJ: true, now: now) == ["done tracks it, and origin doesn't have it"])
        let untracked = RemoteCopy(kind: .untracked, remote: "origin", name: "refs/remotes/origin/main", branch: remoteBranch("main"))
        #expect(untracked.details(of: nil, isJJ: true, now: now) == ["No bookmark here tracks it"])

        var details = fork
        details.followsJJ = true
        let release = BranchLine.lines(of: details).onlyOnRemotes.first { $0.shortName == "release" }
        #expect(release?.detailsOnlyOnRemotes(isJJ: true, now: now) == ["On origin, backup and upstream, and no bookmark here tracks it"])
    }

    @Test func aFilterOpensTheFoldersThatHaveMatchesAndShowsOnlyThose() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "roga-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        TemporaryFolders.forThisTest.add(folder.path(percentEncoded: false))
        let path = try #require(realpath(folder.path(percentEncoded: false), nil))
        let repository = String(cString: path) + "/work"
        free(path)
        let git = try await TestGit.make()
        _ = try await git.run(GitCommand("clone", "--quiet", try await Fixture.repository("basic"), repository, in: folder.path(percentEncoded: false)))
        for name in ["tm/fix-login", "tm/sidebar", "ab/login-page"] {
            _ = try await git.run(GitCommand("branch", name, in: repository))
        }
        let session = try await RepositorySession.open(containing: repository, git: git)
        let model = RepositoryModel(session: session, worktree: repository, keepsCommitGraphCurrent: { false })
        await model.refs.load()
        let closed: Set = ["refs/heads/ab/", "refs/heads/tm/"]

        #expect(outline(try #require(model.refs.branchRows(sort: .name, collapsed: closed)).local) == ["main", "ab/ 1 closed", "tm/ 2 closed"])
        model.refs.filter = "LOGIN"
        #expect(outline(try #require(model.refs.branchRows(sort: .name, collapsed: closed)).local) == ["ab/ 1", "  login-page", "tm/ 1", "  fix-login"])
        // A folder's name matches too, and brings everything in it.
        model.refs.filter = "tm/"
        #expect(outline(try #require(model.refs.branchRows(sort: .name, collapsed: closed)).local) == ["tm/ 2", "  fix-login", "  sidebar"])
        model.refs.closeFilter()
        #expect(outline(try #require(model.refs.branchRows(sort: .name, collapsed: closed)).local) == ["main", "ab/ 1 closed", "tm/ 2 closed"])
        #expect(outline(try #require(model.refs.branchRows(sort: .name, collapsed: [])).local) == [
            "main", "ab/ 1", "  login-page", "tm/ 2", "  fix-login", "  sidebar",
        ])
    }

    func id(_ hex: String) -> ObjectID { ObjectID(hex: hex)! }

    /// Branches as this repository had them when decision 119 was drawn.
    var shimmer: BranchDetails {
        BranchDetails(
            name: "refs/heads/tm/agent-line-shimmer", tip: id, date: 1_000,
            worktree: "/work/agent-chip-shimmer", isWorktreeLocked: true,
            comparison: BranchComparison(other: "origin/tm/agent-line-shimmer", ahead: 0, behind: 0),
            upstream: "refs/remotes/origin/tm/agent-line-shimmer",
            main: BranchComparison(other: "main", ahead: 0, behind: 1),
            isMerged: true
        )
    }

    var separator: BranchDetails {
        let fromMain = BranchComparison(other: "main", ahead: 1, behind: 120)
        return BranchDetails(name: "refs/heads/tm/code-font-separator", tip: id, date: 1_000, comparison: fromMain, main: fromMain)
    }

    var reported: BranchDetails {
        let fromMain = BranchComparison(other: "main", ahead: 0, behind: 103)
        return BranchDetails(
            name: "refs/heads/tm/report-an-issue", tip: id, date: 1_000, comparison: fromMain,
            goneUpstream: "refs/remotes/origin/tm/report-an-issue", main: fromMain, isMerged: true
        )
    }

    var main: BranchDetails {
        BranchDetails(
            name: "refs/heads/main", tip: id, date: 1_000,
            comparison: BranchComparison(other: "origin/main", ahead: 0, behind: 9), upstream: "refs/remotes/origin/main"
        )
    }

    @Test func aBranchsRowSaysItsCountsOrThatItsMerged() {
        #expect(shimmer.rowState(isCurrent: true) == .checkedOut)
        #expect(shimmer.rowState(isCurrent: false) == .merged)
        // Behind its upstream, in the tabs' gray.
        #expect(main.rowState(isCurrent: false) == .counts(behind: 9, ahead: 0))
        // Without an upstream, only what main doesn't have counts, and how
        // far behind main it is goes to the tooltip.
        #expect(separator.rowState(isCurrent: false) == .counts(behind: 0, ahead: 1))
        #expect(reported.rowState(isCurrent: false) == .merged)
        #expect(branch("quiet").rowState(isCurrent: false) == .quiet)
    }

    @Test func aMergedBranchsNameIsGrayUnlessSomethingHasItCheckedOut() {
        #expect(reported.isDone(isCurrent: false))
        #expect(!reported.isDone(isCurrent: true))
        #expect(!shimmer.isDone(isCurrent: false))
        #expect(!separator.isDone(isCurrent: false))
    }

    @Test func aBranchsTooltipSaysWhereItIsAndHowFarItIs() {
        let now = Date(timeIntervalSince1970: 1_000 + 7_200)
        let lines = shimmer.details(isCurrent: false, now: now)
        #expect(Array(lines.dropLast()) == [
            "In the worktree agent-chip-shimmer, which is locked",
            "Up to date with origin/tm/agent-line-shimmer",
            "Merged into main",
        ])
        #expect(lines.last?.contains("2 hours ago") == true)
        #expect(shimmer.details(isCurrent: true, now: now).first == "Checked out here")
        #expect(separator.details(isCurrent: false, now: now).dropLast() == ["No upstream", "1 ahead, 120 behind main"])
        #expect(reported.details(isCurrent: false, now: now).dropLast() == ["Upstream branch origin/tm/report-an-issue is missing", "Merged into main"])
        #expect(main.details(isCurrent: false, now: now).dropLast() == ["9 behind origin/main"])
    }

    @Test func pointingAtABranchLightsUpItsTab() {
        let details = RefDetails(
            currentBranch: "refs/heads/main",
            branches: [main, shimmer, separator],
            remotes: [
                // A remote ahead of origin from A to Z, which still comes
                // after it in the remotes' colors.
                RemoteDetails(name: "backup"),
                RemoteDetails(name: "origin", branches: [
                    remoteBranch("main"),
                    remoteBranch("tm/agent-line-shimmer"),
                    remoteBranch("tm/gone-from-the-list"),
                ]),
            ]
        )
        // A branch here: its worktree's tab, in the color of its upstream's
        // remote. Its upstream is in its own row (decision 135).
        #expect(RefsModel.links(for: .ref(shimmer.name), in: details) == RefsModel.Links(
            worktree: "/work/agent-chip-shimmer", slot: 0
        ))
        // A branch only on remotes has nothing to light up.
        #expect(RefsModel.links(for: .ref("refs/remotes/origin/tm/gone-from-the-list"), in: details) == RefsModel.Links())
        // The current branch lights up in its remote's color too.
        #expect(RefsModel.links(for: .ref(main.name), in: details).slot == 0)
        // A tab: its branch's row.
        #expect(RefsModel.links(for: .worktree("/work/agent-chip-shimmer"), in: details) == RefsModel.Links(refs: [shimmer.name], slot: 0))
        // Nothing goes with a branch that has no upstream and no worktree.
        #expect(RefsModel.links(for: .ref(separator.name), in: details) == RefsModel.Links())
        #expect(RefsModel.links(for: nil, in: details) == RefsModel.Links())
    }

    @Test func aPillNamesARowOutOfViewAndPointsTowardIt() {
        let links = RefsModel.Links(refs: ["refs/remotes/origin/tm/x"], worktree: nil, slot: 1)
        let order = ["refs/heads/main": 0, "refs/heads/tm/x": 1, "refs/remotes/origin/main": 2, "refs/remotes/origin/tm/x": 3]
        #expect(RefsModel.pill(for: links, visible: ["refs/heads/main", "refs/heads/tm/x"], order: order)
            == RefsModel.Pill(name: "origin/tm/x", isBelow: true, slot: 1))
        #expect(RefsModel.pill(for: links, visible: ["refs/remotes/origin/tm/x"], order: order) == nil)
        let up = RefsModel.Links(refs: ["refs/heads/main"])
        #expect(RefsModel.pill(for: up, visible: ["refs/remotes/origin/tm/x"], order: order)?.isBelow == false)
        // A remote branch in a closed folder is still below.
        #expect(RefsModel.pill(for: RefsModel.Links(refs: ["refs/remotes/origin/hidden"]), visible: [], order: order)?.isBelow == true)
        #expect(RefsModel.pill(for: RefsModel.Links(), visible: [], order: order) == nil)
    }

    @Test func theButtonDeletesTheMergedBranchesNoWorktreeHas() {
        var current = reported
        current.name = "refs/heads/tm/current"
        let details = RefDetails(currentBranch: current.name, branches: [shimmer, separator, reported, current, main])
        #expect(RefsModel.deletableMergedBranches(in: details).map(\.name) == [reported.name])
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

    @Test(arguments: [
        (1128.0, true),
        // The middle keeps 400 points beside a panel at its narrowest.
        (688.0, true),
        (687.5, false),
    ])
    func thePanelGivesWayWhenTheMiddleWouldGetTooNarrow(column: Double, fits: Bool) {
        #expect(RefsPanelVisibility.fits(column: column) == fits)
    }

    @Test func aPanelThatDoesntFitStaysWanted() {
        var wanted = true
        let binding = Binding { wanted } set: { wanted = $0 }
        #expect(RefsPanelVisibility(isWanted: binding, fits: true).isShowing)
        #expect(RefsPanelVisibility(isWanted: binding, fits: true).commandTitle == "Hide Refs")
        #expect(!RefsPanelVisibility(isWanted: binding, fits: false).isShowing)
        #expect(RefsPanelVisibility(isWanted: binding, fits: false).commandTitle == "Show Refs")
        #expect(wanted)
    }

    @Test func closingTheFilterListsEverythingAgain() async throws {
        let (model, _) = try await makeModel()
        #expect(!model.refs.isFilterShown)

        model.refs.showFilter()
        #expect(model.refs.isFilterShown)
        #expect(model.refs.wantsFilterFocus)

        model.refs.filter = "login"
        model.refs.closeFilter()
        #expect(!model.refs.isFilterShown)
        #expect(model.refs.filter.isEmpty)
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
