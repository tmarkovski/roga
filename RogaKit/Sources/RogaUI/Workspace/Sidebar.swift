import AppKit
import GitCore
import IconUI
import MenuUI
import RepositoryEngine
import SwiftUI
import TooltipUI

/// The window's sidebar (docs/main-window/sidebar.md, decision 210). From
/// the top: its part of the title row, with buttons that filter the list,
/// group and sort it, and add repositories; the Agents section, which lists
/// every worktree an agent is in; the list of repositories with their
/// worktrees, under a label for each organization unless the person turned
/// that off; and Settings at the foot.
///
/// It draws its own rows rather than using a `List`, because its rows fill
/// with gray on hover and when selected, and swap a label for commands on
/// hover, which a sidebar list can't do. So it handles the arrow keys
/// itself.
///
/// A row that an agent is working in, waiting in or has finished in has a mark
/// for it (decision 41), unless the person turned the marks off in Settings,
/// which takes the Agents section away too.
struct Sidebar: View {
    let list: RepositoryList
    /// What agents are doing, which the rows read for their marks.
    let monitor: AgentMonitor
    @Binding var selection: WorktreeSelection?
    /// Whether the window shows Settings, which the button at the foot opens.
    @Binding var showsSettings: Bool
    let locate: (ListedRepository) -> Void
    /// The row whose popover for a new worktree is open, which the menu bar's
    /// New Worktree… opens too (decision 82).
    @Binding var newWorktreeRow: WorktreeSelection?
    /// Makes a new branch in a new worktree from a row's worktree, and shows
    /// it. It returns what git said if it refused.
    let createWorktree: (WorktreeSelection, String) async -> String?
    /// Whether the menu bar's Clone Repository… asked for Add Repositories'
    /// clone form, which opens it and turns this back off (decision 113).
    @Binding var asksToClone: Bool
    /// The folder of the worktree whose agent this window saw finish, or saw
    /// finished as it showed the worktree. Its row stays in Agents, with a
    /// check, until the window shows another worktree.
    var seenHere: String?
    /// Whether the rows show agents' marks, as the person chose in Settings.
    var marks = AgentMarksSetting()
    @AppStorage(SidebarSettings.groupsByOrganization) private var groupsByOrganization = true
    @AppStorage(SidebarSettings.sort) private var sort = SidebarSort.name
    /// The groups that are collapsed, one to a line. Like how the list is
    /// grouped and sorted, it's one setting for every window.
    @AppStorage(SidebarSettings.collapsedGroups) private var collapsedGroups = ""
    /// Whether linked worktrees have rows, which history's rows and the menu on
    /// the repository's name make optional (decisions 95 and 176). It's one setting for every window too.
    @AppStorage(SidebarSettings.showsWorktrees) private var showsWorktrees = SidebarSettings.showsWorktreesByDefault
    /// Whether the Agents section shows only its label, for every window.
    @AppStorage(SidebarSettings.collapsesAgents) private var collapsesAgents = false
    /// The worktree this window showed last in each repository, by the
    /// repository's git directory, which a repository's row goes back to while
    /// worktrees have no rows of their own.
    @State private var lastShown: [String: WorktreeSelection] = [:]
    @State private var isAddingRepositories = false
    /// Opens the menu that groups and sorts the list for VoiceOver's press.
    @State private var arrangementOpener = RefMenuOpener()
    @State private var adding = AddRepositoriesState()
    @State private var deletions = WorktreeDeletionModel()
    @State private var repairs = WorktreeRepairModel()
    /// The git directory of the repository whose name is a field, while the
    /// person renames it (decision 171).
    @State private var renaming: String?
    /// Whether the filter's field shows under the title row, and what's typed
    /// in it. Each window has its own.
    @State private var isFiltering = false
    @State private var filter = SidebarFilter()
    /// Whether the pointer is over the sidebar, where the Agents section
    /// keeps its rows and their order.
    @State private var isPointerInside = false
    /// The row to scroll to once its worktree is the selected one. A click
    /// in the Agents section can select a worktree whose collapsed repository
    /// has no row for it, and the row is only there once the window has the
    /// selection, which is an update later.
    @State private var rowToReveal: WorktreeSelection?
    @FocusState private var isFocused: Bool
    /// Whether the field of the repository being renamed has the keys.
    @FocusState private var isRenameFieldFocused: Bool
    @FocusState private var isFilterFocused: Bool
    /// Off while the window hides the sidebar.
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// Whether the window is in front. The Agents section holds still only
    /// then, since a click on a window behind brings it forward and selects
    /// nothing.
    @Environment(\.appearsActive) private var appearsActive
    /// A new version of Roga, which shows at the foot, beside Settings.
    @Environment(Updates.self) private var updates: Updates?

    var body: some View {
        let groups = list.groups
        let arrangement = arrangement
        let layout = SidebarLayout(groups: groups, arrangement: arrangement, selection: selection, filter: filter)
        let items = layout.items
        ScrollViewReader { scroller in
            VStack(alignment: .leading, spacing: 0) {
                strip
                if isFiltering {
                    SidebarFilterField(text: $filter.text, isFocused: $isFilterFocused) {
                        // The down arrow goes on into the list, as it does
                        // from Add Repositories' filter. With no matches
                        // there's no row to go to, and the keys stay in the
                        // field, where the next ones are wanted.
                        guard !items.isEmpty else { return }
                        isFocused = true
                        _ = handle(.downArrow, items: items, scroller)
                    } close: {
                        closeFilter()
                    }
                }
                AgentsOverList {
                    if let monitor = marks.monitor(monitor) {
                        AgentsSection(
                            monitor: monitor,
                            list: list,
                            selection: selection,
                            seenHere: seenHere,
                            filter: filter,
                            // The filter looks in the name the list gives a
                            // repository, in both lists.
                            repositoryTitle: layout.title(of:),
                            holds: isPointerInside && appearsActive,
                            isCollapsed: $collapsesAgents
                        ) { row in
                            let shown = self.row(showing: row)
                            if selection == row {
                                reveal(shown, in: items, scroller)
                            } else {
                                rowToReveal = shown
                                select(row)
                            }
                        }
                    }
                    rows(items, groups: groups, arrangement: arrangement, scroller)
                }
                foot
            }
        }
        .background { PointerInside(isInside: $isPointerInside) }
        .dialog { deletions.dialog ?? repairs.dialog }
        .onChange(of: asksToClone, initial: true) {
            guard asksToClone, list.isConnected else { return }
            asksToClone = false
            adding.source = .url
            isAddingRepositories = true
        }
    }

    // MARK: The title row's buttons

    /// The sidebar's part of the title row, which the traffic lights and the
    /// button that hides the sidebar sit over at its start. At its end are
    /// the buttons for what isn't about one repository: filtering the list,
    /// grouping and sorting it, and adding repositories (decision 210). Each
    /// is as tall as a row, and the last one's fill ends where the rows' do.
    private var strip: some View {
        ZStack(alignment: .trailing) {
            TitleRowDragArea()
            HStack(spacing: 2) {
                filterButton
                arrangementMenu
                addButton
            }
            .padding(.trailing, SidebarMetrics.inset)
        }
        .frame(height: TitleBar.height)
    }

    /// Shows and hides the filter's field. It looks pressed while the field
    /// shows, as a panel's search button does.
    private var filterButton: some View {
        Button {
            if isFiltering { closeFilter() } else { isFiltering = true }
        } label: {
            Icon.search.image
        }
        .buttonStyle(IconButtonStyle(size: SidebarMetrics.stripButton, isOn: isFiltering))
        .tooltip("Filter")
        .accessibilityLabel("Filter")
    }

    /// Takes the field away with what was typed in it, and gives the list
    /// back the keys.
    private func closeFilter() {
        isFiltering = false
        filter.text = ""
        // A field that goes away with the keys leaves this set, which would
        // keep the field from taking them the next time it opens.
        isFilterFocused = false
        isFocused = true
    }

    /// Opens Add Repositories' card under it, which takes the keys as it
    /// opens, for its filter and the clone form's fields (decision 139). It
    /// keeps its gray while the card is open, to say where the card came
    /// from.
    private var addButton: some View {
        HoverIcon(isPressed: isAddingRepositories, size: SidebarMetrics.stripButton) { Icon.plus.image }
            .disabled(!list.isConnected)
            .opensOnPress($isAddingRepositories, isEnabled: list.isConnected, open: addRepositories)
            .cardPopover(isPresented: $isAddingRepositories, placement: .below, takesKeys: true) {
                AddRepositories(list: list, state: $adding, selection: $selection, lookInAnotherFolder: lookInAnotherFolder, chooseCloneFolder: chooseCloneFolder)
            }
            // Looks for clones as the window opens, so that the card opens
            // at its full size the first time too. It takes a few
            // milliseconds, off the main actor.
            .task {
                guard adding.found == nil else { return }
                let found = await list.clonesToAdd(alsoLookingIn: adding.pickedFolders)
                if adding.found == nil { adding.found = found }
            }
            .tooltip("Add Repositories")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Add Repositories")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) {
                if list.isConnected { addRepositories() }
            }
    }

    /// Opens Add Repositories. With nothing listed and no folder picked, the
    /// card has nowhere to look, so this asks for a folder first.
    private func addRepositories() {
        if list.repositories.isEmpty && adding.pickedFolders.isEmpty {
            lookInAnotherFolder()
        } else {
            isAddingRepositories = true
        }
    }

    // MARK: The foot

    /// Settings, under a line across the sidebar, and beside it a new version
    /// of Roga while one waits, in the brand's orange because a click
    /// installs it or shows it (decisions 43 and 210).
    private var foot: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
            // A narrow sidebar has no room for Settings' title beside a new
            // version, whose words say what a click does, so Settings is
            // then its gear alone.
            ViewThatFits(in: .horizontal) {
                footButtons(namesSettings: true)
                footButtons(namesSettings: false)
            }
            .padding(.horizontal, SidebarMetrics.inset)
            .padding(.vertical, 6)
        }
    }

    private func footButtons(namesSettings: Bool) -> some View {
        HStack(spacing: 8) {
            // Settings isn't something the list can show, so it keeps the
            // gray of something open while the sheet is up.
            Button {
                showsSettings = true
            } label: {
                HStack(spacing: 8) {
                    Icon.settings.image
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    if namesSettings { Text("Settings") }
                }
            }
            .buttonStyle(FootButtonStyle(isOpen: showsSettings))
            .fixedSize()
            .tooltip(namesSettings ? nil : "Settings", edge: .top)
            .accessibilityLabel("Settings")
            Spacer(minLength: 0)
            if let updates, let pending = updates.pending {
                Button(pending.title, action: updates.open)
                    .buttonStyle(FootButtonStyle(tint: Palette.action))
                    .fixedSize()
            }
        }
    }

    /// How the list is grouped and sorted, and which groups are collapsed.
    private var arrangement: SidebarArrangement {
        SidebarArrangement(groupsByOrganization: groupsByOrganization, sort: sort, collapsed: SidebarArrangement.collapsed(from: collapsedGroups), showsWorktrees: showsWorktrees)
    }

    private func setCollapsed(_ isCollapsed: Bool, _ group: SidebarGroup) {
        var collapsed = SidebarArrangement.collapsed(from: collapsedGroups)
        if isCollapsed { collapsed.insert(group) } else { collapsed.remove(group) }
        collapsedGroups = SidebarArrangement.saved(collapsed)
    }

    /// The button in the title row with a menu that groups and sorts the list
    /// and shows or hides worktrees, as the View menu does. It's one of
    /// Roga's own menus, which puts the checkmark at the right of the option
    /// that's chosen.
    private var arrangementMenu: some View {
        let entries = arrangementEntries
        return HoverIcon(size: SidebarMetrics.stripButton) { Icon.slidersHorizontal.image }
            .overlay { RefMenuArea(entries: entries, opensOnClick: true, opener: arrangementOpener) }
            .tooltip("Group and Sort")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Group and Sort")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { arrangementOpener.open() }
            .accessibilityActions { refMenuActions(entries) }
    }

    private var arrangementEntries: [RefMenu.Entry] {
        SidebarMenus.arrangement(
            groupsByOrganization: groupsByOrganization,
            sort: sort,
            showsWorktrees: showsWorktrees,
            setGrouping: { groupsByOrganization = $0 },
            setSort: { sort = $0 },
            setShowsWorktrees: { showsWorktrees = $0 }
        )
    }

    /// Asks for a folder to look in, then shows the popover with the clones in
    /// it.
    private func lookInAnotherFolder() {
        askForFolder { chooseRepositoryFolder(message: "Choose a repository or a folder to scan.") } then: { folder in
            adding.pickedFolders.append(folder)
        }
    }

    /// Asks for a folder for the clone form to clone into, and picks it there.
    private func chooseCloneFolder() {
        askForFolder(choose: chooseCloneDestination) { folder in
            if !adding.clone.chosenFolders.contains(folder) { adding.clone.chosenFolders.append(folder) }
            adding.clone.folder = folder
        }
    }

    /// Asks for a folder with the open panel, and passes it to `then`. The
    /// card closes while the open panel is up, so that it isn't left over the
    /// window with the keys gone elsewhere, and opens again after, unless the
    /// panel was cancelled before the card was ever open.
    private func askForFolder(choose: @escaping () -> String?, then: @escaping (String) -> Void) {
        let wasOpen = isAddingRepositories
        isAddingRepositories = false
        Task {
            let folder = choose()
            if let folder { then(folder) }
            if folder != nil || wasOpen { isAddingRepositories = true }
        }
    }

    /// The list: each group's rows under its label, which stays at the top
    /// of the list while its rows scroll under it, or every row under
    /// Repositories when there are no groups (decision 210).
    private func rows(_ items: [SidebarItem], groups: RepositoryGroups, arrangement: SidebarArrangement, _ scroller: ScrollViewProxy) -> some View {
        let sections = SidebarLayout.sections(of: items)
        return ScrollView {
            // Lazy, so that a change of the sidebar's width, on every frame
            // while its line is dragged, lays out the rows in view rather
            // than every row in the list.
            LazyVStack(alignment: .leading, spacing: SidebarMetrics.rowSpacing, pinnedViews: [.sectionHeaders]) {
                ForEach(sections) { section in
                    Section {
                        ForEach(section.rows) { item in
                            row(item)
                        }
                        // The room over the next label, which is the
                        // section's own, so that the label has none over it
                        // while it's at the top of the list.
                        if section.id != sections.last?.id {
                            Color.clear
                                .frame(height: SidebarMetrics.sectionGap - 2 * SidebarMetrics.rowSpacing)
                        }
                    } header: {
                        label(of: section)
                            // Over the rows that scroll under it.
                            .background(Palette.sidebar)
                    }
                }
                if sections.isEmpty && filter.isOn {
                    Text("No matches")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
            }
            // Only what loading changes, so that expanding a repository
            // or arranging the list still happens at once.
            .animation(SidebarMotion.movement(reducesMotion), value: LoadProgress(groups.all))
            .padding(.horizontal, SidebarMetrics.inset)
            .padding(.bottom, 8)
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        // The list takes the keys as the window opens. With keyboard
        // navigation on, the window would give them to the first control
        // at the top left, the button that hides the sidebar.
        .task { isFocused = true }
        // The window turns the sidebar off while it's hidden, and the
        // keys then go elsewhere, rather than moving a selection out of
        // sight.
        .onChange(of: isEnabled) { _, isEnabled in
            if !isEnabled {
                isFocused = false
                isFilterFocused = false
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow, .return]) { press in
            handle(press.key, items: items, scroller)
        }
        // Escape takes the filter away from the list too, where the down
        // arrow leaves its field for.
        .onKeyPress(.escape) {
            guard isFiltering, renaming == nil else { return .ignored }
            closeFilter()
            return .handled
        }
        .focusedValue(\.deleteSelectedWorktree, deleteSelectedWorktree(items: items))
        .onChange(of: arrangement) {
            if let selection { reveal(row(showing: selection), in: items, scroller) }
        }
        .onChange(of: selection, initial: true) { _, selection in
            if let selection { lastShown[selection.repository] = selection }
            // A worktree picked in the Agents section has its row from here
            // on.
            if let rowToReveal {
                self.rowToReveal = nil
                if let selection, row(showing: selection) == rowToReveal { reveal(rowToReveal, in: items, scroller) }
            }
        }
        // The menu bar's New Worktree… opens the popover on the selected
        // row, which has to be in view for it to hang from.
        .onChange(of: newWorktreeRow) {
            if let newWorktreeRow { reveal(newWorktreeRow, in: items, scroller) }
        }
    }

    /// A section's label: its group's, which folds the group, or Repositories
    /// over a list without groups, which has nothing to fold into.
    @ViewBuilder private func label(of section: SidebarSection) -> some View {
        if let item = section.label, case .group(let group, let title, let isCollapsed, _) = item {
            if filter.isOn {
                // A filter shows what matches in every group, folded or not,
                // so a label has nothing to fold until the filter is cleared.
                // A click that folded the group would show nothing here, and
                // fold it in every other window.
                SectionLabel(title: title)
            } else {
                GroupLabel(title: title, isCollapsed: isCollapsed, agents: agents(of: item)) {
                    isFocused = true
                    setCollapsed(!isCollapsed, group)
                }
            }
        } else {
            // How many it has is in its tooltip rather than beside it
            // (decision 84).
            let count = section.rows.count { if case .repository = $0 { true } else { false } }
            SectionLabel(title: "Repositories")
                .help("\(count.formatted()) \(count == 1 ? "repository" : "repositories")")
                .accessibilityValue(count.formatted())
        }
    }

    @ViewBuilder private func row(_ item: SidebarItem) -> some View {
        switch item {
        case .group:
            // A group's label is its section's header.
            EmptyView()
        case .repository(let repository, let title, let detail):
            let home = repository.home
            // With worktrees hidden, the row stands for every worktree of its
            // repository: it's selected while the window shows any of them,
            // and goes back to the one this window showed last.
            // Its mark is then the most urgent of theirs, so that an agent
            // waiting in one still shows.
            let isSelected = showsWorktrees ? selection == home : selection?.repository == repository.path
            let rowAgents = showsWorktrees ? agents(of: item) : agents(forWorktrees: repository.worktrees.map(\.path), repositoryName: repository.folderName)
            RepositoryRow(repository: repository, list: list, title: title, detail: detail, standsForWorktrees: !showsWorktrees, isFiltered: filter.isOn, isSelected: isSelected, isOpen: newWorktreeRow == home, isRenaming: renaming == repository.path, renameFocus: $isRenameFieldFocused, agents: rowAgents) {
                if showsWorktrees {
                    select(home)
                } else if selection?.repository != repository.path {
                    select(lastShownWorktree(of: home))
                } else {
                    isFocused = true
                }
            } toggle: {
                isFocused = true
                list.setExpanded(!repository.isExpanded, repository)
            } openInNewWindow: {
                openWindow(value: WorkspaceWindow(selection: home))
            } locate: {
                locate(repository)
            } newWorktree: {
                newWorktreeRow = home
            } rename: {
                startRenaming(repository)
            } finishRenaming: { name in
                if let name { list.rename(repository, to: name) }
                // Starting to rename another row ends this one, and the other
                // row's rename then keeps going.
                guard renaming == repository.path else { return }
                renaming = nil
                // A field that goes away with the keys leaves this set, which
                // would keep the next field from taking them.
                isRenameFieldFocused = false
            } returnKeys: {
                // The keys go back to the list, as they do in Finder, unless
                // another rename has started since.
                if renaming == nil { isFocused = true }
            }
            .modifier(newWorktreePopover(on: home, from: repository.worktrees.first, in: repository))
        case .worktree(let repository, let worktree, let isLast):
            let row = WorktreeSelection(repository: repository.path, worktree: worktree.path)
            WorktreeRow(
                worktree: worktree,
                uncommittedFiles: repository.uncommittedFiles[worktree.path] ?? 0,
                hasConflicts: repository.conflictedWorktrees.contains(worktree.path),
                statusFailure: .worktree(repository.statusFailures[worktree.path]),
                unfinished: repository.unfinishedWork[worktree.path],
                isLoading: !repository.hasCounted,
                isDeleting: repository.deletingWorktrees.contains(worktree.path),
                isSelected: selection == row,
                isOpen: newWorktreeRow == row,
                isLast: isLast,
                makesJJWorkspaces: repository.makesJJWorkspaces,
                agents: agents(of: item)
            ) {
                select(row)
            } openInNewWindow: {
                openWindow(value: WorkspaceWindow(selection: row))
            } newWorktree: {
                newWorktreeRow = row
            } locate: {
                repairs.locate(worktree, in: repository, list: list) { select($0) }
            } delete: {
                deletions.askToDelete(worktree, in: repository, list: list)
            } unlock: {
                repairs.unlock(worktree, in: repository, list: list)
            }
            .modifier(newWorktreePopover(on: row, from: worktree, in: repository))
        case .hiddenWorktrees(let repository, let title, _, let uncommittedFiles, let hasConflicts, let statusFailures):
            HiddenWorktreesRow(title: title, uncommittedFiles: uncommittedFiles, hasConflicts: hasConflicts, statusFailure: .hidden(statusFailures), agents: agents(of: item)) {
                isFocused = true
                list.setExpanded(true, repository)
            }
        }
    }

    /// The popover for a new worktree, which hangs from the row of the worktree
    /// it starts from, the way Add Repositories' hangs from its row, rather than
    /// from the row's + button, which goes once the pointer leaves the row.
    private func newWorktreePopover(on row: WorktreeSelection, from worktree: Worktree?, in repository: ListedRepository) -> NewWorktreePopoverModifier {
        NewWorktreePopoverModifier(
            isPresented: Binding {
                newWorktreeRow == row
            } set: { isPresented in
                if isPresented {
                    newWorktreeRow = row
                } else if newWorktreeRow == row {
                    newWorktreeRow = nil
                }
            },
            start: worktree.flatMap(NewWorktreePopover.start(of:)),
            workspaceStart: worktree.flatMap(repository.workspaceStart(from:))
        ) { name in
            await createWorktree(row, name)
        }
    }

    /// Where a row finds what agents are doing in the worktrees it stands for,
    /// or nil while the marks are turned off.
    func agents(of item: SidebarItem) -> RowAgents? {
        agents(forWorktrees: item.markedWorktrees, repositoryName: item.repositoryName)
    }

    /// Where a row finds what agents are doing in these worktrees, by their
    /// folders, or nil while the marks are turned off.
    private func agents(forWorktrees worktrees: [String], repositoryName: String? = nil) -> RowAgents? {
        marks.monitor(monitor).map { RowAgents(monitor: $0, list: list, worktrees: worktrees, repositoryName: repositoryName) }
    }

    /// The id the list gives a worktree's row, which is what the scroller
    /// finds it by. The rows have no ids of their own on top of the list's:
    /// a row with one stayed as it was drawn when its section changed, as
    /// when the first group's label arrives, and kept its old name.
    private func id(ofRow row: WorktreeSelection) -> String {
        if let repository = list.repository(at: row.repository), repository.home == row {
            return SidebarItem.id(ofRepository: repository.path)
        }
        return SidebarItem.id(ofWorktree: row.worktree)
    }

    /// Scrolls the least that brings a worktree's row into view, clear of the
    /// label that stays at the top of the list. The scroller counts a row
    /// under that label as in view, so this asks for the row above first,
    /// which the label then covers in its place, and for the row itself
    /// after that, in case it's below what shows. The first row has none
    /// above it, so the list goes to its top.
    private func reveal(_ row: WorktreeSelection, in items: [SidebarItem], _ scroller: ScrollViewProxy) {
        let id = id(ofRow: row)
        let rows = items.filter { item in
            if case .group = item { false } else { true }
        }
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        guard index > 0 else {
            // As far down as the first row goes, which is where it is with
            // the list at its top.
            scroller.scrollTo(id, anchor: .bottom)
            return
        }
        scroller.scrollTo(rows[index - 1].id)
        // Once that has moved the list, or left it alone.
        Task { @MainActor in scroller.scrollTo(id) }
    }

    /// The row that shows a worktree: its own, or with worktrees hidden, its
    /// repository's.
    private func row(showing selection: WorktreeSelection) -> WorktreeSelection {
        guard !showsWorktrees, let repository = list.repository(at: selection.repository) else { return selection }
        return repository.home
    }

    /// What a repository's row shows while worktrees are hidden: the worktree
    /// this window showed last in the repository, while it's still there, or
    /// else the main worktree.
    private func lastShownWorktree(of home: WorktreeSelection) -> WorktreeSelection {
        lastShown[home.repository].flatMap { list.resolve($0) } ?? home
    }

    /// Turns the repository's name into a field. The list lets go of the
    /// keys, which the field takes as it appears. The row has to be in view,
    /// because the list makes rows only as they come into view.
    private func startRenaming(_ repository: ListedRepository) {
        isFocused = false
        renaming = repository.path
        // The field is there from the next update on, if its row is in view.
        Task { @MainActor in isRenameFieldFocused = true }
    }

    private func select(_ row: WorktreeSelection) {
        isFocused = true
        selection = row
    }

    /// What asks to delete the selected row's worktree, as its menu does, for the menu
    /// bar's command. A main worktree has no such row, because git won't remove it.
    private func deleteSelectedWorktree(items: [SidebarItem]) -> (() -> Void)? {
        for case .worktree(let repository, let worktree, _) in items
        where WorktreeSelection(repository: repository.path, worktree: worktree.path) == selection
            && !repository.deletingWorktrees.contains(worktree.path) {
            return { deletions.askToDelete(worktree, in: repository, list: list) }
        }
        return nil
    }

    /// The up and down arrows move between the worktrees showing. The right and
    /// left arrows show and hide the linked worktrees of the selected one's
    /// repository. Return renames the selected repository.
    private func handle(_ key: KeyEquivalent, items: [SidebarItem], _ scroller: ScrollViewProxy) -> KeyPress.Result {
        // While a name's field has the keys, they're the field's: Return keeps
        // the name and the arrows move in the text. A field that hasn't got
        // them leaves the list its keys.
        guard renaming == nil || !isRenameFieldFocused else { return .ignored }
        switch key {
        case .upArrow, .downArrow:
            let rows: [WorktreeSelection] = items.compactMap { item in
                switch item {
                case .repository(let repository, _, _):
                    repository.home
                case .worktree(let repository, let worktree, _) where !worktree.isPrunable:
                    WorktreeSelection(repository: repository.path, worktree: worktree.path)
                default:
                    nil
                }
            }
            let step = key == .downArrow ? 1 : -1
            let shownRow = selection.map { row(showing: $0) }
            let index = (rows.firstIndex { $0 == shownRow } ?? (step > 0 ? -1 : rows.count)) + step
            guard rows.indices.contains(index) else { return .handled }
            select(showsWorktrees ? rows[index] : lastShownWorktree(of: rows[index]))
            reveal(rows[index], in: items, scroller)
            return .handled
        case .leftArrow, .rightArrow:
            // With worktrees hidden, there are none to show or hide, and a
            // filter shows the ones that match whichever way the repository
            // is.
            guard showsWorktrees, !filter.isOn, let selection, let repository = list.repository(at: selection.repository) else { return .ignored }
            list.setExpanded(key == .rightArrow, repository)
            return .handled
        case .return:
            // Return renames the repository whose row is selected, as in
            // Finder (decision 171). A linked worktree's row has no name of
            // its own to give.
            // A filter can leave the selected repository out of the list, and
            // a name with no row has no field: the rename would wait unseen,
            // and take the keys when the row came back.
            guard let selection, let repository = list.repository(at: selection.repository),
                  repository.cloning == nil,
                  showsWorktrees ? selection == repository.home : true,
                  items.contains(where: { $0.id == SidebarItem.id(ofRepository: repository.path) })
            else { return .ignored }
            // The selected row may be out of view, as it is right after a
            // rename moves it in the order (issue #243).
            reveal(repository.home, in: items, scroller)
            startRenaming(repository)
            return .handled
        default:
            return .ignored
        }
    }
}

/// The sidebar's measurements, from the design canvas's boards (decision 210).
nonisolated enum SidebarMetrics {
    /// The room on either side of the rows, and of the title row's buttons.
    static let inset: CGFloat = 8
    /// The room between one row and the next.
    static let rowSpacing: CGFloat = 2
    /// The room between a section's last row and the next section's label.
    static let sectionGap: CGFloat = 10
    /// How tall a section's label is.
    static let labelHeight: CGFloat = 26
    /// How wide and tall a button in the sidebar's part of the title row is:
    /// as tall as a row.
    static let stripButton: CGFloat = 28
    /// The size of the gray words beside a name and under it: a branch, a
    /// count, a second line.
    static let detailSize: CGFloat = 12
}

/// A button at the foot of the sidebar: as tall as a row, as wide as its
/// words, and filled with a row's gray under the pointer. It keeps the
/// darker gray while what it opened is up, which isn't a selection but says
/// where the sheet came from. One with a tint has its words in it, at medium
/// weight, as a new version of Roga does in the brand's orange.
private struct FootButtonStyle: ButtonStyle {
    var isOpen = false
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        Fill(isPressed: configuration.isPressed || isOpen, tint: tint) {
            configuration.label
        }
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private struct Fill<Label: View>: View {
        let isPressed: Bool
        let tint: Color?
        @ViewBuilder var label: Label
        @State private var isHovering = false

        var body: some View {
            label
                .font(.system(size: 13, weight: tint == nil ? .regular : .medium))
                .foregroundStyle(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.primary))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: SidebarRowMetrics.height)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isPressed ? Palette.selection : isHovering ? Palette.hover : .clear)
                }
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
        }
    }
}

/// Puts the Agents section over the list. The section gets the height it
/// takes of half the room, and the list the rest, so that many agents can't
/// push the repositories out (decision 210). With no section, the list has
/// all of it.
///
/// It keeps no state. A window that changes height lays the two out again,
/// and the sidebar's rows aren't worked out again for it, as they would be
/// if the height were something the sidebar kept.
struct AgentsOverList: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
            return
        }
        // What the section takes of half the room: all its rows when they
        // fit, and never less than its label and a row.
        let half = (bounds.height / 2).rounded(.down)
        let agents = min(bounds.height, subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: half)).height)
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: agents))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + agents), proposal: ProposedViewSize(width: bounds.width, height: bounds.height - agents))
    }
}

/// The field that narrows the list and the Agents section to the names that
/// have what's typed (decision 210). It opens under the title row with the
/// keys, in the ring of the field the cursor is in, and Escape closes it.
private struct SidebarFilterField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    /// What the down arrow does, which is going on into the list.
    let moveDown: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 7) {
            Icon.search.image
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Filter", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(isFocused)
                .onKeyPress(.downArrow) {
                    moveDown()
                    return .handled
                }
                .onExitCommand(perform: close)
                .accessibilityLabel("Filter")
        }
        .padding(.horizontal, 9)
        .frame(height: SidebarRowMetrics.height)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Palette.surface)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isFocused.wrappedValue ? Palette.action : Palette.fieldEdge, lineWidth: isFocused.wrappedValue ? 1.5 : 1)
        }
        .padding(.horizontal, SidebarMetrics.inset)
        .padding(.bottom, 6)
        // The field can't take the keys until it's in the window, which
        // takes a moment after the button shows it.
        .task {
            try? await Task.sleep(for: .milliseconds(100))
            // Closed again before then, it has nothing to give the keys to.
            guard !Task.isCancelled else { return }
            isFocused.wrappedValue = true
        }
    }
}

/// Says whether the pointer is over the view it's behind, for as long as it
/// is, whichever app is in front. SwiftUI's `onHover` can miss the pointer
/// leaving when what's under it changes, and the Agents section stays as it
/// is for as long as this says the pointer is here, so it asks AppKit, and
/// looks again whenever its tracking area is set up anew.
private struct PointerInside: NSViewRepresentable {
    @Binding var isInside: Bool

    func makeNSView(context: Context) -> TrackingView {
        TrackingView()
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.changed = { isInside in
            if self.isInside != isInside { self.isInside = isInside }
        }
        // A window that goes behind or is hidden with the pointer over it
        // never hears the pointer leave, so it looks again as it comes back.
        _ = context.environment.appearsActive
        view.look()
    }

    static func dismantleNSView(_ view: TrackingView, coordinator: ()) {
        view.changed(false)
    }

    final class TrackingView: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var trackingArea: NSTrackingArea?
        private var isInside = false {
            didSet {
                guard isInside != oldValue else { return }
                // Not while SwiftUI is updating the view this is behind.
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.changed(self.isInside)
                }
            }
        }

        /// Clicks and the pointer go to the views in front of it.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea { removeTrackingArea(trackingArea) }
            let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .enabledDuringMouseDrag, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area)
            trackingArea = area
            look()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            look()
        }

        override func mouseEntered(with event: NSEvent) {
            isInside = true
        }

        override func mouseExited(with event: NSEvent) {
            isInside = false
        }

        /// Whether the pointer is over it right now, which entering and
        /// leaving don't say when the view moved under a still pointer. A
        /// window in front of this one has the pointer, not this view.
        func look() {
            guard let window, window.isVisible,
                  NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
            else {
                isInside = false
                return
            }
            isInside = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
    }
}

/// A label over a run of the sidebar's rows: Agents, an organization's name,
/// or Repositories (decision 210). It's small, gray and semibold, and starts
/// where the rows' text does.
///
/// One that folds its rows fills with a row's gray under the pointer, and a
/// click folds or unfolds them. A chevron after its name points right all the
/// time while they're folded, so that a folded label doesn't pass for an open
/// one, and down, only while the pointer is over the label, while they show.
/// Either takes the same room, so nothing moves. What it says about the rows
/// it hides goes at its right end.
struct SectionLabel<Trailing: View>: View {
    let title: String
    /// Whether its rows are folded away, or nil for a label that doesn't
    /// fold.
    var isCollapsed: Bool?
    var toggle: () -> Void = {}
    @ViewBuilder var trailing: Trailing
    @State private var isHovering = false

    init(title: String, isCollapsed: Bool? = nil, toggle: @escaping () -> Void = {}, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.isCollapsed = isCollapsed
        self.toggle = toggle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 3) {
            FadingText(title)
                .font(.system(size: 11, weight: .semibold))
                .kerning(0.11)
            if let isCollapsed {
                Chevron(pointsDown: !isCollapsed)
                    .opacity(isCollapsed || isHovering ? 1 : 0)
            }
            Spacer(minLength: 6)
            trailing
        }
        .foregroundStyle(.secondary)
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: SidebarMetrics.labelHeight)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovering && isCollapsed != nil ? Palette.hover : .clear)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isCollapsed != nil { toggle() }
        }
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isCollapsed == nil ? .isHeader : [.isHeader, .isButton])
    }
}

/// A group's label, which folds the group's repositories away. A folded
/// group's label has the mark of the most urgent agent among the worktrees it
/// hides, in the column of the rows' marks, so that one waiting for you still
/// shows. It has no commands, so the mark stays on hover. The marks' preview
/// in Settings draws one too, over the rows it shows.
struct GroupLabel: View {
    let title: String
    let isCollapsed: Bool
    let agents: RowAgents?
    let toggle: () -> Void

    var body: some View {
        let agent = agents?.summary
        SectionLabel(title: title, isCollapsed: isCollapsed, toggle: toggle) {
            if let agent {
                let repoName = agent.state == .working ? (agents?.activeRepositoryName(fallback: title) ?? title) : nil
                SidebarMark(summary: agent, repositoryName: repoName)
                    .frame(width: SidebarRowMetrics.markWidth)
            }
        }
        .accessibilityValue([isCollapsed ? "Collapsed" : "Expanded", agent?.description].compactMap(\.self).joined(separator: ", "))
        .accessibilityAction(.default, toggle)
    }
}

/// How tall and wide the parts of a sidebar row are (decision 210).
nonisolated enum SidebarRowMetrics {
    /// How tall a row is with one line, and with two.
    static let height: CGFloat = 28
    static let twoLineHeight: CGFloat = 46
    /// How far down the second line starts, and how tall it is.
    static let secondLineTop: CGFloat = 25
    static let secondLineHeight: CGFloat = 16
    /// How wide an agent's mark is, with the room around it: the width of a
    /// command's button, which takes its place on hover.
    static let markWidth: CGFloat = 24
}

/// What a click on a sidebar row does to it: it fills with gray while the
/// pointer is over it, a little darker while it's selected, and it acts as
/// the mouse button goes down when it selects something, as a row in a list
/// does (decision 128). The list's rows and the Agents section's share it.
struct SidebarRowSurface: ViewModifier {
    var isSelected = false
    var isEnabled = true
    var canSelect = true
    var selectsOnPress = false
    @Binding var isHovering: Bool
    let action: () -> Void
    /// Whether the mouse button is down on a row that selects on the press.
    @GestureState private var isPressed = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Palette.selection : isHovering && isEnabled ? Palette.hover : .clear)
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
            .gesture(TapGesture().onEnded { if isEnabled && canSelect { action() } }, isEnabled: !selectsOnPress)
            // A drag that starts at once stands for the press. Attached with
            // `gesture`, it gives way to the row's own buttons, such as the
            // chevron, so a press on one of them doesn't select the row too, as a
            // long press's onPressingChanged would (decision 128).
            .gesture(DragGesture(minimumDistance: 0).updating($isPressed) { _, isPressed, _ in isPressed = true }, isEnabled: selectsOnPress)
            .onChange(of: isPressed) { _, isPressed in
                if isPressed && isEnabled && canSelect { action() }
            }
            .onHover { isHovering = $0 }
    }
}

/// A row in the sidebar's list, 28 points tall, which is macOS's medium
/// sidebar size (decision 210). It fills with gray while the pointer is over
/// it, and a little darker while it's selected. The commands show while the
/// pointer is over it: a 24-point button 2 points from the row's top and 4
/// from its right edge.
///
/// An agent's mark sits at the right edge, in a box as wide as a command's
/// button, and the menu's button covers it on hover (decisions 41 and 58).
/// What the agent is doing is in the Agents section, so the row doesn't say.
/// The label, such as the count, sits just before that box, which every row
/// keeps whether or not it has a mark, so that the counts line up and the
/// pointer never hides one. In a narrow row, the label and the mark's box
/// keep their width and the row's own text gives way.
///
/// While Roga itself has something to say about the row, such as a rebase
/// that stopped on conflicts, the row grows a second line under its own
/// text, and is 46 points tall (decisions 48 and 210). The first line stays
/// where it is in a row with one, and the second starts 25 points down, where
/// its own text does. Its words run toward the right edge and fade out before
/// the short part that ends under the mark.
struct SidebarRow<Content: View, Trailing: View, Commands: View>: View {
    var isSelected = false
    /// Whether it does anything. A row that doesn't is dimmed, and shows no
    /// commands on hover.
    var isEnabled = true
    /// Whether clicking it selects it. A row that can't be selected but is
    /// enabled still fills and shows its commands on hover, as a worktree whose
    /// folder is missing does, for its menu.
    var canSelect = true
    /// Whether a click acts as the mouse button goes down, as a row in a list is
    /// selected, rather than as it comes back up (decision 128). A repository's
    /// and a worktree's rows do. The row for hidden worktrees waits for the
    /// button to come up, as a button with words does.
    var selectsOnPress = false
    /// What agents are doing in the row's worktrees, or nil for no mark.
    var agent: AgentSummary?
    /// The repository's folder name, which picks the working mark's daily animation, so that renaming
    /// the repository doesn't change it (decision 171).
    var repositoryName: String? = nil
    /// What the row's worktree stopped partway through, if it did.
    var unfinished: UnfinishedWork?
    /// What would go wrong with a commit because of who it goes out as, for a
    /// repository's row.
    var identityProblem: CommitIdentity.Problem?
    /// How far along a clone of the row's repository is, while git makes it.
    var cloning: CloneLine?
    /// How far the second line stands from the row's content, to start where
    /// the row's own text does.
    var lineIndent: CGFloat = 0
    let action: () -> Void
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var commands: Commands
    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    init(
        isSelected: Bool = false,
        isEnabled: Bool = true,
        canSelect: Bool = true,
        selectsOnPress: Bool = false,
        agent: AgentSummary?,
        repositoryName: String? = nil,
        unfinished: UnfinishedWork? = nil,
        identityProblem: CommitIdentity.Problem? = nil,
        cloning: CloneLine? = nil,
        lineIndent: CGFloat = 0,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder commands: () -> Commands
    ) {
        self.isSelected = isSelected
        self.isEnabled = isEnabled
        self.canSelect = canSelect
        self.selectsOnPress = selectsOnPress
        self.agent = agent
        self.repositoryName = repositoryName
        self.unfinished = unfinished
        self.identityProblem = identityProblem
        self.cloning = cloning
        self.lineIndent = lineIndent
        self.action = action
        self.content = content()
        self.trailing = trailing()
        self.commands = commands()
    }

    var body: some View {
        let line = RowLine(unfinished: unfinished, identity: identityProblem, cloning: cloning)
        // A row without commands, such as the one for hidden worktrees, keeps
        // its mark on hover.
        let showsCommands = isHovering && isEnabled && Commands.self != EmptyView.self
        let markWidth = SidebarRowMetrics.markWidth
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                content
                    .frame(maxHeight: .infinity)
                Spacer(minLength: 6)
                HStack(spacing: 0) {
                    HStack(spacing: 0) { trailing }
                    ZStack(alignment: .trailing) {
                        Color.clear
                            .frame(width: markWidth, height: 0)
                        if let agent {
                            SidebarMark(summary: agent, repositoryName: repositoryName)
                                .frame(width: markWidth)
                                .opacity(showsCommands ? 0 : 1)
                        }
                        if showsCommands {
                            HStack(spacing: 0) { commands }
                                // A press on a command is the command's. The ⋯
                                // opens its menu through an AppKit view, and
                                // SwiftUI's gestures see a press there too, so
                                // this one takes it from the row's (decision 128).
                                .gesture(DragGesture(minimumDistance: 0), isEnabled: selectsOnPress)
                        }
                    }
                }
                // The label and the mark's place keep their width, so that a
                // narrow row cuts the branch's name short rather than a count.
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: markWidth)
                .padding(.top, (SidebarRowMetrics.height - markWidth) / 2)
            }
            .frame(height: SidebarRowMetrics.height)
            if let line {
                RowLineView(line: line)
                    .frame(maxWidth: .infinity, maxHeight: SidebarRowMetrics.secondLineHeight, alignment: .leading)
                    .padding(.leading, lineIndent)
                    // Its short part ends under the mark.
                    .padding(.trailing, 6)
                    .padding(.top, SidebarRowMetrics.secondLineTop - SidebarRowMetrics.height)
                    .transition(SidebarMotion.words(reducesMotion))
            }
        }
        // The line fades in, inside the frame below, so that the row still
        // takes its new height at once (decision 48). It goes at once, since
        // the row is short again and fading words would hang over the next.
        .animation(line == nil ? nil : SidebarMotion.arrival(reducesMotion), value: line == nil)
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: line == nil ? SidebarRowMetrics.height : SidebarRowMetrics.twoLineHeight, alignment: .top)
        .modifier(SidebarRowSurface(isSelected: isSelected, isEnabled: isEnabled, canSelect: canSelect, selectsOnPress: selectsOnPress, isHovering: $isHovering, action: action))
    }
}

/// What a sidebar row's second line is about, when it has one (decisions 48
/// and 210). It's what Roga itself has to say about the row: a merge, rebase
/// or revert that stopped partway, or else a commit that would go wrong
/// because of who it goes out as (decision 103), which stays until the config
/// is fixed. A repository that's being cloned has nothing else to say, so its
/// clone's progress is all its line shows (decision 113). What an agent is
/// doing is in the Agents section, and a row with none of these has one line.
enum RowLine: Equatable {
    case unfinished(UnfinishedWork)
    case identity(CommitIdentity.Problem)
    case cloning(CloneLine)

    init?(unfinished: UnfinishedWork?, identity: CommitIdentity.Problem? = nil, cloning: CloneLine? = nil) {
        if let cloning {
            self = .cloning(cloning)
        } else if let unfinished {
            self = .unfinished(unfinished)
        } else if let identity {
            self = .identity(identity)
        } else {
            return nil
        }
    }
}

/// A row's second line, at 12 points, in two parts (decision 51). Its words
/// start under the row's own text and fade out where they don't fit, before
/// the short part at the right, which says how far along stopped work is.
/// Stopped work is red while there are conflicts.
private struct RowLineView: View {
    let line: RowLine

    var body: some View {
        switch line {
        case .unfinished(let unfinished):
            let parts = unfinished.rowParts
            Self.parts(words: parts.words, end: parts.end)
                .foregroundStyle(unfinished.hasConflicts ? AnyShapeStyle(Palette.red) : AnyShapeStyle(.secondary))
                .help(unfinished.help)
        case .identity(let problem):
            HStack(spacing: 4) {
                Icon.warning.image
                    .font(.system(size: 10 / 1.128, weight: .semibold))
                FadingText(IdentityWords.rowWords(problem))
                    .font(.system(size: SidebarMetrics.detailSize))
            }
            .foregroundStyle(AgentColors.warn)
            .help(IdentityWords.problem(problem).detail)
        case .cloning(let cloning):
            Self.parts(words: cloning.words, end: cloning.end)
                .foregroundStyle(.secondary)
                .help(cloning.help)
        }
    }

    /// The words, and the short part at the right.
    private static func parts(words: String, end: String?) -> some View {
        HStack(spacing: 0) {
            FadingText(words)
            Spacer(minLength: 8)
            if let end {
                Text(end)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .font(.system(size: SidebarMetrics.detailSize))
    }
}

/// The part of the line under a repository's row that a row under it draws:
/// straight down past the row, or for the last one, around a corner toward the
/// row's first line, which is the middle of a one-line row (decision 48). Each
/// row also draws the gap above it, since a row drawn later would cover
/// anything the one above drew over it.
struct WorktreeConnector: View {
    let isLast: Bool
    /// How far the row's text stands from the row's content, to clear the line.
    static let textIndent: CGFloat = 20

    var body: some View {
        Line(isLast: isLast)
            .stroke(Color.primary.opacity(0.25), lineWidth: 1)
            .allowsHitTesting(false)
    }

    private nonisolated struct Line: Shape {
        let isLast: Bool

        func path(in rect: CGRect) -> Path {
            // On half points, so that a line one point wide stays sharp.
            let x: CGFloat = 14.5
            let rowSpacing = SidebarMetrics.rowSpacing
            var path = Path()
            path.move(to: CGPoint(x: x, y: rect.minY - rowSpacing))
            if isLast {
                let middle = (rect.minY + SidebarRowMetrics.height / 2).rounded(.down) + 0.5
                path.addArc(tangent1End: CGPoint(x: x, y: middle), tangent2End: CGPoint(x: x + 9, y: middle), radius: 6)
                path.addLine(to: CGPoint(x: x + 9, y: middle))
            } else {
                path.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            return path
        }
    }
}

/// The button that opens the menu of a row's commands, which shows while the
/// pointer is over the row.
private struct RowMenu: View {
    let entries: [RefMenu.Entry]

    var body: some View {
        HoverIcon(size: 24) { Icon.ellipsis.image }
            .overlay { RefMenuArea(entries: entries, opensOnClick: true) }
            .help("More")
        .accessibilityLabel("More")
    }
}

/// A repository's row, which selects its main worktree. The chevron after its
/// name shows or hides its linked worktrees.
///
/// While worktrees have no rows (decision 95), it stands for all of them: it
/// has no chevron, its count adds up their files, and its mark and second line
/// are for the most urgent of them.
private struct RepositoryRow: View {
    let repository: ListedRepository
    let list: RepositoryList
    let title: String
    let detail: String?
    let standsForWorktrees: Bool
    /// Whether a filter narrows the list. The worktrees that match then show
    /// whether the repository is expanded or not, so the row has nothing to
    /// show or hide, and no chevron.
    let isFiltered: Bool
    let isSelected: Bool
    /// Whether its popover for a new worktree is open, which keeps the row's
    /// gray to say where the popover came from, as Add Repositories' row does.
    let isOpen: Bool
    /// Whether its name is a field, while the person renames it (decision
    /// 171).
    let isRenaming: Bool
    /// Whether its field has the keys, which the sidebar asks for as the
    /// field appears.
    let renameFocus: FocusState<Bool>.Binding
    let agents: RowAgents?
    let select: () -> Void
    let toggle: () -> Void
    let openInNewWindow: () -> Void
    let locate: () -> Void
    let newWorktree: () -> Void
    /// Turns its name into a field.
    let rename: () -> Void
    /// Ends the rename with the name typed, or nil when it was cancelled.
    let finishRenaming: (String?) -> Void
    /// Gives the list back the keys once the field has gone, unless a click
    /// elsewhere took them.
    let returnKeys: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// The terminal its menu's Open in row names, which redraws the row when
    /// Settings changes it.
    @AppStorage(TerminalApp.key) private var terminal = TerminalApp.terminal

    var body: some View {
        let agent = agents?.summary
        let hasChevron = folds
        let identity = self.identity
        let cloning = repository.cloning.map(CloneLine.init(job:))
        SidebarRow(isSelected: isSelected || isOpen, canSelect: cloning == nil && !isRenaming, selectsOnPress: true, agent: agent, repositoryName: repository.folderName, unfinished: unfinished, identityProblem: identity?.problem, cloning: cloning, action: select) {
            // A repository's name is medium, so that it reads as the head of
            // the worktrees under it, which are regular (decision 210).
            HStack(spacing: 6) {
                if isRenaming {
                    RepositoryNameField(name: repository.name, folderName: repository.folderName, isFocused: renameFocus, finish: finishRenaming, returnKeys: returnKeys)
                        .layoutPriority(1)
                } else {
                    FadingText(SidebarName(title).text)
                        .font(.system(size: 13, weight: .medium))
                        .layoutPriority(1)
                }
                if hasChevron {
                    Button(action: toggle) {
                        Chevron(pointsDown: repository.isExpanded, style: .tertiary)
                            .frame(width: 16, height: 16)
                    }
                    .buttonStyle(HeadingButtonStyle())
                    .help(repository.isExpanded ? "Hide \(worktreesTitle)" : "Show \(worktreesTitle)")
                    .transition(SidebarMotion.words(reducesMotion))
                }
                if let detail, !isRenaming {
                    FadingText(detail)
                        .font(.system(size: SidebarMetrics.detailSize))
                        .foregroundStyle(.secondary)
                        // As far from the name as it is from the chevron.
                        .padding(.leading, hasChevron ? 0 : 6)
                        .transition(SidebarMotion.words(reducesMotion))
                }
            }
            // The branch and the chevron come once the repository opens.
            .animation(SidebarMotion.arrival(reducesMotion), value: detail)
            .animation(SidebarMotion.arrival(reducesMotion), value: hasChevron)
            .opacity(problem != nil ? 0.6 : isLoading ? SidebarMotion.loadingOpacity : 1)
            .animation(SidebarMotion.brightening(reducesMotion), value: isLoading)
        } trailing: {
            HStack(spacing: 0) {
                // Before the count, where the eye looks for what's unusual
                // about a repository (decisions 103 and 105).
                if case .someoneElse(let someone) = identity {
                    IdentityPerson(look: .init(identity), style: .inline)
                        .help(IdentityWords(identity: someone).tooltip)
                        .padding(.trailing, RowLabel.gap)
                        .transition(SidebarMotion.label(reducesMotion))
                }
                RowLabel(words: problem, count: ownUncommittedFiles, hasConflicts: ownHasConflicts, failure: ownStatusFailure)
            }
            .animation(SidebarMotion.arrival(reducesMotion), value: identity?.someoneElse)
        } commands: {
            RowMenu(entries: menu)
        }
        .overlay { RefMenuArea(entries: menu) }
        .rowHelp(folder: repository.folder, agent: agent)
        // The field, while there is one, is VoiceOver's to type in.
        .accessibilityElement(children: isRenaming ? .contain : .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(
            [detail, cloning?.spoken, linkedWorktreesDescription, unfinished?.title, agent?.description, changedFilesDescription(ownUncommittedFiles, hasConflicts: ownHasConflicts), ownStatusFailure?.spoken, identity.map(IdentityWords.spoken), folds ? (repository.isExpanded ? "Expanded" : "Collapsed") : nil, problem]
                .compactMap(\.self)
                .joined(separator: ", ")
        )
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default) {
            if cloning == nil { select() }
        }
        .accessibilityActions {
            if folds {
                Button(repository.isExpanded ? "Hide \(worktreesTitle)" : "Show \(worktreesTitle)", action: toggle)
            }
            refMenuActions(menu)
        }
    }

    /// How many worktrees the repository has besides the main one.
    private var linkedWorktrees: Int {
        repository.worktrees.count { !$0.isMain }
    }

    /// Whether the row shows and hides linked worktrees.
    private var folds: Bool {
        linkedWorktrees > 0 && !standsForWorktrees && !isFiltered
    }

    /// The worktrees the row counts: its own, the main one, while the rows under
    /// it count theirs, or all of them while there are no rows under it.
    private var countedWorktrees: [Worktree] {
        standsForWorktrees ? repository.worktrees : Array(repository.worktrees.prefix(1))
    }

    private var ownUncommittedFiles: Int {
        countedWorktrees.reduce(0) { $0 + (repository.uncommittedFiles[$1.path] ?? 0) }
    }

    private var ownHasConflicts: Bool {
        countedWorktrees.contains { repository.conflictedWorktrees.contains($0.path) }
    }

    private var ownStatusFailure: StatusFailureNote? {
        guard standsForWorktrees, repository.worktrees.count > 1 else {
            return .worktree(repository.worktrees.first.flatMap { repository.statusFailures[$0.path] })
        }
        return .hidden(countedWorktrees.count { repository.statusFailures[$0.path] != nil })
    }

    /// What the main worktree stopped partway through, if it did. While the row
    /// stands for every worktree, one stopped on conflicts comes first.
    private var unfinished: UnfinishedWork? {
        let stopped = countedWorktrees.compactMap { repository.unfinishedWork[$0.path] }
        return stopped.first(where: \.hasConflicts) ?? stopped.first
    }

    private var linkedWorktreesDescription: String? {
        let isJJ = main?.jjWorkspace != nil
        return switch linkedWorktrees {
        case 0: nil
        case 1: isJJ ? "1 other workspace" : "1 linked worktree"
        case let count: isJJ ? "\(count) other workspaces" : "\(count) linked worktrees"
        }
    }

    /// What the chevron shows and hides: a repository jj shares has
    /// workspaces (decision 143).
    private var worktreesTitle: String {
        main?.jjWorkspace != nil ? "Workspaces" : "Worktrees"
    }

    /// The main worktree, or the bare repository's entry, once the
    /// repository is open.
    private var main: Worktree? {
        repository.session == nil ? nil : repository.worktrees.first
    }

    private var problem: String? {
        switch repository.state {
        case .opening, .open, .cloning: nil
        case .missing: "Missing"
        case .failed: "Can't open"
        }
    }

    /// What the row says about who the repository's commits go out as: a
    /// tinted person for someone other than the global identity, or a second line
    /// when a commit would go wrong. A bare repository says nothing, since
    /// nothing is committed in it.
    private var identity: IdentityException? {
        guard repository.worktrees.first?.isBare != true else { return nil }
        return IdentityException(repository.identity, defaultIdentity: list.defaultIdentity)
    }

    /// Whether the row is still waiting for its count, which a repository
    /// that can't be opened never gets.
    private var isLoading: Bool {
        problem == nil && !repository.hasCounted
    }

    private var menu: [RefMenu.Entry] {
        if repository.cloning != nil {
            return SidebarMenus.entries(forCloning: repository.cloning?.isCancelling == true) { [list, repository] in
                list.cancelClone(repository)
            }
        }
        return SidebarMenus.entries(
            forRepository: main,
            cantOpen: problem != nil,
            makesJJWorkspaces: repository.makesJJWorkspaces,
            terminal: terminal.installedOrTerminal,
            actions: SidebarMenus.RepositoryActions(
                openInNewWindow: openInNewWindow,
                newWorktree: newWorktree,
                locate: locate,
                remove: { [list, repository] in list.remove(repository) },
                reveal: reveal,
                openInTerminal: openInTerminal,
                rename: rename
            )
        )
    }
}

/// The field a repository's name becomes while the person renames it, as a
/// file's name does in Finder (decision 171). Return keeps what's typed, and
/// so does clicking elsewhere, while Escape leaves the name as it was. An
/// empty field goes back to the folder name, which it shows until something
/// is typed.
private struct RepositoryNameField: View {
    let folderName: String
    /// Whether it has the keys, which the sidebar owns, as it owns the list's.
    let isFocused: FocusState<Bool>.Binding
    let finish: (String?) -> Void
    /// Gives the list back the keys, once the field has gone.
    let returnKeys: () -> Void
    @State private var text: String
    /// Whether it has ended, so that losing the keys after Return or Escape
    /// doesn't end it again.
    @State private var hasEnded = false
    /// Whether it has had the keys, so that it ends only on losing them, and
    /// not while it waits for them as it appears.
    @State private var hasHadFocus = false
    /// Whether the keys go back to the list as it goes, which they do
    /// unless a click elsewhere took them.
    @State private var handsBackKeys = true
    /// Hears Escape while the field is there.
    @State private var escapeMonitor: Any?

    init(name: String, folderName: String, isFocused: FocusState<Bool>.Binding, finish: @escaping (String?) -> Void, returnKeys: @escaping () -> Void) {
        self.folderName = folderName
        self.isFocused = isFocused
        self.finish = finish
        self.returnKeys = returnKeys
        _text = State(initialValue: name)
    }

    var body: some View {
        TextField("Name", text: $text, prompt: Text(folderName))
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .labelsHidden()
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
            // Its text starts where the name's does.
            .padding(.leading, -5)
            .focused(isFocused)
            .onSubmit { end(text, handsBackKeys: true) }
            // The text field's editor takes Escape before SwiftUI could see
            // it, so it's caught as it comes in, as a card does.
            .onAppear {
                escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    guard event.keyCode == 53, isFocused.wrappedValue else { return event }
                    end(nil, handsBackKeys: true)
                    return nil
                }
                // It takes the keys whenever it appears, which can be after
                // the sidebar asked for them, once its row has scrolled into
                // view.
                Task { @MainActor in isFocused.wrappedValue = true }
            }
            .onDisappear {
                if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
                escapeMonitor = nil
                // Its row went out of view or out of the list, or another
                // row's rename took its place. That ends it, keeping what's
                // typed, as a click elsewhere does.
                end(text, handsBackKeys: true)
                // The window drops the keys as the field goes, so the list
                // asks for them once it has gone.
                if handsBackKeys { Task { @MainActor in returnKeys() } }
            }
            .onChange(of: isFocused.wrappedValue) { _, isFocused in
                if isFocused {
                    hasHadFocus = true
                } else if hasHadFocus {
                    // A click elsewhere took the keys, and they stay there.
                    end(text, handsBackKeys: false)
                }
            }
            .accessibilityLabel("Repository name")
    }

    private func end(_ name: String?, handsBackKeys: Bool) {
        guard !hasEnded else { return }
        hasEnded = true
        self.handsBackKeys = handsBackKeys
        finish(name)
    }
}

/// A linked worktree's branch, under its repository with a line to it. Its
/// tooltip has its folder, under what its agents are doing.
///
/// One whose folder is missing can't be selected, and its branch is dimmed, as a
/// missing repository's name is. On hover it shows its menu's button, which is
/// where to find the folder or delete the worktree.
private struct WorktreeRow: View {
    let worktree: Worktree
    let uncommittedFiles: Int
    let hasConflicts: Bool
    let statusFailure: StatusFailureNote?
    /// What the worktree stopped partway through, if it did.
    let unfinished: UnfinishedWork?
    /// Whether its repository's files haven't been counted yet.
    let isLoading: Bool
    let isDeleting: Bool
    let isSelected: Bool
    /// Whether its popover for a new worktree is open.
    let isOpen: Bool
    let isLast: Bool
    /// Whether jj shares its repository, where a new folder is a jj
    /// workspace (decision 146).
    let makesJJWorkspaces: Bool
    let agents: RowAgents?
    let select: () -> Void
    let openInNewWindow: () -> Void
    let newWorktree: () -> Void
    let locate: () -> Void
    let delete: () -> Void
    let unlock: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// The terminal its menu's Open in row names, which redraws the row when
    /// Settings changes it.
    @AppStorage(TerminalApp.key) private var terminal = TerminalApp.terminal

    var body: some View {
        let agent = agents?.summary
        SidebarRow(isSelected: isSelected || isOpen, isEnabled: !isDeleting, canSelect: canSelect, selectsOnPress: true, agent: agent, repositoryName: agents?.repositoryName, unfinished: unfinished, lineIndent: WorktreeConnector.textIndent, action: select) {
            FadingText(SidebarName(worktree.sidebarTitle).text)
                .font(.system(size: 13))
                .opacity(worktree.isPrunable ? 0.6 : isLoading ? SidebarMotion.loadingOpacity : 1)
                .animation(SidebarMotion.brightening(reducesMotion), value: isLoading)
                .padding(.leading, WorktreeConnector.textIndent)
        } trailing: {
            RowLabel(
                words: isDeleting ? "Deleting…" : worktree.isPrunable ? "Folder missing" : nil,
                count: uncommittedFiles,
                hasConflicts: hasConflicts,
                failure: statusFailure,
                lock: worktree.lockHelp
            )
        } commands: {
            RowMenu(entries: menu)
        }
        .overlay { WorktreeConnector(isLast: isLast) }
        .overlay { RefMenuArea(entries: menu) }
        .rowHelp(folder: worktree.path, agent: agent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(worktree.title)
        .accessibilityValue([subtitle, unfinished?.title, agent?.description, worktree.isLocked ? "Locked" : nil, changedFilesDescription(uncommittedFiles, hasConflicts: hasConflicts), statusFailure?.spoken].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default) {
            if canSelect { select() }
        }
        .accessibilityActions {
            refMenuActions(menu)
        }
    }

    private var canSelect: Bool {
        !worktree.isPrunable && !isDeleting
    }

    private var subtitle: String {
        worktree.isPrunable ? "Its folder is missing" : (worktree.path as NSString).lastPathComponent
    }

    private var menu: [RefMenu.Entry] {
        SidebarMenus.entries(
            forWorktree: worktree,
            isDeleting: isDeleting,
            makesJJWorkspaces: makesJJWorkspaces,
            terminal: terminal.installedOrTerminal,
            actions: SidebarMenus.WorktreeActions(
                openInNewWindow: openInNewWindow,
                newWorktree: newWorktree,
                locate: locate,
                delete: delete,
                unlock: unlock,
                reveal: reveal,
                openInTerminal: openInTerminal
            )
        )
    }
}

/// The row under a collapsed repository that stands for the worktrees it
/// hides, and shows them. Its mark is the most urgent of theirs, and stays on
/// hover, since the row has no commands.
private struct HiddenWorktreesRow: View {
    let title: String
    let uncommittedFiles: Int
    let hasConflicts: Bool
    let statusFailure: StatusFailureNote?
    let agents: RowAgents?
    let show: () -> Void

    var body: some View {
        let agent = agents?.summary
        SidebarRow(agent: agent, repositoryName: agents?.repositoryName, lineIndent: WorktreeConnector.textIndent, action: show) {
            FadingText(title)
                .font(.system(size: SidebarMetrics.detailSize))
                .foregroundStyle(.secondary)
                .padding(.leading, WorktreeConnector.textIndent)
        } trailing: {
            RowLabel(count: uncommittedFiles, hasConflicts: hasConflicts, failure: statusFailure)
        } commands: {
            EmptyView()
        }
        .overlay { WorktreeConnector(isLast: true) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([agent?.description, changedFilesDescription(uncommittedFiles, hasConflicts: hasConflicts), statusFailure?.spoken].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, show)
    }
}

/// Hides or shows the sidebar. It's a plain icon like the sidebar's other
/// buttons, rather than the glass button macOS puts in the toolbar.
struct SidebarToggle: View {
    @Binding var visibility: SidebarVisibility

    var body: some View {
        Button {
            visibility.toggle()
        } label: {
            Icon.panelLeft.image
        }
        .buttonStyle(.icon)
        .help(visibility.commandTitle)
        .accessibilityLabel(visibility.commandTitle)
    }
}

/// Whether a window shows its sidebar. The sidebar is Roga's own column
/// rather than macOS's split view, which macOS 26 floats as a panel of glass
/// under the title bar (decision 170). It shows and hides at once.
struct SidebarVisibility: Equatable {
    var isShown = true

    /// What the button and the View menu call hiding or showing the sidebar.
    var commandTitle: String {
        isShown ? "Hide Sidebar" : "Show Sidebar"
    }

    mutating func toggle() {
        isShown.toggle()
    }
}

/// How wide the sidebar is: 312 points at first, and dragged anywhere from 256
/// to 560. It's one setting for every window.
enum SidebarWidth {
    static let minimum = 256.0
    static let ideal = 312.0
    static let maximum = 560.0
    /// The narrowest the rest of the window gets beside it.
    static let minimumBeside = 400.0
    static let key = "sidebarWidth"

    /// The width the sidebar starts at before it's ever dragged: the one macOS's
    /// split view saved for the first window, while Roga used it, so that the
    /// sidebar keeps the width someone gave it.
    static let initial = splitViewWidth(UserDefaults.standard.array(forKey: splitViewKey)) ?? ideal

    /// Where macOS's split view saved the first window's sidebar.
    static let splitViewKey = "NSSplitView Subview Frames workspace-AppWindow-1, SidebarNavigationSplitView"

    /// The sidebar's width in what the split view saved: a line for each of its
    /// panes, the sidebar first, as "x, y, width, height, collapsed, hidden".
    static func splitViewWidth(_ saved: [Any]?) -> Double? {
        guard let line = saved?.first as? String else { return nil }
        let fields = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count >= 4, let width = Double(fields[2]), width > 0, !fields.dropFirst(4).contains("YES") else { return nil }
        return min(max(width, minimum), maximum)
    }
}

extension EnvironmentValues {
    /// The moment a picture of the sidebar stands at, such as the marks'
    /// preview in Settings. Its rows and their tooltips say how long an agent
    /// has been at it as of this moment, so the picture doesn't change while
    /// it's open. Nil in the sidebar itself, whose rows go by the time now.
    @Entry var sidebarPictureDate: Date? = nil
}

extension FocusedValues {
    /// Whether the focused window shows its sidebar, for the View menu.
    @Entry var sidebarVisibility: Binding<SidebarVisibility>?
    /// What asks to delete the worktree selected in the sidebar, while the keyboard is
    /// in the sidebar. Anywhere else Command-Delete has to stay what it is in text.
    @Entry var deleteSelectedWorktree: (() -> Void)?
}

/// What a row says just before its mark's place: words about the row itself,
/// such as Missing or Deleting…, or else a gray lock for a locked worktree and
/// its count, at the size of the gray words beside a name (decision 210).
/// Whatever comes, as when a look finishes counting, comes in where it goes
/// rather than appearing at once, and a count that changes rolls to its new
/// number (decision 99).
private struct RowLabel: View {
    /// The room between its parts, and between it and the mark's place.
    static let gap: CGFloat = 6

    var words: String?
    let count: Int
    let hasConflicts: Bool
    let failure: StatusFailureNote?
    /// The lock's tooltip, for a locked worktree.
    var lock: String?
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// Everything it shows, which it animates the changes of.
    private struct Shown: Equatable {
        var words: String?
        var count: Int
        var hasConflicts: Bool
        var failure: StatusFailureNote?
        var isLocked: Bool
    }

    var body: some View {
        let hasCount = count > 0 || failure != nil
        HStack(spacing: 0) {
            if let words {
                Text(words)
                    .font(.system(size: SidebarMetrics.detailSize))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, Self.gap)
                    .transition(SidebarMotion.label(reducesMotion))
            } else {
                if let lock {
                    Icon.lock.image
                        .font(.system(size: SidebarMetrics.detailSize))
                        .foregroundStyle(.tertiary)
                        .padding(.trailing, Self.gap)
                        .help(lock)
                        .transition(SidebarMotion.label(reducesMotion))
                }
                if hasCount {
                    UncommittedCount(count: count, hasConflicts: hasConflicts, failure: failure)
                        .transition(SidebarMotion.label(reducesMotion))
                }
            }
        }
        .animation(SidebarMotion.arrival(reducesMotion), value: Shown(words: words, count: count, hasConflicts: hasConflicts, failure: failure, isLocked: lock != nil))
    }
}

/// How the sidebar takes in what loads after its rows show (decision 99). The
/// names of the saved repositories show at once, and each row fills in as git
/// answers: its branch when the repository opens, then its count. A row's
/// name is faint until its count is in, and then comes up to full strength.
/// What arrives comes in softly where it goes, out of a slight blur, rather
/// than appearing at once, so that a list filling in reads as one settling
/// motion rather than a run of jumps. Someone who asked for less motion gets
/// fades instead.
enum SidebarMotion {
    /// How strong a row's name is while its count isn't in yet.
    static let loadingOpacity = 0.45

    /// What a count, a branch's name or a second line animates with as it
    /// comes in.
    static func arrival(_ reducesMotion: Bool) -> Animation {
        reducesMotion ? .easeOut(duration: 0.2) : .smooth(duration: 0.4)
    }

    /// What a faint name animates with as it comes up to full strength, a
    /// little slower than its count arrives, so that the row settles after it.
    static func brightening(_ reducesMotion: Bool) -> Animation {
        .easeOut(duration: reducesMotion ? 0.2 : 0.55)
    }

    /// What rows that loading inserts or moves animate with, or nil to place
    /// them at once.
    static func movement(_ reducesMotion: Bool) -> Animation? {
        reducesMotion ? nil : .smooth(duration: 0.35)
    }

    /// A count or a label grows to its size from its right end, which stays
    /// where it is, as it comes into focus. One that goes only fades, since
    /// the row is done with it.
    static func label(_ reducesMotion: Bool) -> AnyTransition {
        guard !reducesMotion else { return .opacity }
        return .asymmetric(
            insertion: .modifier(active: Softened(amount: 1, smallest: 0.6), identity: Softened(amount: 0, smallest: 0.6)),
            removal: .modifier(active: Softened(amount: 1), identity: Softened(amount: 0))
        )
    }

    /// Words, such as a branch's name or a second line, come into focus where
    /// they are. Growing would move them along the line they're on.
    static func words(_ reducesMotion: Bool) -> AnyTransition {
        guard !reducesMotion else { return .opacity }
        return .modifier(active: Softened(amount: 1), identity: Softened(amount: 0))
    }
}

/// Something on its way in or out: faded, blurred, and smaller toward its
/// right end, by `amount`, from none to all the way.
private struct Softened: ViewModifier {
    let amount: Double
    /// How small it gets at its smallest. 1 doesn't grow it at all.
    var smallest: Double = 1
    /// How far its blur spreads at its most, in points.
    private static let blur: CGFloat = 3

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - (1 - smallest) * amount, anchor: .trailing)
            .blur(radius: Self.blur * amount)
            .opacity(1 - amount)
    }
}

/// The repositories that are still loading: the ones that aren't open yet,
/// and the ones whose files haven't been counted yet. The list animates what
/// changes along with these, so that the rows a repository brings when it
/// opens, such as its worktrees, come in, and rows that move because of what
/// it found, as when the list is sorted by uncommitted changes, slide to their
/// places. Removing a repository that has loaded leaves both alone, so it
/// still happens at once, like anything else someone does to the list.
private struct LoadProgress: Equatable {
    var unopened: Set<String> = []
    var uncounted: Set<String> = []

    init(_ repositories: [ListedRepository]) {
        for repository in repositories {
            if repository.session == nil { unopened.insert(repository.path) }
            if !repository.hasCounted { uncounted.insert(repository.path) }
        }
    }
}

/// How many files a row's worktrees have uncommitted, in orange, or in red with a
/// triangle when some of them have conflicts, so that a stuck worktree shows
/// without selecting it (decision 28).
///
/// A worktree whose files git can't list has a triangle too, in orange, so
/// that it doesn't pass for one with nothing to commit. Its tooltip says what
/// git said. The count leaves that worktree out, and there's no number when
/// it's the row's only one.
struct UncommittedCount: View {
    let count: Int
    let hasConflicts: Bool
    var failure: StatusFailureNote?
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        if let failure {
            label.help(failure.help)
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: 3) {
            if hasConflicts || failure != nil {
                Icon.warning.image
            }
            if count > 0 || failure == nil {
                // A new number rolls in, up or down as the count went, when
                // what draws the count animates it, as `RowLabel` does.
                Text(count, format: .number)
                    .contentTransition(reducesMotion ? .opacity : .numericText(value: Double(count)))
            }
        }
        .font(.system(size: SidebarMetrics.detailSize))
        .monospacedDigit()
        .foregroundStyle(hasConflicts ? Palette.red : Color.orange)
        .padding(.trailing, 6)
    }
}

/// What a sidebar row says about worktrees whose uncommitted files git
/// couldn't list: for one worktree, what git said, and for the row of hidden
/// worktrees, how many of them.
struct StatusFailureNote: Equatable {
    /// The tooltip of the row's triangle.
    var help: String
    /// What VoiceOver reads among the row's other facts.
    var spoken: String

    static func worktree(_ message: String?) -> Self? {
        message.map { Self(help: "\(RepositoryModel.statusFailureTitle): \($0)", spoken: "can't list changed files") }
    }

    static func hidden(_ count: Int) -> Self? {
        guard count > 0 else { return nil }
        let which = count == 1 ? "1 of these worktrees" : "\(count) of these worktrees"
        return Self(help: "\(RepositoryModel.statusFailureTitle) in \(which).", spoken: "can't list changed files in \(which)")
    }
}

/// Whether the person uses agents, as Settings › Agents turns them on, for the
/// views that say what agents are doing: the sidebar's rows and the worktree
/// menu. While agents are off, neither says anything about them, so that
/// nothing shows what the person turned off (decisions 41 and 89).
///
/// Both views read it through this, rather than each keeping the key, so that
/// they can't come to disagree, and so that tests can give it defaults of
/// their own.
struct AgentMarksSetting: DynamicProperty {
    @AppStorage private var usesAgents: Bool

    /// - Parameter store: Where the choice is kept. Nil is the view's
    ///   `defaultAppStorage`, which is the standard defaults unless something
    ///   sets others.
    init(store: UserDefaults? = nil) {
        _usesAgents = AppStorage(wrappedValue: true, AgentPreferences.usesAgentsKey, store: store)
    }

    /// The monitor while agents are on, or nil while they're turned off.
    func monitor(_ monitor: AgentMonitor) -> AgentMonitor? {
        usesAgents ? monitor : nil
    }
}

/// Where a row finds what agents are doing in the worktrees it stands for.
///
/// Each row asks in its own body, rather than the list asking for all of them,
/// so that a mark changing redraws the rows and leaves the list, which would
/// lay out every row again, alone.
struct RowAgents {
    let monitor: AgentMonitor
    let list: RepositoryList
    /// The folders of the worktrees the row stands for.
    let worktrees: [String]
    /// The repository's folder name when the row belongs to a single
    /// repository, which picks the working mark's daily animation.
    var repositoryName: String? = nil

    var summary: AgentSummary? {
        monitor.summary(forWorktrees: worktrees, in: list)
    }

    /// The folder name to pick a working mark's daily animation from. For a
    /// repository's own rows, that's its folder name; for a collapsed group,
    /// the folder name of the hidden repository whose agent is working, or
    /// `fallback`.
    func activeRepositoryName(fallback: String) -> String {
        if let repositoryName { return repositoryName }
        for path in worktrees {
            if monitor.summary(forWorktree: path, in: list)?.state == .working,
               let repo = list.repositories.first(where: { $0.worktrees.contains { $0.path == path } }) {
                return repo.folderName
            }
        }
        return fallback
    }
}

extension View {
    /// A row's tooltip: its folder, under what its agents are doing while it
    /// has any, in the words of its mark's tooltip. The menu's button covers
    /// the mark while the pointer is over the row (decision 58), so the row
    /// says it, as the agent's line under the row did before the Agents
    /// section had it (decision 210).
    func rowHelp(folder: String, agent: AgentSummary?) -> some View {
        modifier(RowHelp(folder: folder, agent: agent))
    }
}

struct RowHelp: ViewModifier {
    let folder: String
    let agent: AgentSummary?
    @Environment(\.sidebarPictureDate) private var pictureDate

    func body(content: Content) -> some View {
        // It changes as the agent reaches another minute, as the mark's does,
        // and never for a row without one.
        TimelineView(WholeMinutes(of: [agent])) { context in
            content.help(Self.text(folder: folder, agent: agent, now: pictureDate ?? context.date))
        }
    }

    /// What it says: the folder alone, or under a line for the row's agents.
    static func text(folder: String, agent: AgentSummary?, now: Date) -> String {
        [agent?.help(now: now), folder].compactMap(\.self).joined(separator: "\n")
    }
}

/// A row's mark for its agents, with a tooltip that says what they're doing
/// and, from a minute on, for how long, as in "Claude Code is working, for 6
/// minutes". It redraws as that reaches another minute, and not in between.
struct SidebarMark: View {
    let summary: AgentSummary
    /// The repository's folder name, which picks the working mark's daily animation, so that renaming
    /// the repository doesn't change it (decision 171).
    var repositoryName: String? = nil
    @Environment(\.sidebarPictureDate) private var pictureDate

    var body: some View {
        TimelineView(minutes) { context in
            // The canvas draws marks 14 points wide, which is AgentMark's size.
            AgentMark(
                state: summary.state,
                animation: HouseWindowAnimation.forRepository(repositoryName ?? "", on: context.date)
            )
            .help(summary.help(now: pictureDate ?? context.date))
        }
    }

    /// When the tooltip changes. A finished mark's never does.
    var minutes: WholeMinutes {
        WholeMinutes(of: [summary])
    }
}

/// The moments when an agent that has been doing something since one of these
/// dates has been at it for another whole minute, which is when what says for
/// how long changes. Each comes a second after the minute, so that rounding
/// can't leave the count a minute short.
nonisolated struct WholeMinutes: TimelineSchedule, Equatable {
    var since: [Date]

    private static let margin: TimeInterval = 1

    init(since: [Date]) {
        self.since = since
    }

    /// The minutes of those of these agents that say for how long they've
    /// been at it, which are the ones working or waiting. A finished one says
    /// no time, so it has none, and nothing redraws for it.
    @MainActor init(of agents: [AgentSummary?]) {
        since = agents.compactMap { agent in
            agent.flatMap { $0.state == .finished ? nil : $0.since }
        }
    }

    func entries(from start: Date, mode: TimelineScheduleMode) -> UnfoldFirstSequence<Date> {
        sequence(first: start) { [since] date in
            since.map { begun in
                let minutes = ((date.timeIntervalSince(begun) - Self.margin) / 60).rounded(.down)
                return begun.addingTimeInterval(max(1, minutes + 1) * 60 + Self.margin)
            }.min()
        }
    }
}

private func changedFilesDescription(_ count: Int, hasConflicts: Bool = false) -> String? {
    count == 0 ? nil : RepositoryModel.filesTitle(count) + (hasConflicts ? ", with conflicts" : "")
}

func reveal(_ path: String) {
    NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
}

extension Worktree {
    /// What the sidebar calls the worktree: its branch, or the commit its
    /// detached `HEAD` is at. A jj workspace has jj's name for it, since its
    /// `HEAD` is always detached (decision 141).
    var title: String {
        if isBare { return "bare repository" }
        if let jjWorkspace { return jjWorkspace }
        if let branch { return Ref.shortName(branch) }
        if let head { return Self.title(detachedAt: head) }
        return "HEAD"
    }

    /// What a worktree on no branch is called, by the commit it's on.
    static func title(detachedAt head: ObjectID) -> String {
        "detached at " + head.hex.prefix(8)
    }

    /// What its row in the sidebar says: its title, or a jj workspace's name
    /// followed by `@`, as in `default@`, the way history's badge on its
    /// working copy names it. That says jj shares the repository
    /// (decision 156).
    var sidebarTitle: String {
        jjWorkspace.map { $0 + "@" } ?? title
    }

    /// The tooltip of a locked worktree's lock, with the reason the lock gives,
    /// or nil when it isn't locked.
    var lockHelp: String? {
        guard isLocked else { return nil }
        return lockReason.map { "Locked: " + $0 } ?? "Locked"
    }

    /// A line of its own for the lock's reason, in a tooltip whose other lines
    /// already say Locked, or nil when there's no reason to give.
    var lockReasonLine: String? {
        guard isLocked, let lockReason else { return nil }
        return "Reason for the lock: " + lockReason
    }
}
