import Foundation
import GitCore

/// What a worktree is stuck partway through, whoever started it: Roga, the
/// command line or an agent (decisions 28 and 44).
struct UnfinishedWork: Equatable {
    /// The merge, rebase, revert or cherry-pick, or nil for conflicts from something else,
    /// such as `git stash pop`, which has nothing to abort.
    var work: StoppedWork?
    /// How many files have conflicts.
    var conflicts: Int
    /// The subject of the commit being reverted, for the tooltip, when it's been
    /// read. The title row goes by the commit's short hash.
    var subject: String?
    /// How many of jj's changes conflict under a jj workspace's working copy,
    /// where git's conflicted files are only those of the working copy's
    /// parent, and nothing is stuck partway: jj records a conflict in the
    /// change and goes on (decision 145).
    var conflictedChanges = 0

    /// Nil when nothing is unfinished.
    init?(work: StoppedWork?, conflicts: Int, subject: String? = nil) {
        guard work != nil || conflicts > 0 else { return nil }
        self.work = work
        self.conflicts = conflicts
        self.subject = subject
    }

    /// The conflict a jj workspace's working copy is on, or nil when it has
    /// none.
    init?(jjConflictedChanges count: Int) {
        guard count > 0 else { return nil }
        work = nil
        conflicts = 0
        conflictedChanges = count
    }

    var hasConflicts: Bool { conflicts > 0 || conflictedChanges > 0 }

    /// What the title row's tooltip says, which adds the subject of a commit being
    /// reverted, and how to go back.
    var help: String {
        guard let work else { return title }
        var lines = [title]
        if let subject { lines.append("\u{201C}\(subject)\u{201D}") }
        lines.append("Finish the operation in Terminal, or run \(ShellCommand.text(work.abortArguments)) to cancel it.")
        return lines.joined(separator: "\n")
    }

    /// What's underway, as in `Rebasing main` or `Reverting 98c48e97`, when it's a
    /// merge, a rebase or a revert. A revert goes by its commit's short hash, which
    /// the sidebar can read from a file, rather than its subject, which could be
    /// as long as the title row.
    var verb: String? {
        switch work {
        case .merge: "Merging"
        case .rebase(let branch?): "Rebasing \(Ref.shortName(branch))"
        case .rebase(nil): "Rebasing"
        case .revert(let commit?): "Reverting \(commit.hex.prefix(8))"
        case .revert(nil): "Reverting"
        case .cherryPick(let commit?): "Cherry-picking \(commit.hex.prefix(8))"
        case .cherryPick(nil): "Cherry-picking"
        case nil: nil
        }
    }

    /// What the title row says, as in `Merging · 2 conflicts`.
    var title: String {
        [verb, state].compactMap(\.self).joined(separator: " · ")
    }

    /// What a sidebar row's second line says (decision 51): what's underway,
    /// which fades out where it doesn't fit, and how far along it is, whole at
    /// the line's right end. Conflicts from something else, with nothing
    /// underway, have only how far along it is, from the line's start.
    var rowParts: (words: String, end: String?) {
        guard let verb else { return (state, nil) }
        return (verb, state)
    }

    /// How far along it is. With no conflicts left, nothing is wrong, but it still
    /// isn't finished.
    var state: String {
        if conflictedChanges > 0 {
            return conflictedChanges == 1 ? "1 change conflicts" : "\(conflictedChanges.formatted()) changes conflict"
        }
        return switch (conflicts, work) {
        case (1, _): "1 conflict"
        case (0, .merge), (0, .revert), (0, .cherryPick): "ready to commit"
        case (0, _): "ready to continue"
        default: "\(conflicts.formatted()) conflicts"
        }
    }
}

extension StoppedWork {
    /// What a menu calls aborting it.
    var abortTitle: String {
        switch self {
        case .merge: "Abort merge…"
        case .rebase: "Abort rebase…"
        case .revert: "Abort revert…"
        case .cherryPick: "Abort cherry-pick…"
        }
    }

    /// What the title row says once it's been aborted.
    var abortedNote: String {
        switch self {
        case .merge: "Aborted the merge"
        case .rebase: "Aborted the rebase"
        case .revert: "Aborted the revert"
        case .cherryPick: "Aborted the cherry-pick"
        }
    }

    /// What it is, in a sentence, as in `the revert`.
    var noun: String {
        switch self {
        case .merge: "merge"
        case .rebase: "rebase"
        case .revert: "revert"
        case .cherryPick: "cherry-pick"
        }
    }

    /// Whether git has a message ready for the commit that finishes it, in
    /// `MERGE_MSG`, which the commit box starts with and can change.
    var leavesAMessage: Bool {
        switch self {
        case .merge, .revert, .cherryPick: true
        case .rebase: false
        }
    }
}
