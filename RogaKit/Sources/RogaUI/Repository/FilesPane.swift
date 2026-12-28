import AppKit
import DiffUI
import GitCore
import IconUI
import MenuUI
import RepositoryEngine
import SwiftUI
import ThemeUI

/// What's beside history: every file of what's selected in one scroll, each with
/// its diff under its row (decision 189). What's selected is said over the files,
/// and scrolls away with them, and the row between the two stays at the top.
///
/// It takes the place of the panels with the files and the diff of one, which a
/// window too narrow for it still has under history.
struct FilesPane: View {
    let model: RepositoryModel
    /// Whether the pane covers history.
    @Binding var size: LowerPanelSize
    /// Whether diffs show only their hunks or the whole file (decision 74).
    @AppStorage(DiffSettings.layout) private var layout = DiffLayout.hunks
    @AppStorage(DiffSettings.isSideBySide) private var isSideBySide = false
    @AppStorage(DiffSettings.wrapsLines) private var wrapsLines = false
    @Environment(AgentProvider.self) private var agents: AgentProvider?

    private var files: StackedFiles { model.stackedFiles }
    private var changes: SelectedChanges { model.selectedChanges }
    private var commit: SelectedCommit { model.selectedCommit }

    var body: some View {
        let hasFiles = !files.rows.isEmpty
        ZStack {
            FileStackView(
                files: files,
                lead: AnyView(SelectionLead(model: model)),
                bar: AnyView(FilesBar(model: model, size: $size)),
                barHeight: hasFiles ? FilesBar.height : 0
            )
            if !hasFiles { notice }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface)
        .onChange(of: Look(layout: layout, isSideBySide: isSideBySide, wrapsLines: wrapsLines, font: CodeFont.observed), initial: true) { _, look in
            files.follow(layout: look.layout, isSideBySide: look.isSideBySide, wrapsLines: look.wrapsLines, font: look.font)
        }
        .onChange(of: Listed(isChanges: changes.isSelected, revision: changes.revision, files: commit.files, subject: commit.listed), initial: true) {
            files.follow()
        }
        .onChange(of: changes.conflictLook) { files.stack.prepareAgain() }
        .onChange(of: agents?.generation()?.label) { files.stack.prepareAgain() }
        .onChange(of: changes.focusRequests) { files.takeKeyboard() }
        // The message takes the keyboard, so it has to be in view.
        .onChange(of: model.composer.focusRequests) { files.stack.scroll(to: 0) }
        .onAppear { model.selectedFile.stack = files }
        .onDisappear {
            if model.selectedFile.stack === files { model.selectedFile.stack = nil }
        }
    }

    /// How the files' diffs look.
    private struct Look: Equatable {
        var layout: DiffLayout
        var isSideBySide: Bool
        var wrapsLines: Bool
        var font: CodeFont
    }

    /// Whose files show, and which list of them.
    private struct Listed: Equatable {
        var isChanges: Bool
        var revision: Int
        var files: SelectedCommit.Files
        var subject: SelectedCommit.Subject?
    }

    /// What there is in place of files, when there are none.
    @ViewBuilder private var notice: some View {
        switch nothing {
        case .waiting:
            ProgressView()
                .controlSize(.small)
        case .note(let text):
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .padding(16)
        case .silence:
            EmptyView()
        }
    }

    private enum Nothing {
        case waiting
        case note(String)
        /// The files are on their way, and haven't taken long enough to say so.
        case silence
    }

    private var nothing: Nothing {
        if changes.isSelected {
            switch changes.files {
            case .loading: return .waiting
            case .failed(let message): return .note(message)
            case .loaded(let listed):
                guard listed.fileCount == 0 else { return .silence }
                return .note(model.isJJWorkspace ? "The working copy changes no files." : "There are no uncommitted changes.")
            }
        }
        switch commit.subject {
        case nil:
            return .note(model.isJJWorkspace ? "Select a change to view its diff." : "Select a commit to view its changes.")
        case .scattered:
            return .note("To see a combined diff, select consecutive \(model.words.commits). To compare two \(model.words.commits), select just those two.")
        case .submodule:
            return .silence
        case .commit, .comparison, .stash:
            if let problem = commit.problem { return .note(problem) }
            switch commit.files {
            case .loading: return .waiting
            case .failed(let message): return .note(message)
            case .loaded:
                guard commit.listed == commit.subject else { return .silence }
                return .note(commit.stash != nil ? "This stash has no files." : "No files changed")
            }
        }
    }
}

/// Places the scroll of files in SwiftUI, with SwiftUI views over the files and
/// between them.
private struct FileStackView: NSViewRepresentable {
    let files: StackedFiles
    let lead: AnyView
    let bar: AnyView
    let barHeight: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> Container {
        let stack = files.stack
        stack.lead = context.coordinator.lead
        stack.bar = context.coordinator.bar
        return Container(stack.scrollView)
    }

    func updateNSView(_ view: Container, context: Context) {
        files.environment = context.environment
        let stack = files.stack
        context.coordinator.lead.rootView = AnyView(
            lead
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stack.leadHeight = $0 }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .environment(\.self, context.environment)
        )
        context.coordinator.bar.rootView = AnyView(bar.environment(\.self, context.environment))
        stack.barHeight = barHeight
    }

    final class Coordinator {
        let lead = HostedView(AnyView(EmptyView()))
        let bar = HostedView(AnyView(EmptyView()))
    }

    /// Holds the scroll view, which belongs to the files and can have gone on to
    /// another of these by the time this one goes away.
    final class Container: NSView {
        private let scrollView: NSScrollView

        init(_ scrollView: NSScrollView) {
            self.scrollView = scrollView
            super.init(frame: .zero)
            addSubview(scrollView)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func layout() {
            super.layout()
            if scrollView.superview === self { scrollView.frame = bounds }
        }
    }
}

/// What's over the files: the message of the next commit, over uncommitted
/// changes, and otherwise what's selected in history: a commit's message, who
/// wrote it and when, or what a comparison or a stash is of.
private struct SelectionLead: View {
    let model: RepositoryModel

    private var commit: SelectedCommit { model.selectedCommit }

    var body: some View {
        if model.selectedChanges.isSelected {
            if model.showsMessageBox {
                framed {
                    CommitBox(composer: model.composer, isOverFiles: true) { model.selectedChanges.askForFocus() }
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            switch commit.subject {
            case .submodule(let submodule):
                framed { SubmoduleSummary(submodule: submodule) }
            case .commit, .comparison, .stash:
                if commit.problem == nil, let info = commit.info {
                    framed {
                        VStack(alignment: .leading, spacing: 8) {
                            if commit.id == nil { title }
                            CommitAbout(info: info, model: model, isCompact: true)
                        }
                        .font(.system(size: 13))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    }
                }
            case nil, .scattered:
                EmptyView()
            }
        }
    }

    private func framed(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: 1)
            }
    }

    /// What isn't one commit says what it is first, with what can be done with it.
    private var title: some View {
        HStack(spacing: 8) {
            Text(model.selectionTitle)
                .fontWeight(.medium)
                .lineLimit(1)
                .layoutPriority(1)
            if let detail = model.selectionDetail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(model.selectionDetailHelp ?? "")
            }
            Spacer(minLength: 0)
            if let swapped = commit.comparison?.swapped {
                Button(model.words.swap, icon: .swap) { model.compare(swapped) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.icon(size: 28))
                    .help(model.words.swap)
            }
            // Putting a stash back is usually what comes next, so it's orange.
            // Keeping it in the list too is in its menu (decision 81).
            if let stash = commit.stash {
                Button("Pop Stash") { model.putBack(stash) }
                    .buttonStyle(.diffHeader(isNext: true))
                    .disabled(model.branch.isBusy)
                    .help("Put the changes back and delete the stash")
            }
        }
        .frame(height: 28)
    }
}

/// The row between what's selected and its files, which stays at the top of the
/// pane: the check that stages every file, how many there are, which opens the
/// list of them, and how they show.
private struct FilesBar: View {
    let model: RepositoryModel
    @Binding var size: LowerPanelSize
    @State private var moreOpener = RefMenuOpener()
    @State private var width: CGFloat = 0
    @AppStorage(DiffSettings.layout) private var layout = DiffLayout.hunks
    @AppStorage(DiffSettings.isSideBySide) private var isSideBySide = false
    @AppStorage(DiffSettings.wrapsLines) private var wrapsLines = false

    static let height: CGFloat = 40
    static let buttonSize: CGFloat = 28
    /// How wide the row is when Commit says how many files it's for beside the
    /// message.
    private static let roomForCommitsWords: CGFloat = 560
    /// How wide the row is when the count says how many lines changed, which
    /// goes before how many files are staged (decision 197).
    private static let roomForLines: CGFloat = 440
    /// How wide the row is when it has all its buttons beside the conflicts, and
    /// when it says how many are left in words, on its own and beside the message.
    private static let roomForButtonsAndConflicts: CGFloat = 540
    private static let roomForConflictsWords: CGFloat = 440
    private static let roomForConflictsWordsAndMessage: CGFloat = 700
    /// How wide the row is when it has the number of conflicts and Side by Side beside
    /// the message, and when it says how many files are staged there. Commit says how
    /// many conflicts are left too.
    private static let roomForConflictsAndMessage: CGFloat = 560
    private static let roomForStagedAndConflicts: CGFloat = 440

    private var files: StackedFiles { model.stackedFiles }
    private var find: SelectedFile { model.selectedFile }
    /// Whether the message has scrolled away, so that the row has it.
    private var holdsMessage: Bool { files.isBarHeld && model.showsMessageBox }
    /// Whether the menu has the buttons that there's no room for: the message takes
    /// it, or the conflicts do.
    private var hidesButtons: Bool {
        !find.isFindShown && (holdsMessage || files.hasConflicts && width < Self.roomForButtonsAndConflicts)
    }

    /// Whether the message leaves the conflicts only their arrows.
    private var isTight: Bool {
        !find.isFindShown && holdsMessage && files.hasConflicts && width < Self.roomForConflictsAndMessage
    }

    var body: some View {
        HStack(spacing: 2) {
            if files.hasConflicts {
                if !find.isFindShown {
                    ConflictsLeft(
                        files: files, count: model.selectedChanges.conflictsLeft,
                        isShort: width < (holdsMessage ? Self.roomForConflictsWordsAndMessage : Self.roomForConflictsWords),
                        // Commit counts them, except in a jj workspace.
                        hasCount: !isTight || model.isJJWorkspace
                    )
                }
            } else if let check = files.checkOfAll {
                let title = files.isEverythingStaged ? "Unstage All" : "Stage All"
                FileCheckBox(check: check, title: title, label: title, shortcut: nil) { files.toggleAll() }
                    .padding(.trailing, 2)
            }
            if find.isFindShown {
                findField
            } else {
                FilesButton(
                    files: files, list: model.fileList, showsLines: width >= Self.roomForLines && !files.hasConflicts,
                    showsStaged: !isTight || width >= Self.roomForStagedAndConflicts
                )
                    .layoutPriority(1)
                if holdsMessage {
                    Rectangle()
                        .fill(Palette.separator)
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 2)
                        .accessibilityHidden(true)
                    HeldMessage(composer: model.composer, isShort: width < Self.roomForCommitsWords)
                        .padding(.trailing, 4)
                } else {
                    Spacer(minLength: 0)
                }
            }
            if let scope = model.fileScope, !find.isFindShown {
                DiffBlameSwitch(showing: scope.showing) { _ in model.toggleBlame() }
                    .padding(.trailing, 4)
            }
            buttons
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.icon(size: Self.buttonSize))
        .padding(.leading, files.checkOfAll == nil && !files.hasConflicts ? 6 : 12)
        .padding(.trailing, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface)
        .accessibilityElement(children: .contain)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    // MARK: Finding text

    private var findField: some View {
        @Bindable var find = find
        return Group {
            PanelSearchField(
                prompt: "Find",
                label: "Find in Diff",
                text: $find.findText,
                wantsFocus: $find.wantsFindFocus,
                note: find.matchesNote,
                submit: { isBackwards in
                    if isBackwards { find.findPrevious() } else { find.findNext() }
                },
                close: find.closeFind
            )
            .padding(.leading, 4)
            Button("Previous Match", icon: .chevronUp, action: find.findPrevious)
                .disabled(!find.hasMatches)
                .help("Previous Match (\(RepositoryCommands.findPreviousShortcut.symbols))")
            Button("Next Match", icon: .chevronDown, action: find.findNext)
                .disabled(!find.hasMatches)
                .help("Next Match (\(RepositoryCommands.findNextShortcut.symbols))")
        }
    }

    // MARK: The buttons

    @ViewBuilder private var buttons: some View {
        if !isTight {
            Button("Side by Side", icon: .sideBySide) { isSideBySide.toggle() }
                .buttonStyle(IconButtonStyle(size: Self.buttonSize, isOn: isSideBySide))
                .help(isSideBySide ? "Show Old and New in One Column" : "Show Old and New Side by Side")
                .accessibilityAddTraits(isSideBySide ? .isSelected : [])
        }
        if !hidesButtons { otherButtons }
        HoverIcon(size: Self.buttonSize) { Icon.ellipsis.image }
            .overlay { RefMenuArea(entries: [], opensOnClick: true, opener: moreOpener, entriesOnOpen: { entries }) }
            .help("More")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("More")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { moreOpener.open() }
    }

    private var folds: Bool { files.rows.contains(where: files.isOpen) }
    private var foldTitle: String { folds ? "Fold Every File" : "Open Every File" }
    private var sizeTitle: String { size == .maximized ? "Show History" : "Hide History" }

    @ViewBuilder private var otherButtons: some View {
        Button(foldTitle, icon: folds ? .foldAll : .unfoldAll) { files.setAllOpen(!folds) }
            .help(foldTitle)
        Button(find.isFindShown ? "Close Find" : "Find in Diff", icon: .search, action: find.toggleFind)
            .buttonStyle(IconButtonStyle(size: Self.buttonSize, isOn: find.isFindShown))
            .help(find.isFindShown ? "Close Find" : "Find in Diff (\(RepositoryCommands.findShortcut.symbols))")
        let target = size.maximizeToggled
        Button(sizeTitle, icon: size == .maximized ? .unmaximize : .maximize) { size = target }
            .help(size.shortcut(to: target).map { "\(sizeTitle) (\($0.symbols))" } ?? sizeTitle)
    }

    /// What can be done with every file at once.
    private var entries: [RefMenu.Entry] {
        var views: [RefMenu.Entry] = [
            .option("Show whole files", isChecked: layout == .inline) { layout = layout == .inline ? .hunks : .inline },
            .option("Wrap lines", isChecked: wrapsLines) { wrapsLines.toggle() },
        ]
        if isTight {
            views.append(.option("Show old and new side by side", isChecked: isSideBySide) { isSideBySide.toggle() })
        }
        if hidesButtons {
            let folds = folds
            views += [
                .command(folds ? "Fold every file" : "Open every file") { files.setAllOpen(!folds) },
                .command("Find in diff", shortcut: RefMenu.Shortcut(RepositoryCommands.findShortcut)) { find.find() },
                .command(size == .maximized ? "Show history" : "Hide history") { size = size.maximizeToggled },
            ]
        }
        guard model.selectedChanges.isSelected else { return views }
        let changes = model.selectedChanges
        let composer = model.composer
        var entries: [RefMenu.Entry] = views + [.divider]
        if model.isJJWorkspace {
            entries.append(.command("Squash into parent", isEnabled: composer.canRunJJ) { composer.squashChanges() })
        } else {
            entries += [
                .command("Stage all", isEnabled: changes.loaded.map { !$0.unstaged.isEmpty || !$0.untracked.isEmpty } ?? false) { changes.stageEverything() },
                .command("Unstage all", isEnabled: changes.loaded?.staged.isEmpty == false) { changes.unstageEverything() },
                .divider,
                .command("Stash changes", isEnabled: model.canStash, shortcut: RefMenu.Shortcut(RepositoryCommands.stashShortcut)) { model.stashChanges() },
            ]
        }
        entries += [.divider, .command(
            "Discard all changes…", isDestructive: true, isEnabled: changes.canDiscardEverything(), shortcut: RefMenu.Shortcut(RepositoryCommands.discardAllShortcut)
        ) { changes.askToDiscardEverything() }]
        return entries
    }
}

/// How many conflicts are left, with the arrows that go from one to the next, in
/// place of the check for every file: with conflicts, what's staged is what's been
/// resolved (decision 203).
private struct ConflictsLeft: View {
    let files: StackedFiles
    let count: Int
    /// Whether it's only the number, or the check once none are left, for want of
    /// room.
    let isShort: Bool
    /// Whether it says how many there are at all, beside the arrows.
    let hasCount: Bool

    var body: some View {
        if hasCount {
            HStack(spacing: 6) {
                (count == 0 ? Icon.check : Icon.warning).image
                    .font(.system(size: 12, weight: count == 0 ? .bold : .regular))
                    .foregroundStyle(count == 0 ? Palette.green : Palette.red)
                if !isShort || count > 0 {
                    Text(isShort ? count.formatted() : words)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(count == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(Palette.red))
                }
            }
            .fixedSize()
            .help(isShort ? words : "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words)
        }
        Button("Previous Conflict", icon: .chevronUp) { files.clickArrow(by: -1) }
            .help("Previous Conflict (↑)")
            .padding(.leading, hasCount ? 4 : -6)
        Button("Next Conflict", icon: .chevronDown) { files.clickArrow(by: 1) }
            .help("Next Conflict (↓)")
        Rectangle()
            .fill(Palette.separator)
            .frame(width: 1, height: 16)
            .padding(.horizontal, 4)
            .accessibilityHidden(true)
    }

    private var words: String {
        switch count {
        case 0: "No conflicts left"
        case 1: "1 conflict left"
        default: "\(count.formatted()) conflicts left"
        }
    }
}

/// How many files there are, which opens the list of them. It's a view of its
/// own so that the rest of the row changing, such as the message arriving in it,
/// doesn't build the list again while it's open or as it opens. After the lines
/// it says how many of the files are staged, in the orange of their checks and
/// Commit (decision 197).
private struct FilesButton: View {
    let files: StackedFiles
    let list: FileListModel
    /// Whether it says how many lines changed, which a narrow row leaves out.
    var showsLines = true
    /// Whether it says how many are staged.
    var showsStaged = true

    /// The list shows for as long as its filter does, which Filter Files in the
    /// menu bar shows too.
    private var isShown: Binding<Bool> {
        Binding { list.isFilterShown } set: { $0 ? list.showFilter() : list.closeFilter() }
    }

    var body: some View {
        let count = count
        let staged = count.stagedWords(staged)
        Button {
            isShown.wrappedValue.toggle()
        } label: {
            FilesButtonLabel(count: count, staged: staged, showsLines: showsLines, showsStaged: showsStaged, isOpen: list.isFilterShown)
        }
        .buttonStyle(.plain)
        .opensOnPress(isShown)
        .cardPopover(isPresented: isShown, takesKeys: true) {
            ChangedFilesCard(files: files, list: list, close: list.closeFilter)
        }
        .help("Go to a File (\(RepositoryCommands.filterFilesShortcut.symbols))")
        .accessibilityLabel("Changed Files")
        .accessibilityValue([count.spoken, staged].compactMap(\.self).joined(separator: ", "))
        // A window that was narrow can have had its filter open.
        .onAppear { if list.isFilterShown { list.closeFilter() } }
    }

    private var count: ChangeCount {
        let lines = files.rows.lazy.compactMap(\.file.lines)
        return ChangeCount(
            files: files.rows.count { !$0.isStagedPart },
            added: lines.reduce(0) { $0 + $1.added },
            removed: lines.reduce(0) { $0 + $1.removed }
        )
    }

    /// How many files have something staged, all of them or part, as git's
    /// index has them and Commit counts them.
    private var staged: Int {
        files.rows.count { !$0.isStagedPart && ($0.check == .on || $0.check == .partly) }
    }
}

private struct FilesButtonLabel: View {
    let count: ChangeCount
    /// How many are staged, if any are.
    let staged: String?
    let showsLines: Bool
    let showsStaged: Bool
    let isOpen: Bool
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Text(count.filesWords)
            if count.hasLines, showsLines || staged == nil { LineCounts(added: count.added, removed: count.removed) }
            if let staged, showsStaged {
                // With the room around it that history's row has.
                WordsLine()
                    .padding(.leading, 1)
                    .padding(.trailing, 4)
                Text(staged)
                    .fontWeight(.medium)
                    .foregroundStyle(Palette.action)
            }
            Chevron(pointsDown: true)
        }
        .font(.system(size: 12.5))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(height: FilesBar.buttonSize)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isOpen ? Palette.buttonPressed : isHovering ? Palette.buttonHover : .clear)
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

/// The files in a list of their own, as a tree or by their paths, which goes to
/// the one that's picked (decision 189). Their checks stage them from here too.
private struct ChangedFilesCard: View {
    let files: StackedFiles
    let list: FileListModel
    let close: () -> Void

    private static let width: CGFloat = 340
    private static let tallest: CGFloat = 400

    var body: some View {
        let sections = sections
        let rows = sections.flatMap(\.rows)
        let height = CGFloat(rows.count) * FileRows.rowHeight + CGFloat(sections.count { $0.title != nil }) * Self.headingHeight + 12
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                FileFilterField(list: list, isAtopCard: true) {} selectFirstFile: {
                    if let first = rows.firstFile?.file, let section = sections.first(where: { $0.rows.firstFile != nil }) { go(to: first, in: section) }
                } close: {
                    close()
                }
                layoutButton
            }
            .padding(.leading, 13)
            .padding(.trailing, 8)
            .frame(height: RefsCard.fieldHeight)
            Rectangle()
                .fill(CardPopoverMetrics.divider)
                .frame(height: 1)
                .accessibilityHidden(true)
            if rows.isEmpty {
                NoMatchingFiles(filter: list.filter)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(sections, id: \.group) { section in
                            if let title = section.title {
                                Text(title)
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 14)
                                    .frame(height: Self.headingHeight)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            ForEach(section.rows) { row in self.row(row, in: section) }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .frame(height: min(height, Self.tallest))
            }
        }
        .frame(width: Self.width)
    }

    private static let headingHeight: CGFloat = 26

    /// The files of one list of a stash, or all of them.
    private struct Section {
        var group: WorktreeChanges.Group?
        var title: String?
        var rows: [FileRow]
        var part: (WorktreeChanges.Group?) -> StackedFiles.Key.Part
    }

    private var sections: [Section] {
        let shown = files.rows.filter { !$0.isStagedPart }
        let groups = shown.reduce(into: [WorktreeChanges.Group?]()) { groups, row in
            if case .group(let group) = row.key.part, !groups.contains(group) { groups.append(group) }
        }
        guard !groups.isEmpty else {
            return [Section(rows: list.rows(of: shown.map(\.file)), part: { _ in .file })]
        }
        return groups.map { group in
            Section(
                group: group,
                title: group.map { files.isJJWorkspace ? $0.jjTitle : $0.title } ?? "Changes",
                rows: list.rows(of: shown.filter { $0.key.part == .group(group) }.map(\.file), in: group),
                part: { .group($0) }
            )
        }
        .filter { !$0.rows.isEmpty }
    }

    @ViewBuilder private func row(_ row: FileRow, in section: Section) -> some View {
        switch row.content {
        case .file(let file):
            let key = StackedFiles.Key(path: file.path, part: section.part(section.group))
            let check = files.row(key)?.check
            ChangedFileRow(
                file: file,
                isSelected: files.selectedKey == key,
                depth: row.depth,
                showsFolder: list.rowsShowFolders,
                check: check.map { check in
                    let title = check == .on ? "Unstage File" : "Stage File"
                    return FileCheckBox(check: check, title: title, label: "\(title) \(file.path)", shortcut: nil) { files.toggleCheck(key) }
                }
            ) {
                go(to: file, in: section)
            }
        case .folder(let path, let title, let isCollapsed, let lines):
            FolderRow(path: path, title: title, isCollapsed: isCollapsed, lines: lines, depth: row.depth) {
                list.toggleFolder(path, in: section.group)
            }
        }
    }

    private func go(to file: DiffFile, in section: Section) {
        close()
        files.go(to: StackedFiles.Key(path: file.path, part: section.part(section.group)))
    }

    @AppStorage(FileListSettings.layout) private var layout = FileLayout.standard

    private var layoutButton: some View {
        let title = layout == .tree ? "Show Files as a List" : "Show Files as a Tree"
        return Button(title, icon: .listTree) { layout = layout == .tree ? .list : .tree }
            .labelStyle(.iconOnly)
            .buttonStyle(IconButtonStyle(size: 28, isOn: layout == .tree))
            .disabled(!list.filter.isEmpty)
            .help(title)
    }
}
