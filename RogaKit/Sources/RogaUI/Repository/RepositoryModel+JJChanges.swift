import CommitGraph
import GitCore
import MenuUI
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

    /// Whether what the working copy is on can be rebased onto `commit`,
    /// which is everything between the two that `commit` doesn't have, as
    /// `↓` does onto the trunk (decision 151). It's only offered where jj
    /// would move something, and where it doesn't refuse for a reason Roga
    /// can tell ahead of time:
    ///
    /// - Not onto a change the working copy's parent already has, where jj
    ///   moves nothing. In a jj workspace, git's `HEAD` is that parent.
    /// - Not onto a change on top of the working copy's own, which would put
    ///   it on top of itself.
    /// - Not onto a workspace's working copy, as New change isn't.
    /// - Not when the parent is a change jj won't rewrite, such as the
    ///   trunk's, unless `commit` is on top of it, which moves only the
    ///   working copy.
    func canRebase(onto commit: ObjectID) -> Bool {
        guard canStartChange(on: commit), resolving == nil, let history, let jj = history.jj,
              let head = history.head, let parent = history.refs.head, let destination = history.graph.position(of: commit),
              history.graph.reaches(destination, from: head, visitLimit: Self.ancestrySearchLimit) == false
        else { return false }
        let own = jj.workspace(at: worktree)
        // The working copy has a row of its own only when something's on top
        // of it, which a later workspace's change can be.
        if let workingCopy = own.flatMap({ history.graph.position(of: $0.workingCopy) }),
           history.graph.reaches(workingCopy, from: destination, visitLimit: Self.ancestrySearchLimit) != false {
            return false
        }
        if own?.immutableParents.contains(parent) == true {
            return history.graph.reaches(head, from: destination, visitLimit: Self.ancestrySearchLimit) == true
        }
        return true
    }

    /// Rebases what the working copy is on onto `commit`, with
    /// `jj rebase -b @`, asking first when that would leave another
    /// workspace stale (decision 151).
    ///
    /// - Parameter name: The bookmark it was started from, as in `main`, for
    ///   what the branch row says, or nil to say the change ID.
    func rebase(onto commit: ObjectID, named name: String? = nil) {
        guard canRebase(onto: commit), !workspaceIsStale else { return }
        jjEdits.run(.rebase(onto: commit.hex), .rebase(onto: name ?? shortName(of: commit), action: .rebasing))
    }

    /// Whether `commit`'s change can be abandoned from its row or a badge on
    /// it (decision 155): only where jj lets it be rewritten, not a
    /// workspace's working copy, as Edit this change isn't, and not while a
    /// conflict is being resolved, as a rebase isn't.
    func canAbandonChange(_ commit: ObjectID) -> Bool {
        canEditChange(commit) && resolving == nil
    }

    /// The bookmarks here that jj deletes with `commit`'s change, by name.
    func bookmarksAbandoned(with commit: ObjectID) -> [String] {
        history?.jj?.bookmarks.filter { $0.targets.contains(commit) }.map(\.name) ?? []
    }

    /// Abandons `commit`'s change with `jj abandon`, which moves the changes
    /// on top onto its parent and deletes its bookmarks. It asks first only
    /// when it has bookmarks, or when it would leave another workspace
    /// stale, since Undo brings it back (decisions 154 and 155).
    func abandonChange(_ commit: ObjectID) {
        guard canAbandonChange(commit), !workspaceIsStale else { return }
        jjEdits.run(.abandon(commit.hex), .abandon(shortName(of: commit), bookmarks: bookmarksAbandoned(with: commit)))
    }

    /// Whether a bookmark can be deleted from its badge or its row in the
    /// refs panel, by its name, as in `main`: any bookmark here but the
    /// trunk's, which every workspace rebases onto (decision 151).
    func canDeleteBookmark(_ name: String) -> Bool {
        guard isJJWorkspace, let jj = history?.jj, jj.bookmarks.contains(where: { $0.name == name && !$0.targets.isEmpty }) else { return false }
        if let trunk = jj.trunk?.name, let at = trunk.lastIndex(of: "@"), trunk[..<at] == name { return false }
        return true
    }

    /// Asks, then deletes a bookmark here and pushes its deletion to each
    /// remote that has a copy jj tracks, so that it's gone there too
    /// (decision 151). jj marks those copies to be deleted when the bookmark
    /// is, and deletes them with its next push.
    func deleteBookmark(_ name: String) {
        guard canDeleteBookmark(name), !workspaceIsStale, let bookmark = history?.jj?.bookmarks.first(where: { $0.name == name }) else { return }
        let remotes = bookmark.remotes.filter { $0.isTracked && !$0.targets.isEmpty }.map(\.name)
        let edits: [JJEdit] = [.deleteBookmark(name)] + remotes.map { .push(bookmark: name, remote: $0) }
        jjEdits.run(edits, .deleteBookmark(name, remotes: remotes))
    }

    /// Shows the popover for a new bookmark on `commit`'s change, on any
    /// change, the trunk's too, since a bookmark rewrites nothing. It hangs
    /// from the row whose menu asked for it (decision 158).
    func startBookmark(at commit: ObjectID, from place: MenuAnchor.Place?) {
        guard isJJWorkspace, let jj = history?.jj else { return }
        let start = JJBookmarkHere(commit: commit, change: shortName(of: commit), taken: Set(jj.bookmarks.map(\.name)))
        branch.startBookmarkHere(start, from: place)
    }

    /// Makes a bookmark with `jj bookmark create`, once its popover has a
    /// name. Undo deletes it again.
    func createBookmark(_ name: String, at start: JJBookmarkHere) {
        guard isJJWorkspace, !workspaceIsStale else { return }
        jjEdits.run(start.edit(named: name), .createBookmark(name, on: start.change))
    }

    /// The bookmarks here that can move to `commit`, by name: each one that's
    /// somewhere else, the trunk's too, since moving it is how work goes onto
    /// the trunk before a push. One that was deleted here, which jj keeps
    /// until the deletion is pushed, has nowhere to move from (decision 158).
    func bookmarksMovable(to commit: ObjectID) -> [String] {
        guard isJJWorkspace, let jj = history?.jj else { return [] }
        return jj.bookmarks.filter { !$0.targets.isEmpty && $0.targets != [commit] }.map(\.name)
    }

    /// Moves a bookmark to `commit` with `jj bookmark set`, whichever way that
    /// is, without asking, since Undo moves it back. A remote's copy stays
    /// where it is until `↑` pushes the bookmark (decision 158).
    func moveBookmark(_ name: String, to commit: ObjectID) {
        guard bookmarksMovable(to: commit).contains(name), !workspaceIsStale else { return }
        jjEdits.run(.moveBookmark(name, to: commit.hex), .moveBookmark(name, to: shortName(of: commit)))
    }

    /// How far back to look from a commit while a menu opens, as for `HEAD`
    /// in git's menu.
    private static let ancestrySearchLimit = 20_000

    /// What double-clicking a bookmark does in a jj workspace, on its badge
    /// or its row in the refs panel: a new change where it is, by its full
    /// name in git, as `refs/heads/main`.
    func startChange(onBookmark ref: String) {
        guard let commit = history?.refs.refs.first(where: { $0.name == ref })?.peeled else { return }
        startChange(on: commit, named: Ref.jjName(ref))
    }
}
