import AppKit
import DiffUI
import GitCore
import IconUI
import MenuUI
import RepositoryEngine
import SwiftUI

/// Shows a worktree's uncommitted files, in the place of the commit panel while
/// their row in history is selected, and the message of the next commit. A file
/// with both staged and unstaged changes is listed twice, and each row selects its
/// own diff.
///
/// Conflicts, Unstaged, Untracked and Staged scroll together, and each list's
/// heading stays in view while its files are scrolled away, at the top for those
/// above and at the bottom for those below (decision 115). The message takes a
/// fifth of the panel's height, or what it needs (`ChangesSplit`), and its height
/// glides when Amend changes what the box needs.
struct ChangesPanel: View {
    let selection: SelectedChanges
    let composer: CommitComposer
    /// Whether the changes can be stashed now, and what stashes them (decision 81).
    var canStash = false
    var stash: () -> Void = {}
    /// The change the working copy is, in a jj workspace, once Roga has read it
    /// (decision 141).
    var workingCopyChange: ShownChangeID?
    @FocusState private var isFocused: Bool
    /// Where the lists are in the scrolled files, for their headings to stay in
    /// view. Only the headings read it, so scrolling draws nothing else again.
    @State private var headings = StuckHeadings()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// What every file's row offers when it's right-clicked, which this panel's
    /// rows add to.
    @Environment(\.fileMenu) private var fileMenu

    /// The room under the last row of a list.
    private static let listEnd = 6.0

    private var fileList: FileListModel { selection.fileList }
    /// Whether the worktree is a jj workspace, where git doesn't stage or commit,
    /// so the panel lists the files and says why there's nothing to stage
    /// (decision 141).
    private var isJJ: Bool { selection.isJJWorkspace }
    private var motion: Animation? { reducesMotion ? nil : ChangesSplit.motion }

    var body: some View {
        Panel {
            if fileList.isFilterShown {
                FileFilterField(list: fileList) {
                    isFocused = true
                    selection.selectFile(by: 1)
                } selectFirstFile: {
                    isFocused = true
                    selection.selectFirstFile()
                } close: {
                    closeFilter()
                }
            } else if isJJ {
                HStack(spacing: 6) {
                    Text("Working Copy")
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    if let workingCopyChange {
                        ChangeIDText(change: workingCopyChange)
                            .font(.system(size: 12).monospaced())
                    }
                }
                .padding(.leading, 4)
            } else {
                Text("Uncommitted Changes")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .padding(.leading, 4)
            }
        } trailing: {
            // Discarding everything has no button here, because each list's
            // heading has Discard All… right under it. It's in the Changes menu
            // and on history's row for uncommitted changes. Stashing is about all
            // of them at once, so it's here (decision 81). jj has no stashes.
            if !isJJ {
                Button("Stash Changes", icon: .createStash) { stash() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.icon)
                    .disabled(!canStash)
                    .help("Stash Changes (\(RepositoryCommands.stashShortcut.symbols))")
            }
            FileListCommands(list: fileList, closeFilter: closeFilter)
        } content: {
            switch selection.files {
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                note(message)
                    .textSelection(.enabled)
            case .loaded(let changes):
                if isJJ {
                    // An empty change can still be described, and a stale
                    // one updated, so the box stays (decision 142).
                    BoxUnderLists {
                        if changes.fileCount == 0 {
                            note("The working copy changes no files.")
                        } else {
                            list(changes)
                        }
                        CommitBox(composer: composer) { isFocused = true }
                    }
                } else if changes.fileCount == 0 {
                    note("There are no uncommitted changes.")
                } else {
                    BoxUnderLists {
                        list(changes)
                        CommitBox(composer: composer) { isFocused = true }
                    }
                    .animation(motion, value: composer.isAmending)
                }
            }
        }
        .onChange(of: selection.focusRequests) { isFocused = true }
    }

    private func list(_ changes: WorktreeChanges) -> some View {
        // A list that a filter leaves no files in isn't shown, heading included.
        let groups = SelectedChanges.groups.filter { !fileList.rows(of: changes[$0], in: $0).isEmpty }
        return ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if groups.isEmpty {
                        NoMatchingFiles(filter: fileList.filter)
                    }
                    ForEach(Array(groups.enumerated()), id: \.element) { index, group in
                        let place = StuckHeadings.Place(index: index, count: groups.count)
                        groupOfFiles(group, in: changes, place: place) {
                            headings.scroll(scroller, to: group, at: place)
                        }
                    }
                }
                // An empty list is as wide as a full one, so that the first files to
                // come in don't grow from no width.
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, Self.listEnd)
                .id(FileRows.top)
            }
            .coordinateSpace(.named(StuckHeadings.space))
            .onGeometryChange(for: Double.self) { $0.size.height } action: { headings.height = $0 }
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                selection.selectFile(by: press.key == .downArrow ? 1 : -1)
                return .handled
            }
            .onKeyPress(.space, phases: .down) { _ in
                selection.toggleSelectedFile()
                return .handled
            }
            .onChange(of: selection.fileSteps) {
                if let group = selection.selectedFile.group, let path = selection.selectedFile.file?.path {
                    let id = FileRow.ID(group: group, path: path)
                    let row = fileList.rows(of: changes[group], in: group).firstIndex { $0.id == id }
                    let place = groups.firstIndex(of: group).map { StuckHeadings.Place(index: $0, count: groups.count) }
                    headings.scroll(scroller, toRow: id, at: row, of: group, place: place)
                }
            }
            .onChange(of: fileList.layout) {
                revealSelectedFile(scroller, groups: groups)
            }
            .onChange(of: fileList.filter) {
                if fileList.filter.isEmpty {
                    revealSelectedFile(scroller, groups: groups)
                } else {
                    scroller.scrollOnceLaidOut(to: FileRows.top, anchor: .top)
                }
            }
        }
    }

    private func groupOfFiles(_ group: WorktreeChanges.Group, in changes: WorktreeChanges, place: StuckHeadings.Place, reveal: @escaping () -> Void) -> some View {
        GroupOfFiles(
            group: group,
            isJJ: isJJ,
            files: changes[group],
            list: fileList,
            headings: headings,
            place: place,
            reveal: reveal,
            selectedFile: selection.selectedFile,
            toggleAll: { selection.toggleAll(in: group) },
            discardAll: {
                // A heading with one file discards it without asking, and the next
                // heading moves up under the pointer.
                guard NSApp.currentEvent?.isRepeatedClick != true else { return }
                selection.askToDiscardAll(in: group)
            },
            rowAction: isJJ ? jjRowAction(group) : FileRowAction(icon: group.stageIcon, title: group.stageTitle, perform: { file in
                selection.toggle(file, in: group)
            }, discard: { file in
                guard let way = group.discarding(file) else { return nil }
                return RowDiscard(icon: way.icon, title: way.fileTitle) {
                    // The next row moves up under the pointer, and that's not what a
                    // double-click meant to take.
                    guard NSApp.currentEvent?.isRepeatedClick != true else { return }
                    selection.discard(file, in: group)
                }
            }, instead: group == .unstaged ? { file in
                // A submodule's row has the button that's right for it, which
                // staging isn't unless it records new commits (decision 75).
                switch file.submoduleStaging {
                case nil, .recordsNewCommits:
                    return nil
                case .takesCommitsAway:
                    return .button(title: "Update", help: SubmoduleWords.updateHelp(file)) { selection.updateSubmodule(file) }
                case .takesSomeAndAddsSome, .nothingToStage, .unknown:
                    return .nothing
                }
            } : nil),
            folderAction: group == .conflicted || isJJ ? nil : { path in selection.toggleFolder(path, in: group) },
            folderDiscard: isJJ ? nil : group.folderDiscard.map { way in { path in
                RowDiscard(icon: way.icon, title: way.folderTitle) {
                    guard NSApp.currentEvent?.isRepeatedClick != true else { return }
                    selection.askToDiscardFolder(path, in: group)
                }
            } }
        ) { file in
            isFocused = true
            selection.select(file, in: group)
        } toggleFolder: { path in
            isFocused = true
            fileList.toggleFolder(path, in: group)
        }
        .environment(\.fileMenu, { [fileMenu, isJJ, selection] file in
            let entries = fileMenu?(file) ?? []
            if isJJ { return entries + Self.jjEntries(file, in: group, selection: selection) }
            guard SelectedChanges.canIgnore(file, in: group) else { return entries }
            return entries + [.divider, ignoreEntry(file.path, isFolder: file.path.hasSuffix("/"), in: group, shortcut: RefMenu.Shortcut("i", modifiers: [.option, .command]))]
        })
        .environment(\.folderMenu, group == .conflicted || isJJ ? nil : { path in
            [.header(RefMenu.Title(path)), ignoreEntry(path, isFolder: true, in: group)]
        })
    }

    /// A row's button in a jj workspace, which squashes the file into the
    /// working copy's parent, as staging is the next step for a file in git,
    /// and the red one before it, which discards it (decision 142). A
    /// conflict waits for conflict stacks.
    private func jjRowAction(_ group: WorktreeChanges.Group) -> FileRowAction? {
        guard group != .conflicted else { return nil }
        return FileRowAction(icon: .squash, title: "Squash into Parent", perform: { file in
            selection.jjSquash(file, in: group)
        }, discard: { file in
            guard SelectedChanges.jjCanEdit(file, in: group) else { return nil }
            return RowDiscard(icon: .discard, title: "Discard File") {
                guard NSApp.currentEvent?.isRepeatedClick != true else { return }
                selection.jjDiscard(file, in: group)
            }
        }, instead: { file in
            SelectedChanges.jjCanEdit(file, in: group) ? nil : .nothing
        })
    }

    /// What a row's menu offers in a jj workspace, each through jj
    /// (decision 142).
    private static func jjEntries(_ file: DiffFile, in group: WorktreeChanges.Group, selection: SelectedChanges) -> [RefMenu.Entry] {
        guard SelectedChanges.jjCanEdit(file, in: group) else { return [] }
        let canRun = selection.canRunJJEdit
        return [
            .divider,
            .command("Squash into parent", isEnabled: canRun) { selection.jjSquash(file, in: group) },
            .command("Split into its own change", isEnabled: canRun) { selection.jjSplit(file, in: group) },
            .divider,
            .command("Discard changes", isDestructive: true, isEnabled: canRun) { selection.jjDiscard(file, in: group) },
        ]
    }

    /// What a row's menu offers for ignoring a file or a folder (decision 131).
    /// What's under Staged or Unstaged is tracked. A folder under Untracked can
    /// have tracked files in it too, which the dialog says.
    private func ignoreEntry(_ path: String, isFolder: Bool, in group: WorktreeChanges.Group, shortcut: RefMenu.Shortcut? = nil) -> RefMenu.Entry {
        .command(group == .untracked ? "Ignore…" : "Stop tracking and ignore…", shortcut: shortcut) {
            selection.askToIgnore(path, isFolder: isFolder)
        }
    }

    private func closeFilter() {
        fileList.closeFilter()
        isFocused = true
    }

    /// Brings the selected file's row into view, opening its folders, because a
    /// filter can select a file in a closed one. The rows have just changed, so
    /// it goes right under the headings at the top rather than by where it was.
    private func revealSelectedFile(_ scroller: ScrollViewProxy, groups: [WorktreeChanges.Group]) {
        guard let group = selection.selectedFile.group, let path = selection.selectedFile.file?.path else { return }
        fileList.reveal(path, in: group)
        let place = StuckHeadings.Place(index: groups.firstIndex(of: group) ?? 0, count: groups.count)
        scroller.scrollOnceLaidOut(to: FileRow.ID(group: group, path: path), anchor: headings.anchorUnderHeadings(at: place))
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One group's title, how many files it has and how many lines they change,
/// or as many as a filter left, and its files. Its buttons stage them all or take
/// them all back out, and discard them, and they show all the time, unlike a row's,
/// so that what the panel can do isn't all hidden until the pointer finds it
/// (decision 39). VoiceOver gets the same as actions on the heading, so that it
/// stays one element.
private struct GroupOfFiles: View {
    let group: WorktreeChanges.Group
    /// Whether the files are in a jj workspace, where the lists have jj's names
    /// and no buttons, because git doesn't stage there.
    let isJJ: Bool
    let files: [DiffFile]
    let list: FileListModel
    let headings: StuckHeadings
    /// Where the list is among those that show, which says where its heading
    /// stays.
    let place: StuckHeadings.Place
    /// Scrolls to the list's files, for its heading while it's stuck at an edge.
    let reveal: () -> Void
    let selectedFile: SelectedFile
    let toggleAll: () -> Void
    let discardAll: () -> Void
    let rowAction: FileRowAction?
    let folderAction: ((String) -> Void)?
    let folderDiscard: ((String) -> RowDiscard)?
    let select: (DiffFile) -> Void
    let toggleFolder: (String) -> Void

    var body: some View {
        StuckHeading(headings: headings, group: group, place: place, reveal: reveal) {
            heading
        }
        FileRows(list: list, rows: list.rows(of: files, in: group), selectedFile: selectedFile, select: select, toggleFolder: toggleFolder, rowAction: rowAction, folderAction: folderAction, folderDiscard: folderDiscard)
            // Where the rows start says where the heading's place is, which the
            // heading can't say itself while it's moved to stay in view.
            .onGeometryChange(for: Double.self) { $0.frame(in: .named(StuckHeadings.space)).minY } action: { top in
                headings.rowsTops[group] = top
            }
    }

    private var heading: some View {
        let matching = list.matching(files, in: group)
        let lines = matching.compactMap(\.lines)
        let added = lines.reduce(0) { $0 + $1.added }
        let removed = lines.reduce(0) { $0 + $1.removed }
        let discardable = matching.count { group.discarding($0) != nil }
        let stageTitle = group.stageAllTitle(matching: matching.count, filter: list.filter)
        let discardTitle = discardable > 0 ? group.discardAllTitle(matching: discardable, filter: list.filter) : nil
        return HStack(spacing: 8) {
            // The title and count never give way, because they say which files the
            // buttons act on, and the buttons have shorter forms.
            Text(title)
                .fontWeight(.medium)
                .fixedSize()
            Text(matching.count, format: .number)
                .foregroundStyle(.secondary)
                .fixedSize()
            if added + removed > 0 {
                // Numbers cut short would say the wrong thing, so in a narrow panel they
                // go away while the buttons need the room.
                ViewThatFits(in: .horizontal) {
                    LineCounts(added: added, removed: removed)
                        .fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            Spacer(minLength: 0)
            if hasButtons {
                buttons(stageTitle: stageTitle, discardTitle: discardTitle)
                    .layoutPriority(1)
            }
        }
        .font(.system(size: 12))
        .frame(height: StuckHeadings.titleHeight)
        .padding(.horizontal, 14)
        .padding(.vertical, StuckHeadings.aroundTitle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(spokenValue(count: matching.count, added: added, removed: removed))
        .accessibilityAddTraits(.isHeader)
        .accessibilityActions {
            if hasButtons {
                if let discardTitle {
                    Button(discardTitle, action: discardAll)
                }
                Button(stageTitle, action: toggleAll)
            }
        }
    }

    private var title: String { isJJ ? group.jjTitle : group.title }

    /// Conflicts get resolved from their files' diffs, and a jj workspace has
    /// no staging.
    private var hasButtons: Bool { group != .conflicted && !isJJ }

    /// The buttons, in words while there's room for them. A narrower panel gets
    /// discarding as an icon, and then staging too, because a button cut short says
    /// nothing. Discarding comes first, as it does on a row.
    private func buttons(stageTitle: String, discardTitle: String?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                if let discardTitle {
                    headingButton(discardTitle, help: group.discardAllHelp, action: discardAll)
                        .foregroundStyle(Palette.red)
                }
                headingButton(stageTitle, help: group.stageAllHelp, action: toggleAll)
            }
            HStack(spacing: 4) {
                discardIcon(discardTitle)
                headingButton(stageTitle, help: group.stageAllHelp, action: toggleAll)
            }
            HStack(spacing: 4) {
                discardIcon(discardTitle)
                if let icon = group.stageIcon {
                    headingIconButton(icon, title: stageTitle, action: toggleAll)
                }
            }
        }
    }

    @ViewBuilder
    private func discardIcon(_ title: String?) -> some View {
        if let title, let way = group.folderDiscard {
            headingIconButton(way.icon, title: title, action: discardAll)
                .foregroundStyle(Palette.red)
        }
    }

    private func headingButton(_ title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .fontWeight(.medium)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .frame(height: 20)
        }
        .buttonStyle(HeadingButtonStyle())
        .fixedSize()
        .help(help)
    }

    private func headingIconButton(_ icon: Icon, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon.image
                .font(.system(size: 13))
                .frame(width: 20, height: 20)
        }
        .buttonStyle(HeadingButtonStyle())
        .help(title)
    }

    /// What VoiceOver says after the heading's title.
    private func spokenValue(count: Int, added: Int, removed: Int) -> String {
        let matching = list.filter.isEmpty ? "" : "matching "
        let files = count == 1 ? "1 \(matching)file" : "\(count.formatted()) \(matching)files"
        return added + removed > 0 ? "\(files), \(added.formatted()) lines added and \(removed.formatted()) removed" : files
    }
}

extension WorktreeChanges.Group {
    /// What the panels call the group.
    var title: String {
        switch self {
        case .conflicted: "Conflicts"
        case .unstaged: "Unstaged"
        case .untracked: "Untracked"
        case .staged: "Staged"
        }
    }

    /// What the panels call the group in a jj workspace, where jj records every
    /// changed file in the working copy's change. Git lists the files jj has
    /// recorded as unstaged, new ones included, and those it hasn't seen yet as
    /// untracked (decision 141).
    var jjTitle: String {
        switch self {
        case .conflicted: "Conflicts"
        case .unstaged: "Changes"
        case .untracked: "New Files"
        case .staged: "Staged"
        }
    }

    /// What staging or unstaging a file of the group is called. Staging a conflict
    /// tells git it's resolved.
    var stageTitle: String {
        switch self {
        case .conflicted: "Mark Resolved"
        case .unstaged, .untracked: "Stage File"
        case .staged: "Unstage File"
        }
    }

    /// The icon for staging a file, or nil for one that says it in words.
    var stageIcon: Icon? {
        switch self {
        case .conflicted: nil
        case .unstaged, .untracked: .stage
        case .staged: .unstage
        }
    }

    /// The button that stages every file a filter left, or all of them.
    func stageAllTitle(matching count: Int, filter: String) -> String {
        let verb = self == .staged ? "Unstage" : "Stage"
        return filter.isEmpty ? "\(verb) All" : "\(verb) \(count.formatted()) Matching"
    }

    /// How a folder of the group gets discarded, or nil when it can't be.
    var folderDiscard: FileDiscard? {
        switch self {
        case .unstaged: .restore
        case .untracked: .trash
        case .conflicted, .staged: nil
        }
    }

    /// The button that discards every file a filter left, or all of them. It asks
    /// first, which is what the three dots say.
    func discardAllTitle(matching count: Int, filter: String) -> String {
        filter.isEmpty ? "Discard All…" : "Discard \(count.formatted()) Matching…"
    }

    var discardAllHelp: String {
        self == .untracked ? "Move these files to the Trash" : "Throw away the changes to these files, and leave what's staged"
    }

    var stageAllHelp: String {
        switch self {
        case .conflicted: ""
        case .unstaged: "Stage the changes to these files, and leave untracked files alone"
        case .untracked: "Start tracking these files"
        case .staged: "Take these files back out of the next commit, and leave them as they are on disk"
        }
    }
}

extension FileDiscard {
    var icon: Icon {
        switch self {
        case .restore: .discard
        case .trash: .trash
        }
    }

    /// What discarding a file this way is called.
    var fileTitle: String {
        switch self {
        case .restore: "Discard File"
        case .trash: "Move to Trash"
        }
    }

    /// What discarding a folder this way is called. It usually asks first.
    var folderTitle: String {
        switch self {
        case .restore: "Discard Folder…"
        case .trash: "Move Folder to Trash…"
        }
    }
}
