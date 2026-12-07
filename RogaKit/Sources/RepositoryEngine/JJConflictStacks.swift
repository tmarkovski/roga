import GitCore

/// A change jj recorded with a conflict, as of its last operation.
public struct JJConflictedChange: Sendable, Hashable {
    public var commit: ObjectID
    public var change: ChangeID?
    /// Its parents, leaving out jj's root commit, which git doesn't have.
    public var parents: [ObjectID]

    public init(commit: ObjectID, change: ChangeID?, parents: [ObjectID]) {
        self.commit = commit
        self.change = change
        self.parents = parents
    }
}

/// Where the conflicts jj passes up stacks of changes start (decision 145).
///
/// When a rebase or a squash can't settle a file, jj writes the conflict into
/// that change and carries on, and every change on top of it carries the
/// conflict too, until it's resolved where it started. So a conflict starts
/// in a conflicted change none of whose parents is conflicted, and a change
/// with a conflicted parent carries that parent's. A merge with more than one
/// conflicted parent carries the first one's.
///
/// It only knows the changes jj can still rewrite, from `mutable()`, since
/// those are the ones Roga can resolve, and a conflict that's already in the
/// main bookmark's history is someone else's to sort out.
public struct JJConflictStacks: Sendable, Hashable {
    /// Every conflicted change, by its commit.
    public private(set) var changes: [ObjectID: JJConflictedChange]
    /// Where each conflicted change's conflict starts, by commit: itself, for
    /// one where a conflict starts.
    public private(set) var starts: [ObjectID: ObjectID]

    public init(_ conflicted: [JJConflictedChange] = []) {
        var changes: [ObjectID: JJConflictedChange] = [:]
        for change in conflicted { changes[change.commit] = change }
        var starts: [ObjectID: ObjectID] = [:]
        for change in conflicted where starts[change.commit] == nil {
            // Down the first conflicted parents to where it starts, then the
            // same start for every change on the way.
            var path: [ObjectID] = []
            var commit = change.commit
            var start: ObjectID?
            while start == nil {
                if let known = starts[commit] {
                    start = known
                } else if let parent = changes[commit]?.parents.first(where: { changes[$0] != nil }), !path.contains(parent) {
                    path.append(commit)
                    commit = parent
                } else {
                    start = commit
                    path.append(commit)
                }
            }
            for commit in path { starts[commit] = start }
        }
        self.changes = changes
        self.starts = starts
    }

    public var isEmpty: Bool { changes.isEmpty }

    /// Whether a commit is a conflicted change.
    public func contains(_ commit: ObjectID) -> Bool {
        changes[commit] != nil
    }

    /// Where a conflicted change's conflict starts, or nil for a change
    /// without one.
    public func start(of commit: ObjectID) -> ObjectID? {
        starts[commit]
    }

    /// Whether a conflict starts in this change.
    public func isStart(_ commit: ObjectID) -> Bool {
        starts[commit] == commit
    }

    /// The conflicted changes from a working copy down to where its conflict
    /// starts, along their first conflicted parents, newest first. It leaves
    /// out a working copy that folds into its parent's row, which is only
    /// there to be worked in, and is empty when the working copy has no
    /// conflict.
    public func stack(under workspace: JJWorkspace) -> [ObjectID] {
        var stack: [ObjectID] = []
        var commit: ObjectID? = workspace.workingCopy
        while let current = commit, let change = changes[current], !stack.contains(current) {
            stack.append(current)
            commit = change.parents.first { changes[$0] != nil }
        }
        if workspace.foldsIntoParent, stack.first == workspace.workingCopy { stack.removeFirst() }
        return stack
    }

    /// Whether a path is one of the folders and the file jj puts in git's
    /// tree of a conflicted change, which hold each side's version and say
    /// what they are. jj reads them as the conflict, and git as files.
    public static func isConflictTree(_ path: String) -> Bool {
        let top = path.prefix { $0 != "/" }
        return top == "JJ-CONFLICT-README" || top.hasPrefix(".jjconflict-")
    }
}

extension WorktreeChanges {
    /// The files without the folders jj puts in a conflicted change's tree.
    /// While the working copy's parent is conflicted, which is git's `HEAD`,
    /// git lists them as staged deletions, since jj leaves them out of the
    /// index (decision 145).
    func leavingOutJJConflictTrees() -> WorktreeChanges {
        var changes = self
        func keep(_ file: DiffFile) -> Bool {
            !JJConflictStacks.isConflictTree(file.path) && !(file.oldPath.map(JJConflictStacks.isConflictTree) ?? false)
        }
        changes.conflicted = conflicted.filter(keep)
        changes.unstaged = unstaged.filter(keep)
        changes.untracked = untracked.filter(keep)
        changes.staged = staged.filter(keep)
        guard changes != self else { return self }
        changes.fileCount = Set((changes.conflicted + changes.unstaged + changes.untracked + changes.staged).map(\.path)).count
        return changes
    }
}
