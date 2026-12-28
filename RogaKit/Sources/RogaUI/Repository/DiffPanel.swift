import AgentEngine
import AppKit
import DiffUI
import GitCore
import IconUI
import RepositoryEngine
import SwiftUI
import ThemeUI

/// Shows what changed in the selected file, in a commit or a worktree.
struct DiffPanel: View {
    let selection: SelectedFile
    /// The worktree's uncommitted changes, while they're what's showing, which
    /// gives the header a button for staging the file.
    var changes: SelectedChanges?
    /// What staging and updating do for a submodule that the refs card lists,
    /// which gives the header the buttons its row under Unstaged has
    /// (decision 75). A view that's tested on its own has none.
    var submoduleCommands: SubmoduleCommands?
    /// How much room the panels under history take, which the buttons at the
    /// right of the header change.
    @Binding var size: LowerPanelSize
    /// Shows who last changed each line of the file, in its history, or nil
    /// for a panel that has no Diff and Blame switch, as one tested on its own.
    var blame: (() -> Void)?
    /// The agents, for asking the one Describe runs to resolve a file's
    /// conflicts (decision 60). A view that's tested on its own has none.
    @Environment(AgentProvider.self) private var agents: AgentProvider?
    /// Whether the header has room for the file's path beside the search box.
    @State private var hasRoomForTitle = true
    /// Whether the panel is wide enough for the buttons that go through the
    /// matches, beside the search box and the buttons for the panels' size.
    @State private var hasRoomForMatchButtons = true
    /// Whether the header is too narrow for buttons in words beside the file's
    /// path (decision 175).
    @State private var isNarrow = false
    /// Whether diffs show only their hunks or the whole file (decision 74).
    @AppStorage(DiffSettings.layout) private var layout = DiffLayout.hunks
    @AppStorage(DiffSettings.wrapsLines) private var wrapsLines = false

    /// The widest the search box gets, so that it doesn't reach across a wide
    /// screen.
    nonisolated private static let findBoxWidth = 320.0
    /// How much room the path needs to be worth showing beside the box.
    nonisolated private static let titleWidthBesideFindBox = 120.0
    /// The space after the path.
    nonisolated private static let titleSpacing = 12.0
    /// How wide the panel has to be for the buttons that go through the
    /// matches. In a narrower one, they give way so that the box keeps room
    /// for what's typed, since Return, Shift-Return and Command-G do the same.
    nonisolated private static let widthForMatchButtons = 240.0
    /// How wide the panel has to be for the file's buttons to say in words what
    /// they do. In a narrower one, as beside history, staging and discarding
    /// are the icons a file's row has, and what can't be pressed goes, so that
    /// the path keeps some room.
    nonisolated private static let widthForWords = 560.0

    var body: some View {
        @Bindable var selection = selection
        Panel {
            HStack(spacing: 0) {
                if !selection.isFindShown || hasRoomForTitle {
                    title
                        .padding(.trailing, Self.titleSpacing)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
                if selection.isFindShown {
                    PanelSearchField(
                        prompt: "Find",
                        label: "Find in Diff",
                        text: $selection.findText,
                        wantsFocus: $selection.wantsFindFocus,
                        note: selection.matchesNote,
                        submit: { isBackwards in
                            if isBackwards { selection.findPrevious() } else { selection.findNext() }
                        },
                        close: selection.closeFind
                    )
                    .frame(maxWidth: Self.findBoxWidth)
                    .layoutPriority(1)
                }
            }
            .onGeometryChange(for: Bool.self) { geometry in
                geometry.size.width >= Self.findBoxWidth + Self.titleSpacing + Self.titleWidthBesideFindBox
            } action: { hasRoom in
                hasRoomForTitle = hasRoom
            }
        } trailing: {
            if let commands = submoduleCommands, let file = selection.file, case .submodule = selection.source {
                // Its row may be under no heading, since it can be as recorded,
                // and its buttons are the ones it would have under Unstaged.
                let file = selection.shownSubmodule ?? file
                SubmoduleButtons(file: file, group: .unstaged, stage: { commands.stage(file) }, update: { commands.update(file) })
            } else if let changes, changes.isJJWorkspace {
                // Git doesn't stage or discard in a jj workspace (decision 141),
                // and keeping a whole side or putting the conflicts back runs
                // git, so a conflicted file only has the agent, while the
                // working copy is a fix for its conflict (decision 153).
                if let file = selection.file, let agent = agentSetup(changes, file: file) {
                    agentButton(changes, setup: agent.setup, left: agent.left)
                }
            } else if let changes, let file = selection.file, let group = selection.group, file.isSubmodule {
                // Once the panel has read the submodule, the buttons go by the
                // same reading as the words under them.
                let file = selection.shownSubmodule ?? changes.listed(file, in: group)
                SubmoduleButtons(file: file, group: group, stage: { changes.toggle(file, in: group) }, update: { changes.updateSubmodule(file) })
            } else if let changes, let file = selection.file, let group = selection.group {
                if let conflicts = selection.shown?.conflicts, selection.shown?.file.path == file.path {
                    let agent = agentSetup(changes, file: file)
                    // Its menu has it too.
                    if let agent, !isNarrow {
                        agentButton(changes, setup: agent.setup, left: agent.left)
                    }
                    ConflictFileMenu(
                        file: file,
                        sides: conflicts.sides,
                        worktree: worktree,
                        agent: agent.map { agent in ("Resolve with \(agent.setup.agent.name)", { changes.askAgent(agent.setup) }) },
                        keep: { changes.keep($0, of: file) },
                        putBack: { changes.putConflictsBack(in: file) }
                    )
                }
                // Discarding comes before staging, as it does on a file's row.
                if let way = group.discarding(file) {
                    Group {
                        if isNarrow {
                            Button(way.fileTitle, icon: way.icon, action: changes.discardSelectedFile)
                                .labelStyle(.iconOnly)
                                .buttonStyle(.icon)
                        } else {
                            Button(way.fileTitle, action: changes.discardSelectedFile)
                                .buttonStyle(.diffHeader(isDestructive: true))
                        }
                    }
                    .help("\(way.fileTitle) (\(RepositoryCommands.discardFileShortcut.symbols))")
                }
                // A file with conflicts left is staged by resolving them.
                if changes.canToggle(file, in: group) {
                    let title = changes.toggleTitle(file, in: group)
                    Group {
                        if isNarrow {
                            Button(title, icon: group.stageIcon) { changes.toggle(file, in: group) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.icon)
                        } else {
                            Button(title) { changes.toggle(file, in: group) }
                                .buttonStyle(.diffHeader())
                        }
                    }
                    .help("\(title) (\(RepositoryCommands.stageShortcut.symbols))")
                }
            }
            if let blame, hasRoomForSwitch {
                DiffBlameSwitch(showing: .diff, canBlame: canBlame) { _ in blame() }
                    .padding(.trailing, 4)
            }
            if selection.isFindShown, hasRoomForMatchButtons {
                Button("Previous Match", icon: .chevronUp, action: selection.findPrevious)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.icon)
                    .disabled(!selection.hasMatches)
                    .help("Previous Match (\(RepositoryCommands.findPreviousShortcut.symbols))")
                Button("Next Match", icon: .chevronDown, action: selection.findNext)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.icon)
                    .disabled(!selection.hasMatches)
                    .help("Next Match (\(RepositoryCommands.findNextShortcut.symbols))")
            }
            // It looks pressed while the whole file shows, as the button for a
            // tree of files does while they're in one.
            if !isNarrow || selection.canChangeLayout {
                Button(layout.switchTitle, icon: .inlineDiff) {
                    layout = layout == .inline ? .hunks : .inline
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.icon(isOn: layout == .inline))
                .disabled(!selection.canChangeLayout)
                .help(layout.switchTitle)
            }
            Button(selection.isFindShown ? "Close Find" : "Find in Diff", icon: .search, action: selection.toggleFind)
                .labelStyle(.iconOnly)
                .buttonStyle(.icon(isOn: selection.isFindShown))
                .disabled(!selection.canFind && !selection.isFindShown)
                .help(selection.isFindShown ? "Close Find" : "Find in Diff (\(RepositoryCommands.findShortcut.symbols))")
            LowerPanelSizeButtons(size: $size)
        } content: {
            ZStack {
                switch selection.shown?.content {
                case .patch(let document):
                    DiffText(
                        document: document,
                        isUpdate: selection.shown?.isUpdate == true,
                        wrapsLines: wrapsLines,
                        matches: selection.matches,
                        matchSteps: selection.matchSteps,
                        findCloses: selection.findCloses,
                        discardHunk: changes?.hunkDiscard,
                        stageHunk: changes?.hunkStage,
                        unstageHunk: changes?.hunkUnstage,
                        squashHunk: changes?.hunkSquash,
                        splitHunk: changes?.hunkSplit,
                        resolveConflict: changes?.conflictResolve(asking: agents?.generation()),
                        conflictStatus: conflictStatus,
                        keyPressed: { [changes, selection, agents] event in
                            guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
                            return changes?.pressConflictKey(event.charactersIgnoringModifiers, in: selection, asking: agents?.generation()) ?? false
                        }
                    )
                case .submodule(let details):
                    SubmoduleReportView(report: SubmoduleReport(details, path: selection.shown?.file.path ?? ""))
                case .note(let text):
                    note(text)
                case .failed(let message):
                    note(message)
                        .textSelection(.enabled)
                case nil:
                    Color.clear
                }
                if selection.isWaiting {
                    Palette.surface
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .onGeometryChange(for: Bool.self) { geometry in
            geometry.size.width >= Self.widthForMatchButtons
        } action: { hasRoom in
            hasRoomForMatchButtons = hasRoom
        }
        .onGeometryChange(for: Bool.self) { geometry in
            geometry.size.width < Self.widthForWords
        } action: { isNarrow in
            self.isNarrow = isNarrow
        }
        // A diff built before another code font was chosen is built again in
        // that one: as it's chosen, and when a panel comes back to a diff from
        // before (decision 73).
        .onChange(of: CodeFont.observed, initial: true) {
            selection.followCodeFont()
        }
        // A diff read before the other layout was chosen is read again in
        // that one: as it's chosen, here or in the View menu, and when a panel
        // comes back to a diff from before (decision 74).
        .onChange(of: layout, initial: true) {
            selection.followLayout()
        }
    }

    /// Whether the Diff and Blame switch shows. The search box takes its place
    /// in a panel without room for both, and in a narrow one it goes while
    /// there's nothing to blame, and while a conflict's buttons need the room.
    private var hasRoomForSwitch: Bool {
        if selection.isFindShown, !hasRoomForTitle { return false }
        return !isNarrow || selection.file == nil || (canBlame && selection.group != .conflicted && selection.shown?.conflicts == nil)
    }

    /// Whether the selected file has a history to blame: a commit's file or an
    /// uncommitted one that git tracks, but not a submodule or a deleted file.
    private var canBlame: Bool {
        guard let file = selection.file, !file.isSubmodule else { return false }
        return file.status != .deleted && file.status != .untracked
    }

    /// What the selected file's cards show beside what they keep.
    private var conflictStatus: ConflictStatus {
        guard let changes, let path = selection.file?.path, selection.shown?.file.path == path, selection.shown?.conflicts != nil else { return ConflictStatus() }
        return changes.conflictStatus(of: path, asking: agents?.generation())
    }

    /// The agent that can be asked about the selected file's conflicts, and how many
    /// it hasn't said anything about, when there are some.
    private func agentSetup(_ changes: SelectedChanges, file: DiffFile) -> (setup: GenerationSetup, left: Int)? {
        guard selection.group == .conflicted, selection.shown?.conflicts != nil, selection.shown?.file.path == file.path else { return nil }
        let left = changes.conflictsToAskAbout(in: file.path).count
        guard left > 0, let setup = agents?.generation() else { return nil }
        return (setup, left)
    }

    /// Resolve, with the icon of the agent that Describe runs after it
    /// (decisions 60, 160 and 192).
    @ViewBuilder private func agentButton(_ changes: SelectedChanges, setup: GenerationSetup, left: Int) -> some View {
        if let worktree {
            AgentSplitButton(
                title: Self.resolveTitle(setup.named),
                agent: setup.named,
                look: .header,
                choice: AgentChoice(job: .resolve, worktree: worktree),
                help: Self.agentHelp(setup, worktree: worktree, left: left)
            ) {
                changes.askAgent(setup)
            }
        }
    }

    /// What the button that asks an agent to resolve the conflicts says.
    static func resolveTitle(_ agent: NamedAgent) -> AgentWords {
        AgentWords(button: "Resolve", running: agent)
    }

    /// What asking an agent does, and the exact command, as decision 29 asks.
    static func agentHelp(_ setup: GenerationSetup, worktree: String, left: Int, shortcut: String? = nil) -> String {
        let conflicts = left == 1 ? "this conflict" : "these \(left.formatted()) conflicts"
        let command = CommandBlock.copied([.program(ConflictResolutionWriter.command(for: setup.agent, worktree: worktree), showsPath: setup.showsPath)])
        return "Ask \(setup.label) what to keep of \(conflicts)\(shortcut.map { " (\($0))" } ?? ""). "
            + "The conflicting lines are supplied via standard input. Nothing it suggests goes in the file until you check it.\n\n" + command
    }

    /// The worktree the uncommitted changes are in, for opening a file there.
    private var worktree: String? {
        if case .worktree(let path, _, _) = selection.source { path } else { nil }
    }

    @ViewBuilder private var title: some View {
        if let shown = selection.shown {
            FileTitle(file: shown.file, source: shown.source, conflicts: shown.conflicts, isJJWorkspace: changes?.isJJWorkspace == true)
        } else {
            Text("Diff")
                .font(.system(size: 13, weight: .medium))
                .padding(.leading, 4)
        }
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

/// The name of the setting that the diff panel and the menu bar share.
enum DiffSettings {
    static let layout = "diffLayout"
    /// Whether the two sides of a diff are beside each other (decision 189).
    static let isSideBySide = "diffIsSideBySide"
    /// Whether long lines wrap to the pane (decision 208).
    static let wrapsLines = "diffWrapsLines"
    /// Whether every file starts folded, which it does until Open Every File is
    /// pressed.
    static let startsFolded = "diffFilesStartFolded"
}

extension DiffLayout {
    /// The layout `defaults` has, which is hunks until another is chosen.
    static func stored(in defaults: UserDefaults = .standard) -> DiffLayout {
        defaults.string(forKey: DiffSettings.layout).flatMap(DiffLayout.init(rawValue:)) ?? .hunks
    }

    /// What the View menu calls it.
    var title: String {
        switch self {
        case .hunks: "Hunks"
        case .inline: "Inline"
        }
    }

    /// What the diff panel's button does while this layout shows, which says
    /// what the other one is as well as its name.
    var switchTitle: String {
        switch self {
        case .hunks: "Show the Whole File (Inline View)"
        case .inline: "Show Only the Hunks (Hunk View)"
        }
    }
}

/// A file's path, with the folders in gray and its name in full color, then
/// which group of a worktree's changes it's from, where it came from and how
/// its mode changed, if they did.
private struct FileTitle: View {
    let file: DiffFile
    let source: PatchSource
    var conflicts: ConflictSummary?
    /// Whether the file is in a jj workspace, whose lists have jj's names.
    var isJJWorkspace = false

    var body: some View {
        HStack(spacing: 8) {
            path
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.head)
                .layoutPriority(1)
            if !details.isEmpty {
                Text(details)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.leading, 4)
        .help(file.path)
    }

    private var path: Text {
        let folder = file.folder.isEmpty ? "" : file.folder + "/"
        return Text("\(Text(folder).foregroundStyle(.secondary))\(Text(file.name))")
    }

    private var details: String {
        var details: [String] = []
        if let group = source.group { details.append(isJJWorkspace ? group.jjTitle : group.title) }
        if file.isSubmodule { details.append("Submodule") }
        if let conflicts, conflicts.total > 0 {
            if case .worktree = source {
                details.append(conflicts.left == 0 ? "No conflicts left" : conflicts.left == 1 ? "1 conflict left" : "\(conflicts.left.formatted()) conflicts left")
            } else {
                // A recorded change's, which can't be resolved from here
                // (decision 145).
                details.append(conflicts.total == 1 ? "1 conflict" : "\(conflicts.total) conflicts")
            }
        }
        if let oldPath = file.oldPath { details.append("from " + oldPath) }
        if file.oldMode != file.newMode, file.oldMode != 0, file.newMode != 0 {
            details.append("mode \(String(file.oldMode, radix: 8)) → \(String(file.newMode, radix: 8))")
        }
        return details.joined(separator: " · ")
    }
}

/// What the header's buttons do for a submodule that the refs card lists,
/// which has no list of uncommitted files behind it to stage through.
struct SubmoduleCommands {
    /// Records the commit that's checked out.
    var stage: (DiffFile) -> Void
    /// Checks out the commit that's recorded.
    var update: (DiffFile) -> Void
}

/// The header's buttons for a submodule's row under uncommitted changes, and
/// for a submodule that the refs card lists, which go by what staging it
/// would do (decision 75).
///
/// - A checkout with new commits has **Stage**, which records them.
/// - One that's behind what's recorded has **Update**, in the orange of what
///   comes next, and staging it is in the menu, for someone who means to go back.
/// - One that has commits of its own and is missing some has both in the menu
///   and neither as a button, because either one leaves commits out. So has
///   one that hasn't been read, or couldn't be.
/// - One with only files of its own changed has nothing, because the parent
///   can't stage those.
struct SubmoduleButtons: View {
    let file: DiffFile
    let group: WorktreeChanges.Group
    /// Stages the row, or takes it back out if it's under Staged.
    let stage: () -> Void
    /// Checks out the commit that's recorded.
    let update: () -> Void

    var body: some View {
        switch group == .unstaged ? file.submoduleStaging : nil {
        case nil:
            // Under Staged, and for a submodule whose folder is gone, it's
            // staged and unstaged as any file is.
            let title = group == .staged ? "Unstage" : "Stage"
            Button(title, action: stage)
                .buttonStyle(.diffHeader())
                .help("\(title) (\(RepositoryCommands.stageShortcut.symbols))")
        case .recordsNewCommits:
            Button("Stage", action: stage)
                .buttonStyle(.diffHeader())
                .help("Record the commit that's checked out (\(RepositoryCommands.stageShortcut.symbols))")
        case .takesCommitsAway:
            Button("Update", action: update)
                .buttonStyle(.diffHeader(isNext: true))
                .help(SubmoduleWords.updateHelp(file))
            menu {
                Button("Stage the checked-out commit instead", action: stage)
            }
        case .takesSomeAndAddsSome, .unknown:
            // One that couldn't be read has both too, so that it can still be
            // staged or updated from here by someone who knows which they want.
            menu {
                Button("Update to the recorded commit", action: update)
                Button("Stage the checked-out commit", action: stage)
            }
        case .nothingToStage:
            EmptyView()
        }
    }

    private func menu(@ViewBuilder _ items: () -> some View) -> some View {
        Menu(content: items) {
            Icon.ellipsis.image
        }
        .menuStyle(.button)
        .buttonStyle(.icon)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Update or Stage the Submodule")
        .accessibilityLabel("Update or Stage the Submodule")
    }
}

extension ButtonStyle where Self == OutlinedButtonStyle {
    /// A command in words in the header, beside the file's path: only its word
    /// until the pointer is over it, when it gets a gray fill with no outline,
    /// or orange when it's what comes next. One that takes something away is red.
    static func diffHeader(isNext: Bool = false, isDestructive: Bool = false) -> OutlinedButtonStyle {
        OutlinedButtonStyle(height: 28, cornerRadius: 7, isNext: isNext, isOutlined: false, isDestructive: isDestructive)
    }
}

/// Places the AppKit text view in SwiftUI (decision 9).
private struct DiffText: NSViewRepresentable {
    let document: DiffDocument
    /// Whether the document is a newer copy of the one showing.
    let isUpdate: Bool
    let wrapsLines: Bool
    let matches: SelectedFile.Matches?
    let matchSteps: Int
    let findCloses: Int
    let discardHunk: ((Int) -> Void)?
    let stageHunk: ((Int) -> Void)?
    let unstageHunk: ((Int) -> Void)?
    let squashHunk: ((Int) -> Void)?
    let splitHunk: ((Int) -> Void)?
    let resolveConflict: ((ConflictRequest) -> Void)?
    /// What the cards of the conflicts showing have beside what they keep.
    let conflictStatus: ConflictStatus
    let keyPressed: (NSEvent) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(matchSteps: matchSteps, findCloses: findCloses)
    }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.controller.view
    }

    func updateNSView(_ view: NSView, context: Context) {
        let controller = context.coordinator.controller
        controller.wrapsLines = wrapsLines
        controller.show(document, keepingPosition: isUpdate)
        controller.discardHunk = discardHunk
        controller.stageHunk = stageHunk
        controller.unstageHunk = unstageHunk
        controller.squashHunk = squashHunk
        controller.splitHunk = splitHunk
        let environment = context.environment
        controller.makeConflictOutline = { AgentOutlineView.aroundWork(cornerRadius: DiffTextController.conflictCornerRadius) }
        controller.makeAgentMark = { HostedView(AnyView(AgentMark(state: .working).environment(\.self, environment))) }
        controller.resolveConflict = resolveConflict
        controller.conflictStatus = conflictStatus
        controller.keyPressed = keyPressed
        // Before the marks go away, since closing selects the current one.
        context.coordinator.update(findCloses: findCloses)
        // What's marked can be from the document before this one, until the
        // search of this one is done.
        let shown = matches?.document === document ? matches : nil
        controller.showMatches(shown?.ranges ?? [], current: shown?.current)
        context.coordinator.update(matchSteps: matchSteps)
    }

    final class Coordinator {
        let controller = DiffTextController()
        private var matchSteps: Int
        private var findCloses: Int

        init(matchSteps: Int, findCloses: Int) {
            self.matchSteps = matchSteps
            self.findCloses = findCloses
        }

        func update(matchSteps: Int) {
            guard matchSteps != self.matchSteps else { return }
            self.matchSteps = matchSteps
            controller.scrollToCurrentMatch()
        }

        func update(findCloses: Int) {
            guard findCloses != self.findCloses else { return }
            self.findCloses = findCloses
            controller.endFind()
        }
    }
}

/// The menu for a conflicted file in the diff panel's header: one side's whole
/// version, for a file such as a lockfile where one side is right, and opening the
/// file in the app that opens it, for resolving it there (decision 60).
struct ConflictFileMenu: View {
    let file: DiffFile
    let sides: ConflictSides
    let worktree: String?
    /// Asking the agent Describe runs, with what the item says, when it can be asked.
    let agent: (title: String, ask: () -> Void)?
    let keep: (ConflictSide) -> Void
    let putBack: () -> Void

    var body: some View {
        Menu {
            if let agent {
                Button(agent.title, action: agent.ask)
                Divider()
            }
            Button("\(sides.ours.keepTitle) version") { keep(.ours) }
            Button("\(sides.theirs.keepTitle) version") { keep(.theirs) }
            Button("Put the conflicts back", action: putBack)
            if let url {
                Divider()
                Button("Open in \(Self.appName(opening: url) ?? "default app")") {
                    NSWorkspace.shared.open(url)
                }
            }
        } label: {
            Icon.ellipsis.image
        }
        .menuStyle(.button)
        .buttonStyle(.icon)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Keep a Version or Open the File")
        .accessibilityLabel("Keep a Version or Open the File")
    }

    private var url: URL? {
        worktree.map { URL(filePath: $0).appending(path: file.path) }
    }

    /// The name of the app that opening a file opens it in, such as Xcode.
    static func appName(opening url: URL) -> String? {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return nil }
        return FileManager.default.displayName(atPath: app.path(percentEncoded: false)).replacing(/\.app$/, with: "")
    }
}
