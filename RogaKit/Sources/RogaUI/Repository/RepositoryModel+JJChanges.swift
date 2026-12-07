import GitCore
import RepositoryEngine

/// Moving a jj workspace's working copy to a change from history: a new
/// change on it, from its menu or a double-click, or working in it, from its
/// menu (decision 149).
extension RepositoryModel {
    /// Whether a new change can start on `commit` from its row, its badges
    /// or a bookmark's row in the refs panel. The change the working copy is
    /// on has none, since its own row has New change. No workspace's working
    /// copy has one either, because that workspace is still writing it, and
    /// each time it recorded files, this workspace would go stale.
    func canStartChange(on commit: ObjectID) -> Bool {
        guard isJJWorkspace, let history, let jj = history.jj, commit != history.refs.head else { return false }
        return !jj.workspaces.contains { $0.workingCopy == commit }
    }

    /// Whether the working copy can move to `commit`'s change to work in it:
    /// only when jj lets that change be rewritten, and not when it's a
    /// workspace's working copy, since two workspaces would then both record
    /// their files into it.
    func canEditChange(_ commit: ObjectID) -> Bool {
        guard isJJWorkspace, let jj = history?.jj, jj.mutable.contains(commit) else { return false }
        return !jj.workspaces.contains { $0.workingCopy == commit }
    }

    /// Starts a new change on `commit`, with `jj new`, which leaves the
    /// working copy's change where it was. jj drops it if it's empty and has
    /// no description, and otherwise history still shows it.
    ///
    /// - Parameter name: The bookmark it was started from, as in `main`, for
    ///   what the branch row says, or nil to say the change ID.
    func startChange(on commit: ObjectID, named name: String? = nil) {
        guard canStartChange(on: commit), !workspaceIsStale else { return }
        // By its commit, which is the one that was clicked even when jj has
        // more than one commit for the change.
        jjEdits.run(.newOn([commit.hex]), .new(on: name ?? shortName(of: commit)))
    }

    /// Moves the working copy to `commit`'s change with `jj edit`, so that
    /// what's changed on disk from then on goes into it.
    func editChange(_ commit: ObjectID) {
        guard canEditChange(commit), !workspaceIsStale else { return }
        jjEdits.run(.edit(commit.hex), .edit(shortName(of: commit)))
    }

    /// What double-clicking a bookmark does in a jj workspace, on its badge
    /// or its row in the refs panel: a new change where it is, by its full
    /// name in git, as `refs/heads/main`.
    func startChange(onBookmark ref: String) {
        guard let commit = history?.refs.refs.first(where: { $0.name == ref })?.peeled else { return }
        startChange(on: commit, named: Ref.jjName(ref))
    }
}
