import Foundation
import GitCore
import SwiftUI
import Testing
@testable import AgentHooks
@testable import RogaUI

@MainActor
@Suite(.removesTemporaryFolders)
struct SidebarLayoutTests {
    /// A repository with a main worktree and linked ones with these names, at
    /// `/git/<name>`.
    func repository(_ name: String, owner: String? = nil, moreOwners: [String] = [], linked: [String] = [], isExpanded: Bool = false, kept: [String] = [], uncommitted: [String: Int] = [:], branch: String = "main") -> ListedRepository {
        let main = Worktree(path: "/git/\(name)", branch: "refs/heads/\(branch)", isMain: true)
        let others = linked.map { Worktree(path: "/git/\($0)", branch: "refs/heads/\($0)") }
        return ListedRepository(
            path: "/git/\(name)/.git",
            owners: (owner.map { [$0] } ?? []) + moreOwners,
            isExpanded: isExpanded,
            keptWorktrees: Set(kept.map { "/git/\($0)" }),
            worktrees: [main] + others,
            uncommittedFiles: Dictionary(uniqueKeysWithValues: uncommitted.map { ("/git/\($0)", $1) })
        )
    }

    /// The rows as short strings, which read like the sidebar. They're in one
    /// run from A to Z unless the arrangement says otherwise.
    func rows(
        _ repositories: [ListedRepository],
        arrangement: SidebarArrangement = SidebarArrangement(groupsByOrganization: false),
        selection: WorktreeSelection? = nil,
        filter: String = ""
    ) -> [String] {
        SidebarLayout(groups: RepositoryGroups(repositories), arrangement: arrangement, selection: selection, filter: SidebarFilter(text: filter)).items.map { item in
            switch item {
            case .group(_, let title, let isCollapsed, _): (isCollapsed ? "<\(title) ›>" : "<\(title)>")
            case .repository(_, let title, let detail): title + (detail.map { " (\($0))" } ?? "")
            case .worktree(_, let worktree, let isLast): (isLast ? "└ " : "│ ") + worktree.sidebarTitle
            case .hiddenWorktrees(_, let title, _, let uncommittedFiles, _, _): "└ " + title + (uncommittedFiles > 0 ? " (\(uncommittedFiles))" : "")
            }
        }
    }

    func select(_ repository: ListedRepository, _ worktree: String) -> WorktreeSelection {
        WorktreeSelection(repository: repository.path, worktree: "/git/\(worktree)")
    }

    // MARK: Groups

    /// Grouped by organization, the way the sidebar starts.
    let grouped = SidebarArrangement()

    /// Each label with how many rows are under it.
    func sections(_ repositories: [ListedRepository], arrangement: SidebarArrangement = SidebarArrangement(groupsByOrganization: false), filter: String = "") -> [String] {
        SidebarLayout(groups: RepositoryGroups(repositories), arrangement: arrangement, selection: nil, filter: SidebarFilter(text: filter)).sections.map { section in
            let title: String = if case .group(_, let title, _, _)? = section.label { title } else { "Repositories" }
            return "\(title): \(section.rows.count)"
        }
    }

    @Test func eachGroupsRowsAreUnderItsLabel() {
        let repositories = [
            repository("web", owner: "acme"),
            repository("api", owner: "acme", linked: ["a"], isExpanded: true),
            repository("scratch"),
        ]
        #expect(sections(repositories, arrangement: grouped) == ["acme: 3", "Other: 1"])
        // A collapsed group keeps its label, with nothing under it.
        let collapsed = SidebarArrangement(collapsed: [.organization("acme")])
        #expect(sections(repositories, arrangement: collapsed) == ["acme: 0", "Other: 1"])
        // Without groups, every row is under Repositories.
        #expect(sections(repositories) == ["Repositories: 4"])
        // And a list with no rows has no label.
        #expect(sections([]).isEmpty)
        #expect(sections(repositories, filter: "nothing like it").isEmpty)
    }

    // MARK: The filter

    /// The sidebar scrolls to a row by the id the list gives it, since a row
    /// that had one of its own stayed as it was drawn when its section
    /// changed.
    @Test func aRowsIDIsTheOneTheSidebarScrollsTo() {
        let api = repository("api", linked: ["fix", "more"], isExpanded: true)
        let web = repository("web", linked: ["next"])
        let layout = SidebarLayout(groups: RepositoryGroups([api, web]), arrangement: SidebarArrangement(groupsByOrganization: false), selection: nil)
        let ids = layout.items.map(\.id)
        #expect(ids.prefix(3) == [
            SidebarItem.id(ofRepository: "/git/api/.git"),
            SidebarItem.id(ofWorktree: "/git/fix"),
            SidebarItem.id(ofWorktree: "/git/more"),
        ])
        #expect(ids.contains(SidebarItem.id(ofRepository: "/git/web/.git")))
        #expect(Set(ids).count == ids.count)
    }

    @Test func theFilterKeepsTheRepositoriesAndWorktreesWhoseNamesHaveIt() {
        let repositories = [
            repository("api", owner: "acme", linked: ["fix-login", "payments"], isExpanded: true),
            repository("web", owner: "acme", linked: ["login-page"]),
            repository("scratch"),
        ]
        // A worktree's name keeps it and its repository, and shows it under a
        // repository that's folded.
        #expect(rows(repositories, filter: "login") == ["api", "└ fix-login", "web", "└ login-page"])
        // A repository's name keeps every worktree of its own, whatever the
        // case.
        #expect(rows(repositories, filter: "API") == ["api", "│ fix-login", "└ payments"])
        #expect(rows(repositories, filter: "  web ") == ["web", "└ login-page"])
        #expect(rows(repositories, filter: "nothing like it").isEmpty)
        // Spaces alone narrow nothing.
        #expect(rows(repositories, filter: "  ") == rows(repositories))
        #expect(!SidebarFilter(text: "  ").isOn)
    }

    @Test func theFilterUnfoldsGroupsAndLeavesOutTheOnesWithNoMatch() {
        let repositories = [
            repository("api", owner: "acme", linked: ["payments"]),
            repository("web", owner: "acme"),
            repository("scratch"),
        ]
        let collapsed = SidebarArrangement(collapsed: [.organization("acme"), .other])
        #expect(rows(repositories, arrangement: collapsed) == ["<acme ›>", "<Other ›>"])
        #expect(rows(repositories, arrangement: collapsed, filter: "pay") == ["<acme>", "api", "└ payments"])
        #expect(rows(repositories, arrangement: collapsed, filter: "scr") == ["<Other>", "scratch"])
    }

    @Test func withWorktreesHiddenAWorktreesNameStillKeepsItsRepository() {
        let repositories = [
            repository("api", owner: "acme", linked: ["fix-login"]),
            repository("web", owner: "acme"),
        ]
        let hidden = SidebarArrangement(groupsByOrganization: false, showsWorktrees: false)
        #expect(rows(repositories, arrangement: hidden, filter: "login") == ["api"])
        #expect(rows(repositories, arrangement: hidden, filter: "web") == ["web"])
    }

    /// The Agents section looks for what's typed in the name the list gives
    /// a repository, so that name has to be the one on the repository's row.
    @Test func theNameTheFilterLooksInIsTheOneOnTheRow() {
        let api = repository("api", owner: "acme")
        let web = repository("web", owner: "acme")
        let linux = repository("linux", owner: "torvalds")
        let scratch = repository("scratch")
        let all = [api, web, linux, scratch]
        let flat = SidebarArrangement(groupsByOrganization: false)
        for (repositories, arrangement) in [(all, grouped), (all, flat), ([api, linux, scratch], grouped)] {
            let layout = SidebarLayout(groups: RepositoryGroups(repositories), arrangement: arrangement, selection: nil)
            let titled = layout.items.compactMap { item in
                if case .repository(let repository, let title, _) = item { (repository, title) } else { nil }
            }
            #expect(titled.count == repositories.count)
            for (repository, title) in titled {
                #expect(layout.title(of: repository) == title)
            }
        }
        // Under its organization's label a repository goes by its name, and
        // in Other by its owner's too.
        let layout = SidebarLayout(groups: RepositoryGroups(all), arrangement: grouped, selection: nil)
        #expect(layout.title(of: api) == "api")
        #expect(layout.title(of: linux) == "torvalds/linux")
        #expect(layout.title(of: scratch) == "scratch")
        // With no organization, every repository has its owner.
        #expect(SidebarLayout(groups: RepositoryGroups([api, linux]), arrangement: grouped, selection: nil).title(of: api) == "acme/api")
        // A list that isn't grouped has names alone.
        #expect(SidebarLayout(groups: RepositoryGroups(all), arrangement: flat, selection: nil).title(of: linux) == "linux")
    }

    /// Return renames the selected repository only while its row is in the
    /// list. A folded group keeps the row, and a filter can take it out.
    @Test func aFilterCanLeaveTheSelectedRepositoryWithoutARow() {
        let api = repository("api", owner: "acme")
        let web = repository("web", owner: "acme")
        func hasRow(_ arrangement: SidebarArrangement, filter: String = "") -> Bool {
            SidebarLayout(groups: RepositoryGroups([api, web]), arrangement: arrangement, selection: select(api, "api"), filter: SidebarFilter(text: filter)).items
                .contains { $0.id == SidebarItem.id(ofRepository: api.path) }
        }
        #expect(hasRow(SidebarArrangement(collapsed: [.organization("acme")])))
        #expect(hasRow(grouped, filter: "ap"))
        #expect(!hasRow(grouped, filter: "web"))
        #expect(!hasRow(grouped, filter: "nothing like it"))
    }

    @Test func anOwnerNeedsTwoRepositoriesForAGroup() {
        let groups = RepositoryGroups([
            repository("web", owner: "acme"),
            repository("api", owner: "Acme"),
            repository("linux", owner: "torvalds"),
            repository("scratch"),
        ])
        #expect(groups.organizations.map(\.id) == ["acme"])
        #expect(groups.organizations[0].repositories.map(\.name) == ["api", "web"])
        #expect(groups.otherOwners.map(\.name) == ["linux"])
        #expect(groups.noRemote.map(\.name) == ["scratch"])
        #expect(groups.groups == [.organization("acme"), .other])
    }

    @Test func anyRemoteCanPutARepositoryInAnOrganization() {
        let client = repository("submissions", owner: "northwind", moreOwners: ["Acme"])
        let groups = RepositoryGroups([client, repository("api", owner: "acme")])
        #expect(groups.organizations.map(\.id) == ["acme"])
        #expect(groups.organizations[0].repositories.map(\.name) == ["api", "submissions"])
        #expect(groups.otherOwners.isEmpty)
        #expect(groups.groups == [.organization("acme")])
    }

    @Test func aRepositoryWithOwnersThatHaveNoOthersIsInOtherOnce() {
        let linux = repository("linux", owner: "torvalds", moreOwners: ["mirrors"])
        let groups = RepositoryGroups([linux])
        #expect(groups.organizations.isEmpty)
        #expect(groups.otherOwners.map(\.nameWithOwner) == ["torvalds/linux"])
        #expect(groups.repositories(in: .other).count == 1)
    }

    @Test func groupsGoFromAToZWithOtherLast() {
        let repositories = ["zeta", "acme", "beta"].flatMap { owner in
            [repository(owner + "1", owner: owner), repository(owner + "2", owner: owner)]
        } + [repository("scratch")]
        #expect(RepositoryGroups(repositories).groups == [.organization("acme"), .organization("beta"), .organization("zeta"), .other])
        #expect(rows(repositories, arrangement: grouped) == ["<acme>", "acme1", "acme2", "<beta>", "beta1", "beta2", "<zeta>", "zeta1", "zeta2", "<Other>", "scratch"])
    }

    @Test func otherLeavesOutItsLabelWhenItsEmpty() {
        let repositories = [repository("api", owner: "acme"), repository("web", owner: "acme")]
        #expect(RepositoryGroups(repositories).groups == [.organization("acme")])
        #expect(rows(repositories, arrangement: grouped) == ["<acme>", "api", "web"])
    }

    @Test func aGroupIsLabeledWithTheOwnersNameAsItsSpelled() {
        let rows = rows([repository("api", owner: "Acme"), repository("web", owner: "acme")], arrangement: grouped)
        #expect(rows == ["<Acme>", "api", "web"])
    }

    @Test func otherNamesOwnersAndThenListsRepositoriesWithoutARemote() {
        let repositories = [repository("linux", owner: "torvalds"), repository("git", owner: "git"), repository("scratch"), repository("api", owner: "acme"), repository("web", owner: "acme")]
        #expect(rows(repositories, arrangement: grouped) == ["<acme>", "api", "web", "<Other>", "git/git", "torvalds/linux", "scratch"])
    }

    /// With no organization, Other's label would separate it from nothing, so
    /// there's none, and its repositories are listed as it lists them.
    @Test func withNoOrganizationThereIsNoLabel() {
        let rows = rows(
            [repository("linux", owner: "torvalds"), repository("git", owner: "git"), repository("scratch")],
            arrangement: grouped
        )
        #expect(rows == ["git/git", "torvalds/linux", "scratch"])
    }

    @Test func aRepositoryInTwoOrganizationsIsListedOnceUnderItsFirstOwner() {
        let shared = repository("shared", owner: "northwind", moreOwners: ["acme"])
        let rows = rows([shared, repository("api", owner: "acme"), repository("web", owner: "northwind")], arrangement: grouped)
        #expect(rows == ["<acme>", "api", "<northwind>", "shared", "web"])
    }

    @Test func aGroupWithNothingLeftToListHasNoLabel() {
        // Both of beta's repositories are listed under acme, which comes
        // first in their remotes.
        let one = repository("one", owner: "acme", moreOwners: ["beta"])
        let two = repository("two", owner: "acme", moreOwners: ["beta"])
        #expect(rows([one, two], arrangement: grouped) == ["<acme>", "one", "two"])
    }

    @Test func withoutGroupsTheListHasEveryRepositoryWithoutOwners() {
        let rows = rows([repository("linux", owner: "torvalds"), repository("api", owner: "acme"), repository("web", owner: "acme")])
        #expect(rows == ["api", "linux", "web"])
    }

    // MARK: Collapsed groups

    @Test func aCollapsedGroupShowsOnlyItsLabel() {
        let repositories = [repository("api", owner: "acme"), repository("web", owner: "acme"), repository("scratch")]
        let rows = rows(repositories, arrangement: SidebarArrangement(collapsed: [.organization("acme")]))
        #expect(rows == ["<acme ›>", "<Other>", "scratch"])
    }

    @Test func aCollapsedGroupStillShowsTheSelectedRepository() {
        let api = repository("api", owner: "acme", linked: ["a", "b"])
        let rows = rows([api, repository("web", owner: "acme")], arrangement: SidebarArrangement(collapsed: [.organization("acme")]), selection: select(api, "b"))
        #expect(rows == ["<acme ›>", "api", "│ b", "└ 1 more worktree"])
    }

    @Test func aCollapsedGroupMarksEveryWorktreeItHides() {
        let api = repository("api", owner: "acme", linked: ["a"])
        let web = repository("web", owner: "acme")
        let collapsed = SidebarArrangement(collapsed: [.organization("acme")])
        let items = SidebarLayout(groups: RepositoryGroups([api, web]), arrangement: collapsed, selection: web.home).items
        #expect(items.map(\.markedWorktrees) == [["/git/api", "/git/a"], ["/git/web"]])
        let open = SidebarLayout(groups: RepositoryGroups([api, web]), arrangement: SidebarArrangement(), selection: nil).items
        #expect(open.first?.markedWorktrees == [])
    }

    @Test func collapsedGroupsSurviveSaving() {
        let collapsed: Set<SidebarGroup> = [.organization("acme"), .organization("other"), .other]
        let saved = SidebarArrangement.saved(collapsed)
        #expect(saved == "organization acme\norganization other\nother")
        #expect(SidebarArrangement.collapsed(from: saved) == collapsed)
        #expect(SidebarArrangement.collapsed(from: "") == [])
        #expect(SidebarArrangement.collapsed(from: "something else") == [])
    }

    // MARK: Sorting

    @Test func sortingByChangesPutsTheMostUncommittedFilesFirst() {
        let repositories = [
            repository("api", owner: "acme", uncommitted: ["api": 1]),
            repository("web", owner: "acme", linked: ["fix"], uncommitted: ["web": 2, "fix": 5]),
            repository("docs", owner: "acme"),
            repository("cli", owner: "acme", uncommitted: ["cli": 1]),
            repository("scratch", uncommitted: ["scratch": 9]),
        ]
        let byChanges = rows(repositories, arrangement: SidebarArrangement(groupsByOrganization: false, sort: .changes))
        #expect(byChanges == ["scratch", "web", "└ 1 worktree (5)", "api", "cli", "docs"])
        let grouped = rows(repositories, arrangement: SidebarArrangement(sort: .changes))
        #expect(grouped == ["<acme>", "web", "└ 1 worktree (5)", "api", "cli", "docs", "<Other>", "scratch"])

        // When no organization has two repositories, Other has no label, and
        // sorting by changes still orders those repositories.
        let ungrouped = [
            repository("api", owner: "alpha", uncommitted: ["api": 1]),
            repository("web", owner: "beta", uncommitted: ["web": 4]),
            repository("scratch", uncommitted: ["scratch": 2]),
        ]
        #expect(rows(ungrouped, arrangement: SidebarArrangement(sort: .changes)) == ["beta/web", "scratch", "alpha/api"])
    }

    // MARK: A group's rows

    @Test func aRowShowsAnUnusualBranch() {
        let rows = rows([repository("auth", owner: "acme", branch: "release/2.3"), repository("api", owner: "acme", branch: "master")])
        #expect(rows == ["api", "auth (release/2.3)"])
    }

    @Test func aRowShowsTheFolderWhenTwoHaveTheSameName() {
        let first = ListedRepository(path: "/git/one/api/.git", worktrees: [Worktree(path: "/git/one/api", branch: "refs/heads/feature", isMain: true)])
        let second = ListedRepository(path: "/git/two/api/.git", worktrees: [Worktree(path: "/git/two/api", branch: "refs/heads/main", isMain: true)])
        #expect(rows([second, first]) == ["api (/git/one)", "api (/git/two)"])
    }

    /// A name given in Roga takes the folder name's place in the row, in its
    /// order, and in Other's `owner/name` (decision 171).
    @Test func aRenamedRepositoryGoesByItsNewName() {
        let renamed = ListedRepository(path: "/git/zebra/.git", customName: "Alpha", worktrees: [Worktree(path: "/git/zebra", branch: "refs/heads/main", isMain: true)])
        #expect(rows([repository("beta"), renamed]) == ["Alpha", "beta"])
        let owned = ListedRepository(path: "/git/zebra/.git", customName: "Alpha", owners: ["torvalds"], worktrees: [Worktree(path: "/git/zebra", branch: "refs/heads/main", isMain: true)])
        #expect(rows([owned], arrangement: grouped) == ["torvalds/Alpha"])
    }

    /// Two repositories are told apart by the names the sidebar shows, not by
    /// their folders' (decision 171).
    @Test func aRowShowsTheFolderWhenTwoHaveTheSameNameInRoga() {
        let first = ListedRepository(path: "/git/one/api/.git", customName: "Service", worktrees: [Worktree(path: "/git/one/api", branch: "refs/heads/main", isMain: true)])
        let second = ListedRepository(path: "/git/two/web/.git", customName: "Service", worktrees: [Worktree(path: "/git/two/web", branch: "refs/heads/main", isMain: true)])
        #expect(rows([second, first]) == ["Service (/git/one)", "Service (/git/two)"])
        let renamed = ListedRepository(path: "/git/one/api/.git", customName: "Gateway", worktrees: [Worktree(path: "/git/one/api", branch: "refs/heads/main", isMain: true)])
        let other = ListedRepository(path: "/git/two/api/.git", worktrees: [Worktree(path: "/git/two/api", branch: "refs/heads/main", isMain: true)])
        #expect(rows([other, renamed]) == ["api", "Gateway"])
    }

    /// An agent's mark plays the same animation after a rename, because it
    /// goes by the folder name (decision 171).
    @Test func aRowsMarkGoesByTheFolderName() {
        let renamed = ListedRepository(path: "/git/api/.git", customName: "Gateway", worktrees: [Worktree(path: "/git/api", branch: "refs/heads/main", isMain: true)])
        let items = SidebarLayout(groups: RepositoryGroups([renamed]), arrangement: SidebarArrangement(groupsByOrganization: false), selection: nil).items
        #expect(items.map(\.repositoryName) == ["api"])
    }

    /// A repository jj shares says so with its workspaces' names followed by
    /// `@`, as history's badges name their working copies, whatever the
    /// name, and after the folder when two have the same name (decision 156).
    @Test func aJJRepositorysRowsEndInTheirWorkspacesNames() {
        /// A repository at `/git/<name>` whose main workspace is `main` and
        /// whose others are in folders named after them, as jj names them.
        func jj(_ name: String, main: String = "default", others: [String] = [], folder: String = "/git", isExpanded: Bool = false) -> ListedRepository {
            var worktrees = [Worktree(path: "\(folder)/\(name)", isMain: true)] + others.map { Worktree(path: "\(folder)/\($0)") }
            for (index, workspace) in ([main] + others).enumerated() { worktrees[index].jjWorkspace = workspace }
            return ListedRepository(path: "\(folder)/\(name)/.git", isExpanded: isExpanded, worktrees: worktrees)
        }
        let roga = jj("roga", others: ["agent", "review"], isExpanded: true)
        let tools = jj("tools", main: "main", others: ["fix"])
        #expect(rows([roga, tools, repository("web")]) == ["roga (default@)", "│ agent@", "└ review@", "tools (main@)", "└ 1 workspace", "web"])
        let selected = rows([jj("tools", main: "main", others: ["fix", "docs", "spike"])], selection: WorktreeSelection(repository: "/git/tools/.git", worktree: "/git/fix"))
        #expect(selected == ["tools (main@)", "│ fix@", "└ 2 more workspaces"])

        let first = jj("api", folder: "/git/one")
        let second = ListedRepository(path: "/git/two/api/.git", worktrees: [Worktree(path: "/git/two/api", branch: "refs/heads/main", isMain: true)])
        #expect(rows([second, first]) == ["api (/git/one · default@)", "api (/git/two)"])
    }

    // MARK: Worktrees

    /// While the tabs list the worktrees, the sidebar can list only
    /// repositories (decision 95), however each repository was left.
    @Test func withWorktreesHiddenEachRepositoryHasOnlyItsOwnRow() {
        let api = repository("api", owner: "acme", linked: ["a", "b"], isExpanded: true)
        let web = repository("web", owner: "acme", linked: ["c"], kept: ["c"])
        let hidden = SidebarArrangement(groupsByOrganization: false, showsWorktrees: false)
        #expect(rows([api, web], arrangement: hidden, selection: select(api, "b")) == ["api", "web"])
        #expect(rows([api, web], selection: select(api, "b")) == ["api", "│ a", "└ b", "web", "└ c"])
    }

    @Test func aRepositoryWithoutLinkedWorktreesHasNoRowsUnderIt() {
        #expect(rows([repository("api", owner: "acme", isExpanded: true), repository("web", owner: "acme")]) == ["api", "web"])
    }

    @Test func aCollapsedRepositoryHasARowForItsWorktrees() {
        let rows = rows([repository("api", owner: "acme", linked: ["a", "b"]), repository("web", owner: "acme", linked: ["c"])])
        #expect(rows == ["api", "└ 2 worktrees", "web", "└ 1 worktree"])
    }

    @Test func thatRowCountsTheUncommittedFilesItHides() {
        let api = repository("api", owner: "acme", linked: ["a", "b"], uncommitted: ["api": 7, "a": 2, "b": 3])
        #expect(rows([api, repository("web", owner: "acme")]) == ["api", "└ 2 worktrees (5)", "web"])
    }

    @Test func thatRowSaysWhenAWorktreeItHidesHasConflicts() throws {
        let worktrees = [
            Worktree(path: "/git/api", branch: "refs/heads/main", isMain: true),
            Worktree(path: "/git/a", branch: "refs/heads/a"),
            Worktree(path: "/git/b", branch: "refs/heads/b"),
        ]
        func hidesConflicts(in conflicted: Set<String>) throws -> Bool {
            let api = ListedRepository(path: "/git/api/.git", owners: ["acme"], worktrees: worktrees, conflictedWorktrees: conflicted)
            let items = SidebarLayout(groups: RepositoryGroups([api]), arrangement: SidebarArrangement(), selection: nil).items
            guard case .hiddenWorktrees(_, _, _, _, let hasConflicts, _) = try #require(items.last) else {
                Issue.record("There's no row for hidden worktrees.")
                return false
            }
            return hasConflicts
        }
        #expect(try hidesConflicts(in: ["/git/b"]))
        #expect(try !hidesConflicts(in: []))
        // The main worktree has its own row, so this one isn't hiding that.
        #expect(try !hidesConflicts(in: ["/git/api"]))
    }

    @Test func thatRowCountsTheWorktreesItHidesThatGitCantList() throws {
        let worktrees = [
            Worktree(path: "/git/api", branch: "refs/heads/main", isMain: true),
            Worktree(path: "/git/a", branch: "refs/heads/a"),
            Worktree(path: "/git/b", branch: "refs/heads/b"),
        ]
        func failures(_ statusFailures: [String: String]) throws -> Int {
            let api = ListedRepository(path: "/git/api/.git", owners: ["acme"], worktrees: worktrees, statusFailures: statusFailures)
            let items = SidebarLayout(groups: RepositoryGroups([api]), arrangement: SidebarArrangement(), selection: nil).items
            guard case .hiddenWorktrees(_, _, _, _, _, let failures) = try #require(items.last) else {
                Issue.record("There's no row for hidden worktrees.")
                return 0
            }
            return failures
        }
        #expect(try failures(["/git/a": "fatal: index file corrupt", "/git/b": "too many"]) == 2)
        #expect(try failures([:]) == 0)
        // The main worktree has its own row.
        #expect(try failures(["/git/api": "fatal: index file corrupt"]) == 0)
    }

    @Test func aRowSaysWhatGitSaidWhenItCantListAWorktree() {
        #expect(StatusFailureNote.worktree(nil) == nil)
        let one = StatusFailureNote.worktree("fatal: index file corrupt")
        #expect(one?.help == "Can't list changed files: fatal: index file corrupt")
        #expect(one?.spoken == "can't list changed files")
        #expect(StatusFailureNote.hidden(0) == nil)
        #expect(StatusFailureNote.hidden(1)?.help == "Can't list changed files in 1 of these worktrees.")
        #expect(StatusFailureNote.hidden(2)?.spoken == "can't list changed files in 2 of these worktrees")
    }

    @Test func aCollapsedRepositoryStillShowsTheSelectedWorktree() {
        let api = repository("api", owner: "acme", linked: ["a", "b"], uncommitted: ["a": 2, "b": 3])
        let rows = rows([api, repository("web", owner: "acme")], selection: select(api, "b"))
        #expect(rows == ["api", "│ b", "└ 1 more worktree (2)", "web"])
    }

    @Test func theSelectedWorktreeEndsTheLineWhenItsTheOnlyOne() {
        let api = repository("api", owner: "acme", linked: ["a"])
        #expect(rows([api, repository("web", owner: "acme")], selection: select(api, "a")) == ["api", "└ a", "web"])
    }

    @Test func aCollapsedRepositoryShowsTheWorktreesItKept() {
        let api = repository("api", owner: "acme", linked: ["a", "b", "c"], kept: ["a"])
        #expect(rows([api, repository("web", owner: "acme")]) == ["api", "│ a", "└ 2 more worktrees", "web"])
    }

    @Test func aKeptWorktreeShowsWithTheSelectedOne() {
        let api = repository("api", owner: "acme", linked: ["a", "b", "c"], kept: ["a"])
        let rows = rows([api, repository("web", owner: "acme")], selection: select(api, "c"))
        #expect(rows == ["api", "│ a", "│ c", "└ 1 more worktree", "web"])
    }

    @Test func aKeptWorktreeEndsTheLineWhenNothingIsHidden() {
        let api = repository("api", owner: "acme", linked: ["a"], kept: ["a"])
        #expect(rows([api, repository("web", owner: "acme")]) == ["api", "└ a", "web"])
    }

    @Test func anExpandedRepositoryShowsEveryWorktree() {
        let api = repository("api", owner: "acme", linked: ["a", "b", "c"], isExpanded: true, uncommitted: ["b": 3])
        #expect(rows([api, repository("web", owner: "acme")]) == ["api", "│ a", "│ b", "└ c", "web"])
    }

    // MARK: Agents' marks

    @Test func eachRowMarksTheWorktreesItStandsFor() {
        let api = repository("api", owner: "acme", linked: ["a", "b", "c"], kept: ["a"])
        // A second repository makes acme an organization, with a label.
        let items = SidebarLayout(groups: RepositoryGroups([api, repository("web", owner: "acme")]), arrangement: grouped, selection: select(api, "c")).items
        #expect(items.map(\.markedWorktrees) == [[], ["/git/api"], ["/git/a"], ["/git/c"], ["/git/b"], ["/git/web"]])
    }

    private func event(_ name: String, _ session: String, in cwd: String, at seconds: Double) -> HookEvent {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return HookEvent(host: .claude, event: name, session: session, cwd: cwd, pid: nil, processStart: nil, tool: nil, time: start.timeIntervalSince1970 + seconds)
    }

    /// A monitor that hears only the events a test gives it.
    private func newMonitor() -> AgentMonitor {
        AgentMonitor(supportFolder: URL(filePath: "/nonexistent"), checkInterval: nil)
    }

    /// What each row's mark shows, found the way the sidebar finds it for its
    /// rows, with the marks setting kept in `defaults`.
    private func marks(_ list: RepositoryList, selection: WorktreeSelection?, monitor: AgentMonitor, defaults: UserDefaults) -> [AgentSummary.State?] {
        let sidebar = Sidebar(
            list: list,
            monitor: monitor,
            selection: .constant(selection),
            showsSettings: .constant(false),
            locate: { _ in },
            newWorktreeRow: .constant(nil),
            createWorktree: { _, _ in nil },
            asksToClone: .constant(false),
            marks: AgentMarksSetting(store: defaults)
        )
        return SidebarLayout(groups: list.groups, arrangement: SidebarArrangement(groupsByOrganization: false), selection: selection).items.map { item in
            sidebar.agents(of: item)?.summary?.state
        }
    }

    @Test func theRowForHiddenWorktreesShowsTheMostUrgentOfTheirAgents() throws {
        let (defaults, name) = AgentTestSupport.defaults()
        defer { AgentTestSupport.remove(defaults, named: name) }
        let api = repository("api", owner: "acme", linked: ["a", "b", "c"])
        let list = RepositoryList(listing: [api])
        let monitor = newMonitor()
        func marks() -> [AgentSummary.State?] {
            self.marks(list, selection: select(api, "a"), monitor: monitor, defaults: defaults)
        }
        // The rows are api, a, and one for b and c.
        monitor.receive(event("UserPromptSubmit", "main", in: "/git/api/docs", at: 0))
        monitor.receive(event("UserPromptSubmit", "b", in: "/git/b", at: 0))
        monitor.receive(event("Stop", "b", in: "/git/b", at: 10))
        #expect(marks() == [.working, nil, .finished])
        monitor.receive(event("UserPromptSubmit", "c", in: "/git/c", at: 20))
        #expect(marks() == [.working, nil, .working])
        monitor.receive(event("PermissionRequest", "c", in: "/git/c", at: 30))
        #expect(marks() == [.working, nil, .waiting(.permission)])
        // The selected worktree has a row of its own, so the hidden one doesn't count it.
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/a", at: 40))
        #expect(marks() == [.working, .working, .waiting(.permission)])
    }

    @Test func noRowShowsAMarkWhileTheMarksAreTurnedOff() {
        let (defaults, name) = AgentTestSupport.defaults()
        defer { AgentTestSupport.remove(defaults, named: name) }
        let api = repository("api", owner: "acme", linked: ["a", "b"])
        let list = RepositoryList(listing: [api])
        let monitor = newMonitor()
        monitor.receive(event("UserPromptSubmit", "main", in: "/git/api", at: 0))
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/a", at: 0))
        monitor.receive(event("UserPromptSubmit", "b", in: "/git/b", at: 0))
        monitor.receive(event("PermissionRequest", "b", in: "/git/b", at: 10))
        func marks() -> [AgentSummary.State?] {
            self.marks(list, selection: select(api, "a"), monitor: monitor, defaults: defaults)
        }

        // The rows are api, a, and one for b. They show until the person turns
        // agents off in Settings, which shows Use agents on while nothing's
        // stored (decision 89).
        #expect(AgentPreferences.usesAgents(in: defaults))
        #expect(marks() == [.working, .working, .waiting(.permission)])
        defaults.set(false, forKey: AgentPreferences.usesAgentsKey)
        #expect(marks() == [nil, nil, nil])
        defaults.set(true, forKey: AgentPreferences.usesAgentsKey)
        #expect(marks() == [.working, .working, .waiting(.permission)])
    }

    /// How wide a row draws its words on the right, "Deleting…", in a row
    /// `width` points wide whose branch's name is long.
    private func wordsWidth(inRow width: CGFloat, agent: AgentSummary?) throws -> CGFloat {
        nonisolated final class Measured: @unchecked Sendable { var width: CGFloat = 0 }
        let measured = Measured()
        let row = SidebarRow(agent: agent, action: {}) {
            Text("agent/a-branch-with-a-long-name")
                .font(.system(size: 14))
                .lineLimit(1)
                .truncationMode(.middle)
        } trailing: {
            Text("Deleting…")
                .font(.system(size: 13))
                .padding(.trailing, 7)
                .background {
                    GeometryReader { proxy in
                        let _ = (measured.width = proxy.size.width)
                        Color.clear
                    }
                }
        } commands: {
            EmptyView()
        }
        let renderer = ImageRenderer(content: row.frame(width: width))
        _ = try #require(renderer.cgImage)
        return measured.width
    }

    @Test func aMarkTakesItsRoomFromTheBranchRatherThanTheWordsBesideIt() throws {
        let working = AgentSummary(state: .working, since: .now, hosts: [.claude], sessions: 1)
        let whole = try wordsWidth(inRow: 400, agent: nil)
        #expect(whole > 50)
        // A row narrower than any the sidebar has, which was its narrowest
        // while it had a rail of organizations.
        let narrow = try wordsWidth(inRow: 183, agent: nil)
        let marked = try wordsWidth(inRow: 183, agent: working)
        let wide = try wordsWidth(inRow: 400, agent: working)
        #expect(narrow == whole)
        #expect(marked == whole)
        #expect(wide == whole)
    }

    // MARK: All

    @Test func allListsEveryRepositoryFromAToZ() {
        let rows = rows([
            repository("roga", owner: "tmarkovski"),
            repository("web", owner: "acme"),
            repository("site", owner: "tmarkovski"),
            repository("api", owner: "acme"),
            repository("linux", owner: "torvalds"),
            repository("scratch"),
        ])
        #expect(rows == ["api", "linux", "roga", "scratch", "site", "web"])
    }

    @Test func allStillShowsWorktreesUnderTheirRepository() {
        let rows = rows([
            repository("web", owner: "acme"),
            repository("api", owner: "acme", linked: ["fix-login"], isExpanded: true),
        ])
        #expect(rows == ["api", "└ fix-login", "web"])
    }

    // MARK: Windows saved by earlier versions

    @Test func aWindowThatSavedWhereTheRailWasStillOpens() throws {
        let saved = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","selection":{"repository":"/r/.git","worktree":"/r"},"sidebar":{"scope":{"organization":{"_0":"acme"}},"lastSelections":[]}}"#
        let decoded = try JSONDecoder().decode(WorkspaceWindow.self, from: Data(saved.utf8))
        #expect(decoded.selection?.worktree == "/r")
    }

    @Test func aWindowFromAnEarlierVersionStillOpens() throws {
        let saved = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","selection":{"repository":"/r/.git","worktree":"/r"}}"#
        let decoded = try JSONDecoder().decode(WorkspaceWindow.self, from: Data(saved.utf8))
        #expect(decoded.selection?.worktree == "/r")
    }
}
