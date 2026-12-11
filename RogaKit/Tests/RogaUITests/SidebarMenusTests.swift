import Foundation
import GitCore
import MenuUI
import Testing
@testable import RogaUI

/// What the sidebar's rows offer in their menus.
@Suite
struct SidebarMenusTests {
    private let main = Worktree(path: "/code/agents-demo", head: ObjectID(hex: "86b3386aa0000000000000000000000000000000"), branch: "refs/heads/main", isMain: true)
    private let linked = Worktree(path: "/agents/fix-login", head: ObjectID(hex: "86b3386aa0000000000000000000000000000000"), branch: "refs/heads/agent/fix-login")

    private func titles(_ entries: [RefMenu.Entry]) -> [String] {
        entries.map { entry in
            switch entry {
            case .command(let title, _, _, _, _): title.plain
            case .divider: "—"
            case .header(let title): "# " + title.plain
            case .choice(let choice): "> " + choice.title
            case .option(let title, let isChecked, _): (isChecked ? "✓ " : "  ") + title.plain
            case .submenu(let title, _, _, _): title.plain + " ▸"
            }
        }
    }

    @Test func theListsMenuSaysHowItsArrangedAndHasTheChoicesInSubmenus() throws {
        var grouping: [Bool] = []
        var sorting: [SidebarSort] = []
        let entries = SidebarMenus.arrangement(
            groupsByOrganization: false,
            sort: .changes,
            setGrouping: { grouping.append($0) },
            setSort: { sorting.append($0) }
        )
        #expect(titles(entries) == ["Group by ▸", "Sort by ▸"])
        guard case let .submenu(_, groupValue, _, groups) = entries[0], case let .submenu(_, sortValue, _, sorts) = entries[1] else {
            Issue.record("Both rows are submenus.")
            return
        }
        #expect(groupValue == "None")
        #expect(sortValue == "Uncommitted changes")
        #expect(titles(groups) == ["  Organization", "✓ None"])
        #expect(titles(sorts) == ["  Name", "✓ Uncommitted changes"])
        if case let .option(_, _, action) = groups[0] { action() }
        if case let .option(_, _, action) = sorts[0] { action() }
        #expect(grouping == [true])
        #expect(sorting == [.name])
    }

    @Test func theListsMenuEndsWithWhetherWorktreesShowAndFlipsIt() {
        var shows: [Bool] = []
        func entries(_ showsWorktrees: Bool) -> [RefMenu.Entry] {
            SidebarMenus.arrangement(
                groupsByOrganization: true,
                sort: .name,
                showsWorktrees: showsWorktrees,
                setGrouping: { _ in },
                setSort: { _ in },
                setShowsWorktrees: { shows.append($0) }
            )
        }
        #expect(titles(entries(false)) == ["Group by ▸", "Sort by ▸", "—", "  Show worktrees"])
        #expect(titles(entries(true)) == ["Group by ▸", "Sort by ▸", "—", "✓ Show worktrees"])
        if case let .option(_, _, action) = entries(false).last { action() }
        if case let .option(_, _, action) = entries(true).last { action() }
        #expect(shows == [true, false])
    }

    private func command(_ title: String, in entries: [RefMenu.Entry]) -> (isEnabled: Bool, action: () -> Void)? {
        for case let .command(found, _, isEnabled, _, action) in entries where found.plain == title {
            return (isEnabled, action)
        }
        return nil
    }

    private func repositoryActions(newWorktree: @escaping () -> Void = {}) -> SidebarMenus.RepositoryActions {
        SidebarMenus.RepositoryActions(openInNewWindow: {}, newWorktree: newWorktree, locate: {}, remove: {}, reveal: { _ in }, openInTerminal: { _ in })
    }

    private func worktreeActions(newWorktree: @escaping () -> Void = {}, unlock: @escaping () -> Void = {}) -> SidebarMenus.WorktreeActions {
        SidebarMenus.WorktreeActions(openInNewWindow: {}, newWorktree: newWorktree, locate: {}, delete: {}, unlock: unlock, reveal: { _ in }, openInTerminal: { _ in })
    }

    // MARK: A repository's row

    @Test func anOpenRepositoryOffersNewWorktreeBesidesItsFolder() throws {
        var started = 0
        let entries = SidebarMenus.entries(forRepository: main, cantOpen: false, actions: repositoryActions { started += 1 })
        #expect(titles(entries) == ["Open in new window", "—", "New worktree…", "Show in Finder", "Open in Terminal", "—", "Remove from sidebar"])
        let newWorktree = try #require(command("New worktree…", in: entries))
        #expect(newWorktree.isEnabled)
        newWorktree.action()
        #expect(started == 1)
    }

    @Test func aBareRepositoryOffersNoNewWorktree() {
        let bare = Worktree(path: "/code/agents-demo.git", isMain: true, isBare: true)
        let entries = SidebarMenus.entries(forRepository: bare, cantOpen: false, actions: repositoryActions())
        #expect(titles(entries) == ["Open in new window", "—", "Show in Finder", "Open in Terminal", "—", "Remove from sidebar"])
    }

    @Test func openInNamesTheChosenTerminal() {
        let repository = SidebarMenus.entries(forRepository: main, cantOpen: false, terminal: .rex, actions: repositoryActions())
        #expect(titles(repository) == ["Open in new window", "—", "New worktree…", "Show in Finder", "Open in Rex", "—", "Remove from sidebar"])
        let worktree = SidebarMenus.entries(forWorktree: linked, isDeleting: false, terminal: .ghostty, actions: worktreeActions())
        #expect(titles(worktree) == ["Open in new window", "—", "New worktree…", "Show in Finder", "Open in Ghostty", "—", "Delete…"])
    }

    /// A standalone window's repository tab has no sidebar to remove it
    /// from (decision 169).
    @Test func aStandaloneWindowsRepositoryOffersNoRemove() {
        var actions = repositoryActions()
        actions.remove = nil
        let entries = SidebarMenus.entries(forRepository: main, cantOpen: false, actions: actions)
        #expect(titles(entries) == ["Open in new window", "—", "New worktree…", "Show in Finder", "Open in Terminal"])
    }

    /// Rename… sits with Remove from sidebar, since both are about the
    /// sidebar's entry rather than the folder (decision 171).
    @Test func aSidebarRowOffersRenameBeforeRemove() throws {
        var renamed = 0
        var actions = repositoryActions()
        actions.rename = { renamed += 1 }
        let entries = SidebarMenus.entries(forRepository: main, cantOpen: false, actions: actions)
        #expect(titles(entries) == ["Open in new window", "—", "New worktree…", "Show in Finder", "Open in Terminal", "—", "Rename…", "Remove from sidebar"])
        try #require(command("Rename…", in: entries)).action()
        #expect(renamed == 1)
        let missing = SidebarMenus.entries(forRepository: nil, cantOpen: true, actions: actions)
        #expect(titles(missing) == ["Locate…", "—", "Rename…", "Remove from sidebar"])
    }

    @Test func aRepositoryThatCantOpenOffersOnlyToLocateOrRemoveIt() {
        let entries = SidebarMenus.entries(forRepository: nil, cantOpen: true, actions: repositoryActions())
        #expect(titles(entries) == ["Locate…", "—", "Remove from sidebar"])
    }

    @Test func aRepositoryStillOpeningOffersOnlyToRemoveIt() {
        let entries = SidebarMenus.entries(forRepository: nil, cantOpen: false, actions: repositoryActions())
        #expect(titles(entries) == ["Remove from sidebar"])
    }

    // MARK: A linked worktree's row

    @Test func aLinkedWorktreeOffersNewWorktreeFromItsBranch() {
        var started = 0
        let entries = SidebarMenus.entries(forWorktree: linked, isDeleting: false, actions: worktreeActions { started += 1 })
        #expect(titles(entries) == ["Open in new window", "—", "New worktree…", "Show in Finder", "Open in Terminal", "—", "Delete…"])
        command("New worktree…", in: entries)?.action()
        #expect(started == 1)
    }

    @Test func aWorktreeBeingDeletedCantStartANewOne() {
        let entries = SidebarMenus.entries(forWorktree: linked, isDeleting: true, actions: worktreeActions())
        #expect(command("New worktree…", in: entries)?.isEnabled == false)
        #expect(command("Delete…", in: entries)?.isEnabled == false)
    }

    @Test func aLockedWorktreeOffersUnlockBeforeDelete() throws {
        var locked = linked
        locked.isLocked = true
        locked.lockReason = "agent running"
        var unlocked = 0
        let entries = SidebarMenus.entries(forWorktree: locked, isDeleting: false, actions: worktreeActions(unlock: { unlocked += 1 }))
        #expect(titles(entries) == ["Open in new window", "—", "New worktree…", "Show in Finder", "Open in Terminal", "—", "Unlock", "Delete…"])
        let unlock = try #require(command("Unlock", in: entries))
        #expect(unlock.isEnabled)
        unlock.action()
        #expect(unlocked == 1)

        let deleting = SidebarMenus.entries(forWorktree: locked, isDeleting: true, actions: worktreeActions())
        #expect(command("Unlock", in: deleting)?.isEnabled == false)
    }

    @Test func aWorktreeWithoutCommitsIsDeletedWithoutAChoice() {
        let unborn = Worktree(path: "/agents/new", branch: "refs/heads/new")
        let entries = SidebarMenus.entries(forWorktree: unborn, isDeleting: false, actions: worktreeActions())
        #expect(titles(entries).last == "Delete worktree")
    }

    @Test func aWorktreeWhoseFolderIsMissingOffersToFindItOrDeleteIt() {
        var missing = linked
        missing.isPrunable = true
        let entries = SidebarMenus.entries(forWorktree: missing, isDeleting: false, actions: worktreeActions())
        #expect(titles(entries) == ["Locate…", "—", "Delete…"])
    }

    // MARK: A repository jj shares

    /// A new folder there is a jj workspace, and a jj workspace has no branch
    /// to ask about (decision 146).
    @Test func aRepositoryJJSharesOffersNewWorkspaceAndDeleteWorkspace() {
        let repository = SidebarMenus.entries(forRepository: main, cantOpen: false, makesJJWorkspaces: true, actions: repositoryActions())
        #expect(titles(repository) == ["Open in new window", "—", "New workspace…", "Show in Finder", "Open in Terminal", "—", "Remove from sidebar"])

        var workspace = linked
        workspace.jjWorkspace = "fix-login"
        let entries = SidebarMenus.entries(forWorktree: workspace, isDeleting: false, makesJJWorkspaces: true, actions: worktreeActions())
        #expect(titles(entries) == ["Open in new window", "—", "New workspace…", "Show in Finder", "Open in Terminal", "—", "Delete workspace"])
        // A git worktree made on its own still asks about its branch.
        let gitWorktree = SidebarMenus.entries(forWorktree: linked, isDeleting: false, makesJJWorkspaces: true, actions: worktreeActions())
        #expect(titles(gitWorktree).suffix(2) == ["—", "Delete…"])
    }

    @Test func theNewWorkspacePopoverSaysWhereJJStartsIt() {
        #expect(NewWorktreePopover.title(startingFrom: "main", isJJ: true) == "New Workspace")
        #expect(NewWorktreePopover.title(startingFrom: "main") == "New Worktree from main")
        #expect(NewWorktreePopover.workspaceSubtitle(["main"]) == "From main")
        #expect(NewWorktreePopover.workspaceSubtitle(["main", "kmzwtuqr"]) == "From main and kmzwtuqr")
        #expect(NewWorktreePopover.workspaceSubtitle([]) == nil)
        #expect(NewWorktreePopover.workspaceSubtitle(nil) == nil)
    }

    /// A git worktree jj doesn't know about starts a new workspace on its
    /// branch, or on its commit when it's detached, and says how many
    /// uncommitted files stay behind (decision 147).
    @Test func aNewWorkspaceFromAGitWorktreeStartsOnItsBranch() throws {
        let start = try #require(linked.newWorkspaceStart)
        #expect(start.label == "agent/fix-login")
        #expect(start.revision == "agent/fix-login")
        var odd = linked
        odd.branch = "refs/heads/tm/fix@home"
        #expect(odd.newWorkspaceStart?.revision == #""tm/fix@home""#)
        let detached = try #require(Worktree(path: "/agents/bisect", head: ObjectID(hex: "86b3386aa0000000000000000000000000000000")).newWorkspaceStart)
        #expect(detached.label == "86b3386a")
        #expect(detached.revision == "86b3386aa000")
        #expect(Worktree(path: "/agents/empty", branch: "refs/heads/new").newWorkspaceStart == nil)

        #expect(NewWorktreePopover.filesLeftBehindNote(0) == nil)
        #expect(NewWorktreePopover.filesLeftBehindNote(1) == "1 uncommitted file stays in this worktree.")
        #expect(NewWorktreePopover.filesLeftBehindNote(3) == "3 uncommitted files stay in this worktree.")
    }

    @Test func aJJWorkspaceStartsWhereJJSays() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "roga-jj-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: folder + "/.jj", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let workspace = Worktree(path: folder, head: ObjectID(hex: "86b3386aa0000000000000000000000000000000"))
        #expect(workspace.newWorkspaceStart == nil)
    }

    /// The popover and the + say where the new branch starts, by its branch's
    /// short name or, with `HEAD` detached, its short hash (decision 82).
    @Test func aNewWorktreeSaysWhereItStarts() {
        #expect(NewWorktreePopover.start(of: linked) == "agent/fix-login")
        let detached = Worktree(path: "/agents/bisect", head: ObjectID(hex: "86b3386aa0000000000000000000000000000000"))
        #expect(NewWorktreePopover.start(of: detached) == "86b3386a")
        #expect(NewWorktreePopover.start(of: Worktree(path: "/agents/empty")) == nil)
        #expect(NewWorktreePopover.title(startingFrom: "main") == "New Worktree from main")
        #expect(NewWorktreePopover.title(startingFrom: nil) == "New Worktree")
    }
}
