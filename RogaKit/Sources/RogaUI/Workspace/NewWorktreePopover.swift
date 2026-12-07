import GitCore
import GitRunner
import RepositoryEngine
import SwiftUI

/// Starts a new branch in a new worktree from a worktree in the sidebar, and
/// shows the exact command as it's typed (decision 82). It hangs from the row it
/// was asked for on, which says which repository and branch it starts from, so
/// the window doesn't have to show that worktree first. It's New Branch's
/// popover with In a new worktree always on, so it has no switch, and the new
/// worktree goes next to the one it starts from, as there.
///
/// In a repository jj shares, it makes a jj workspace instead, with
/// `jj workspace add`. jj picks where its working copy starts (decision
/// 146), except from a git worktree, where it starts on that worktree's
/// branch (decision 147).
struct NewWorktreePopover: View {
    /// Where a new jj workspace starts, in a repository jj shares.
    struct WorkspaceStart {
        /// Names what its working copy starts on, as in `main`.
        var names: () async -> [String]?
        /// The revision jj is given, or nil for where jj's setting says.
        var revision: String? = nil
        /// How many uncommitted files stay in the git worktree it starts
        /// from (decision 147).
        var filesLeftBehind = 0
    }

    /// What the new branch starts from, as in `main`, or nil when the worktree
    /// has neither a branch nor a commit yet.
    let start: String?
    /// Where a new jj workspace starts, in a repository jj shares, where this
    /// makes a workspace. Nil in any other repository.
    var workspaceStart: WorkspaceStart? = nil
    /// Makes the worktree or workspace and shows it.
    ///
    /// - Returns: What git or jj said if it refused, which the popover shows.
    let create: (String) async -> String?
    let close: () -> Void
    @State private var name = ""
    @State private var refusal: String?
    @State private var isCreating = false
    /// What jj would start the workspace on, once it's said.
    @State private var jjStart: [String]?

    /// What the button that opens the popover says in its tooltip.
    static func title(startingFrom start: String?, isJJ: Bool = false) -> String {
        if isJJ { return "New Workspace" }
        return start.map { "New Worktree from \($0)" } ?? "New Worktree"
    }

    /// What a worktree's new branch starts from, by its branch's short name, or
    /// the short hash with `HEAD` detached, as New Branch's tooltip says.
    static func start(of worktree: Worktree) -> String? {
        if let branch = worktree.branch { return Ref.shortName(branch) }
        return worktree.head.map { String($0.hex.prefix(8)) }
    }

    /// The gray line under a new workspace's title, as in `From main`.
    static func workspaceSubtitle(_ start: [String]?) -> String? {
        guard let start, !start.isEmpty else { return nil }
        return "From " + start.joined(separator: " and ")
    }

    /// What the popover says about the git worktree's uncommitted files,
    /// which stay there (decision 147), or nil when it has none.
    static func filesLeftBehindNote(_ count: Int) -> String? {
        switch count {
        case ...0: nil
        case 1: "1 uncommitted file stays in this worktree."
        default: "\(count.formatted()) uncommitted files stay in this worktree."
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    private var newBranch: NewBranch {
        NewBranch(name: trimmedName, inNewWorktree: true)
    }

    var body: some View {
        Group {
            if let workspaceStart {
                NewRefForm(
                    title: "New workspace",
                    subtitle: Self.workspaceSubtitle(jjStart),
                    name: $name,
                    placeholder: "Workspace name",
                    action: "Create Workspace",
                    commands: [.program(ProgramCommand("jj", NewWorkspace(name: trimmedName, revision: workspaceStart.revision).arguments))],
                    emptyNote: "Type the workspace's name",
                    refusal: refusal,
                    isCreating: isCreating,
                    create: submit,
                    close: close
                ) {
                    if let note = Self.filesLeftBehindNote(workspaceStart.filesLeftBehind) {
                        Text(note)
                            .font(.system(size: 12))
                            .foregroundStyle(DialogColors.note)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .task { jjStart = await workspaceStart.names() }
            } else {
                NewRefForm(
                    title: "New worktree",
                    subtitle: start.map { "From \($0)" },
                    name: $name,
                    placeholder: "Branch name",
                    action: "Create Worktree",
                    commands: [.command(newBranch.arguments)],
                    emptyNote: "Type the new branch's name",
                    refusal: refusal,
                    isCreating: isCreating,
                    create: submit,
                    close: close
                ) {
                    EmptyView()
                }
            }
        }
        .onChange(of: name) { refusal = nil }
    }

    private func submit() {
        guard !trimmedName.isEmpty, !isCreating else { return }
        isCreating = true
        Task {
            refusal = await create(trimmedName)
            isCreating = false
        }
    }
}

/// Hangs the card for a new worktree from a sidebar row, at the row's right
/// edge, so that it opens into the window as Add Repositories' does
/// (decision 139). A press on the row closes it, since the row's menu opened
/// it.
struct NewWorktreePopoverModifier: ViewModifier {
    @Binding var isPresented: Bool
    let start: String?
    /// Set in a repository jj shares, where the card makes a jj workspace
    /// (decision 146).
    var workspaceStart: NewWorktreePopover.WorkspaceStart? = nil
    let create: (String) async -> String?

    func body(content: Content) -> some View {
        content.cardPopover(isPresented: $isPresented, placement: .trailing, takesKeys: true, opensOnPress: false) {
            NewWorktreePopover(start: start, workspaceStart: workspaceStart, create: create) { isPresented = false }
        }
    }
}

extension ListedRepository {
    /// Whether jj shares the repository, where a new folder is a jj workspace
    /// rather than a git worktree, and git's other ways of making a worktree
    /// go (decision 146).
    var makesJJWorkspaces: Bool {
        session?.location.isJJ == true
    }

    /// Where a new workspace made from `worktree` starts, or nil in a
    /// repository jj doesn't share. From a git worktree jj doesn't know
    /// about, it's that worktree's branch (decision 147), and otherwise
    /// where jj's setting says, which jj names.
    func workspaceStart(from worktree: Worktree) -> NewWorktreePopover.WorkspaceStart? {
        guard makesJJWorkspaces, let session else { return nil }
        if let start = worktree.newWorkspaceStart {
            return NewWorktreePopover.WorkspaceStart(
                names: { [start.label] },
                revision: start.revision,
                filesLeftBehind: uncommittedFiles[worktree.path] ?? 0
            )
        }
        let path = worktree.path
        return NewWorktreePopover.WorkspaceStart(names: { await session.newWorkspaceStart(from: path) })
    }
}

extension Worktree {
    /// Where a new jj workspace made from this worktree starts when it's a
    /// git worktree jj doesn't know about: on its branch, or on its commit
    /// when it's detached (decision 147). Nil for a jj workspace, which
    /// starts where jj's setting says, and for a worktree with no commit.
    var newWorkspaceStart: (label: String, revision: String)? {
        guard !isBare, !RepositoryLocation.isJJWorkspace(path), let head else { return nil }
        if let branch {
            let name = Ref.shortName(branch)
            return (name, NewWorkspace.revision(naming: name))
        }
        return (String(head.hex.prefix(8)), String(head.hex.prefix(12)))
    }
}
