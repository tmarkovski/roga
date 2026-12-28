import AppKit
import GitCore
import HistoryUI
import IconUI
import MenuUI
import SwiftUI
import ThemeUI

/// The card that the branch's name opens, which lists the repository's
/// worktrees, branches, stashes and tags, and the worktree's submodules
/// (decision 176, docs/main-window/refs-card.md). The field at its top narrows
/// all of them at once. At its foot is how far the branch is from the main
/// branch, which opens what else there is to know about the checkout, and what
/// makes a branch or a worktree.
///
/// Clicking a worktree shows it, as clicking its row in history does. Clicking a
/// ref selects its commit in history and leaves the card open, so that the next
/// one is a click away, and double-clicking a branch checks it out, as
/// double-clicking its badge in history does. Command-click and Shift-click pick
/// several local branches, which their menu deletes together, and a folder of
/// local branches has a menu that deletes the branches in it (decision 121).
/// A command that a row's menu runs takes the card away first, since what
/// it opens goes where the card was.
///
/// It draws its own rows rather than using a `List`, for the same reason as the
/// sidebar: its rows have marks of their own. So it handles the arrow keys
/// itself.
struct RefsCard: View {
    let model: RepositoryModel
    let worktree: Worktree
    let repositoryName: String
    /// The repository's folder name, which picks the daily animation of an
    /// agent's mark (decision 171).
    let folderName: String
    /// What's done with the repository's worktrees, or nil before the window
    /// knows them.
    let actions: WorktreeActions?
    /// Shows one of the repository's worktrees in the window, by its folder,
    /// with a commit selected in it, or with nil, its uncommitted changes.
    let showWorktree: (String, ObjectID?) -> Void
    @AppStorage(RefsCardSettings.sort) private var sort = RefsModel.Sort.name
    /// The terminal that a worktree's menu names.
    @AppStorage(TerminalApp.key) private var terminal = TerminalApp.terminal
    /// The sections that are collapsed, separated by commas. It's one setting
    /// for every repository, like the sizes of the panels.
    @AppStorage("collapsedRefSections") private var collapsedSections = ""
    /// The folders of branches that are closed, by what the full names in them
    /// start with, as in `refs/heads/tm/`, one to a line, since a branch's name
    /// can have a comma but not a line break. Like the sections, it's one
    /// setting for every repository, so a prefix someone uses everywhere stays
    /// open or closed everywhere.
    @AppStorage("collapsedRefFolders") private var collapsedFolders = ""
    @FocusState private var isListFocused: Bool
    @FocusState private var isFieldFocused: Bool
    /// Opens the card's menus for VoiceOver's press.
    @State private var menuOpener = RefMenuOpener()
    @State private var remotesOpener = RefMenuOpener()
    /// Whether it shows what there is to know about the checkout in place of
    /// the lists.
    @State private var showsCheckout = false
    /// The tallest the lists have been since the card opened, as far as the
    /// card has room for them. The card keeps that height as the field narrows
    /// them, so that the field doesn't move under what's being typed.
    @State private var listHeight: CGFloat = 200
    @Environment(\.cardRoom) private var room
    @Environment(\.dismissCard) private var dismissCard

    /// As wide as the graph it opens over in a window of 1280 points.
    static let width: CGFloat = 476
    /// How tall the field is, here and in the card with the changed files.
    static let fieldHeight: CGFloat = 44
    private static let checkoutHeight: CGFloat = 36
    private static let footHeight: CGFloat = 42
    /// How tall it gets, however tall the window is.
    private static let tallest: CGFloat = 660

    private var refs: RefsModel { model.refs }

    /// The most room the lists can take.
    private var listRoom: CGFloat {
        let around = Self.fieldHeight + Self.footHeight + (showsCheckoutRow ? Self.checkoutHeight + 1 : 0) + 2
        return max(120, min(room, Self.tallest) - around)
    }

    var body: some View {
        Group {
            if showsCheckout {
                CheckoutPopover(
                    branch: model.branch,
                    worktree: worktree,
                    repositoryName: repositoryName,
                    jj: model.jjBranchLine,
                    back: { showsCheckout = false },
                    unlock: { actions?.unlock(worktree) },
                    close: close
                )
            } else {
                VStack(spacing: 0) {
                    field
                    line
                    content
                        .frame(height: min(listHeight, listRoom))
                    line
                    if showsCheckoutRow {
                        CheckoutRow(branch: model.branch, worktree: worktree, jj: model.jjBranchLine, tint: model.currentBranchTint) { showsCheckout = true }
                            .frame(height: Self.checkoutHeight)
                        line
                    }
                    foot
                        .frame(height: Self.footHeight)
                }
            }
        }
        .frame(width: Self.width)
        .environment(\.isJJWorkspace, model.isJJWorkspace)
        .task(id: model.refsChecks) {
            await refs.load()
        }
        // The submodules are the worktree's, and change with its files as
        // well as its refs, so they follow every look at it (decision 75).
        .onChange(of: model.worktreeLooks, initial: true) {
            refs.readSubmodules(asOf: model.worktreeLooks)
        }
    }

    private var line: some View {
        Rectangle()
            .fill(CardPopoverMetrics.divider)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    /// A bare repository has nothing checked out.
    private var showsCheckoutRow: Bool { !worktree.isBare }

    // MARK: The field

    private var field: some View {
        @Bindable var refs = refs
        return HStack(spacing: 8) {
            Icon.search.image
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(Self.prompt(isJJ: model.isJJWorkspace), text: $refs.filter)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isFieldFocused)
                .onKeyPress(.downArrow) {
                    isListFocused = true
                    step(by: 1)
                    return .handled
                }
                .onKeyPress(.return) {
                    goToFirstRow()
                    return .handled
                }
            if !refs.filter.isEmpty {
                Button("Clear", icon: .x) {
                    refs.filter = ""
                    isFieldFocused = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.icon(size: 24))
                .help("Clear")
            }
            moreMenu
        }
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .frame(height: Self.fieldHeight)
        // The field can't take the keyboard until it's in the card's window.
        .task {
            try? await Task.sleep(for: .milliseconds(30))
            isFieldFocused = true
        }
    }

    /// What the field asks for, and what opens the card says.
    static func prompt(isJJ: Bool) -> String {
        // jj has no stashes.
        isJJ ? "Go to a bookmark or tag" : "Go to a branch, tag or stash"
    }

    // MARK: The foot

    /// What makes a branch and a worktree, and the remotes, which have no rows
    /// of their own.
    private var foot: some View {
        HStack(spacing: 2) {
            if !model.isJJWorkspace, !worktree.isBare {
                Button("New Branch…") { run { model.branch.startNewBranch() } }
                    .disabled(model.branch.isBusy)
            }
            if let actions, let start = newWorktreeStart {
                Button(actions.repository.makesJJWorkspaces ? "New Workspace…" : "New Worktree…") {
                    run { actions.newWorktree(start, MenuAnchor.current) }
                }
            }
            Spacer(minLength: 8)
            remotesMenu
        }
        .buttonStyle(OutlinedButtonStyle(height: 28, isOutlined: false))
        .font(.system(size: 13))
        .padding(.horizontal, 6)
    }

    /// The worktree a new one starts from, which is the one on screen, or
    /// nil for a bare repository, which has no files to start from.
    private var newWorktreeStart: String? {
        worktree.isBare || worktree.isPrunable ? nil : worktree.path
    }

    /// The button whose menu lists the remotes (decision 176).
    private var remotesMenu: some View {
        Button("Remotes…") {}
            .overlay { RefMenuArea(entries: [], opensOnClick: true, opener: remotesOpener, entriesOnOpen: { remoteEntries }) }
            .accessibilityAction { remotesOpener.open() }
    }

    /// The remotes, each opening what's done with it under its address, and
    /// what adds another.
    private var remoteEntries: [RefMenu.Entry] {
        let remotes = if case .loaded(let details) = refs.content { details.remotes } else { [RemoteDetails]() }
        return Self.remoteEntries(
            remotes,
            isBusy: model.branch.isBusy,
            add: { [model] in run { model.branch.remoteDraft = BranchModel.RemoteDraft() } },
            edit: { [model] remote in run { Task { await model.branch.startEditing(remote: remote.name) } } },
            remove: { [model] remote in run { model.askToRemove(remote: remote) } }
        )
    }

    /// Each remote says where it is beside its name, as in `github.com`, so
    /// that which is which shows without opening them.
    static func remoteEntries(
        _ remotes: [RemoteDetails],
        isBusy: Bool,
        add: @escaping () -> Void,
        edit: @escaping (RemoteDetails) -> Void,
        remove: @escaping (RemoteDetails) -> Void
    ) -> [RefMenu.Entry] {
        let rows = remotes.map { remote -> RefMenu.Entry in
            guard let address = remote.address else {
                // One that has branches left but isn't configured any more is
                // something git can't change or remove.
                return .submenu(RefMenu.Title(remote.name), value: "Configuration missing", isEnabled: false, entries: [])
            }
            return .submenu(RefMenu.Title(remote.name), value: remote.place, entries: [
                .header(RefMenu.Title(address)),
                .command("Edit…", isEnabled: !isBusy) { edit(remote) },
                .command("Remove…", isDestructive: true, isEnabled: !isBusy) { remove(remote) },
            ])
        }
        return rows + (rows.isEmpty ? [] : [.divider]) + [.command("Add remote…", action: add)]
    }

    // MARK: Going away

    private func close() {
        refs.closeCard()
    }

    /// Takes the card away and then does something. What it opens, such as a
    /// popover for a name, hangs from what the card hung from, which a row in
    /// the card can't be any more (decision 83).
    private func run(_ action: @escaping () -> Void) {
        let place = dismissCard.place()
        close()
        Task {
            // Once the card's window has gone and given the keys back.
            try? await Task.sleep(for: .milliseconds(60))
            if let place, let view = place.view {
                MenuAnchor.opened(in: view, at: place.rect, edge: place.edge)
                MenuAnchor.closed()
            }
            action()
        }
    }

    /// A menu whose commands take the card away first.
    private func closing(_ entries: [RefMenu.Entry]) -> [RefMenu.Entry] {
        entries.map { entry in
            switch entry {
            case let .command(title, isDestructive, isEnabled, shortcut, action):
                .command(title, isDestructive: isDestructive, isEnabled: isEnabled, shortcut: shortcut) { run(action) }
            case let .option(title, isChecked, action):
                .option(title, isChecked: isChecked) { run(action) }
            case let .submenu(title, value, isEnabled, entries):
                .submenu(title, value: value, isEnabled: isEnabled, entries: closing(entries))
            case .header, .choice, .divider:
                entry
            }
        }
    }

    // MARK: The lists

    @ViewBuilder private var content: some View {
        switch refs.content {
        case .loading:
            RefsLoading()
        case .failed(let message):
            RefsNote(message)
                .textSelection(.enabled)
        case .loaded:
            if let details = refs.shown(sort: sort), let rows = branchRows {
                list(details, rows, worktrees: worktreeRows)
            }
        }
    }

    private var worktreeRows: [ListedWorktree] {
        let details: RefDetails? = if case .loaded(let details) = refs.content { details } else { nil }
        return RefsModel.worktreeRows(model.liveWorktrees.map { model.liveWorktree($0.path) ?? $0 }, in: details, filter: refs.filter)
    }

    private var listsWorktrees: Bool { model.liveWorktrees.count > 1 }

    /// The branches' rows, without those that worktrees' rows stand for.
    private var branchRows: BranchRows? {
        let listed = listsWorktrees ? Set(model.liveWorktrees.compactMap(\.facts.worktree.branch)) : []
        return refs.branchRows(sort: sort, collapsed: closedFolders, besides: listed)
    }

    private func list(_ details: RefDetails, _ rows: BranchRows, worktrees: [ListedWorktree]) -> some View {
        // jj has no stashes, and git's don't work in a jj workspace (decision
        // 141).
        var details = details
        if model.isJJWorkspace { details.stashes = [] }
        return ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let isFiltering = !refs.filter.isEmpty
                    let submodules = refs.shownSubmodules
                    let first = firstSection(details, rows, worktrees: worktrees.count, submodules: submodules.count)
                    if isFiltering, first == nil {
                        Text("Nothing matches “\(refs.filter)”")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(16)
                            .frame(maxWidth: .infinity)
                    }
                    section(.worktrees, count: worktrees.count, first: first) {
                        ForEach(worktrees) { row in
                            worktreeRow(row)
                        }
                    }
                    section(.branches, count: rows.localLines.count, first: first, command: deleteMergedCommand) {
                        ForEach(rows.local) { row in
                            switch row.content {
                            case .folder(let ref, let name, let count, let isCollapsed):
                                folderRow(ref: ref, name: name, count: count, isCollapsed: isCollapsed, depth: row.depth, menu: folderMenu(ref, in: rows, current: details.currentBranch))
                            case .branch(let line, let title):
                                if let branch = line.local {
                                    branchRow(branch, line: line, title: title, depth: row.depth, isCurrent: branch.name == details.currentBranch, lists: details)
                                }
                            }
                        }
                    }
                    section(.onlyOnRemotes, count: rows.onlyOnRemotesCount, first: first, command: deleteMergedOnRemotesCommand) {
                        ForEach(rows.onlyOnRemotes) { row in
                            switch row.content {
                            case .folder(let ref, let name, let count, let isCollapsed):
                                folderRow(ref: ref, name: name, count: count, isCollapsed: isCollapsed, depth: row.depth)
                            case .branch(let line, let title):
                                onlyOnRemotesRow(line, title: title, depth: row.depth)
                            }
                        }
                    }
                    section(.stashes, count: details.stashes.count, first: first) {
                        ForEach(details.stashes, id: \.position) { stash in
                            stashRow(stash)
                        }
                    }
                    section(.tags, count: details.tags.count, first: first) {
                        ForEach(details.tags, id: \.name) { tag in
                            tagRow(tag)
                        }
                    }
                    section(.submodules, count: submodules.count, first: first) {
                        ForEach(submodules, id: \.path) { submodule in
                            submoduleRow(submodule)
                        }
                    }
                }
                .padding(.vertical, 4)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    let wanted = min(height, listRoom)
                    if wanted > listHeight || refs.filter.isEmpty { listHeight = wanted }
                }
            }
            .coordinateSpace(.named(RefSectionHeader.space))
            .clipped()
            .focusable()
            .focused($isListFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                step(by: press.key == .downArrow ? 1 : -1)
                return .handled
            }
            .onKeyPress(.return) {
                goToSelectedRow()
                return .handled
            }
            .onChange(of: refs.selectionSteps) {
                if let name = refs.selectedRef { scroller.scrollTo(name) }
            }
        }
    }

    /// The button on the Branches heading that deletes the merged branches no
    /// worktree has, while there are any (decision 119). A jj workspace has
    /// none, since it deletes through git (decision 142).
    private var deleteMergedCommand: SectionCommand? {
        guard !model.isJJWorkspace else { return nil }
        let merged = refs.deletableMergedBranches
        guard !merged.isEmpty, let main = merged.first?.main?.other else { return nil }
        let words = merged.count == 1 ? "Delete 1 merged branch…" : "Delete \(merged.count.formatted()) merged branches…"
        return SectionCommand(title: "Delete Merged…", icon: .deleteBranch, help: words, isDestructive: true) {
            run { model.branch.askToDelete(merged: merged.map(\.name), into: main) }
        }
    }

    /// The button on the Only on remotes heading that deletes the merged
    /// branches there, while there are any (decision 209). A jj workspace has
    /// none, as on Branches.
    private var deleteMergedOnRemotesCommand: SectionCommand? {
        guard !model.isJJWorkspace else { return nil }
        let merged = refs.deletableMergedOnRemotes
        guard let main = merged.first?.branch?.main?.other else { return nil }
        let remotes = Set(merged.map(\.remote))
        let place = remotes.count == 1 ? merged[0].remote : "remotes"
        let words = merged.count == 1 ? "Delete 1 merged branch" : "Delete \(merged.count.formatted()) merged branches"
        return SectionCommand(title: "Delete Merged…", icon: .deleteBranch, help: "\(words) from \(place)…", isDestructive: true) {
            run { model.branch.askToDelete(mergedOnRemotes: merged.map(\.name), into: main) }
        }
    }

    /// The section at the top of the list, which needs no line above its
    /// heading, because the field ends in one, or nil when none shows.
    private func firstSection(_ details: RefDetails, _ rows: BranchRows, worktrees: Int, submodules: Int) -> RefsModel.Section? {
        let counts: [RefsModel.Section: Int] = [
            .worktrees: worktrees,
            .branches: rows.localLines.count,
            .onlyOnRemotes: rows.onlyOnRemotesCount,
            .stashes: details.stashes.count,
            .tags: details.tags.count,
            .submodules: submodules,
        ]
        return RefsModel.Section.allCases.first { $0.isShown(count: counts[$0] ?? 0, isFiltering: !refs.filter.isEmpty, besideWorktrees: listsWorktrees) }
    }

    /// A section, unless it has nothing to show and no reason to stay.
    @ViewBuilder private func section<Rows: View>(_ section: RefsModel.Section, count: Int, first: RefsModel.Section?, command: SectionCommand? = nil, @ViewBuilder rows: () -> Rows) -> some View {
        if section.isShown(count: count, isFiltering: !refs.filter.isEmpty, besideWorktrees: listsWorktrees) {
            let isCollapsed = isCollapsed(section)
            RefSection(section: section, count: count, besideWorktrees: listsWorktrees, isCollapsed: isCollapsed, isFirst: section == first, command: command, toggle: {
                isListFocused = true
                setCollapsed(!isCollapsed, section)
            }, rows: rows)
        }
    }

    // MARK: Worktrees

    /// A worktree, on one line: what its agent is doing, or what it's stuck on,
    /// then its uncommitted files and how far its branch is from its upstream.
    /// A click shows it, as a click on its row in history does. The one on
    /// screen has its name filled, as its branch's badge is.
    private func worktreeRow(_ row: ListedWorktree) -> some View {
        let facts = row.worktree.facts
        let isShown = row.id == model.worktree
        return WorktreeRefRow(
            row: row,
            isShown: isShown,
            isSelected: refs.selectedRef == row.id,
            tint: row.line?.local.map { model.tint(ofBranch: $0.name, at: $0.tip) } ?? .gray,
            help: WorktreeMenu.help(for: facts, index: row.worktree.index),
            menu: closing(worktreeMenu(row, isShown: isShown)),
            animation: HouseWindowAnimation.forRepository(folderName, on: .now),
            show: { go(to: row) }
        ) {
            if let line = row.line {
                CopyMarks(line: line, order: refs.remoteOrder, select: selectCopy)
            }
        }
        .id(row.id)
    }

    /// Shows a worktree, or for the one on screen, goes to its row in history.
    private func go(to row: ListedWorktree) {
        guard row.worktree.canShow else { return }
        close()
        if row.id != model.worktree {
            showWorktree(row.id, nil)
        } else if model.workingTreeRow != nil {
            model.goToWorkingTreeRow()
        } else if let head = row.worktree.facts.worktree.head {
            model.select(commit: head)
        }
    }

    /// What right-clicking a worktree offers: what its branch's row would, and
    /// its own commands in a submenu, or those alone for one on no branch.
    private func worktreeMenu(_ row: ListedWorktree, isShown: Bool) -> [RefMenu.Entry] {
        let commands = actions.map { $0.menu(forWorktree: row.worktree.facts.worktree, terminal: terminal.installedOrTerminal) } ?? []
        guard let line = row.line, let branch = line.local else { return commands }
        let title: RefMenu.Title = row.worktree.facts.worktree.jjWorkspace == nil ? "Worktree" : "Workspace"
        return branchMenu(branch, copies: line.copies, isCurrent: isShown, otherWorktree: isShown ? nil : row.id)
            + (commands.isEmpty ? [] : [.divider, .submenu(title, entries: commands)])
    }

    // MARK: Branches

    /// A folder of branches, which opens and closes.
    private func folderRow(ref: String, name: String, count: Int, isCollapsed: Bool, depth: Int, menu: [RefMenu.Entry] = []) -> some View {
        RefFolderRow(name: name, path: RefsModel.folderPath(ref), count: count, isCollapsed: isCollapsed, indent: RefIndent.of(depth), menu: closing(menu)) {
            isListFocused = true
            setCollapsed(!isCollapsed, folder: ref)
        }
        .id(ref)
    }

    /// What right-clicking a folder of local branches offers: deleting the
    /// branches in it that the card lists, which a filter narrows as it narrows
    /// the folder (decision 121). A folder of branches only on remotes has no
    /// menu.
    private func folderMenu(_ ref: String, in rows: BranchRows, current: String?) -> [RefMenu.Entry] {
        // A jj workspace deletes nothing through git (decision 142).
        guard ref.hasPrefix(Ref.branchPrefix), !model.isJJWorkspace else { return [] }
        let path = Ref.shortName(ref)
        let branches = rows.localLines.compactMap(\.local).filter { $0.name.hasPrefix(ref) }
        return [
            .header(RefMenu.Title(path)),
            deleteSeveral(branches, current: current, as: .folder(path)),
        ]
    }

    /// What right-clicking one of the picked branches offers (decision 121).
    private func pickedMenu(in details: RefDetails) -> [RefMenu.Entry] {
        guard !model.isJJWorkspace else { return [] }
        let branches = details.branches.filter { refs.picked.contains($0.name) }
        return [
            .header(RefMenu.Title("\(branches.count.formatted()) branches")),
            deleteSeveral(branches, current: details.currentBranch, as: .picked),
        ]
    }

    /// Deletes some local branches, after a dialog with a switch for each. Its
    /// count leaves out the ones git won't delete because they're checked out,
    /// and the main branch, which the dialog says stay.
    private func deleteSeveral(_ branches: [BranchDetails], current: String?, as kind: BranchModel.BranchChoice.Kind) -> RefMenu.Entry {
        let main = model.mainBranch
        let deletable = branches.filter { $0.name != current && $0.worktree == nil && $0.name != main }.count
        let title: RefMenu.Title = deletable == 1 ? "Delete 1 branch…" : "Delete \(deletable.formatted()) branches…"
        return .command(title, isDestructive: true, isEnabled: deletable > 0 && !model.branch.isBusy) {
            model.branch.askToDelete(branches: branches.map(\.name), as: kind)
        }
    }

    /// A local branch, on one line (decision 119). Its icon says where it's
    /// checked out, with the icon of a worktree that has it, in the color of its
    /// line in history, or a faint version of it while no remote has the branch
    /// (decision 200). The branch checked out here has its name filled in that
    /// color, as its badge in history is. What it says after its name is in
    /// `BranchDetails.RowState`, then the mark of each remote with a copy of it
    /// (decision 135), and the rest is in its tooltip.
    ///
    /// - Parameters:
    ///   - line: The branch with its remotes' copies.
    ///   - title: What's left of the branch's name after the folders it's in.
    private func branchRow(_ branch: BranchDetails, line: BranchLine, title: String, depth: Int, isCurrent: Bool, lists: RefDetails) -> some View {
        let otherWorktree = isCurrent ? nil : branch.worktree
        let isPicked = refs.picked.contains(branch.name)
        let icon: Icon = if otherWorktree == nil { .branch(isJJ: model.isJJWorkspace) } else if branch.isWorktreeLocked { .lock } else { .worktree }
        let details = branch.details(isCurrent: isCurrent, isJJ: model.isJJWorkspace) + line.untrackedCopiesDetails
        let tint = model.tint(ofBranch: branch.name, at: branch.tip)
        return RefRow(
            icon: icon,
            imageColor: Palette.icon(tint),
            title: title,
            titleColors: isCurrent ? Palette.branch(tint) : nil,
            help: ([branch.shortName] + details).joined(separator: "\n"),
            accessibilityDetails: details.joined(separator: ", "),
            menu: closing(isPicked ? pickedMenu(in: lists) : branchMenu(branch, copies: line.copies, isCurrent: isCurrent, otherWorktree: otherWorktree)),
            isSelected: (refs.picked.isEmpty ? isSelected(line) : isPicked) || model.reviewedBranch == branch.name,
            isDone: branch.isDone(isCurrent: isCurrent),
            indent: RefIndent.of(depth),
            action: { click(branch, in: lists) },
            // There's nothing to do for the current branch, as for its badge,
            // or in a jj workspace for a bookmark that can't have a new change
            // on it, and a second click that picks isn't a double-click.
            doubleAction: isCurrent || (model.isJJWorkspace && !model.canStartChange(on: branch.tip)) ? nil : {
                if !Self.clickModifiers.isDisjoint(with: [.command, .shift]) { return }
                checkOut(branch.name)
            },
            extraActions: selectingCopies(line.copies)
        ) {
            HStack(spacing: 6) {
                BranchRowState(state: branch.rowState(isCurrent: isCurrent))
                CopyMarks(line: line, order: refs.remoteOrder, select: selectCopy)
            }
        }
        .id(branch.name)
    }

    /// Selects a local branch, or with Command or Shift, picks it along with
    /// others (decision 121). History shows the commit of the branch clicked
    /// last, or of the one that's left when Command-clicking leaves one.
    private func click(_ branch: BranchDetails, in details: RefDetails) {
        let modifiers = Self.clickModifiers
        guard !modifiers.isDisjoint(with: [.command, .shift]) else {
            select(branch.name, branch.tip)
            return
        }
        isListFocused = true
        let selected = refs.picked.isEmpty
            ? details.branches.first { $0.name == refs.selectedRef && isSelected($0.name, $0.tip) }?.name
            : nil
        if modifiers.contains(.shift) {
            let rows = branchRows?.local.compactMap(\.branch?.name) ?? []
            refs.pick(through: branch.name, in: rows, selected: selected)
            model.select(commit: branch.tip)
        } else if refs.pick(toggling: branch.name, selected: selected) {
            model.select(commit: branch.tip)
        } else if refs.picked.isEmpty, let left = details.branches.first(where: { $0.name == refs.selectedRef }) {
            model.select(commit: left.tip)
        }
    }

    /// The keys held with the click being handled, from the click itself, as
    /// history's list reads them. `NSEvent.modifierFlags` has only the keys
    /// pressed at the moment, which a click that an assistive app sends with
    /// Command doesn't press.
    private static var clickModifiers: NSEvent.ModifierFlags {
        NSApp.currentEvent?.modifierFlags ?? []
    }

    private func review(_ name: String) {
        model.review(branch: name)
    }

    private func branchMenu(_ branch: BranchDetails, copies: [RemoteCopy], isCurrent: Bool, otherWorktree: String?) -> [RefMenu.Entry] {
        model.menuEntries(
            forBranch: branch.name,
            tip: branch.tip,
            otherWorktree: otherWorktree,
            review: { review(branch.name) },
            // git won't delete a branch that a worktree has checked out.
            delete: HistoryMenu.Delete(title: "Delete branch", isEnabled: !isCurrent && branch.worktree == nil && !model.branch.isBusy) {
                model.branch.askToDelete(ref: branch.name)
            },
            deleteFromRemotes: deletingFromRemotes(copies),
            showWorktree: showWorktree
        )
    }

    /// Deleting each remote's copy of a branch, which its row stands for along
    /// with the branch here (decision 135). An upstream that's gone has nothing
    /// left to delete.
    private func deletingFromRemotes(_ copies: [RemoteCopy]) -> [HistoryMenu.Delete] {
        copies.filter { $0.branch != nil }.map { copy in
            HistoryMenu.Delete(title: "Delete from \(copy.remote)…", isEnabled: !model.branch.isBusy) {
                model.branch.askToDelete(ref: copy.name)
            }
        }
    }

    /// A branch that only remotes have, on one line (decision 135): a dashed
    /// branch where a branch here has its icon, its name in gray, `merged` when
    /// it's merged on every remote that has it, and the mark of each of those
    /// remotes. Clicking it selects the first remote's copy, and double-clicking
    /// checks that copy out. Its menu asks which remote to check out from when
    /// there's more than one.
    private func onlyOnRemotesRow(_ line: BranchLine, title: String, depth: Int) -> some View {
        let details = line.detailsOnlyOnRemotes(isJJ: model.isJJWorkspace)
        let first = line.copies[0]
        return RefRow(
            icon: .branch(isJJ: model.isJJWorkspace),
            isIconDashed: true,
            title: title,
            help: ([line.shortName] + details).joined(separator: "\n"),
            accessibilityDetails: details.joined(separator: ", "),
            menu: closing(onlyOnRemotesMenu(line)),
            isSelected: isSelected(line),
            isDone: true,
            indent: RefIndent.of(depth),
            action: line.tip.map { tip in { select(first.name, tip) } },
            doubleAction: { checkOut(first.name) },
            // Its own action selects the first.
            extraActions: selectingCopies(Array(line.copies.dropFirst()))
        ) {
            HStack(spacing: 6) {
                BranchRowState(state: line.isMerged ? .merged : .quiet)
                CopyMarks(line: line, order: refs.remoteOrder, select: selectCopy)
            }
        }
        .id(line.name)
    }

    /// What right-clicking a branch only on remotes offers: the menu of its
    /// first remote's copy, with Check out from in place of Check out when
    /// more than one remote has it, and a row that deletes it from each.
    private func onlyOnRemotesMenu(_ line: BranchLine) -> [RefMenu.Entry] {
        guard let first = line.copies.first, let tip = first.branch?.tip else { return [] }
        return model.menuEntries(
            forBranch: first.name,
            tip: tip,
            delete: nil,
            deleteFromRemotes: deletingFromRemotes(line.copies),
            checkOutFrom: line.copies.count < 2 ? [] : line.copies.map { copy in
                HistoryMenu.Choice(title: Ref.shortName(copy.name)) { checkOut(copy.name) }
            },
            showWorktree: showWorktree
        )
    }

    /// Selecting each remote's copy, for VoiceOver, which can't click a mark.
    private func selectingCopies(_ copies: [RemoteCopy]) -> [RefRowAction] {
        copies.filter { $0.branch != nil }.map { copy in
            RefRowAction(title: "Select \(Ref.shortName(copy.name))") { selectCopy(copy) }
        }
    }

    /// Selects a remote's copy of a branch, from its mark, which leaves the
    /// branch's row selected while history shows the copy's commit.
    private func selectCopy(_ copy: RemoteCopy) {
        guard let tip = copy.branch?.tip else { return }
        select(copy.name, tip)
    }

    /// A tag is one line, with the subject of its commit after its name, as a
    /// branch is one line (decision 119). A tag on a commit has the menu its
    /// badge in history has. One on something else, such as a tree, can only
    /// be copied. Whether `HEAD` has the commit is only looked for as the menu
    /// opens, because that walks history.
    private func tagRow(_ tag: TagDetails) -> some View {
        let subject = tag.subject ?? "No commit to show"
        let menu = tag.commit.map { model.menuEntries(forTag: tag.name, commit: $0, looksForHead: false, showWorktree: showWorktree) } ?? [
            .header(RefMenu.Title(tag.shortName)),
            .command("Copy name") { copy(tag.shortName) },
        ]
        return RefRow(
            icon: .tag,
            title: tag.shortName,
            detail: subject,
            help: tag.shortName + "\n" + subject,
            menu: closing(menu),
            menuOnOpen: tag.commit.map { commit in { closing(model.menuEntries(forTag: tag.name, commit: commit, showWorktree: showWorktree)) } },
            isSelected: tag.commit.map { isSelected(tag.name, $0) } ?? false,
            action: tag.commit.map { commit in { select(tag.name, commit) } }
        ) {
        }
        .id(tag.name)
    }

    /// A stash, which shows what it holds in the panels (decision 56). Its row
    /// leaves out the branch git puts at the start of its message, and names it
    /// on the second line instead (decision 81).
    private func stashRow(_ stash: StashDetails) -> some View {
        RefRow(
            icon: .stash,
            title: stash.rowTitle,
            subtitle: stash.subtitle(),
            menu: closing(stashMenu(stash)),
            isSelected: model.selectedCommit.stash?.commit == stash.commit,
            action: {
                isListFocused = true
                model.select(stash: stash)
            }
        ) {
        }
        .id(stash.name)
    }

    /// What right-clicking a stash offers, in plain words rather than git's pop
    /// and apply (decision 81).
    private func stashMenu(_ stash: StashDetails) -> [RefMenu.Entry] {
        let isBusy = model.branch.isBusy
        return [
            .header(RefMenu.Title(stash.rowTitle)),
            .command("Pop stash", isEnabled: !isBusy) { model.putBack(stash) },
            .command("Apply stash", isEnabled: !isBusy) { model.putBack(stash, keeping: true) },
            .divider,
            .command("New branch from stash…", isEnabled: !isBusy) { model.branch.startNewBranch(fromStash: stash, from: MenuAnchor.current) },
            .command("Copy message") { copy(stash.title) },
            .divider,
            .command("Delete", isDestructive: true, isEnabled: !isBusy) { model.delete(stash) },
        ]
    }

    /// One of the worktree's submodules, which shows where it stands in the
    /// panels (decision 75). One that isn't checked out in the worktree is
    /// dimmed.
    private func submoduleRow(_ submodule: Submodule) -> some View {
        RefRow(
            icon: .box,
            title: submodule.path,
            subtitle: submodule.subtitle,
            isSelected: model.selectedCommit.submodule?.path == submodule.path,
            isDimmed: submodule.checkedOut == nil,
            action: {
                isListFocused = true
                model.select(submodule: submodule)
            }
        ) {
            SubmoduleCounts(submodule: submodule)
        }
        .id(submodule.refsRow)
    }

    private func isSelected(_ name: String, _ commit: ObjectID) -> Bool {
        refs.selectedRef == name && model.selectedCommit.id == commit
    }

    /// Whether a branch's row shows as selected, which it does while history
    /// has the branch's commit selected, or a remote's copy's, after a click on
    /// the copy's mark.
    private func isSelected(_ line: BranchLine) -> Bool {
        if let local = line.local, isSelected(local.name, local.tip) { return true }
        return line.copies.contains { copy in copy.branch.map { isSelected(copy.name, $0.tip) } ?? false }
    }

    private func select(_ name: String, _ commit: ObjectID) {
        isListFocused = true
        model.select(ref: name, commit: commit)
    }

    private func checkOut(_ name: String) {
        run { model.checkOut(ref: name, showWorktree: showWorktree) }
    }

    /// Goes to the first row, for Return in the field: shows the worktree, or
    /// selects the ref's commit in history, and takes the card away.
    private func goToFirstRow() {
        guard let first = selectableRows.first else { return }
        go(to: first)
    }

    /// Goes to the row the arrow keys have got to, or takes the card away when
    /// what's selected already shows in history.
    private func goToSelectedRow() {
        if let selected = selectableRows.first(where: \.isSelected) { go(to: selected) } else { close() }
    }

    private func go(to row: SelectableRow) {
        if let worktree = row.worktree {
            go(to: worktree)
        } else if let commit = row.commit {
            model.select(ref: row.name, commit: commit)
            close()
        }
    }

    /// Moves the selection through the rows that show, skipping folders,
    /// stashes and submodules, which have no commit in history. A ref's
    /// commit is selected as the keys get to it, and a worktree shows once
    /// Return is pressed on it.
    private func step(by step: Int) {
        let rows = selectableRows
        let selected = rows.firstIndex(where: \.isSelected)
        let index = selected.map { $0 + step } ?? (step > 0 ? 0 : rows.count - 1)
        guard rows.indices.contains(index) else {
            // Up from the first row goes back to the field.
            if step < 0 { isFieldFocused = true }
            return
        }
        refs.step(to: rows[index].name)
        if let commit = rows[index].commit { model.select(commit: commit) }
    }

    /// A row the arrow keys stop at.
    private struct SelectableRow {
        /// The ref's full name, or the worktree's folder.
        var name: String
        var commit: ObjectID?
        var worktree: ListedWorktree?
        var isSelected: Bool
    }

    /// The rows that can be gone to, which leaves out a closed folder's
    /// branches along with the folder.
    private var selectableRows: [SelectableRow] {
        guard let details = refs.shown(sort: sort), let branchRows else { return [] }
        var rows: [SelectableRow] = []
        if !isCollapsed(.worktrees) {
            rows += worktreeRows.map { SelectableRow(name: $0.id, worktree: $0, isSelected: refs.selectedRef == $0.id) }
        }
        for (section, lines) in [(RefsModel.Section.branches, branchRows.local), (.onlyOnRemotes, branchRows.onlyOnRemotes)] where !isCollapsed(section) {
            rows += lines.compactMap(\.branch).compactMap { line in
                line.tip.map { SelectableRow(name: line.name, commit: $0, isSelected: isSelected(line)) }
            }
        }
        if !isCollapsed(.tags) {
            rows += details.tags.compactMap { tag in
                tag.commit.map { SelectableRow(name: tag.name, commit: $0, isSelected: isSelected(tag.name, $0)) }
            }
        }
        return rows
    }

    /// Whether a section is showing only its header. A filter opens every
    /// section, because otherwise it could seem to find nothing.
    private func isCollapsed(_ section: RefsModel.Section) -> Bool {
        refs.filter.isEmpty && collapsedSections.split(separator: ",").contains(Substring(section.rawValue))
    }

    private func setCollapsed(_ isCollapsed: Bool, _ section: RefsModel.Section) {
        var sections = Set(collapsedSections.split(separator: ",").map(String.init))
        if isCollapsed { sections.insert(section.rawValue) } else { sections.remove(section.rawValue) }
        collapsedSections = sections.sorted().joined(separator: ",")
    }

    /// The folders that are closed, though a filter opens the ones it has
    /// matches in.
    private var closedFolders: Set<String> {
        Set(collapsedFolders.split(separator: "\n").map(String.init))
    }

    private func setCollapsed(_ isCollapsed: Bool, folder ref: String) {
        var folders = closedFolders
        if isCollapsed { folders.insert(ref) } else { folders.remove(ref) }
        collapsedFolders = folders.sorted().joined(separator: "\n")
    }

    /// The button with the card's menu. It's one of Roga's own menus, like
    /// the sidebar's Group and Sort, so how the refs are sorted is a submenu
    /// that says which, rather than a button of its own (decision 87).
    private var moreMenu: some View {
        let entries = Self.moreMenu(
            sort: sort,
            setSort: { sort = $0 },
            collapseAll: { collapsedSections = RefsModel.Section.allCases.map(\.rawValue).joined(separator: ",") },
            expandAll: { collapsedSections = "" }
        )
        return HoverIcon(size: 28) { Icon.ellipsis.image }
            .overlay { RefMenuArea(entries: entries, opensOnClick: true, opener: menuOpener) }
            .help("More")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("More")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { menuOpener.open() }
            .accessibilityActions { refMenuActions(entries) }
    }

    /// The card's menu: how the refs are sorted, in a submenu that says which,
    /// then what opens and closes every section.
    static func moreMenu(
        sort: RefsModel.Sort,
        setSort: @escaping (RefsModel.Sort) -> Void,
        collapseAll: @escaping () -> Void,
        expandAll: @escaping () -> Void
    ) -> [RefMenu.Entry] {
        [
            .submenu("Sort by", value: sort.title, entries: RefsModel.Sort.allCases.map { option in
                .option(RefMenu.Title(option.title), isChecked: sort == option) { setSort(option) }
            }),
            .divider,
            .command("Collapse all sections", action: collapseAll),
            .command("Expand all sections", action: expandAll),
        ]
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The names of the settings that the card and the menu bar share.
enum RefsCardSettings {
    static let sort = "refsSort"
}

/// What the card says at its foot about the checkout: the branch, and how far it
/// is from the main branch and from its upstream. A click opens the rest (decision 120).
private struct CheckoutRow: View {
    let branch: BranchModel
    let worktree: Worktree
    let jj: JJBranchLine?
    /// The color of the branch, as its row above has it (decision 200).
    let tint: BranchTint
    let open: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                (jj == nil ? Icon.branch : Icon.workingCopy).image
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.icon(jj == nil ? tint : .gray))
                    .frame(width: RefIcon.width)
                    .accessibilityHidden(true)
                Text(jj == nil ? worktree.title : "Working copy")
                    .font(.system(size: 13))
                    .truncationMode(.middle)
                    .layoutPriority(1)
                Text(Self.words(branch: branch, worktree: worktree, jj: jj))
                    .foregroundStyle(.secondary)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Text("Details")
                Icon.chevronRight.image
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .font(.system(size: 12))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isHovering ? Palette.hover : .clear)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Details")
        .accessibilityValue("\(worktree.title), \(Self.words(branch: branch, worktree: worktree, jj: jj))")
    }

    static func words(branch: BranchModel, worktree: Worktree, jj: JJBranchLine?) -> String {
        if let jj { return jj.words ?? worktree.jjWorkspace.map { $0 + "@" } ?? "" }
        // Its name says that it's detached.
        if worktree.branch == nil { return "" }
        return [branch.mainDetail()?.value, BranchControl.upstreamWords(branch: branch, worktree: worktree)]
            .compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// A spinner that waits a moment, so that reading the lists doesn't flash it.
private struct RefsLoading: View {
    @State private var isTakingLong = false

    var body: some View {
        ZStack {
            if isTakingLong {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
            isTakingLong = true
        }
    }
}

/// A sentence in place of the lists.
private struct RefsNote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A command on a section's heading: on Branches and Only on remotes, Delete
/// Merged… while there are merged branches to delete (decisions 119 and 209).
/// It's in words while there's room, as the buttons on the headings of
/// uncommitted files are, and an icon when there isn't (decision 125).
struct SectionCommand {
    let title: String
    let icon: Icon
    /// Its tooltip, which says more than its title.
    let help: String
    /// Whether it deletes something, which makes it red, as Discard All… is.
    var isDestructive = false
    let action: () -> Void
}

/// A section of the card: its heading, and its rows unless it's collapsed. The
/// heading stays at the top while the rows scroll under it, and it's pushed
/// away by the next section's.
///
/// Each section is a stack of its own, so that Only on remotes and Tags, the
/// sections that can have thousands of rows, have rows of one height, and the stack can
/// tell how tall it is without having laid them all out. A folder's row is
/// shorter than a local branch's, but there are seldom many of either.
private struct RefSection<Rows: View>: View {
    let section: RefsModel.Section
    let count: Int
    let besideWorktrees: Bool
    let isCollapsed: Bool
    let isFirst: Bool
    let command: SectionCommand?
    let toggle: () -> Void
    @ViewBuilder let rows: Rows
    /// Whether the heading is held at the top of the list while the section's
    /// rows scroll under it. Only this section reads it, so scrolling draws
    /// nothing else again, and it changes only as the heading sticks or comes
    /// loose.
    @State private var isPinned = false

    /// The room under a section's last row, which is the room at a row's
    /// sides, between its highlight and the card's edges.
    static var endGap: Double { 6 }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
            Section {
                if !isCollapsed {
                    rows
                    if count > 0 {
                        // Room under the last row, as much as at its sides, so
                        // that its highlight doesn't touch the next heading's line.
                        Color.clear
                            .frame(height: Self.endGap)
                            .accessibilityHidden(true)
                    }
                }
            } header: {
                RefSectionHeader(section: section, count: count, besideWorktrees: besideWorktrees, isCollapsed: isCollapsed, isFirst: isFirst, isPinned: isPinned, command: command, toggle: toggle)
            }
        }
        // The heading is held while the section's top has gone past the top of
        // the list and there's more of it below the heading. Once the next
        // section pushes it away, it's back in its place at the section's end.
        .onGeometryChange(for: Bool.self) { proxy in
            let frame = proxy.frame(in: .named(RefSectionHeader.space))
            return frame.minY < -0.5 && frame.maxY > RefSectionHeader.height + 0.5
        } action: { isPinned = $0 }
    }
}

/// A section's title, how many it has and a chevron, and at its right the
/// section's command, if it has one, looking as the headings of the lists of
/// uncommitted files do (decision 125). Clicking it collapses or expands the
/// section, unless it has nothing to show, which leaves no count, no chevron and
/// nothing to click. A line parts it from the section above, and while it's
/// held at the top, from the rows that scroll under it instead. It has a
/// background of its own, for the rows to go under.
private struct RefSectionHeader: View {
    let section: RefsModel.Section
    let count: Int
    let besideWorktrees: Bool
    @Environment(\.isJJWorkspace) private var isJJ
    let isCollapsed: Bool
    /// Whether it's the first section in the list, right under the field,
    /// which ends in a line of its own.
    let isFirst: Bool
    /// Whether it's held at the top while the section's rows scroll under it.
    let isPinned: Bool
    var command: SectionCommand?
    let toggle: () -> Void

    /// The coordinate space of the list's visible frame, for a section to tell
    /// whether its heading is held at the top.
    static let space = "refs"
    /// As tall as a heading over uncommitted files.
    static var height: Double { StuckHeadings.headingHeight }
    /// The room inside a command's box, before and after its words or icon.
    /// The box goes that far past the line the rows' labels end on, so that
    /// the words themselves end on that line.
    private static let commandInset = 6.0

    var body: some View {
        HStack(spacing: 6) {
            // The title and count never give way, because they say what the
            // section is, and the command has a shorter form.
            HStack(spacing: 8) {
                Text(section.title(isJJ: isJJ, besideWorktrees: besideWorktrees))
                    .fontWeight(.medium)
                    .fixedSize()
                if count > 0 {
                    Text(count, format: .number)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            if count > 0 {
                Chevron(pointsDown: !isCollapsed)
            }
            Spacer(minLength: 8)
            if let command {
                commandButton(command)
                    .layoutPriority(1)
                    .padding(.trailing, -Self.commandInset)
            }
        }
        .font(.system(size: 12))
        .frame(height: StuckHeadings.titleHeight)
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, StuckHeadings.aroundTitle)
        .background(CardPopoverMetrics.fill)
        .overlay(alignment: isPinned ? .bottom : .top) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
                .opacity(isPinned || !isFirst ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if count > 0 { toggle() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(section.title(isJJ: isJJ, besideWorktrees: besideWorktrees))
        .accessibilityValue(count > 0 ? "\(section.counted(count, isJJ: isJJ)), \(isCollapsed ? "Collapsed" : "Expanded")" : section.counted(count, isJJ: isJJ))
        .accessibilityHint(count > 0 ? "Shows or hides its rows" : "")
        .accessibilityAddTraits(count > 0 ? [.isHeader, .isButton] : .isHeader)
        .accessibilityAction(.default) {
            if count > 0 { toggle() }
        }
        .accessibilityActions {
            if let command { Button(command.help, action: command.action) }
        }
    }

    /// The command in words, or as an icon when the words don't fit, since
    /// words cut short say nothing.
    private func commandButton(_ command: SectionCommand) -> some View {
        ViewThatFits(in: .horizontal) {
            Button(action: command.action) {
                Text(command.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .padding(.horizontal, Self.commandInset)
                    .frame(height: StuckHeadings.titleHeight)
            }
            .fixedSize()
            Button(action: command.action) {
                command.icon.image
                    .font(.system(size: 13))
                    .frame(width: StuckHeadings.titleHeight, height: StuckHeadings.titleHeight)
            }
        }
        .buttonStyle(HeadingButtonStyle())
        .foregroundStyle(command.isDestructive ? Palette.red : Color.primary)
        .help(command.help)
    }
}

/// The size of a row's icon and the room around it (decision 119): a 14-point
/// column with 6 points after it, where it used to be 16 with 8, so that a row
/// in a folder under a remote has room for its name. The branch bar draws the
/// branch's icon at the same size, so that it looks the same in both places.
enum RefIcon {
    /// The size of the font the icon is drawn at.
    static let size = 11.0
    /// The size of Lucide's box for the dashed branch, which is drawn as a path
    /// rather than at a font's size, to look as big as the icon.
    static let dashedSize = 13.0
    static let width = 14.0
    static let gap = 6.0
}

/// A worktree's row in the card, which says what its row in history says, on a
/// line of the card's.
private struct WorktreeRefRow<Marks: View>: View {
    let row: ListedWorktree
    /// Whether it's the worktree the window shows.
    let isShown: Bool
    let isSelected: Bool
    /// The color of its branch (decision 200).
    let tint: BranchTint
    let help: String
    let menu: [RefMenu.Entry]
    let animation: HouseWindowAnimation
    let show: () -> Void
    @ViewBuilder let marks: Marks
    @State private var isHovering = false

    private var facts: WorktreeFacts { row.worktree.facts }

    var body: some View {
        let words = row.worktree.cardWords
        HStack(spacing: RefIcon.gap) {
            icon
                .frame(width: RefIcon.width)
            HStack(spacing: 8) {
                name
                    .layoutPriority(1)
                says(words)
                Spacer(minLength: 0)
            }
            HStack(spacing: 7) {
                if facts.uncommittedFiles > 0 || facts.statusFailure != nil, let badge = WorktreeBadge(for: facts) {
                    WorktreeBadgeView(badge: badge)
                        .padding(.trailing, -4)
                }
                if let counts { AheadBehind(ahead: counts.ahead, behind: counts.behind) }
                marks
            }
            .fixedSize()
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Palette.selection : isHovering && row.worktree.canShow ? Palette.hover : .clear)
        }
        .padding(.horizontal, 6)
        .opacity(facts.isDeleting ? 0.5 : 1)
        .contentShape(Rectangle())
        .overlay {
            if !menu.isEmpty { RefMenuArea(entries: menu) }
        }
        .onTapGesture(perform: show)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(facts.worktree.title)
        .accessibilityValue([row.worktree.agent?.help(now: .now), help].compactMap(\.self).joined(separator: "\n"))
        .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, show)
        .accessibilityActions { refMenuActions(menu) }
    }

    /// Conflicts, or the icon of what it is. What an agent is doing there goes
    /// beside its words, so that this column says the same kind of thing in
    /// every row (decision 186).
    @ViewBuilder private var icon: some View {
        if row.worktree.hasConflicts {
            Icon.warning.image
                .font(.system(size: 13))
                .foregroundStyle(Palette.red)
        } else {
            let worktree = facts.worktree
            (worktree.isLocked ? Icon.lock : .worktree(isJJ: worktree.jjWorkspace != nil, isMain: worktree.isMain)).image
                .font(.system(size: RefIcon.size))
                .foregroundStyle(Palette.icon(tint))
        }
    }

    @ViewBuilder private var name: some View {
        if isShown {
            CurrentRefName(title: facts.worktree.title, colors: Palette.branch(tint))
        } else {
            FadingText(facts.worktree.title)
                .font(.system(size: 13))
        }
    }

    @ViewBuilder private func says(_ words: LiveRowWords?) -> some View {
        if facts.isDeleting {
            detail("Deleting…", .init(.secondary))
        } else if let words {
            let isWaiting = if case .waiting = words.state { true } else { false }
            HStack(spacing: 5) {
                if let mark = words.mark { AgentLineMark(mark: mark, animation: animation) }
                detail(words.words, isWaiting ? .init(AgentColors.warn) : words.mark == .failed ? .init(Palette.red) : .init(.secondary))
            }
        } else if let unfinished = facts.unfinished {
            detail(unfinished.title, unfinished.hasConflicts ? .init(Palette.red) : .init(.secondary))
        } else if facts.isStale {
            detail("Working copy stale", .init(AgentColors.warn))
        }
    }

    private func detail(_ text: String, _ style: AnyShapeStyle) -> some View {
        FadingText(text)
            .font(.system(size: 12))
            .foregroundStyle(style)
    }

    /// How far its branch is from its upstream, or ahead of the main branch when
    /// it has never had one.
    private var counts: (ahead: Int, behind: Int)? {
        if let upstream = facts.upstream { return upstream.isGone ? nil : (upstream.ahead, upstream.behind) }
        return facts.aheadOfMain.map { ($0.ahead, 0) }
    }
}

/// The name of what's checked out here, filled in its branch's color as its
/// badge in history is (decision 200). It's cut short rather than faded, since a
/// fade would show in the fill. It keeps the other names' weight, since the fill
/// sets it apart and a heavier name looked bigger (decision 137).
private struct CurrentRefName: View {
    let title: String
    let colors: Palette.Branch

    var body: some View {
        Text(title)
            .font(.system(size: 13))
            .foregroundStyle(colors.onFill)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(colors.fill))
            // The fill reaches back toward the icon, so that the name stays
            // where the other names are.
            .padding(.leading, -3)
    }
}

/// A row in the card. It fills with gray while the pointer is over it, if
/// clicking it does something, and a little darker while it's selected.
private struct RefRow<Trailing: View>: View {
    let icon: Icon
    /// Whether its icon is a dashed branch in light gray in place of `icon`,
    /// for a branch only on remotes (decision 135).
    var isIconDashed = false
    var imageColor = Color.secondary
    let title: String
    /// What its title is filled with, as a badge is, for the branch checked out
    /// here.
    var titleColors: Palette.Branch?
    var subtitle: String?
    /// What follows the title on its line, in gray, such as a tag's subject.
    /// It gives way before the title and fades out where the row ends.
    var detail: String?
    /// Its tooltip, when it says more than the title does. The tooltip is the
    /// title's alone, so that a remote's mark shows its own.
    var help: String?
    /// What VoiceOver reads after the title, for a row whose second line is in
    /// its tooltip.
    var accessibilityDetails: String?
    /// What right-clicking the row offers. Its header names the ref, so that it's
    /// clear what the menu acts on. A row with nothing to offer has no menu.
    var menu: [RefMenu.Entry] = []
    /// Builds the menu again as it opens, when it needs something that's too slow
    /// to find out whenever the row is drawn. Assistive apps get `menu`.
    var menuOnOpen: (() -> [RefMenu.Entry])?
    var isSelected = false
    /// Whether its icon and title are gray, for something that's listed and
    /// isn't there, such as a submodule that isn't checked out.
    var isDimmed = false
    /// Whether its title alone is gray, for a branch that's merged and done
    /// with. Its icon keeps its color, which says whose it is.
    var isDone = false
    /// How much further in than a section's rows it starts (`RefIndent`).
    var indent = 0.0
    var action: (() -> Void)?
    /// What double-clicking the row does, after its first click has done `action`.
    var doubleAction: (() -> Void)?
    /// What VoiceOver offers for the parts of the row it can't click, such
    /// as selecting a remote's copy, which a remote's mark does (decision 135).
    var extraActions: [RefRowAction] = []
    @ViewBuilder var trailing: Trailing
    @State private var isHovering = false
    @Environment(\.isJJWorkspace) private var isJJ

    var body: some View {
        HStack(spacing: RefIcon.gap) {
            Group {
                if isIconDashed, isJJ {
                    DashedBookmarkMark()
                        .frame(width: RefIcon.dashedSize, height: RefIcon.dashedSize)
                } else if isIconDashed {
                    DashedBranchMark()
                        .frame(width: RefIcon.dashedSize, height: RefIcon.dashedSize)
                } else {
                    icon.image
                        .font(.system(size: RefIcon.size))
                }
            }
                .foregroundStyle(isDimmed || isIconDashed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(imageColor))
                .frame(width: RefIcon.width)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if let titleColors {
                        CurrentRefName(title: title, colors: titleColors)
                            .help(help ?? title)
                    } else {
                        // A title that doesn't fit fades out at its end
                        // (decision 51).
                        FadingText(title)
                            .font(.system(size: 13))
                            .foregroundStyle(isDimmed || isDone ? .secondary : .primary)
                            .help(help ?? title)
                            .layoutPriority(detail == nil ? 0 : 1)
                    }
                    if let detail {
                        FadingText(detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .help(help ?? title)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 0) { trailing }
                        .frame(height: 16)
                }
                if let subtitle {
                    FadingText(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.leading, 8 + indent)
        .padding(.trailing, 8)
        .frame(height: subtitle == nil ? 28 : 40)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(fill)
        }
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .overlay {
            if !menu.isEmpty { RefMenuArea(entries: menu, entriesOnOpen: menuOnOpen) }
        }
        .onTapGesture { action?() }
        // Alongside the single click rather than ahead of it, so that a click
        // doesn't wait to see whether a second one is coming.
        .simultaneousGesture(TapGesture(count: 2).onEnded { doubleAction?() })
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(subtitle ?? detail ?? accessibilityDetails ?? "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : action == nil ? [] : .isButton)
        .accessibilityAction(.default) { action?() }
        .accessibilityActions {
            if let doubleAction {
                // In a jj workspace, it starts a new change (decision 149).
                Button(isJJ ? "New Change" : "Check Out", action: doubleAction)
            }
            ForEach(extraActions, id: \.title) { extra in
                Button(extra.title, action: extra.action)
            }
            refMenuActions(menu)
        }
    }

    private var fill: Color {
        if isSelected { return Palette.selection }
        return isHovering && action != nil ? Palette.hover : .clear
    }
}

/// Something VoiceOver can do with a row that its clicks and menu don't cover.
private struct RefRowAction {
    let title: String
    let action: () -> Void
}

/// How much further in than a section's rows a row starts: a step for each
/// folder it's in. A remote's branches start where the local ones do, rather
/// than a step further in under the remote, so that a branch and its remote
/// copy line up (decision 119).
private enum RefIndent {
    static let step = 16.0

    static func of(_ depth: Int) -> Double {
        Double(depth) * step
    }
}

/// A folder of branches (decision 50): a folder where a branch has its icon,
/// then the folder's name in gray with a chevron after it, as a section's
/// header and a repository in the sidebar have. Clicking it opens or closes it.
/// How many branches are under it is in its tooltip rather than on the row,
/// where it would line up with the counts of the branches. A folder of local
/// branches has a menu that deletes them (decision 121).
private struct RefFolderRow: View {
    let name: String
    /// Its whole path, as in `origin/tm/`, for its tooltip.
    let path: String
    let count: Int
    let isCollapsed: Bool
    let indent: Double
    /// What right-clicking it offers. A folder with nothing to offer has no menu.
    var menu: [RefMenu.Entry] = []
    let toggle: () -> Void
    @State private var isHovering = false
    @Environment(\.isJJWorkspace) private var isJJ

    var body: some View {
        HStack(spacing: RefIcon.gap) {
            Icon.folder.image
                .font(.system(size: RefIcon.size))
                .foregroundStyle(.secondary)
                .frame(width: RefIcon.width)
                .accessibilityHidden(true)
            HStack(spacing: 4) {
                FadingText(name)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Chevron(pointsDown: !isCollapsed)
            }
            Spacer(minLength: 8)
        }
        .padding(.leading, 8 + indent)
        .padding(.trailing, 8)
        .frame(height: 28)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovering ? Palette.hover : .clear)
        }
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .overlay {
            if !menu.isEmpty { RefMenuArea(entries: menu) }
        }
        .onTapGesture(perform: toggle)
        .onHover { isHovering = $0 }
        .help("\(path) · \(branches)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(path)
        .accessibilityValue("\(branches), \(isCollapsed ? "Collapsed" : "Expanded")")
        .accessibilityHint("Shows or hides its \(RepositoryWords(isJJ: isJJ).branches)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, toggle)
        .accessibilityActions { refMenuActions(menu) }
    }

    private var branches: String {
        let words = RepositoryWords(isJJ: isJJ)
        return "\(count.formatted()) \(count == 1 ? words.branch : words.branches)"
    }
}

/// The mark of each remote that has a copy of a branch, after its counts
/// (decision 135): in ink for the upstream, gray for a copy that nothing here
/// tracks, and a dashed ring in place of an upstream that's gone (decision 201),
/// each with the letters that say which remote it is after it, unless it's
/// origin (decision 200). A branch whose upstream has another name has that name
/// after the marks. Each mark has a tooltip of its own, and clicking one selects
/// its copy's commit.
private struct CopyMarks: View {
    let line: BranchLine
    let order: RemoteOrder
    let select: (RemoteCopy) -> Void
    @Environment(\.isJJWorkspace) private var isJJ

    var body: some View {
        if !line.copies.isEmpty {
            HStack(spacing: 1) {
                ForEach(line.copies, id: \.name) { copy in
                    let mark = order.mark(of: copy.remote)
                    HStack(spacing: 0) {
                        (copy.kind == .gone ? Icon.circleDashed : mark.host?.icon ?? .remote).image
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.remoteMark(isTracked: copy.kind == .upstream || copy.kind == .alsoTracked))
                            .frame(width: 16, height: 14)
                        if let letters = mark.letters {
                            Text(letters)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.trailing, 3)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { select(copy) }
                    .help(([isJJ ? Ref.jjName(copy.name) : Ref.shortName(copy.name)] + copy.details(of: line.local, isJJ: isJJ)).joined(separator: "\n"))
                }
                if let upstreamName = line.upstreamName {
                    Text(upstreamName)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.leading, 3)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// What a branch's row says after its name (decision 119): its counts, or that
/// it's merged. The branch checked out here says nothing, since its filled
/// name says it's here, and its tooltip and VoiceOver say "Checked out here".
private struct BranchRowState: View {
    let state: BranchDetails.RowState

    var body: some View {
        switch state {
        case .checkedOut:
            EmptyView()
        case .counts(let behind, let ahead):
            AheadBehind(ahead: ahead, behind: behind)
        case .merged:
            Text("merged")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        case .quiet:
            EmptyView()
        }
    }
}

/// How far a branch is from the one it's compared with, as arrows, in gray as
/// a worktree's row has them, since clicking the row selects it rather than
/// pulling or pushing (decision 119).
private struct AheadBehind: View {
    let ahead: Int
    let behind: Int

    var body: some View {
        HStack(spacing: 5) {
            if behind > 0 {
                Text("↓" + behind.formatted())
            }
            if ahead > 0 {
                Text("↑" + ahead.formatted())
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

/// How a submodule's checkout stands against what's recorded, beside its name:
/// the commits it's missing and the ones it has that aren't recorded, as a
/// branch has them, and how many uncommitted files it has, in the orange that
/// counts of uncommitted files have everywhere (decision 75). The row's second
/// line says the same in words, which is what VoiceOver reads.
private struct SubmoduleCounts: View {
    let submodule: Submodule

    var body: some View {
        let counts = submodule.counts
        HStack(spacing: 6) {
            AheadBehind(ahead: counts.ahead, behind: counts.behind)
            if counts.files > 0 {
                Text(counts.files, format: .number)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Color.orange)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The button in the row along the top of the window that opens the card under
/// itself (decision 176), for someone looking for a branch, a tag or a stash
/// anywhere but at the composer.
struct RefsButton: View {
    let model: RepositoryModel
    let worktree: Worktree
    let repositoryName: String
    let folderName: String
    let actions: WorktreeActions?
    let showWorktree: (String, ObjectID?) -> Void

    var body: some View {
        let isOpen = Binding {
            model.refs.card == .titleRow
        } set: { isOpen in
            if isOpen { model.refs.openCard(at: .titleRow) } else if model.refs.card == .titleRow { model.refs.closeCard() }
        }
        let title = RefsCard.prompt(isJJ: model.isJJWorkspace)
        Button {
            isOpen.wrappedValue.toggle()
        } label: {
            Icon.search.image
        }
        .buttonStyle(.icon(isOn: isOpen.wrappedValue))
        .opensOnPress(isOpen)
        .help("\(title) (\(RepositoryCommands.goToRefShortcut.symbols))")
        .accessibilityLabel(title)
        .cardPopover(isPresented: isOpen, motion: .drawer, takesKeys: true) {
            RefsCard(model: model, worktree: worktree, repositoryName: repositoryName, folderName: folderName, actions: actions, showWorktree: showWorktree)
        }
    }
}
