import AppKit
import GitCore
import HistoryUI
import IconUI
import MenuUI
import RepositoryEngine
import SwiftUI
import ThemeUI
import TooltipUI

/// The branch after the repository's name in the title row, or at the start of
/// the branch's row in a narrow window (decision 189): its name, with the branch's icon before
/// it, and after it how far the branch is from its upstream, as in `4 ahead, 12
/// behind ☁ origin` (decisions 133 and 138). A click opens the refs card, on the
/// press (decisions 111 and 176), and its tooltip has the worktree's folder.
/// Under the pointer it takes the icon buttons' gray, as the agent's words do.
/// The counts that pull and push are at the row's other end, before Fetch
/// (decision 124).
///
/// The icon is the branch's even for a detached `HEAD`, as the chip before
/// it drew, since the commit's ID and `detached` already say what it is, and
/// then nothing follows them.
struct BranchControl: View {
    let model: RepositoryModel
    let worktree: Worktree
    /// The repository's name, for what the card says about the checkout.
    let repositoryName: String
    /// The repository's folder name, which picks the daily animation of an
    /// agent's mark (decision 171).
    let folderName: String
    /// What the card does with the repository's worktrees.
    let actions: WorktreeActions
    /// Shows one of the repository's worktrees in the window.
    let showWorktree: (String, ObjectID?) -> Void
    /// Whether it's in the row along the top of the window, which is short of
    /// room. How far the branch is from its upstream is then only in its tooltip
    /// and the card, and a chevron says there's a card, as after the repository's
    /// name (decision 189).
    var isInTitleRow = false
    @State private var isHovering = false

    private var branch: BranchModel { model.branch }
    /// What the row says in a jj workspace, in place of a branch, or nil
    /// elsewhere (decision 141).
    private var jj: JJBranchLine? { model.jjBranchLine }

    /// Whether the refs card shows over or under the branch, which the menu bar
    /// opens too.
    private var showsRefs: Binding<Bool> {
        Binding {
            model.refs.card == .branch
        } set: { isShown in
            if isShown { model.refs.openCard(at: .branch) } else if model.refs.card == .branch { model.refs.closeCard() }
        }
    }

    /// How wide it gets, so that a long name leaves the agent room. The
    /// upstream after the name is cut at its end, so a long upstream loses its
    /// end first.
    private static let widest: CGFloat = 480

    var body: some View {
        // Often enough to keep the tooltip's `fetched 4 min ago` right.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let line = Self.upstreamWords(branch: branch, worktree: worktree)
            let pieces = Self.pieces(branch: branch, worktree: worktree)
            Button {
                showsRefs.wrappedValue.toggle()
            } label: {
                HStack(spacing: 6) {
                    label(line: line, pieces: pieces, showsUpstream: !isInTitleRow)
                    if isInTitleRow {
                        Icon.chevronDown.image
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: BranchBar.fontSize))
                .lineLimit(1)
                .accessibilityElement(children: .ignore)
                .padding(.horizontal, BranchBar.partPadding)
                .modifier(WidthCap(width: Self.widest))
                .frame(height: BranchBar.buttonSize)
                .background { PartFill(isHovering: isHovering, isOpen: showsRefs.wrappedValue) }
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: false, vertical: true)
            .opensOnPress(showsRefs)
            .tooltip(help(now: context.date))
            .accessibilityLabel(jj.map(\.spokenName) ?? "Branch \(worktree.title)")
            .accessibilityValue(jj.map { $0.words ?? "" } ?? line)
            .accessibilityHint(jj == nil ? "Lists branches, worktrees, tags and stashes" : "Lists bookmarks, workspaces and tags")
            // Roga's own card rather than the system's popover, which zooms
            // in and out from its arrow (decision 139).
            .cardPopover(isPresented: showsRefs, motion: .drawer, takesKeys: true) {
                RefsCard(model: model, worktree: worktree, repositoryName: repositoryName, folderName: folderName, actions: actions, showWorktree: showWorktree)
            }
            // Views of their own, since one view shows one popover. Renaming
            // hangs from here when it comes from the card's details or the
            // menu bar, and from the row whose menu asked for it otherwise.
            .background {
                Color.clear
                    .popover(isPresented: renameBinding(atRow: false), arrowEdge: .bottom) {
                        if let start = branch.renameStart {
                            RenameBranchPopover(branch: branch, start: start, close: branch.closeRename)
                        }
                    }
            }
            .background {
                AnchoredPopover(isPresented: renameBinding(atRow: true), place: branch.renamePlace) {
                    if let start = branch.renameStart {
                        RenameBranchPopover(branch: branch, start: start, close: branch.closeRename)
                    }
                }
            }
        }
    }

    /// The icon, the name, and what's said about the branch after it.
    private func label(line: String, pieces: [BranchModel.LinePiece]?, showsUpstream: Bool) -> some View {
        HStack(spacing: 0) {
            // As big as the branch's icon in the refs card, and in its line's
            // color, as there (decision 200). In a jj workspace it's the
            // working copy, `@` in jj log, which is gray.
            (jj == nil ? Icon.branch : Icon.workingCopy).image
                .font(.system(size: RefIcon.size))
                .foregroundStyle(Palette.icon(jj == nil ? model.currentBranchTint : .gray))
                .padding(.trailing, 5)
            name
                .layoutPriority(1)
            if let words = jj?.words, showsUpstream {
                Text(words)
                    .foregroundStyle(.secondary)
                    .truncationMode(.tail)
                    .padding(.leading, Self.nameGap)
            } else if jj == nil, worktree.branch != nil, showsUpstream || worktree.isLocked {
                upstream(line: showsUpstream ? line : "", pieces: showsUpstream ? pieces : nil)
                    .foregroundStyle(.secondary)
                    .padding(.leading, Self.nameGap)
            }
        }
    }

    /// The space between the branch's name and its upstream, about two spaces,
    /// so that the two read as a name and what's said about it.
    private static let nameGap: CGFloat = 7

    /// How far the branch is from its upstream, after its name, with the lock
    /// of a locked worktree before it. The first counts come first and stay
    /// whole, and each remote's branch follows the remote's mark, in ink for
    /// the upstream, which the branch tracks, and gray for the others (decision
    /// 201). Past that, the line gives way from its end.
    @ViewBuilder private func upstream(line: String, pieces: [BranchModel.LinePiece]?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if worktree.isLocked {
                // As big as the branch's icon.
                Icon.lock.image
                    .font(.system(size: RefIcon.size))
                    .padding(.trailing, 4)
            }
            if let pieces {
                ForEach(Array(pieces.enumerated()), id: \.offset) { index, piece in
                    switch piece {
                    case .words(let words):
                        Text(words)
                            .layoutPriority(index == 0 ? 1 : -Double(index))
                    case .remote(let remote, let name, let isTracked):
                        let host = branch.remoteOrder.mark(of: remote).host
                        (host?.icon ?? .remote).image
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.remoteMark(isTracked: isTracked))
                            .opacity(host == nil ? 0 : 1)
                            .accessibilityHidden(true)
                            .padding(.trailing, 3)
                        Text(name)
                            .truncationMode(.tail)
                            .layoutPriority(-Double(index))
                    }
                }
            } else if !line.isEmpty {
                Text(line)
                    .truncationMode(.tail)
            }
        }
    }

    /// Whether the popover for renaming shows here or at a row, which follows
    /// the model both ways.
    private func renameBinding(atRow: Bool) -> Binding<Bool> {
        Binding {
            branch.renameStart != nil && (branch.renamePlace != nil) == atRow
        } set: { isShown in
            if !isShown { branch.closeRename() }
        }
    }

    @ViewBuilder private var name: some View {
        if let jj {
            // In jj you're always on a change, so it goes where the branch
            // was, as the canvas's option A has it.
            if let change = jj.change {
                ChangeIDText(change: change)
                    .font(.system(size: 13, design: .monospaced))
                    .fixedSize()
                    .padding(.trailing, 6)
            }
            Text(jj.description.isEmpty ? RepositoryModel.noDescription : jj.description)
                .foregroundStyle(jj.description.isEmpty ? .secondary : .primary)
                .truncationMode(.tail)
        } else if worktree.branch == nil, let head = worktree.head {
            Text(head.hex.prefix(8))
                .font(.system(size: 13, design: .monospaced))
            Text("detached")
                .foregroundStyle(.secondary)
                .padding(.leading, Self.nameGap)
        } else {
            Text(worktree.title)
                .truncationMode(.middle)
                // A few letters at each end, so that the repository's
                // name truncates before this goes altogether.
                .frame(minWidth: Self.shortestNameWidth(worktree.title), alignment: .leading)
        }
    }

    /// What follows the name: how far the branch is from its upstream, and
    /// the upstream (decision 133), in lowercase, since it goes on from the
    /// name (decision 138).
    static func upstreamWords(branch: BranchModel, worktree: Worktree) -> String {
        if worktree.branch == nil { return "not on a branch" }
        if worktree.head == nil { return "no commits yet" }
        return branch.upstreamLine()
    }

    /// What follows the name in pieces, while it names a remote's branch, so
    /// that a remote's mark can go before each (decision 136).
    private static func pieces(branch: BranchModel, worktree: Worktree) -> [BranchModel.LinePiece]? {
        guard worktree.branch != nil, worktree.head != nil else { return nil }
        let pieces = branch.upstreamLinePieces()
        return pieces.contains { if case .remote = $0 { true } else { false } } ? pieces : nil
    }

    /// The worktree's folder, then the branch's upstream and when Roga last
    /// fetched.
    private func help(now: Date) -> String {
        [CheckoutPopover.folder(of: worktree), branch.summary(now: now)].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// How narrow the branch's name can get: all of a short one, and otherwise
    /// about two letters, an ellipsis and two letters.
    private static func shortestNameWidth(_ name: String) -> Double {
        let width = (name as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width.rounded(.up)
        return min(width, 40)
    }
}

/// What the refs card says about the checkout once someone opens its row
/// (decisions 120 and 176), in place of the lists: whose worktree this is, its
/// folder and what can be done there, its lock, its upstream, and how far the
/// branch is from the main branch on the remote, with Rebase and Merge while that
/// has commits the branch doesn't. Rename Branch… is at its foot, or New Branch
/// Here… for a detached `HEAD`. In a jj workspace it's about the working copy's
/// change, and has neither, since jj has no branch to be on (decision 143).
struct CheckoutPopover: View {
    let branch: BranchModel
    let worktree: Worktree
    let repositoryName: String
    /// The working copy's change, in a jj workspace.
    var jj: JJBranchLine?
    /// Goes back to the card's lists.
    let back: () -> Void
    let unlock: () -> Void
    let close: () -> Void
    @State private var copied: Copied?

    /// How wide the column of headings is, from the longest, `Upstream`.
    private static let headingWidth: CGFloat = 64

    private enum Copied { case name, path }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 0) {
                header
                CardDivider()
                section("Folder") {
                    Text(Self.folder(of: worktree))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    buttons {
                        Button("Show in Finder", icon: .folderOpen) {
                            reveal(worktree.path)
                            close()
                        }
                        Button(TerminalApp.chosen().openTitle, icon: .terminal) {
                            openInTerminal(worktree.path)
                            close()
                        }
                        Button(copied == .path ? "Copied" : "Copy Path", icon: copied == .path ? .check : .copy) {
                            copy(worktree.path, as: .path)
                        }
                    }
                }
                if worktree.isLocked {
                    CardDivider()
                    section("Locked") {
                        Text(worktree.lockReason ?? "No reason given")
                        detail(jj == nil ? "Unlock this worktree before deleting it." : "Unlock this workspace before deleting it.")
                        buttons {
                            Button("Unlock") {
                                close()
                                unlock()
                            }
                        }
                    }
                }
                if worktree.branch != nil, let upstream = branch.upstreamDetail(now: context.date) {
                    CardDivider()
                    section("Upstream") {
                        Text(upstream.value)
                        if let more = upstream.detail { detail(more) }
                    }
                }
                if worktree.branch != nil, let main = branch.mainDetail(now: context.date), let distance = branch.mainDistance {
                    CardDivider()
                    section("Main") {
                        Text(main.value)
                        Text(main.detail)
                            .font(.system(size: 12))
                            .foregroundStyle(main.conflicts ? AnyShapeStyle(Palette.action) : AnyShapeStyle(.secondary))
                            .fixedSize(horizontal: false, vertical: true)
                        if distance.behind > 0 {
                            buttons {
                                Button("Rebase onto \(distance.baseName)") {
                                    after(close, branch.rebaseOntoMain)
                                }
                                Button("Merge \(distance.baseName)") {
                                    after(close, branch.mergeMain)
                                }
                            }
                            .disabled(branch.isBusy)
                        }
                    }
                }
                if hasFooter {
                    CardDivider()
                    footer
                }
            }
            .font(.system(size: 13))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A branch can be renamed once it has commits, since that's when there's a
    /// status to say what becomes of its upstream. jj has no use for either
    /// button, since a jj workspace is never on a branch.
    private var hasFooter: Bool {
        jj == nil && (worktree.branch == nil || branch.status != nil)
    }

    private var footer: some View {
        Group {
            if worktree.branch == nil {
                Button("New Branch Here…") {
                    after(close) { branch.startNewBranch() }
                }
            } else {
                Button("Rename Branch…") {
                    after(close) { branch.startRename() }
                }
            }
        }
        .disabled(branch.isBusy)
        .buttonStyle(OutlinedButtonStyle(height: 28, isOutlined: false))
        .padding(6)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Button("Back", icon: .chevronLeft) { back() }
                .labelStyle(.iconOnly)
                .buttonStyle(.icon(size: 28))
                .tooltip("Back")
            VStack(alignment: .leading, spacing: 2) {
                if let jj {
                    // The working copy's change, as `jj log` names it, rather
                    // than git's detached `HEAD` on its parent.
                    Group {
                        if let change = jj.change { ChangeIDText(change: change) } else { Text("Working copy") }
                    }
                    .font(.system(size: 13, design: .monospaced))
                    Text(worktree.jjWorkspace.map { "Working copy of \($0)@ in \(repositoryName)" } ?? "A workspace of \(repositoryName)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if worktree.branch == nil, let head = worktree.head {
                    Text(head.hex.prefix(8))
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    Text("Detached HEAD")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Text(worktree.title)
                        .fontWeight(.semibold)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(worktree.isMain ? "The main worktree of \(repositoryName)" : "A worktree of \(repositoryName)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let copyable {
                let label = jj != nil ? "Copy Change ID" : worktree.branch == nil ? "Copy Commit ID" : "Copy Branch Name"
                Button {
                    copy(copyable, as: .name)
                } label: {
                    (copied == .name ? Icon.check : Icon.copy).image
                        .font(.system(size: 13))
                }
                .buttonStyle(.icon(size: 24))
                .tooltip(label)
                .accessibilityLabel(copied == .name ? "Copied" : label)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .padding(.vertical, 11)
    }

    /// The branch's name, or the commit a detached `HEAD` is on.
    private var copyable: String? {
        if let jj { return jj.change?.letters }
        if let name = worktree.branch { return Ref.shortName(name) }
        return worktree.head?.hex
    }

    private func section(_ heading: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(heading)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: Self.headingWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }

    private func detail(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A section's buttons, which go on to another line when they don't fit
    /// on one.
    private func buttons(@ViewBuilder content: () -> some View) -> some View {
        WrappingRow(spacing: 6) {
            content()
        }
        .buttonStyle(.outlined)
        .labelStyle(.titleAndIcon)
        .font(.system(size: 12))
        .padding(.top, 5)
    }

    private func copy(_ text: String, as what: Copied) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = what
        Task {
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            if copied == what { copied = nil }
        }
    }

    /// Closes the popover, then does what was asked once it has gone, since
    /// a dialog or another popover can't open while this one is closing.
    private func after(_ close: () -> Void, _ action: @escaping () -> Void) {
        close()
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            action()
        }
    }

    /// The worktree's folder, with the home folder as `~`.
    static func folder(of worktree: Worktree) -> String {
        (worktree.path as NSString).abbreviatingWithTildeInPath
    }
}

/// Fetch and New Branch, as icons at the right end of the branch's row, before
/// history's commands (decisions 45 and 95), as big as the icon buttons in a
/// panel's header (decision 126). They stay where they are while the branch's name
/// changes and the counts before them come and go (decision 124). The menu
/// bar's Branch menu has both as well.
struct BranchButtons: View {
    let branch: BranchModel
    let worktree: Worktree
    /// Shows one of the repository's worktrees in the window.
    let showWorktree: (String, ObjectID?) -> Void
    /// Opens jj's operation log, in a jj workspace.
    let showOperationLog: () -> Void
    /// Whether New Branch has a button. In the title row it's in the branch's
    /// popover instead, and what the button shows hangs from the branch
    /// (decision 189).
    var showsNewBranch = true

    var body: some View {
        HStack(spacing: 2) {
            FetchButton(branch: branch)
            // jj has no branch to make (decision 143). A bookmark is made
            // from a change's menu, or from `↑` to push it (decisions 146
            // and 158). The operation log takes New Branch's place
            // (decision 141).
            if branch.isJJWorkspace {
                OperationLogButton(action: showOperationLog)
            } else if showsNewBranch {
                NewBranchButton(branch: branch, worktree: worktree, showWorktree: showWorktree)
            }
        }
        .background {
            if branch.isJJWorkspace { BookmarkHereCard(branch: branch) }
        }
    }
}

/// Hangs the popover for a new bookmark from the row in history or the refs
/// panel whose menu asked for it, in a jj workspace, where there's no New
/// Branch button to show it, or from the branch row's buttons when the row
/// can't be found (decision 158).
private struct BookmarkHereCard: View {
    let branch: BranchModel

    var body: some View {
        Color.clear
            .cardPopover(isPresented: isShown(atRow: false), takesKeys: true) { popover }
            .background {
                AnchoredCard(isPresented: isShown(atRow: true), place: branch.newRefPlace, takesKeys: true) { popover }
            }
    }

    private func isShown(atRow: Bool) -> Binding<Bool> {
        Binding {
            branch.bookmarkHere != nil && (branch.newRefPlace != nil) == atRow
        } set: { isShown in
            if !isShown { branch.closeBookmarkHere() }
        }
    }

    @ViewBuilder private var popover: some View {
        if let start = branch.bookmarkHere {
            NewBookmarkPopover(
                change: start.change,
                action: "Create",
                commands: { [start.shownArguments(named: $0)] },
                create: branch.createBookmarkHere(named:),
                close: branch.closeBookmarkHere
            )
        }
    }
}

/// Fetches from the branch's remote. The house drops through it while any fetch
/// runs, the one Roga starts by itself included, so that nothing opens in the
/// title row for a fetch. Clicking it during one Roga started stops that and
/// fetches again, so that anything that goes wrong is reported.
private struct FetchButton: View {
    let branch: BranchModel

    var body: some View {
        // Often enough to keep "Last fetched 4 min ago" right in the tooltip.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Button(action: branch.fetch) {
                FetchDrop(isFetching: branch.isFetching)
            }
            .buttonStyle(.icon(size: BranchBar.buttonSize))
            .disabled(branch.fetchRemote == nil)
            .tooltip(branch.fetchHelp(now: context.date))
            .accessibilityLabel("Fetch")
            .accessibilityValue(branch.isFetching ? "Fetching" : "")
        }
    }
}

/// Opens jj's operation log, in New Branch's place in a jj workspace, since
/// it's where to see what jj did in every workspace, agents' commands
/// included, and to revert any of it (decision 141). View > Operation Log
/// opens the same.
struct OperationLogButton: View {
    let action: () -> Void

    /// What it opens and the command that lists the same, as Fetch's tooltip
    /// has its command.
    static let help = "Operation Log\nEverything jj has done in this repository\njj op log"

    var body: some View {
        Button(action: action) {
            Icon.operationLog.image
        }
        .buttonStyle(.icon(size: BranchBar.buttonSize))
        .tooltip(Self.help)
        .accessibilityLabel("Operation Log")
    }
}

/// Opens the popover for a new branch, which hangs from this button when it's
/// asked for here, from the menu bar, from the branch's popover for a detached
/// `HEAD`, or with Shift-Command-B. Asked for
/// from a row's menu, such as Create in history or New branch from stash… in the
/// refs card, the same popover hangs from that row instead (decision 83), and a
/// new worktree starts from a worktree's own menu (decisions 82 and 176). `NewRefPopovers` shows all of these, so that they follow the branch's
/// model.
private struct NewBranchButton: View {
    let branch: BranchModel
    let worktree: Worktree
    let showWorktree: (String, ObjectID?) -> Void

    var body: some View {
        let isOpenHere = NewRefPopovers.newBranchShowsHere(branch)
        Button {
            branch.startNewBranch()
        } label: {
            Icon.newBranch.image
        }
        .buttonStyle(IconButtonStyle(size: BranchBar.buttonSize, isOn: isOpenHere.wrappedValue))
        .opensOnPress(isOpenHere, open: branch.startNewBranch)
        .tooltip(help)
        .accessibilityLabel("New Branch")
        .modifier(NewRefPopovers(branch: branch, worktree: worktree, showWorktree: showWorktree))
    }

    /// Where the new branch starts, as in `New Branch from main`.
    private var help: String {
        NewWorktreePopover.start(of: worktree).map { "New Branch from \($0)" } ?? "New Branch"
    }
}

/// The popovers for a new branch and a new tag, which hang from the view this
/// is on, or from the row in history or the refs card whose menu asked
/// (decision 83). They're on New Branch's button, or on the branch in the
/// title row, which has no such button (decision 189).
struct NewRefPopovers: ViewModifier {
    let branch: BranchModel
    let worktree: Worktree
    let showWorktree: (String, ObjectID?) -> Void
    /// Whether the view opens and closes the new branch's card itself, as a
    /// button does.
    var opensOnPress = true

    /// Whether the new branch's popover shows at the view rather than a row.
    static func newBranchShowsHere(_ branch: BranchModel) -> Binding<Bool> {
        Binding {
            branch.isCreatingBranch && branch.newRefPlace == nil
        } set: { isShown in
            if !isShown { branch.isCreatingBranch = false }
        }
    }

    func body(content: Content) -> some View {
        let isAtRow = branch.newRefPlace != nil
        content
        // A card, as the branch's and the agent's popovers are (decision 139).
        .cardPopover(isPresented: Self.newBranchShowsHere(branch), takesKeys: true, opensOnPress: opensOnPress) {
            NewBranchPopover(branch: branch, start: start, showWorktree: showWorktree, close: closeNewBranch)
        }
        // On views of their own, because a view is only sure of showing one popover.
        .background {
            Color.clear.popover(isPresented: Binding {
                branch.newTagStart != nil && !isAtRow
            } set: { isShown in
                if !isShown { branch.newTagStart = nil }
            }, arrowEdge: .bottom) {
                if let start = branch.newTagStart {
                    NewTagPopover(branch: branch, start: start, close: closeNewTag)
                }
            }
        }
        .background {
            AnchoredCard(isPresented: Binding {
                branch.isCreatingBranch && isAtRow
            } set: { isShown in
                if !isShown {
                    branch.isCreatingBranch = false
                    branch.newRefPlace = nil
                }
            }, place: branch.newRefPlace, takesKeys: true) {
                NewBranchPopover(branch: branch, start: start, showWorktree: showWorktree, close: closeNewBranch)
            }
        }
        .background {
            AnchoredPopover(isPresented: Binding {
                branch.newTagStart != nil && isAtRow
            } set: { isShown in
                if !isShown {
                    branch.newTagStart = nil
                    branch.newRefPlace = nil
                }
            }, place: branch.newRefPlace) {
                if let start = branch.newTagStart {
                    NewTagPopover(branch: branch, start: start, close: closeNewTag)
                }
            }
        }
    }

    /// What a new branch starts from, as in `main`.
    private var start: String? {
        NewWorktreePopover.start(of: worktree)
    }

    /// Cancel in the popover for a new branch, wherever it hangs.
    private func closeNewBranch() {
        branch.isCreatingBranch = false
        branch.newRefPlace = nil
    }

    /// Cancel in the popover for a new tag.
    private func closeNewTag() {
        branch.newTagStart = nil
        branch.newRefPlace = nil
    }
}

/// What clicking a count opens when a click can't run straight away, and the
/// commands in the menu bar's Branch menu. The branch's own menu had them too,
/// until its popover replaced it (decision 120).
struct BranchMenuItems: View {
    let branch: BranchModel
    let switchBranch: (() -> Void)?
    /// Whether this is the menu bar's Branch menu, which has New Worktree… after
    /// New Branch…, since the branch's own menu leaves worktrees to the sidebar
    /// (decision 82). Its rows are in title case, as macOS's own are, where the
    /// menus in the window are in sentence case.
    var isInMenuBar = false
    /// What New Worktree… does, or nil while it can't start.
    var newWorktree: (() -> Void)?

    var body: some View {
        if branch.isJJWorkspace {
            // A jj workspace has no branch to pull, and `↓` rebases the
            // working copy onto the trunk there instead, or starts a new
            // change on it when it already has the working copy (decision 148).
            let pull = branch.jjPull()
            item(JJPullChoice.menuTitle(pull, inMenuBar: isInMenuBar), icon: .pull, action: branch.pull)
                .keyboardShortcut(RepositoryCommands.pullShortcut)
                .disabled(pull == nil || branch.isBusy)
            item("Fetch", icon: .fetch, action: branch.fetch)
                .keyboardShortcut(RepositoryCommands.fetchShortcut)
                .disabled(branch.fetchRemote == nil || branch.isBusy)
            Divider()
        } else if let status = branch.status {
            Text(branch.summary())
            Divider()
            // With nothing in the git config to say how, a pull asks first.
            let asks = status.pull == nil && status.hasDiverged
            item(asks ? "Pull…" : "Pull", icon: .pull, action: branch.pull)
                .keyboardShortcut(RepositoryCommands.pullShortcut)
                .disabled((status.pull == nil && !asks) || branch.isBusy)
            // Once the branch has diverged, Force Push has a row of its own, since
            // it's one of the ways on. After a rewrite it's the only push there
            // is, so it takes Push's place and its shortcut (decision 207).
            if status.needsForcePush {
                forcePush
                    .keyboardShortcut(RepositoryCommands.pushShortcut)
            } else if status.canChooseForcePush {
                push
                forcePush
            } else {
                push
                    .modifierKeyAlternate(.option) { forcePush }
            }
            item("Fetch", icon: .fetch, action: branch.fetch)
                .keyboardShortcut(RepositoryCommands.fetchShortcut)
                .disabled(status.remote == nil || branch.isBusy)
            Divider()
        }
        // A jj workspace is never on a branch, and Roga makes no branch
        // there through git (decision 143).
        if !branch.isJJWorkspace {
            item(isInMenuBar ? "New Branch…" : "New branch…", icon: .newBranch) { branch.startNewBranch() }
                .keyboardShortcut(RepositoryCommands.newBranchShortcut)
                .disabled(branch.isBusy)
        }
        if isInMenuBar {
            // In a repository jj shares, it makes a jj workspace (decision 146).
            let makesWorkspace = branch.session.location.isJJ
            item(makesWorkspace ? "New Workspace…" : "New Worktree…", icon: makesWorkspace ? .workspace : .worktree) { newWorktree?() }
                .keyboardShortcut(RepositoryCommands.newWorktreeShortcut)
                .disabled(newWorktree == nil)
        }
        if !branch.isJJWorkspace {
            item(isInMenuBar ? "Switch Branch…" : "Switch branch…", icon: nil) { switchBranch?() }
                .disabled(switchBranch == nil)
            // The menu bar's only, since the menus in the window that open from a
            // count are about pulling and pushing (decision 120).
            if isInMenuBar {
                item("Rename Branch…", icon: nil) { branch.startRename() }
                    .disabled(branch.status == nil || branch.isBusy)
            }
        }
    }

    private var push: some View {
        item("Push", icon: .push, action: branch.push)
            .keyboardShortcut(RepositoryCommands.pushShortcut)
            .disabled(branch.pushToRun == nil || branch.isBusy)
    }

    /// It always asks before it runs.
    private var forcePush: some View {
        item(isInMenuBar ? "Force Push with Lease…" : "Force push with lease…", icon: .push, action: branch.askToForcePush)
            .disabled(!branch.canForcePush || branch.isBusy)
    }

    /// A menu item with its icon, which menus leave out unless told otherwise.
    private func item(_ title: String, icon: Icon?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { Text(title) } icon: { icon?.image ?? Self.noIcon }
                .labelStyle(.titleAndIcon)
        }
    }

    /// Nothing to see, for a menu item that lines up with the ones that have an icon.
    private static let noIcon = Image(nsImage: NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in true })
}

/// What the branch's row shows of what git is doing or just did, in two places
/// (decisions 124 and 127), which `content` puts where they go in the row.
/// After the branch, `BranchWords` has what the worktree is stuck partway
/// through, if anything, then Roga's words, as in `Committing…` or `Committed
/// 9f2c1ab` with Undo. At the row's other end, before Fetch, `BranchCounts` has
/// `↓3` and `↑1`, or the house of a push or a pull with its words in their
/// place. `content` also hears whether Roga is saying anything after the
/// branch, where the agent's line gives way to it.
///
/// A push or a pull comes in as one piece, the house with its words, the way
/// the commits go: a push from the left and a pull from the right. When git is
/// done the words change to what happened while the house keeps going, in the
/// same room, as from `Pushing…` to `Pushed`. When those words have had their
/// moment, the piece goes on out the way it was going, a push to the right and
/// a pull to the left, and the counts come back (decision 127). Undoing a
/// pull, aborting and continuing a rebase waddle before the words after the
/// branch instead, where they were asked for. A commit or a discard has no
/// house, so its words open and the counts stay, so that `↑` can push what was
/// just committed while `Committed 9f2c1ab` and its Undo are still showing
/// (decision 76). With the house off in Settings, a push or a pull does the
/// same (decision 112). A fetch shows nothing here, because the house drops
/// through the Fetch button instead (decisions 45 and 55).
struct BranchActivity<Content: View>: View {
    let branch: BranchModel
    let switchBranch: (() -> Void)?
    @ViewBuilder let content: (BranchWords, BranchCounts, _ speaksAfterTheBranch: Bool) -> Content
    @State private var shown = BranchActivityShown()
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @AppStorage(UserDefaults.animatesHouseKey) private var animatesHouse = true

    private var activity: GitActivity {
        if let action = branch.action, action != .fetching { .running(action, house: house(action)) }
        else if let finished = branch.finished { .finished(finished, house: branch.finishedAction.flatMap(house)) }
        else { .idle }
    }

    /// The house for an action, unless it's off in Settings, now or when the
    /// action started (decision 112).
    private func house(_ action: BranchModel.Action) -> HouseAnimation? {
        animatesHouse && branch.playsHouse ? action.houseAnimation : nil
    }

    /// Whether Roga says what git is doing or just did after the branch, as in
    /// `Committed 9f2c1ab` with Undo, which the agent's line gives way to. A
    /// fetch says nothing, and a push or a pull says it beside Fetch, with its
    /// house.
    private var speaksAfterTheBranch: Bool {
        switch activity {
        case .idle: false
        case .running(_, let house), .finished(_, let house): house?.comesInFrom == nil
        }
    }

    var body: some View {
        content(
            BranchWords(branch: branch, shown: shown),
            BranchCounts(branch: branch, shown: shown, switchBranch: switchBranch),
            speaksAfterTheBranch
        )
        .task(id: activity) { await show(activity) }
    }

    private func show(_ activity: GitActivity) async {
        switch activity {
        case .idle:
            move(ActivityMotion.words) {
                shown.house = nil
                shown.showsWords = false
            }
            sendOff()
        case .finished(let words, let house):
            if let house, house.comesInFrom != nil {
                // The house keeps going beside what it did, so that it's still
                // there to see after a quick push, and the counts wait for it
                // to go.
                bring(house, saying: words)
                return
            }
            // Words that something else announced take the house of a push
            // or a pull away, as a discard does just after a push.
            sendOff()
            move(ActivityMotion.words) {
                shown.house = house
                shown.words = words
                shown.showsWords = true
            }
        case .running(let action, let house):
            if let house, house.comesInFrom != nil {
                bring(house, saying: action.title)
                return
            }
            sendOff()
            guard let house else {
                // Outside the animation, because turning what just happened into
                // these moves what's to the right past where it ends up.
                shown.words = action.title
                // The counts stay, as they do while a fetch runs, and clicking
                // one does nothing until git is done.
                move(ActivityMotion.words) {
                    shown.house = nil
                    shown.showsWords = true
                }
                return
            }
            move(ActivityMotion.zoom) {
                shown.house = house
                shown.showsWords = false
            }
            if !reducesMotion {
                guard (try? await Task.sleep(for: ActivityMotion.zoomTime)) != nil else { return }
            }
            shown.words = action.title
            move(ActivityMotion.words) { shown.showsWords = true }
        }
    }

    /// Brings in the house of a push or a pull with its words, the way the
    /// commits go, while the counts go, or changes the words of the one that's
    /// already in, which keeps the room it came in with.
    private func bring(_ house: HouseAnimation, saying words: String) {
        move(ActivityMotion.words) {
            shown.house = nil
            shown.showsWords = false
        }
        if let piece = shown.piece, piece.house == house, !piece.isLeaving {
            move(ActivityMotion.words) { shown.piece?.words = words }
        } else {
            move(ActivityMotion.countsGo) { shown.piece = HouseAndWords(house: house, words: words) }
        }
    }

    /// Sends the house of a push or a pull and its words on out the way they
    /// were going, if they're showing, and brings the counts back once
    /// they've gone.
    private func sendOff() {
        guard let piece = shown.piece, !piece.isLeaving else { return }
        guard !reducesMotion else {
            shown.piece = nil
            return
        }
        withAnimation(ActivityMotion.leave) {
            shown.piece?.isLeaving = true
        } completion: {
            // Unless another push or pull has come in meanwhile.
            guard shown.piece?.id == piece.id else { return }
            withAnimation(ActivityMotion.words) { shown.piece = nil }
        }
    }

    /// Someone who asked for less motion gets each step straight away.
    private func move(_ animation: Animation, _ change: () -> Void) {
        withAnimation(reducesMotion ? nil : animation, change)
    }
}

/// What the branch's row shows of git's activity, which follows it a step at
/// a time.
struct BranchActivityShown: Equatable {
    /// The house of an undo, an abort or a rebase going on, which waddles
    /// before the words after the branch.
    var house: HouseAnimation?
    /// These stay after they stop showing, so that they can close up.
    var words = ""
    var showsWords = false
    /// The house of a push or a pull with its words, in the counts' place
    /// beside Fetch.
    var piece: HouseAndWords?
}

/// The house of a push or a pull with its words, which come in and go out
/// together beside Fetch, the way the commits go (decision 127).
struct HouseAndWords: Equatable {
    /// Which one this is, so that the next push or pull comes in afresh rather
    /// than taking over one on its way out.
    let id = UUID()
    let house: HouseAnimation
    var words: String
    /// The words it came in with, which it keeps room for, so that it stays
    /// as wide when they change to what happened, as from `Pushing…` to
    /// `Pushed`.
    let roomFor: String
    /// Whether it's on its way out, the way it was going as it came in.
    var isLeaving = false

    init(house: HouseAnimation, words: String) {
        self.house = house
        self.words = words
        roomFor = words
    }

    /// Where it is across its room, from -1, wholly out to the left, through
    /// 0, in place, to 1, wholly out to the right: out on the side it comes in
    /// from until it has arrived, and on the other side once it leaves.
    func place(hasArrived: Bool) -> Double {
        let start: Double = house.comesInFrom == .trailing ? 1 : -1
        if isLeaving { return -start }
        return hasArrived ? 0 : start
    }
}

extension HouseAnimation {
    /// The side that the house of a push or a pull comes in from with its
    /// words, in the counts' place beside Fetch, which is the way the commits
    /// go, as the house's lean is (decision 127). A push comes in from the
    /// left and goes on out to the right, and a pull comes in from the right
    /// and goes out to the left. It's nil for an undo, an abort or a rebase
    /// going on, whose house waddles before the words after the branch, where
    /// Undo and what the worktree is stuck partway through ask for them
    /// (decision 124).
    var comesInFrom: HorizontalEdge? {
        switch self {
        case .push: .leading
        case .heave, .tugOfWar: .trailing
        case .waddle, .run: nil
        }
    }
}

/// What git is doing, or what it just did. The note about what it did can
/// start before the action ends, and the action comes first.
private enum GitActivity: Equatable {
    case idle
    /// The action, and its house, if it has one.
    case running(BranchModel.Action, house: HouseAnimation?)
    /// The words, and the house of the action they're about, if it had one.
    case finished(String, house: HouseAnimation?)
}

/// How the branch's row moves from one step to the next.
private enum ActivityMotion {
    static let zoom = Animation.spring(duration: 0.24, bounce: 0.25)
    /// How long the house gets to zoom in before the words start.
    static let zoomTime = Duration.milliseconds(160)
    static let words = Animation.snappy(duration: 0.3)
    /// How quickly the counts fade as the house of a push or a pull comes in.
    static let countsGo = Animation.easeOut(duration: 0.15)
    /// How the house of a push or a pull and its words come in, once the
    /// counts have mostly faded, slowing as they arrive.
    static let arrive = Animation.smooth(duration: 0.4).delay(0.08)
    /// How they go on out, gathering speed as they go.
    static let leave = Animation.easeIn(duration: 0.3)
}

/// The part of git's activity that follows the branch: what the worktree is
/// stuck partway through, then the waddle of an undo, an abort or a rebase
/// going on in its place, then Roga's words and Undo. Each comes after a short
/// line (decision 138). The words fade in where they'll stay, which is where
/// the agent's line starts, since they take its place. A push's or a pull's
/// words are beside Fetch, with its house (decision 127).
struct BranchWords: View {
    let branch: BranchModel
    let shown: BranchActivityShown
    /// Whether a short line comes before the first of them, as after the
    /// branch in its row. On the strip over the pane they're on
    /// their own (decision 189).
    var startsWithLine = true

    /// The room after the line before Roga's words, so that they start where
    /// the agent's name does, inside the gray its line has under the pointer.
    private static let roomAfterLine: CGFloat = 3

    var body: some View {
        let says = shown.house != nil || shown.showsWords
        let linesWords = startsWithLine || isStuck && shown.house == nil
        HStack(spacing: 0) {
            // A worktree that's stuck comes before anything else it could do,
            // and the house that aborts or goes on with it works in its place.
            if branch.isJJWorkspace {
                // jj won't run in a stale workspace, so nothing else can
                // start until it's updated (decision 163).
                if branch.jjIsStale(), shown.house == nil {
                    HStack(spacing: 0) {
                        if startsWithLine { BranchBarDivider() }
                        JJStaleControl(branch: branch)
                    }
                    .transition(roomOpening(keepsTrailingEnd: false))
                // jj records a conflict in the change and goes on, so nothing
                // is stuck partway, and git's conflicts are the parent's
                // (decision 145).
                } else if let conflict = branch.jjConflict(), shown.house == nil {
                    HStack(spacing: 0) {
                        if startsWithLine { BranchBarDivider() }
                        JJConflictControl(branch: branch, line: conflict)
                    }
                    .transition(roomOpening(keepsTrailingEnd: false))
                }
            } else if let unfinished = branch.unfinished, shown.house == nil {
                HStack(spacing: 0) {
                    if startsWithLine { BranchBarDivider() }
                    UnfinishedWorkControl(branch: branch, unfinished: unfinished)
                }
                .transition(roomOpening(keepsTrailingEnd: false))
            }
            // The line before them, and room after it, while there's anything
            // to say. It opens and closes with the words.
            BranchBarDivider()
                .frame(width: says && linesWords ? BranchBarDivider.width + Self.roomAfterLine : 0, alignment: .leading)
                .opacity(says && linesWords ? 1 : 0)
                .clipped()
            // It takes no room without a house, and its room opens and closes
            // along with the zoom, so that the words never run into the house.
            ZStack {
                if let house = shown.house {
                    HouseAnimationView(animation: house, height: 21)
                        .id(house)
                        .padding(.leading, 4)
                        // From its leading edge, which is where the room for it
                        // opens and closes, so that the words can't run into it.
                        .transition(.scale(scale: 0.2, anchor: .leading).combined(with: .opacity))
                }
            }
            Text(shown.words)
                .foregroundStyle(.secondary)
                .contentTransition(.interpolate)
                .padding(.leading, 5)
                .padding(.trailing, 4)
                .modifier(WordsReveal(isShown: shown.showsWords))
                .accessibilityHidden(!shown.showsWords)
            if shown.showsWords, let undo = branch.undoFinished {
                Button("Undo", action: undo.perform)
                    .buttonStyle(.plain)
                    .fontWeight(.medium)
                    .foregroundStyle(Palette.action)
                    .padding(.trailing, 4)
                    .tooltip(undo.help)
            }
        }
        .font(.system(size: 13))
        .lineLimit(1)
    }

    /// Whether the worktree is stuck partway through something, or its jj
    /// workspace is stale or has a conflict, which comes before the words.
    private var isStuck: Bool { Self.isStuck(branch) }

    static func isStuck(_ branch: BranchModel) -> Bool {
        branch.isJJWorkspace ? branch.jjIsStale() || branch.jjConflict() != nil : branch.unfinished != nil
    }
}

/// `↓3` and `↑1`, before Fetch, or the house of a push or a pull with its
/// words in their place while git runs and just after (decisions 124 and
/// 127). Undo is at the other end of the row, so a slip can't push the commit
/// that was meant to be taken back.
struct BranchCounts: View {
    let branch: BranchModel
    let shown: BranchActivityShown
    let switchBranch: (() -> Void)?
    /// Whether pulling or pushing is what comes next, as it is in the title row
    /// once there's nothing to commit. The count that runs is then a filled
    /// button that says so in words, as Commit is (decision 189).
    var isNext = false

    var body: some View {
        HStack(spacing: 0) {
            if let piece = shown.piece {
                HouseAndWordsView(piece: piece)
                    .id(piece.id)
                    // It comes and goes by moving across its own room, which
                    // shows nothing at either end.
                    .transition(.identity)
            } else if branch.isJJWorkspace {
                let pull = branch.jjPull()
                let pushes = branch.jjPushes()
                let offersNewBookmark = branch.jjNewBookmark() != nil
                if pull != nil || !pushes.isEmpty || offersNewBookmark {
                    HStack(spacing: 2) {
                        if let pull {
                            jjPullCount(pull)
                        }
                        if !pushes.isEmpty || offersNewBookmark {
                            jjPush(pushes, offersNewBookmark: offersNewBookmark)
                        }
                    }
                    .transition(roomOpening(keepsTrailingEnd: true))
                }
            } else if branch.unfinished == nil, let status = branch.status {
                // A worktree that's stuck says so after the branch instead, and
                // during a rebase it isn't on a branch to have counts.
                HStack(spacing: 2) {
                    if status.behind > 0 {
                        pullCount(status)
                    }
                    if status.ahead > 0 {
                        pushCount(status)
                    } else if status.upstream == nil, status.push != nil {
                        firstPush
                    }
                }
                .transition(roomOpening(keepsTrailingEnd: true))
            }
        }
        .font(.system(size: 13))
        .lineLimit(1)
    }

    private func pullCount(_ status: BranchStatus) -> some View {
        Group {
            if status.pullBringsBackOldCommits {
                // Force Push is what comes next, so this only offers the choice.
                optionsMenu { BranchCount(icon: .pull, text: status.behind.formatted(), isOrange: false) }
            } else {
                Button(action: branch.pull) {
                    BranchCount(icon: .pull, text: isNext ? "Pull \(status.behind.formatted())" : status.behind.formatted(), isOrange: true, isFilled: isNext)
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize()
        .tooltip(branch.pullHelp)
        .accessibilityLabel("Pull \(status.behind.formatted())")
        .onHover { branch.preview($0 ? .pull : nil) }
    }

    /// `↓` in a jj workspace, while the trunk has changes the working copy
    /// doesn't. A click rebases the working copy onto the trunk, or starts a
    /// new change on it when it already has the working copy (decision 148).
    private func jjPullCount(_ pull: JJPullChoice) -> some View {
        Button(action: branch.pull) {
            BranchCount(icon: .pull, text: pull.count.formatted(), isOrange: true)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(branch.isBusy)
        .tooltip(pull.help)
        .accessibilityLabel("Rebase onto \(pull.name)")
        .accessibilityValue(pull.count == 1 ? "1 change" : "\(pull.count.formatted()) changes")
        .onHover { branch.preview($0 ? .pull : nil) }
    }

    @ViewBuilder private func pushCount(_ status: BranchStatus) -> some View {
        let forces = status.needsForcePush
        let canPush = branch.pushToRun != nil || forces
        // While there's something to pull too, that's what comes first, unless
        // it's only what a rewrite left behind (decision 207).
        let isNext = isNext && canPush && (status.behind == 0 || status.pullBringsBackOldCommits)
        let words = "\(forces ? "Force push" : "Push") \(status.ahead.formatted())"
        let label = BranchCount(icon: .push, text: isNext ? words : status.ahead.formatted(), isOrange: canPush, isFilled: isNext)
        Group {
            if canPush {
                Button {
                    if forces { branch.askToForcePush() } else { branch.push() }
                } label: {
                    label
                }
                .buttonStyle(.plain)
            } else {
                // git would reject the push, so this says what can be done.
                optionsMenu { label }
            }
        }
        .fixedSize()
        .tooltip(branch.pushHelp)
        .accessibilityLabel(words)
        .onHover { branch.preview($0 ? .push : nil) }
    }

    /// What a gray count opens, with everything that can be done instead.
    private func optionsMenu(@ViewBuilder label: () -> BranchCount) -> some View {
        Menu {
            BranchMenuItems(branch: branch, switchBranch: switchBranch)
        } label: {
            label()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    /// `↑` and the bookmark's name in a jj workspace (decision 142). It's
    /// orange while the remote doesn't have the bookmark where it is here,
    /// and with more than one way to push, a click opens them.
    /// A push that moves the bookmark first is only ever a menu's item, whose
    /// title says where to: a bookmark like `main` would otherwise go to the
    /// remote on an unreviewed change with one click (decision 142).
    /// The menu also has New bookmark and push…, for the working copy's
    /// parent. With no bookmark behind the working copy, `↑` says Push and
    /// opens that popover straight away (decision 146).
    @ViewBuilder private func jjPush(_ pushes: [JJPushChoice], offersNewBookmark: Bool) -> some View {
        let label = BranchCount(icon: .push, text: pushes.first?.push.bookmark ?? "Push", isOrange: pushes.contains { $0.push.move == nil })
        let help = pushes.isEmpty ? "New bookmark and push" : pushes.count == 1 && pushes[0].push.move == nil && !offersNewBookmark ? pushes[0].help : "Push \(pushes[0].push.bookmark)"
        Group {
            if pushes.isEmpty {
                Button(action: branch.startNewBookmark) { label }
                    .buttonStyle(.plain)
            } else if pushes.count == 1, pushes[0].push.move == nil, !offersNewBookmark {
                Button { branch.push(pushes[0].push) } label: { label }
                    .buttonStyle(.plain)
            } else {
                Menu {
                    ForEach(pushes) { choice in
                        Button(choice.title) { branch.push(choice.push) }
                            .help(choice.help)
                    }
                    if offersNewBookmark {
                        Divider()
                        Button("New bookmark and push…", action: branch.startNewBookmark)
                    }
                } label: {
                    label
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
            }
        }
        .fixedSize()
        .disabled(branch.isBusy)
        .tooltip(help)
        .accessibilityLabel(pushes.isEmpty ? "New bookmark and push" : "Push \(pushes[0].push.bookmark)")
        .cardPopover(isPresented: Binding {
            branch.newBookmark != nil
        } set: { isShown in
            if !isShown { branch.newBookmark = nil }
        }, takesKeys: true) {
            if let offer = branch.newBookmark {
                NewBookmarkPopover(
                    change: offer.change,
                    action: "Create and Push",
                    commands: { offer.push(named: $0).shownArguments },
                    create: branch.pushNewBookmark(named:)
                ) { branch.newBookmark = nil }
            }
        }
    }

    /// For a branch that's never been pushed, which stays gray, because agent
    /// branches live like that and the orange would never go away.
    private var firstPush: some View {
        Button(action: branch.push) {
            BranchCount(icon: .push, text: "Push", isOrange: false)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .tooltip(branch.pushHelp)
        .accessibilityLabel("Push for the First Time")
    }
}

/// The house of a push or a pull with its words, in the counts' place beside
/// Fetch (decision 127). It comes in from the side the commits come from as it
/// appears, and goes on out the other side once it's told to leave, all inside
/// its own room, which is as wide as the words it came in with and stays that
/// wide while they change to what happened. Someone who asked for less motion
/// sees it in place straight away.
private struct HouseAndWordsView: View {
    let piece: HouseAndWords
    @State private var hasArrived = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        SlidingPart(place: piece.place(hasArrived: hasArrived || reducesMotion)) {
            HStack(spacing: 0) {
                HouseAnimationView(animation: piece.house, height: 21)
                    .padding(.leading, 4)
                ZStack(alignment: .leading) {
                    Text(piece.roomFor)
                        .hidden()
                    Text(piece.words)
                        .foregroundStyle(.secondary)
                        .contentTransition(.interpolate)
                }
                .padding(.leading, 5)
                .padding(.trailing, 4)
            }
        }
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(piece.words)
        .onAppear {
            guard !reducesMotion else { return }
            withAnimation(ActivityMotion.arrive) { hasArrived = true }
        }
    }
}

/// How the counts, or what the worktree is stuck partway through, come back:
/// their room opens a frame at a time, as the house's room closes, or for a
/// moment the row would need room for both. It keeps the end that stays put
/// against its edge, the trailing end beside Fetch and the leading end after
/// the branch.
private func roomOpening(keepsTrailingEnd: Bool) -> AnyTransition {
    .asymmetric(
        insertion: .modifier(
            active: RoomOpening(amount: 0, keepsTrailingEnd: keepsTrailingEnd),
            identity: RoomOpening(amount: 1, keepsTrailingEnd: keepsTrailingEnd)
        )
        .combined(with: .opacity),
        removal: .opacity
    )
}

/// Says what the worktree is stuck partway through, after the branch, and opens
/// a menu of what can be done about it (decision 28). It's red with a
/// triangle only while there are conflicts. With none left, nothing is wrong, but
/// it still isn't finished, so it stays in gray.
private struct UnfinishedWorkControl: View {
    let branch: BranchModel
    let unfinished: UnfinishedWork
    @State private var isHovering = false

    var body: some View {
        Menu {
            if unfinished.hasConflicts {
                Button("Resolve conflicts", action: branch.showConflicts)
            }
            if let work = unfinished.work {
                if unfinished.hasConflicts { Divider() }
                Button(work.abortTitle, action: branch.askToAbort)
                    .disabled(branch.isBusy)
            }
        } label: {
            HStack(spacing: 4) {
                if unfinished.hasConflicts {
                    Icon.warning.image
                        .font(.system(size: 15))
                }
                Text(unfinished.title)
                    .monospacedDigit()
                    .fontWeight(unfinished.hasConflicts ? .semibold : .regular)
            }
            .accessibilityElement(children: .ignore)
            .foregroundStyle(unfinished.hasConflicts ? AnyShapeStyle(Palette.red) : AnyShapeStyle(.secondary))
            .padding(.horizontal, BranchBar.partPadding)
            .frame(minHeight: BranchBar.buttonSize)
            .background { PartFill(isHovering: isHovering) }
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .tooltip(unfinished.help)
        .accessibilityLabel(unfinished.title)
    }
}

/// Opens room for the words and fades them in, or does the reverse.
private struct WordsReveal: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        PartWidth(amount: isShown ? 1 : 0, keepsTrailingEnd: false) {
            content
                .opacity(isShown ? 1 : 0)
        }
        .clipped()
    }
}

/// Opens room for the counts, or for what the worktree is stuck partway
/// through, as they come back.
private struct RoomOpening: ViewModifier {
    let amount: Double
    let keepsTrailingEnd: Bool

    func body(content: Content) -> some View {
        PartWidth(amount: amount, keepsTrailingEnd: keepsTrailingEnd) { content }
            .clipped()
    }
}

/// Keeps its content no wider than `width`, while letting it be as narrow as
/// it is. A frame's `maxWidth` would stretch it to that width whenever there's
/// room, and take the room from the agent's words.
struct WidthCap: ViewModifier {
    let width: CGFloat

    func body(content: Content) -> some View {
        CappedWidth(width: width) { content }
    }

    private struct CappedWidth: Layout {
        let width: CGFloat

        private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
            ProposedViewSize(width: min(proposal.width ?? width, width), height: proposal.height)
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            subviews.first?.sizeThatFits(capped(proposal)) ?? .zero
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// Buttons in a row, which go on to the next line when they run out of room,
/// as a line of words does.
private struct WrappingRow: Layout {
    var spacing: CGFloat

    private func lines(_ subviews: Subviews, width: CGFloat) -> [[(index: Int, size: CGSize)]] {
        var lines: [[(index: Int, size: CGSize)]] = [[]]
        var used: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let needed = lines[lines.count - 1].isEmpty ? size.width : used + spacing + size.width
            if needed > width, !lines[lines.count - 1].isEmpty {
                lines.append([(index, size)])
                used = size.width
            } else {
                lines[lines.count - 1].append((index, size))
                used = needed
            }
        }
        return lines
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(subviews, width: proposal.width ?? .infinity)
        let widths = lines.map { line in line.map(\.size.width).reduce(0, +) + spacing * CGFloat(max(line.count - 1, 0)) }
        let heights = lines.map { line in line.map(\.size.height).max() ?? 0 }
        return CGSize(width: widths.max() ?? 0, height: heights.reduce(0, +) + spacing * CGFloat(max(lines.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(subviews, width: bounds.width) {
            var x = bounds.minX
            let height = line.map(\.size.height).max() ?? 0
            for (index, size) in line {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += height + spacing
        }
    }
}

/// Takes up a part of its content's width, keeping one end of the content against
/// its edge. The part is animated by laying out again on every frame, so what's
/// beside this moves exactly with that end, rather than animating on its own and
/// drifting ahead of it.
private struct PartWidth: Layout {
    var amount: Double
    let keepsTrailingEnd: Bool

    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        // In whole points, or the title row's width passes through fractions of
        // a pixel on the way, and the text at its other end wobbles.
        return CGSize(width: (size.width * amount).rounded(.up), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: CGPoint(x: keepsTrailingEnd ? bounds.maxX : bounds.minX, y: bounds.midY),
            anchor: keepsTrailingEnd ? .trailing : .leading,
            proposal: .unspecified
        )
    }
}

/// Takes up its content's whole width and sits the content across it, `place`
/// widths from where it rests: -1 is wholly out to the left and 1 wholly out
/// to the right. The place is animated by laying out again on every frame, as
/// `PartWidth`'s part is.
private struct SlidingPart: Layout {
    var place: Double

    var animatableData: Double {
        get { place }
        set { place = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        // In whole points, as `PartWidth` is, so that what's beside it
        // doesn't wobble.
        return CGSize(width: size.width.rounded(.up), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: CGPoint(x: bounds.minX + bounds.width * place, y: bounds.midY),
            anchor: .leading,
            proposal: .unspecified
        )
    }
}

/// An icon and a number. Orange means a click runs right now, and filled with
/// it, that it's what comes next.
private struct BranchCount: View {
    let icon: Icon
    let text: String
    let isOrange: Bool
    var isFilled = false
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 3) {
            icon.image
                .font(.system(size: isFilled ? 13 : 15))
            Text(text)
                .font(.system(size: isFilled ? 12 : 13))
                .monospacedDigit()
                .fontWeight(isFilled ? .medium : isOrange ? .semibold : .regular)
                .contentTransition(.numericText())
                .animation(.snappy, value: text)
        }
        .accessibilityElement(children: .ignore)
        .foregroundStyle(isFilled ? AnyShapeStyle(.white) : isOrange ? AnyShapeStyle(Palette.action) : AnyShapeStyle(.secondary))
        .padding(.horizontal, isFilled ? 8 : 6)
        // As tall as Commit, in the room the counts have.
        .frame(minHeight: isFilled ? 26 : BranchBar.buttonSize)
        .background {
            if isFilled {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Palette.actionFill)
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovering && isEnabled ? Palette.buttonHover : .clear)
            }
        }
        .frame(minWidth: BranchBar.buttonSize, minHeight: BranchBar.buttonSize)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}

/// Starts a new branch from the worktree's branch, here or in a new worktree, and
/// shows the exact command as it's typed.
private struct NewBranchPopover: View {
    let branch: BranchModel
    /// What the branch starts from when no commit or stash was chosen: the
    /// worktree's branch, or its short hash with `HEAD` detached.
    let start: String?
    let showWorktree: (String, ObjectID?) -> Void
    let close: () -> Void
    @State private var name = ""
    @State private var inNewWorktree = false
    @State private var refusal: String?
    @State private var isCreating = false

    private var newBranch: NewBranch {
        NewBranch(name: name.trimmingCharacters(in: .whitespaces), inNewWorktree: inNewWorktree, startPoint: branch.newBranchStart?.commit)
    }

    /// A branch from a stash is made where the stash was, in this worktree,
    /// since `git stash branch` can't make a worktree (decision 81).
    private var fromStash: StashDetails? { branch.newBranchStash }

    private var subtitle: String? {
        if let fromStash { return "Starts at the original commit for \(fromStash.name) and applies its changes." }
        return (branch.newBranchStart?.label ?? start).map { "From \($0)" }
    }

    private var arguments: [String] {
        guard let fromStash else { return newBranch.arguments }
        return Stashes.branchArguments(name: newBranch.name, ref: fromStash.name)
    }

    var body: some View {
        NewRefForm(
            title: "New branch",
            subtitle: subtitle,
            subtitleLineLimit: fromStash == nil ? 1 : 2,
            name: $name,
            action: inNewWorktree ? "Create Worktree" : "Create Branch",
            commands: [.command(arguments)],
            emptyNote: "Type the branch's name",
            refusal: refusal,
            isCreating: isCreating,
            create: create,
            close: close
        ) {
            // In a repository jj shares, a new folder is a jj workspace,
            // made from a worktree's own menu (decision 146).
            if fromStash == nil, !branch.session.location.isJJ {
                NewRefSwitch(title: "Create in a new worktree", isOn: $inNewWorktree)
            }
        }
        .onChange(of: name) { refusal = nil }
        .onChange(of: inNewWorktree) { refusal = nil }
        .onAppear {
            if branch.startsInNewWorktree {
                inNewWorktree = true
                branch.startsInNewWorktree = false
            }
        }
        // Only here, because this is what tells it to start from where the worktree
        // is again, once it has gone.
        .onDisappear {
            branch.newBranchStart = nil
            branch.newBranchStash = nil
        }
    }

    private func create() {
        guard !newBranch.name.isEmpty, !isCreating else { return }
        isCreating = true
        Task {
            if let fromStash {
                refusal = await branch.create(branch: newBranch.name, fromStash: fromStash)
            } else {
                refusal = await branch.create(newBranch, showWorktree: showWorktree)
            }
            isCreating = false
        }
    }
}

/// Renames a local branch here and nowhere else (decision 120), and shows the
/// exact command as it's typed. It says what becomes of the branch's
/// upstream, which is nothing: the branch keeps tracking it, and it keeps its
/// name on the remote.
private struct RenameBranchPopover: View {
    let branch: BranchModel
    let start: BranchModel.RenameStart
    let close: () -> Void
    @State private var name: String
    @State private var refusal: String?
    @State private var isRenaming = false

    init(branch: BranchModel, start: BranchModel.RenameStart, close: @escaping () -> Void) {
        self.branch = branch
        self.start = start
        self.close = close
        _name = State(initialValue: start.name)
    }

    private var rename: BranchRename {
        BranchRename(branch: start.name, name: name.trimmingCharacters(in: .whitespaces))
    }

    var body: some View {
        NewRefForm(
            title: "Rename branch",
            subtitle: "Only the local branch is renamed.",
            name: $name,
            action: "Rename Branch",
            commands: [.command(rename.arguments)],
            emptyNote: "Type the branch's new name",
            refusal: refusal,
            isCreating: isRenaming,
            create: perform,
            close: close
        ) {
            if let note = branch.renameNote(for: start) {
                Text(note)
                    .font(.system(size: 12))
                    .foregroundStyle(DialogColors.note)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: name) { refusal = nil }
    }

    private func perform() {
        guard !rename.name.isEmpty, !isRenaming else { return }
        isRenaming = true
        Task {
            refusal = await branch.rename(start, to: rename.name)
            isRenaming = false
            if refusal == nil { close() }
        }
    }
}

/// Puts a new tag on a commit someone chose in a menu, and shows the exact command
/// as it's typed. It can push the tag too, which starts off every time,
/// because pushing a tag can start a release.
private struct NewTagPopover: View {
    let branch: BranchModel
    let start: BranchModel.NewRefStart
    let close: () -> Void
    @State private var name = ""
    @State private var pushes = false
    @State private var refusal: String?
    @State private var isCreating = false

    private var newTag: NewTag {
        NewTag(name: name.trimmingCharacters(in: .whitespaces), commit: start.commit)
    }

    /// Where the tag goes once it's made, if it's to be pushed.
    private var pushRemote: String? {
        pushes ? branch.tagRemote : nil
    }

    var body: some View {
        NewRefForm(
            title: "New tag",
            subtitle: "On \(start.label)",
            name: $name,
            action: "Create Tag",
            commands: [.command(newTag.arguments)] + (pushRemote.map { [.command(Push.tag(newTag.name, remote: $0).arguments)] } ?? []),
            emptyNote: "Type the tag's name",
            refusal: refusal,
            isCreating: isCreating,
            create: create,
            close: close
        ) {
            if let remote = branch.tagRemote {
                NewRefSwitch(title: "Push to \(remote)", isOn: $pushes)
            }
        }
        .onChange(of: name) { refusal = nil }
    }

    private func create() {
        guard !newTag.name.isEmpty, !isCreating else { return }
        isCreating = true
        Task {
            refusal = await branch.create(newTag, pushingTo: pushRemote)
            isCreating = false
        }
    }
}
