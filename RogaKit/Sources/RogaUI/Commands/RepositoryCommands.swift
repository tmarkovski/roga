import AgentEngine
import CommitGraph
import DiffUI
import GitCore
import IconUI
import SwiftUI

/// The menu commands for opening repositories and for their history.
public struct RepositoryCommands: Commands {
    let list: RepositoryList
    /// The agents that write commit messages, for Describe's commands.
    let agents: AgentProvider
    @FocusedValue(\.selection) private var selection
    @FocusedValue(\.asksToClone) private var asksToClone
    @FocusedValue(\.repository) private var repository
    @FocusedValue(\.sidebarVisibility) private var sidebarVisibility
    @FocusedValue(\.deleteSelectedWorktree) private var deleteSelectedWorktree
    @FocusedValue(\.worktreeCommands) private var worktreeCommands
    @FocusedValue(\.lowerPanelSize) private var lowerPanelSize
    @FocusedValue(\.canMinimizePanels) private var canMinimizePanels
    @FocusedValue(\.openSettings) private var openSettings
    @AppStorage(RefsCardSettings.sort) private var refsSort = RefsModel.Sort.name
    @AppStorage(SidebarSettings.groupsByOrganization) private var groupsByOrganization = true
    @AppStorage(SidebarSettings.sort) private var sidebarSort = SidebarSort.name
    @AppStorage(SidebarSettings.showsWorktrees) private var sidebarShowsWorktrees = SidebarSettings.showsWorktreesByDefault
    @AppStorage(FileListSettings.layout) private var fileLayout = FileLayout.standard
    @AppStorage(DiffSettings.layout) private var diffLayout = DiffLayout.hunks
    @AppStorage(DiffSettings.wrapsLines) private var wrapsLines = false
    /// The terminal Open in names, such as Open in Rex (decision 168).
    @AppStorage(TerminalApp.key) private var terminal = TerminalApp.terminal
    @Environment(\.openWindow) private var openWindow

    /// The shortcut for opening a repository, which the sidebar shows too.
    static let openShortcut = KeyboardShortcut("o")
    /// The shortcut for cloning a repository from a URL, which pairs with
    /// Open…'s (decision 113).
    static let cloneShortcut = KeyboardShortcut("o", modifiers: [.shift, .command])
    /// The shortcut for deleting the worktree selected in the sidebar (decision 33).
    static let deleteWorktreeShortcut = KeyboardShortcut(.delete, modifiers: .command)
    /// The shortcut for copying the selected commit's hash, which the commit
    /// panel shows too.
    static let copyHashShortcut = KeyboardShortcut("c", modifiers: [.shift, .command])
    /// The shortcut for finding text in the diff, which the diff panel shows
    /// too.
    static let findShortcut = KeyboardShortcut("f")
    /// The shortcuts for going through what the diff panel found, which it
    /// shows too.
    static let findNextShortcut = KeyboardShortcut("g")
    static let findPreviousShortcut = KeyboardShortcut("g", modifiers: [.shift, .command])
    /// The shortcut for grouping the sidebar's repositories by organization,
    /// which hid the rail of organizations before the groups replaced it.
    static let groupByOrganizationShortcut = KeyboardShortcut("o", modifiers: [.control, .command])
    /// The shortcut for the refs card, which lists branches, tags and stashes
    /// under a field that looks for one (decision 176).
    static let goToRefShortcut = KeyboardShortcut("f", modifiers: [.option, .command])
    /// The shortcut for going to the filter for a commit's files, which the
    /// commit panel shows too.
    static let filterFilesShortcut = KeyboardShortcut("f", modifiers: [.shift, .command])
    /// The shortcuts for what can be done with the worktree's branch, which its
    /// menu in the title row shows too (decision 19).
    static let pullShortcut = KeyboardShortcut("l", modifiers: [.shift, .command])
    static let pushShortcut = KeyboardShortcut("p", modifiers: [.shift, .command])
    static let fetchShortcut = KeyboardShortcut("e", modifiers: [.shift, .command])
    static let newBranchShortcut = KeyboardShortcut("b", modifiers: [.shift, .command])
    /// Reviews the branch the worktree is on against the main branch (decision 56).
    static let reviewShortcut = KeyboardShortcut("r", modifiers: [.shift, .command])
    /// Replays the history of the branch the worktree is on (decision 62).
    static let replayHistoryShortcut = KeyboardShortcut("r", modifiers: [.control, .command])

    /// The shortcuts for the worktree on screen. New Worktree… pairs with New
    /// Branch's Shift-Command-B, and opens its card under the repository's name
    /// (decision 176). Show in Finder is VS Code's key for it, and
    /// Open in Terminal is GitHub Desktop's.
    static let newWorktreeShortcut = KeyboardShortcut("b", modifiers: [.shift, .option, .command])
    static let showInFinderShortcut = KeyboardShortcut("r", modifiers: [.option, .command])
    /// The selected file's history, in place of all of history.
    static let fileHistoryShortcut = KeyboardShortcut("h", modifiers: [.shift, .command])
    /// Who last changed each line of the selected file. Option-Command-H would
    /// be closer, but the Mac hides other apps with it.
    static let blameShortcut = KeyboardShortcut("b", modifiers: [.option, .command])
    static let openInTerminalShortcut = KeyboardShortcut("`", modifiers: .control)

    /// Command-1 to Command-9 show the repository's first nine worktrees, in
    /// the order the title row's menu of them lists them.
    static func worktreeShortcut(_ index: Int) -> KeyboardShortcut? {
        (0..<9).contains(index) ? KeyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command) : nil
    }

    /// Control-Tab and Control-Shift-Tab show the next and the previous
    /// worktree, as they do a browser's tabs (decision 95).
    static let nextWorktreeShortcut = KeyboardShortcut(.tab, modifiers: .control)
    static let previousWorktreeShortcut = KeyboardShortcut(.tab, modifiers: [.control, .shift])

    /// The shortcuts for a worktree's uncommitted changes (decision 30).
    static let goToChangesShortcut = KeyboardShortcut("u", modifiers: [.shift, .command])
    static let stageShortcut = KeyboardShortcut("s")
    static let stageAllShortcut = KeyboardShortcut("s", modifiers: [.option, .command])
    static let unstageAllShortcut = KeyboardShortcut("s", modifiers: [.shift, .option, .command])
    static let writeMessageShortcut = KeyboardShortcut("l")
    /// Has an agent write the message (decision 41), which pairs with Write
    /// Commit Message's Command-L. The Describe button's tooltip shows it too.
    static let generateMessageShortcut = KeyboardShortcut("l", modifiers: [.option, .command])
    static let commitShortcut = KeyboardShortcut(.return, modifiers: .command)
    static let commitAndPushShortcut = KeyboardShortcut(.return, modifiers: [.shift, .command])
    static let amendShortcut = KeyboardShortcut(.return, modifiers: [.option, .command])
    static let undoCommitShortcut = KeyboardShortcut("z", modifiers: [.option, .command])
    static let discardFileShortcut = KeyboardShortcut(.delete, modifiers: [.option, .command])
    static let discardAllShortcut = KeyboardShortcut(.delete, modifiers: [.shift, .option, .command])
    static let undoDiscardShortcut = KeyboardShortcut("z", modifiers: [.shift, .option, .command])
    /// Ignores the selected file, or stops tracking it and ignores it (decision 131).
    static let ignoreFileShortcut = KeyboardShortcut("i", modifiers: [.option, .command])
    /// Stashes everything that's uncommitted (decision 81).
    static let stashShortcut = KeyboardShortcut("s", modifiers: [.shift, .command])

    public init(list: RepositoryList, agents: AgentProvider) {
        self.list = list
        self.agents = agents
    }

    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open…") {
                let selection = selection
                openRepository(list: list) { selected in
                    // The repository shows in the focused window, or in a new
                    // one when no window is open.
                    if let selection {
                        selection.wrappedValue = selected
                    } else {
                        openWindow(value: WorkspaceWindow(selection: selected))
                    }
                }
            }
            .keyboardShortcut(Self.openShortcut)
            .disabled(!list.isConnected)
            Button("Clone Repository…") {
                // The popover hangs from the sidebar's row.
                if sidebarVisibility?.wrappedValue.isShown == false { sidebarVisibility?.wrappedValue.isShown = true }
                asksToClone?.wrappedValue = true
            }
            .keyboardShortcut(Self.cloneShortcut)
            .disabled(!list.isConnected || asksToClone == nil)
            Divider()
            Button("Show in Finder") {
                worktreeCommands?.reveal?()
            }
            .keyboardShortcut(Self.showInFinderShortcut)
            .disabled(worktreeCommands?.reveal == nil)
            Button(terminal.installedOrTerminal.openTitle) {
                worktreeCommands?.openInTerminal?()
            }
            .keyboardShortcut(Self.openInTerminalShortcut)
            .disabled(worktreeCommands?.openInTerminal == nil)
            Divider()
            Button("Delete Worktree…") {
                deleteSelectedWorktree?()
            }
            .keyboardShortcut(Self.deleteWorktreeShortcut)
            .disabled(deleteSelectedWorktree == nil)
        }
        CommandGroup(after: .pasteboard) {
            // jj calls a commit's hash its commit ID (decision 143).
            Button(repository?.isJJWorkspace == true ? "Copy Commit ID" : "Copy Commit Hash") {
                repository?.selectedCommit.copyHash()
            }
            .keyboardShortcut(Self.copyHashShortcut)
            .disabled(repository?.selectedCommit.hashToCopy == nil)
        }
        CommandGroup(after: .textEditing) {
            Button("Find in Diff…") {
                repository?.selectedFile.find()
            }
            .keyboardShortcut(Self.findShortcut)
            .disabled(repository?.selectedFile.canFind != true)
            Button("Find Next") {
                repository?.selectedFile.findNext()
            }
            .keyboardShortcut(Self.findNextShortcut)
            .disabled(repository?.selectedFile.hasMatches != true)
            Button("Find Previous") {
                repository?.selectedFile.findPrevious()
            }
            .keyboardShortcut(Self.findPreviousShortcut)
            .disabled(repository?.selectedFile.hasMatches != true)
        }
        CommandGroup(replacing: .sidebar) {
            Button(sidebarVisibility?.wrappedValue.commandTitle ?? "Hide Sidebar") {
                sidebarVisibility?.wrappedValue.toggle()
            }
            .keyboardShortcut("s", modifiers: [.control, .command])
            .disabled(sidebarVisibility == nil)
            Toggle("Group Repositories by Organization", isOn: $groupsByOrganization)
                .keyboardShortcut(Self.groupByOrganizationShortcut)
            Picker("Sort Repositories", selection: $sidebarSort) {
                ForEach(SidebarSort.allCases, id: \.self) { sort in
                    // The menu bar's rows are in title case, as macOS's own are.
                    Text(sort.title.capitalized).tag(sort)
                }
            }
            Toggle("Show Worktrees in Sidebar", isOn: $sidebarShowsWorktrees)
            Button(repository?.isJJWorkspace == true ? "Go to Bookmark or Tag…" : "Go to Branch, Tag or Stash…") {
                repository?.openRefs()
            }
            .keyboardShortcut(Self.goToRefShortcut)
            .disabled(repository == nil)
            Picker("Sort Refs", selection: $refsSort) {
                ForEach(RefsModel.Sort.allCases, id: \.self) { sort in
                    Text(sort.title).tag(sort)
                }
            }
            Divider()
            // A step at a time, the way the arrows point: up from minimized
            // goes back to the panels' height, and from there covers history.
            let size = lowerPanelSize?.wrappedValue ?? .regular
            Button(size.tallerTitle) {
                if let taller = size.taller { lowerPanelSize?.wrappedValue = taller }
            }
            .keyboardShortcut(LowerPanelSize.tallerShortcut)
            .disabled(lowerPanelSize == nil || size.taller == nil)
            Button(size.shorterTitle) {
                if let shorter = size.shorter { lowerPanelSize?.wrappedValue = shorter }
            }
            .keyboardShortcut(LowerPanelSize.shorterShortcut)
            .disabled(lowerPanelSize == nil || size.shorter == nil || (size.shorter == .minimized && canMinimizePanels == false))
            Divider()
        }
        CommandGroup(before: .toolbar) {
            // The worktrees of the window's repository, in the order git
            // lists them, with a checkmark on the one on screen.
            // A repository jj shares calls its worktrees workspaces (decision 143).
            let worktree = repository?.isJJRepository == true ? "Workspace" : "Worktree"
            Menu("Show \(worktree)") {
                let worktrees = worktreeCommands?.worktrees ?? []
                ForEach(Array(worktrees.enumerated()), id: \.element.path) { index, worktree in
                    Toggle(worktree.title, isOn: Binding { worktree.isCurrent } set: { _ in worktree.show() })
                        .keyboardShortcut(Self.worktreeShortcut(index))
                        .disabled(!worktree.isEnabled)
                }
                Divider()
                Button("Next \(worktree)") {
                    worktreeCommands?.worktree(after: 1)?.show()
                }
                .keyboardShortcut(Self.nextWorktreeShortcut)
                .disabled(worktreeCommands?.worktree(after: 1) == nil)
                Button("Previous \(worktree)") {
                    worktreeCommands?.worktree(after: -1)?.show()
                }
                .keyboardShortcut(Self.previousWorktreeShortcut)
                .disabled(worktreeCommands?.worktree(after: -1) == nil)
            }
            .disabled(worktreeCommands?.worktrees.isEmpty != false)
            // The inline picker brings its own line above it.
            Picker("Order", selection: Binding(
                get: { repository?.sort ?? .topological },
                set: { repository?.sort = $0 }
            )) {
                Text("Topological Order").tag(HistoryOrder.Sort.topological)
                Text("Date Order").tag(HistoryOrder.Sort.date)
            }
            .pickerStyle(.inline)
            .disabled(repository == nil)
            Button("Reload") {
                repository?.reload()
                Task { await list.refresh() }
            }
            .keyboardShortcut("r")
            .disabled(!list.isConnected)
            Divider()
            // These work while the keyboard is in history, for going through a
            // commit's files without leaving it.
            Button("Next File") {
                repository?.selectFile(by: 1)
            }
            .keyboardShortcut(.downArrow, modifiers: [.option, .command])
            .disabled(repository?.selectedFile.file == nil)
            Button("Previous File") {
                repository?.selectFile(by: -1)
            }
            .keyboardShortcut(.upArrow, modifiers: [.option, .command])
            .disabled(repository?.selectedFile.file == nil)
            Button("Filter Files") {
                repository?.fileList.showFilter()
            }
            .keyboardShortcut(Self.filterFilesShortcut)
            .disabled(repository?.canFilterFiles != true)
            Picker("Show Files", selection: $fileLayout) {
                ForEach(FileLayout.allCases, id: \.self) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            // Only the hunks, or the whole file (decision 74).
            Picker("Diff View", selection: $diffLayout) {
                ForEach(DiffLayout.allCases, id: \.self) { layout in
                    Text(layout.title).tag(layout)
                }
            }
            Toggle("Wrap Lines", isOn: $wrapsLines)
            Divider()
            Button("Show History of File") {
                repository?.showHistoryOfSelectedFile()
            }
            .keyboardShortcut(Self.fileHistoryShortcut)
            .disabled(repository?.fileWithHistory == nil)
            Button(repository?.fileScope?.showing == .blame ? "Show Diff" : "Blame") {
                repository?.toggleBlame()
            }
            .keyboardShortcut(Self.blameShortcut)
            .disabled(repository?.fileWithHistory == nil && repository?.fileScope == nil)
            Button("Show All History") {
                repository?.leaveFileScope()
            }
            .disabled(repository?.fileScope == nil)
            // Only a repository jj shares has one (decision 141).
            if repository?.isJJRepository == true {
                Button("Operation Log") {
                    repository?.showOperationLog()
                }
            }
            Divider()
        }
        CommandMenu("Changes") {
            ChangesMenuItems(repository: repository, agents: agents, openSettings: openSettings)
        }
        // A jj workspace is on a change, never a branch (decision 143).
        CommandMenu(repository?.isJJWorkspace == true ? "Workspace" : "Branch") {
            if let branch = repository?.branch {
                BranchMenuItems(
                    branch: branch,
                    switchBranch: repository?.openRefs,
                    isInMenuBar: true,
                    newWorktree: worktreeCommands?.newWorktree
                )
            } else {
                Button("Pull") {}
                    .keyboardShortcut(Self.pullShortcut)
                    .disabled(true)
                Button("Push") {}
                    .keyboardShortcut(Self.pushShortcut)
                    .disabled(true)
                Button("Fetch") {}
                    .keyboardShortcut(Self.fetchShortcut)
                    .disabled(true)
                Divider()
                Button("New Branch…") {}
                    .keyboardShortcut(Self.newBranchShortcut)
                    .disabled(true)
                Button("New Worktree…") {}
                    .keyboardShortcut(Self.newWorktreeShortcut)
                    .disabled(true)
                Button("Switch Branch…") {}
                    .disabled(true)
                Button("Rename Branch…") {}
                    .disabled(true)
            }
            Divider()
            // It names the branch it compares with, as the refs card's button
            // does. A jj workspace is never on a branch, so it has none to
            // review (decision 143).
            let base = repository?.currentReviewBase
            if repository?.isJJWorkspace != true {
                Button(base.map { "Review Against \($0)" } ?? "Review Branch") {
                    repository?.reviewCurrentBranch()
                }
                .keyboardShortcut(Self.reviewShortcut)
                .disabled(base == nil)
                Divider()
            }
            Button("Replay History") {
                repository?.replayHistory()
            }
            .keyboardShortcut(Self.replayHistoryShortcut)
            .disabled(repository?.canReplayHistory != true)
        }
    }
}

extension RepositoryCommands {
    /// An agent in the Changes menu's Describe With (decision 41).
    struct GenerateWithItem: Equatable {
        var id: AgentID
        /// The agent and its model, as in "Claude Code · haiku". With the
        /// agent's own default, that's Codex's model from its `config.toml`
        /// when Roga could read it, and otherwise the agent alone.
        var title: String
        /// The agent's icon before its name (decision 165), or nil for a
        /// custom agent.
        var icon: Icon?
        /// Whether it's the one Describe runs, which a checkmark shows.
        var isCurrent: Bool
    }

    /// What Describe With lists: each agent Roga can run, in the order
    /// Settings lists them, custom ones last, or none while Roga uses no
    /// agents (decision 89).
    static func generateWithItems(_ agents: AgentProvider) -> [GenerateWithItem] {
        let current = agents.defaultAgent
        return agents.availableAgents.compactMap { id in
            switch id {
            case .known(let kind):
                var model = agents.settings[kind]?.model ?? kind.recommendedModel
                if model.isEmpty, kind == .codex, let known = agents.codexDefaultModel { model = known }
                return GenerateWithItem(id: id, title: GenerationSetup.label(kind.name, model: model), icon: kind.icon, isCurrent: id == current)
            case .custom:
                return agents.named(id).map { GenerateWithItem(id: id, title: $0.name, isCurrent: id == current) }
            }
        }
    }
}

/// What can be done with a worktree's uncommitted changes (decision 30). It reads
/// the worktree's model in a view of its own, so that the menu follows it.
private struct ChangesMenuItems: View {
    let repository: RepositoryModel?
    let agents: AgentProvider
    let openSettings: ShowSettingsAction?

    private var changes: SelectedChanges? { repository?.selectedChanges }
    private var composer: CommitComposer? { repository?.composer }
    /// Whether the worktree is a jj workspace, where git doesn't stage, stash or
    /// commit (decision 141), so the items that would aren't there, rather
    /// than off, since they never apply (decision 143).
    private var isJJ: Bool { repository?.isJJWorkspace == true }

    /// The selected file's group, while uncommitted changes are showing.
    private var group: WorktreeChanges.Group? {
        changes?.isSelected == true ? changes?.selectedFile.group : nil
    }

    /// What staging the selected file, or taking it back out, is called.
    private var stageFileTitle: String {
        guard let changes, let group, let file = changes.selectedFile.file else { return "Stage File" }
        return changes.toggleTitle(file, in: group)
    }

    /// Whether the selected file can be staged or taken back out, which one with
    /// conflicts left can't be.
    private var canStageFile: Bool {
        guard let changes, let group, let file = changes.selectedFile.file else { return false }
        return changes.canToggle(file, in: group)
    }

    /// Whether an agent can write the message now, which needs the changes'
    /// row to be showing, something to describe, and nothing else under way.
    private var canGenerate: Bool {
        changes?.isSelected == true && composer?.generator.readiness == .ready
    }

    private var discardFileTitle: String {
        guard let group, let file = changes?.selectedFile.file, let way = group.discarding(file) else { return FileDiscard.restore.fileTitle }
        return way.fileTitle
    }

    var body: some View {
        Button(isJJ ? "Go to Working Copy" : "Go to Changes") {
            repository?.goToChanges()
        }
        .keyboardShortcut(RepositoryCommands.goToChangesShortcut)
        .disabled(repository?.hasWorkingTreeRow != true)
        Divider()
        if !isJJ {
            Button(stageFileTitle) {
                changes?.toggleSelectedFile()
            }
            .keyboardShortcut(RepositoryCommands.stageShortcut)
            .disabled(!canStageFile)
            Button("Stage All") {
                changes?.toggleAll(in: group == .untracked ? .untracked : .unstaged)
            }
            .keyboardShortcut(RepositoryCommands.stageAllShortcut)
            .disabled(changes?.isSelected != true || (changes?.loaded?.unstaged.isEmpty != false && changes?.loaded?.untracked.isEmpty != false))
            Button("Unstage All") {
                changes?.toggleAll(in: .staged)
            }
            .keyboardShortcut(RepositoryCommands.unstageAllShortcut)
            .disabled(changes?.isSelected != true || changes?.loaded?.staged.isEmpty != false)
            Divider()
        }
        Button(discardFileTitle) {
            changes?.discardSelectedFile()
        }
        .keyboardShortcut(RepositoryCommands.discardFileShortcut)
        .disabled(changes?.isSelected != true || changes?.canDiscardSelectedFile != true)
        Button("Discard All Changes…") {
            changes?.askToDiscardEverything()
        }
        .keyboardShortcut(RepositoryCommands.discardAllShortcut)
        .disabled(repository?.hasWorkingTreeRow != true || changes?.canDiscardEverything() != true)
        // jj records the files before it discards, so the Operation Log takes
        // a discard back (decision 142).
        if !isJJ {
            Button("Undo Discard") {
                changes?.undoDiscard()
            }
            .keyboardShortcut(RepositoryCommands.undoDiscardShortcut)
            .disabled(changes?.discards.isEmpty != false)
        }
        if !isJJ {
            Button(group == nil || group == .untracked ? "Ignore…" : "Stop Tracking and Ignore…") {
                changes?.ignoreSelectedFile()
            }
            .keyboardShortcut(RepositoryCommands.ignoreFileShortcut)
            .disabled(changes?.canIgnoreSelectedFile != true)
            Divider()
            Button("Stash Changes") {
                repository?.stashChanges()
            }
            .keyboardShortcut(RepositoryCommands.stashShortcut)
            .disabled(repository?.canStash != true)
        }
        Divider()
        Button(isJJ ? "Write Description" : "Write Commit Message") {
            repository?.writeMessage()
        }
        .keyboardShortcut(RepositoryCommands.writeMessageShortcut)
        .disabled(repository?.hasWorkingTreeRow != true)
        // In a jj workspace, the agent describes the working copy
        // (decision 157).
        generateItems
        // The message's items are a group of their own, apart from making the
        // commit, as the canvas's Changes menu has them.
        Divider()
        commitItems
    }

    @ViewBuilder private var generateItems: some View {
        Button("Describe with Agent") {
            composer?.generator.generate(with: agents.generation())
        }
        .keyboardShortcut(RepositoryCommands.generateMessageShortcut)
        .disabled(!canGenerate || agents.defaultAgent == nil)
        Menu("Describe With") {
            // Choosing an agent makes it the default, and runs it.
            ForEach(RepositoryCommands.generateWithItems(agents), id: \.id) { item in
                Toggle(isOn: Binding { item.isCurrent } set: { _ in
                    agents.setDefaultAgent(item.id)
                    composer?.generator.generate(with: agents.generation(with: item.id))
                }) {
                    if let icon = item.icon {
                        Label { Text(item.title) } icon: { icon.image }
                    } else {
                        Text(item.title)
                    }
                }
                .disabled(!canGenerate)
            }
            Divider()
            Button("Agent Settings…") {
                openSettings?(.page(.agents))
            }
            .disabled(openSettings == nil)
        }
    }

    @ViewBuilder private var commitItems: some View {
        Button(composer?.action.title ?? "Commit") {
            composer?.commit()
        }
        .keyboardShortcut(RepositoryCommands.commitShortcut)
        .disabled(changes?.isSelected != true || composer?.action.isEnabled != true)
        if isJJ {
            // jj's own ways on from the working copy (decision 142). Undoing
            // is the Operation Log's, which can take back any of them.
            Button("Describe") {
                composer?.describe()
            }
            .keyboardShortcut(RepositoryCommands.amendShortcut)
            .disabled(changes?.isSelected != true || composer?.canDescribe != true)
            Button("New Change") {
                composer?.startChange()
            }
            .disabled(composer?.canStartChange != true)
        } else {
            Button("Commit and Push") {
                composer?.commitAndPush()
            }
            .keyboardShortcut(RepositoryCommands.commitAndPushShortcut)
            .disabled(changes?.isSelected != true || composer?.action.isEnabled != true || composer?.stoppedWork != nil)
            Toggle("Amend", isOn: Binding { composer?.isAmending == true } set: { composer?.setAmending($0) })
                .keyboardShortcut(RepositoryCommands.amendShortcut)
                .disabled(changes?.isSelected != true || composer?.canToggleAmend != true)
            Divider()
            Button("Undo Commit") {
                composer?.undoLastCommit()
            }
            .keyboardShortcut(RepositoryCommands.undoCommitShortcut)
            .disabled(composer?.canUndoLastCommit != true)
        }
    }
}
