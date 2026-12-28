import Foundation
import GitCore
import GitRunner
import Observation
import RepositoryEngine

/// Deleting linked worktrees from one window's sidebar. A dialog belongs to a
/// window, so this does too, while the list knows which worktrees are on their way
/// out, which every window shows.
@Observable
final class WorktreeDeletionModel {
    /// A deletion that's waiting for someone to choose how far it goes and agree to it.
    struct Pending {
        var choice: WorktreeDeletion.Choice
        /// What's picked so far. This lives with the question rather than in the view,
        /// so that a button reads it when it's pressed: a keyboard shortcut can keep
        /// an older button's action.
        var scope: WorktreeDeletion.Scope
        var title: String
        /// The newest commits that going as far as possible loses.
        var commits: [ListedCommit]
        var repository: ListedRepository
        var list: RepositoryList

        var deletion: WorktreeDeletion { choice.deletion(for: scope) }
    }

    /// Something git refused, what it said about that, and what that leaves.
    struct Failure: Equatable {
        var title: String
        /// What's gone and what's left, once part of a deletion has happened.
        var summary: String?
        /// What ran, by its arguments after `git`.
        var command: [String]?
        var said: String
        /// What can be done about it.
        var note: String?
    }

    /// The most commits and ignored files to list.
    private static let listLimit = DialogContent.listLimit

    /// A deletion that's waiting for someone to agree to it.
    var pending: Pending?
    /// What to tell the user about something that didn't work, until they've seen it.
    var failure: Failure?
    /// The latest thing this started.
    @ObservationIgnored private(set) var running: Task<Void, Never>?

    /// Asks how far to go when there's a branch that could go with the worktree. With
    /// nothing to choose, it deletes the worktree straight away when that loses
    /// nothing, and otherwise says what it would lose and asks. A locked worktree
    /// always asks, and one that git will refuse gets git's answer.
    func askToDelete(_ worktree: Worktree, in repository: ListedRepository, list: RepositoryList) {
        guard let session = repository.session, !repository.deletingWorktrees.contains(worktree.path) else { return }
        running = Task {
            do {
                let choice = try await session.prepareToDelete(worktree: worktree.path, limit: Self.listLimit)
                let title = Self.title(of: worktree, workspace: choice.deletion(for: .worktree).jjWorkspace)
                if choice.asksFirst {
                    let commits = (try? await session.commits(choice.deletion(for: choice.widest).lost)) ?? []
                    pending = Pending(
                        choice: choice,
                        scope: choice.startingScope,
                        title: title,
                        commits: commits.compactMap { $0.map(ListedCommit.init) },
                        repository: repository,
                        list: list
                    )
                } else {
                    await delete(choice.deletion(for: choice.startingScope), in: repository, list: list)
                }
            } catch {
                failure = Self.refusal(of: worktree.path, isWorkspace: worktree.jjWorkspace != nil || RepositoryLocation.isJJWorkspace(worktree.path), error: error)
            }
        }
    }

    /// Runs the deletion that was asked about.
    func confirm() {
        guard let pending else { return }
        self.pending = nil
        running = Task { await delete(pending.deletion, in: pending.repository, list: pending.list) }
    }

    private func delete(_ deletion: WorktreeDeletion, in repository: ListedRepository, list: RepositoryList) async {
        do {
            try await list.delete(deletion, in: repository)
        } catch let stopped as WorktreeDeletion.Stopped {
            failure = Self.failure(deletion, stoppedBy: stopped)
        } catch {
            failure = Self.refusal(of: deletion.worktree, workspace: deletion.jjWorkspace, error: error)
        }
    }

    // MARK: What the dialogs say

    static func title(of worktree: Worktree, workspace: WorktreeDeletion.RemovedWorkspace? = nil) -> String {
        if let workspace { return "Delete the workspace \(workspace.name)?" }
        guard let branch = worktree.branch.map(Ref.shortName), worktree.head != nil else {
            return "Delete the worktree \((worktree.path as NSString).lastPathComponent)?"
        }
        return "Delete the worktree for \(branch)?"
    }

    private static func refusal(of folder: String, isWorkspace: Bool, error: any Error) -> Failure {
        Failure(
            title: isWorkspace
                ? "Can't delete the workspace \((folder as NSString).lastPathComponent)"
                : "Can't delete the worktree \((folder as NSString).lastPathComponent)",
            summary: "Nothing changed.",
            command: error.gitArguments,
            said: error.dialogMessage
        )
    }

    private static func refusal(of folder: String, workspace: WorktreeDeletion.RemovedWorkspace?, error: any Error) -> Failure {
        guard let workspace else { return refusal(of: folder, isWorkspace: false, error: error) }
        return Failure(
            title: "Can't delete the workspace \(workspace.name)",
            summary: "Nothing changed.",
            command: error.gitArguments,
            said: error.dialogMessage
        )
    }

    /// What's gone and what's left, after the worktree went and something after it
    /// didn't. Each thing that's left can still be deleted from the refs card.
    private static func failure(_ deletion: WorktreeDeletion, stoppedBy stopped: WorktreeDeletion.Stopped) -> Failure {
        switch stopped.step {
        case .branch:
            let name = deletion.branch?.shortName ?? ""
            return Failure(
                title: "Can't delete \(name)",
                summary: "The worktree was deleted. The local branch \(name) could not be deleted.",
                command: stopped.command,
                said: stopped.message,
                note: deletion.remoteBranch.map { "The remote branch \($0.shortName) was left in place." }
            )
        case .lockedWorktree:
            let name = deletion.jjWorkspace?.name ?? (deletion.worktree as NSString).lastPathComponent
            return Failure(
                title: "Can't remove the Git worktree for \(name)",
                summary: "The workspace \(name) and its folder were deleted. Git still lists its locked worktree.",
                command: stopped.command,
                said: stopped.message,
                note: "To try again, delete it from the sidebar."
            )
        case .remoteBranch, .remoteTrackingBranch:
            let name = deletion.remoteBranch?.shortName ?? ""
            let gone = deletion.branch == nil ? "The worktree was deleted." : "The worktree and local branch were deleted."
            let left = stopped.step == .remoteBranch ? "The remote branch \(name) could not be deleted." : BranchModel.onlyGoneFromRemote([name])
            return Failure(
                title: "Can't delete \(name)",
                summary: gone + " " + left,
                command: stopped.command,
                said: stopped.message,
                note: "To try again, choose Delete… from its commit's menu in history."
            )
        }
    }
}
