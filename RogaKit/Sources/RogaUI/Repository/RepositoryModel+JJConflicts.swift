import CommitGraph
import Foundation
import GitCore
import HistoryUI
import RepositoryEngine

/// A conflict someone is resolving in a jj workspace (decision 145): the
/// change where it starts, the change on top of it that the fix is made in,
/// which is the working copy until it's squashed in or cancelled, and where
/// the working copy goes back to then.
struct JJResolving: Codable, Hashable {
    /// The change where the conflict starts, by its whole ID.
    var start: String
    /// The change the fix is made in, by its whole ID.
    var fix: String
    var back: Back

    /// Where the working copy goes back to.
    enum Back: Codable, Hashable {
        /// The change it was, which had a description or changed files, by its
        /// whole ID.
        case edit(String)
        /// A new change on these, by their whole IDs, when it was an empty
        /// change with no description, which jj abandoned as the fix started.
        case new([String])

        var edit: JJEdit {
            switch self {
            case .edit(let change): .edit(change)
            case .new(let parents): .newOn(parents)
            }
        }
    }
}

/// Where the conflict being resolved in each jj workspace is remembered, so
/// that quitting Roga partway doesn't lose where the working copy goes back
/// to. It's what someone is doing rather than anything jj records, so it
/// lives with Roga's own settings, as a draft message does.
struct JJResolves {
    var read: (_ worktree: String) -> JJResolving?
    var write: (_ worktree: String, _ resolving: JJResolving?) -> Void

    static let standard = JJResolves { worktree in
        guard let data = UserDefaults.standard.data(forKey: key(worktree)) else { return nil }
        return try? JSONDecoder().decode(JJResolving.self, from: data)
    } write: { worktree, resolving in
        if let resolving, let data = try? JSONEncoder().encode(resolving) {
            UserDefaults.standard.set(data, forKey: key(worktree))
        } else {
            UserDefaults.standard.removeObject(forKey: key(worktree))
        }
    }

    /// Keeps nothing, for tests.
    static let none = JJResolves { _ in nil } write: { _, _ in }

    private static func key(_ worktree: String) -> String {
        "jjResolving " + worktree
    }
}

extension RepositoryModel {
    /// The conflict being resolved in this jj workspace, while its working
    /// copy is still the fix. Moving the working copy anywhere else, in jj
    /// or here, leaves it, and going back to the fix picks it up again.
    var resolving: JJResolving? {
        guard isJJWorkspace, let remembered = rememberedResolving,
              let own = history?.jj?.workspace(at: worktree), own.change?.text == remembered.fix
        else { return nil }
        return remembered
    }

    /// The change a conflict being resolved starts in, as history shows it.
    /// While it's being resolved, it's the fix's parent.
    var resolvingChange: ShownChangeID? {
        guard let resolving, let jj = history?.jj, let change = ChangeID(resolving.start) else { return nil }
        return ShownChangeID(change, shortest: jj.workspace(at: worktree)?.parents.first.flatMap { jj.shortestPrefixes[$0] })
    }

    /// Whether a conflict can start being resolved here: in a jj workspace
    /// that isn't stale and isn't resolving one already.
    var canResolveConflicts: Bool {
        isJJWorkspace && !workspaceIsStale && resolving == nil
    }

    /// What a commit's row marks of its conflict, if it has one: where it
    /// starts and what carries it, for a change jj can still rewrite in a jj
    /// workspace, and otherwise the word Conflict (decision 145).
    func conflictMark(for id: ObjectID, isConflicted: Bool) -> ConflictMark? {
        guard isJJWorkspace, let jj = history?.jj, let start = jj.conflicts.start(of: id) else {
            return isConflicted ? .conflicted : nil
        }
        if start == id { return .start(canResolve: canResolveConflicts) }
        let change = conflictedChange(start)
        return .carried(from: change?.letters ?? String(start.hex.prefix(8)), stress: change?.stressed ?? 0)
    }

    /// The working copy's mark, when it carries a conflict or starts one and
    /// isn't a fix for one.
    var workingCopyConflict: ConflictMark? {
        guard resolving == nil, let own = history?.jj?.workspace(at: worktree) else { return nil }
        return conflictMark(for: own.workingCopy, isConflicted: false)
    }

    /// The change of a commit jj recorded with a conflict, as history shows it.
    func conflictedChange(_ commit: ObjectID) -> ShownChangeID? {
        guard let jj = history?.jj, let change = jj.conflicts.changes[commit]?.change else { return nil }
        return ShownChangeID(change, shortest: jj.shortestPrefixes[commit])
    }

    /// The red line beside a row, while it's part of a conflict stack's run
    /// of rows in history, from the newest change that carries the conflict
    /// down to where it starts (decision 145).
    func stackLine(atRow row: Int) -> StackLine? {
        guard fileScope == nil else { return nil }
        for rows in conflictStackRows where rows.contains(row) {
            return StackLine(joinsAbove: row > rows.lowerBound, joinsBelow: row < rows.upperBound)
        }
        return nil
    }

    /// Finds the rows each conflict stack runs over, as history loads. It
    /// goes through the rows once, and only while jj has a conflict.
    func updateConflictStacks(_ history: History) {
        conflictStackRows = []
        guard isJJWorkspace, let jj = history.jj, !jj.conflicts.isEmpty else { return }
        var bounds: [ObjectID: ClosedRange<Int>] = [:]
        func add(_ row: Int, to start: ObjectID) {
            bounds[start] = bounds[start].map { min($0.lowerBound, row)...max($0.upperBound, row) } ?? row...row
        }
        // The working copy is the first row, unless it's a fix, which isn't
        // on the stack it fixes.
        if resolving == nil, let own = jj.workspace(at: worktree), let start = jj.conflicts.start(of: own.workingCopy) {
            add(0, to: start)
        }
        var starts: [CommitGraph.Position: ObjectID] = [:]
        for commit in jj.conflicts.changes.keys {
            if let position = history.graph.position(of: commit), let start = jj.conflicts.start(of: commit) {
                starts[position] = start
            }
        }
        var left = starts.count
        for (index, position) in history.rows.enumerated() where left > 0 {
            guard let start = starts[position] else { continue }
            add(index + 1, to: start)
            left -= 1
        }
        conflictStackRows = bounds.values.filter { $0.count > 1 }.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// What the branch row says about the conflict the working copy is on,
    /// or the one it's resolving.
    var jjConflictLine: JJConflictLine? {
        guard isJJWorkspace, let jj = history?.jj, let own = jj.workspace(at: worktree) else { return nil }
        if let change = resolvingChange { return .resolving(start: change) }
        let stack = jj.conflicts.stack(under: own)
        guard let start = stack.last, let shown = conflictedChange(start) else { return nil }
        return .conflict(start: shown, changes: stack.count, canResolve: canResolveConflicts)
    }

    /// How many changes on top of where a conflict starts carry it, leaving
    /// out a fix being made for it.
    func carriers(of start: ObjectID) -> Int {
        guard let jj = history?.jj else { return 0 }
        let fix = resolving != nil ? jj.workspace(at: worktree)?.workingCopy : nil
        // An empty working copy with no description holds nothing to fix, so
        // it isn't counted, as the sidebar's count leaves it out too.
        let blank = Set(jj.workspaces.filter { $0.isEmpty && $0.description.isEmpty }.map(\.workingCopy))
        return jj.conflicts.starts.count { $0.value == start && $0.key != start && $0.key != fix && !blank.contains($0.key) }
    }

    /// What the Working Copy panel says in place of the message box while the
    /// working copy is a fix for a conflict (decision 145).
    var jjFix: JJFix? {
        guard let start = resolvingChange, let commit = history?.jj?.workspace(at: worktree)?.parents.first else { return nil }
        return JJFix(start: start, carriedBy: carriers(of: commit), agentAtWork: selectedChanges.agentAtWork)
    }

    /// Starts resolving the conflict the working copy is on.
    func resolveConflictUnderWorkingCopy() {
        guard let jj = history?.jj, let own = jj.workspace(at: worktree), let start = jj.conflicts.stack(under: own).last else { return }
        resolveConflict(startingIn: start)
    }

    /// Starts resolving the conflict on a row, when it starts there.
    func resolveConflict(atRow row: Int) {
        if showsWorkingTreeRow, row == 0 {
            guard let own = history?.jj?.workspace(at: worktree) else { return }
            resolveConflict(startingIn: own.workingCopy)
        } else if let commit = commit(atRow: row) {
            resolveConflict(startingIn: commit)
        }
    }

    /// Starts resolving the conflict that starts in a change (decision 145).
    /// The working copy becomes a new change on it, whose files have the
    /// conflict between git's markers, to be fixed and then squashed in.
    /// jj rebases what's on top once the fix is in, so the conflict goes
    /// from the whole stack.
    ///
    /// It asks first when an agent is working or waiting in this workspace,
    /// because the files change under it, and whatever it writes next goes
    /// into the fix.
    func resolveConflict(startingIn commit: ObjectID) {
        guard canResolveConflicts, let jj = history?.jj, jj.conflicts.isStart(commit),
              let own = jj.workspace(at: worktree), let change = jj.conflicts.changes[commit]?.change,
              let shown = conflictedChange(commit)
        else { return }
        var words = JJEdits.Words.resolve(shown.letters)
        switch agentState() {
        case .working?, .waiting?:
            words.question = (
                title: "Resolve while an agent is working here?",
                message: "The working copy becomes a new change on \(shown.letters) to fix the conflict in. The files change under the agent, and whatever it writes next goes into the fix."
            )
        case .finished?, nil:
            break
        }
        let worktree = worktree
        let session = session
        startingResolve = Task {
            // jj abandons an empty working copy with no description as the
            // fix starts, so the way back is a new change on its parents.
            let back: JJResolving.Back
            if own.isEmpty, own.description.isEmpty {
                let parents = (try? await session.commits(own.parents)) ?? []
                let changes = parents.compactMap { $0?.changeID?.text }
                guard changes.count == own.parents.count else { return }
                back = .new(changes)
            } else {
                guard let change = own.change else { return }
                back = .edit(change.text)
            }
            jjEdits.run(.resolve(change.text), words) { [weak self] in
                // The fix is where the conflict gets resolved, so its files
                // show, starting with a conflicted one (decision 153).
                self?.selectChangesOnceTheyShow()
                guard let fix = try? await session.jjState(in: worktree)?.workspace(at: worktree)?.change else { return }
                self?.remember(JJResolving(start: change.text, fix: fix.text, back: back))
            }
        }
    }

    /// Squashes the fix into the change where the conflict started, and goes
    /// back to where the working copy was. jj rebases everything on top,
    /// which no longer has the conflict once the fix settles it.
    ///
    /// It waits while an agent is resolving conflicts in the fix, since its
    /// lines would come back to files that are no longer the fix's
    /// (decision 153).
    func squashFix() {
        guard let resolving, let name = resolvingChange?.letters, selectedChanges.agentAtWork == nil else { return }
        jjEdits.run([.squashEverything, resolving.back.edit], .squashFix(name)) { [weak self] in
            self?.remember(nil)
            self?.selectedChanges.forgetAgents()
        }
    }

    /// Goes back to where the working copy was and abandons the fix. It
    /// always asks, because git's list can't tell a file someone fixed from
    /// one jj wrote with markers, and jj only knows once it records the
    /// files. Once asked, it stops an agent resolving conflicts in the fix
    /// before jj takes the fix away (decision 153).
    func cancelResolving() {
        guard let resolving, let name = resolvingChange?.letters else { return }
        jjEdits.run(
            [.abandon(resolving.fix), resolving.back.edit],
            .cancelResolving(name),
            then: { [weak self] in self?.remember(nil) },
            starting: { [weak self] in self?.selectedChanges.forgetAgents() }
        )
    }

    private func remember(_ resolving: JJResolving?) {
        rememberedResolving = resolving
        resolves.write(worktree, resolving)
    }
}

/// A fix being made for a conflict in a jj workspace's working copy: the
/// change where the conflict starts, which it gets squashed into, and how
/// many changes on top carry the conflict (decision 145).
struct JJFix: Equatable {
    var start: ShownChangeID
    var carriedBy: Int
    /// The agent resolving conflicts in the fix, by its name, while one is,
    /// which Squash waits for (decision 153).
    var agentAtWork: String? = nil

    /// What Squash's tooltip says: the commands, or while an agent is at work
    /// in the fix, why it waits.
    var squashHelp: String {
        agentAtWork.map { "\($0) is still resolving conflicts in the fix. Squash once it's done, or stop it." }
            ?? "jj squash, then back to where the working copy was"
    }

    var text: String {
        let fix = "Fix the conflicts in the files above, then squash the fix into \(start.letters)."
        return switch carriedBy {
        case 0: fix
        case 1: fix + " jj rebases the change on top, which clears the conflict from it too."
        default: fix + " jj rebases the \(carriedBy) changes on top, which clears the conflict from them too."
        }
    }
}

/// What the change panel says about a conflicted jj change, under its
/// details (decision 145).
struct JJConflictNote: Equatable {
    /// The change where the conflict starts, and its commit.
    var start: ShownChangeID
    var startCommit: ObjectID
    /// Whether the conflict starts in the change showing.
    var startsHere: Bool
    /// How many changes on top of where it starts carry it.
    var carriedBy: Int
    var canResolve: Bool

    var text: String {
        guard startsHere else {
            return "This change carries the conflict that starts in \(start.letters). Resolving it there clears it here too."
        }
        return switch carriedBy {
        case 0: "The conflict starts in this change."
        case 1: "The conflict starts in this change, and the change on top carries it. Resolving it here clears it from both."
        default: "The conflict starts in this change, and the \(carriedBy) changes on top carry it. Resolving it here clears it from all of them."
        }
    }
}

extension RepositoryModel {
    /// What the change panel says about a change jj recorded with a conflict,
    /// or nil for one without, or outside a jj workspace.
    func conflictNote(for id: ObjectID) -> JJConflictNote? {
        guard isJJWorkspace, let jj = history?.jj, let start = jj.conflicts.start(of: id), let shown = conflictedChange(start) else { return nil }
        return JJConflictNote(
            start: shown,
            startCommit: start,
            startsHere: start == id,
            carriedBy: carriers(of: start),
            canResolve: start == id && canResolveConflicts
        )
    }
}

extension JJEdits.Words {
    static func resolve(_ change: String) -> Self {
        Self(action: .startingChange, failure: "Can't resolve the conflict", done: "Started a fix on \(change)", confirm: "Resolve")
    }

    static func squashFix(_ change: String) -> Self {
        Self(action: .squashing, failure: "Can't squash into \(change)", done: "Squashed into \(change)", confirm: "Squash")
    }

    static func cancelResolving(_ change: String) -> Self {
        Self(
            action: .cancellingResolve,
            failure: "Can't stop resolving \(change)",
            done: "Stopped resolving \(change)",
            confirm: "Abandon Fix",
            question: (
                title: "Stop resolving \(change)?",
                message: "The working copy goes back to where it was, and jj abandons the fix and everything in it. Reverting the abandon in the Operation Log brings it back."
            )
        )
    }
}
