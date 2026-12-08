import GitRunner
import RepositoryEngine
import SwiftUI

/// Changes a jj workspace through jj, for every part of its window that does
/// (decision 142): the Working Copy panel's files, a diff's hunks, the message
/// box, history's row for the working copy and the Operation Log.
///
/// Each edit runs as the branch row's work does, one at a time, saying what it
/// did once it's done, and what jj said if it refused, which changes nothing.
/// Before an edit that rewrites a change another workspace's working copy is
/// on, it asks, because jj moves that working copy too. It then records the
/// files in that workspace, makes the edit, and updates the files there, so
/// that jj doesn't refuse to run there afterwards (decision 163).
@MainActor
@Observable
final class JJEdits {
    /// What's said about an edit.
    struct Words {
        var action: BranchModel.Action
        /// The title of the dialog when jj refuses, as in "Can't squash".
        var failure: String
        /// What the branch row says once it's done.
        var done: String
        /// The button that goes ahead when Roga asks first, as in "Squash".
        var confirm: String
        /// What to ask before every run, for an edit that's asked about even
        /// when no workspace would be left stale, and what it says beside it.
        var question: (title: String, message: DialogText)? = nil
        /// What Undo says, for an edit it can take back, or nil for one it
        /// can't, such as a push (decision 154).
        var undo: Undo? = nil

        /// What Undo says about an edit, after the branch row says it's done.
        struct Undo {
            /// Its tooltip, as in "Undo the squash".
            var help: String
            /// What the branch row says once it's done, as in "Undid the
            /// squash".
            var done: String
            /// The title of the dialog when jj refuses, as in "Can't undo the
            /// squash".
            var failure: String

            /// Undo of an edit that a noun names, as in "squash".
            static func the(_ noun: String) -> Self {
                Self(help: "Undo the \(noun)", done: "Undid the \(noun)", failure: "Can't undo the \(noun)")
            }
        }
    }

    /// An edit that's waiting for a yes.
    struct Pending {
        /// The edits it runs, one after another.
        var edits: [JJEdit]
        var words: Words
        /// The other workspaces whose working copies it moves, which are
        /// updated after it (decision 163).
        var workspaces: [JJWorkspaceFolder]
        var then: () async -> Void
        var finally: () -> Void
        var starting: () -> Void = {}
    }

    /// The edit that's waiting for a yes.
    private(set) var pending: Pending?

    @ObservationIgnored private let session: RepositorySession
    @ObservationIgnored private let worktree: String
    @ObservationIgnored private let branch: BranchModel

    init(session: RepositorySession, worktree: String, branch: BranchModel) {
        self.session = session
        self.worktree = worktree
        self.branch = branch
    }

    /// Whether an edit can start now, which it can't while the branch row is
    /// running something else.
    var canRun: Bool { !branch.isBusy }

    /// Runs an edit, first asking when it would move other workspaces'
    /// working copies, or when its words have a question.
    ///
    /// - Parameters:
    ///   - then: What to do once it's done, as emptying the message box after
    ///     a commit.
    ///   - finally: What to do once it's over, whether it was done, refused
    ///     or not asked for after all.
    func run(_ edit: JJEdit, _ words: Words, then: @escaping () async -> Void = {}, finally: @escaping () -> Void = {}) {
        run([edit], words, then: then, finally: finally)
    }

    /// Runs edits one after another as one, as a squash and then going back
    /// to the change the working copy was before a conflict was resolved
    /// (decision 145). It asks first as one edit does, for any of them, and
    /// stops at the first jj refuses.
    ///
    /// - Parameter starting: What to do once it's been asked about, just
    ///   before jj runs, as stopping an agent whose files the edits take
    ///   away (decision 153).
    func run(_ edits: [JJEdit], _ words: Words, then: @escaping () async -> Void = {}, finally: @escaping () -> Void = {}, starting: @escaping () -> Void = {}) {
        guard canRun, !edits.isEmpty else { return finally() }
        start(edits, words, asking: true, workspaces: [], then: then, finally: finally, starting: starting)
    }

    /// Goes ahead with the edit that's waiting.
    func confirm() {
        guard let pending else { return }
        self.pending = nil
        guard canRun else { return pending.finally() }
        start(pending.edits, pending.words, asking: false, workspaces: pending.workspaces, then: pending.then, finally: pending.finally, starting: pending.starting)
    }

    func cancel() {
        let finally = pending?.finally
        pending = nil
        finally?()
    }

    /// - Parameter known: Workspaces to update after the edits whether or not
    ///   jj says they move them, as Undo does for the workspaces the edit it
    ///   takes back updated. They aren't asked about.
    private func start(_ edits: [JJEdit], _ words: Words, asking: Bool, workspaces known: [JJWorkspaceFolder], then: @escaping () async -> Void, finally: @escaping () -> Void, starting: @escaping () -> Void) {
        branch.run(words.action, failure: words.failure, changesNothing: true) { [self, session, worktree] in
            var waits = false
            defer { if !waits { finally() } }
            var workspaces = known
            if asking {
                // Not knowing isn't a reason to stop: jj itself says nothing
                // about it.
                var moved: [JJWorkspaceFolder] = []
                for edit in edits {
                    for workspace in (try? await session.workspacesLeftStale(by: edit, in: worktree)) ?? []
                    where !moved.contains(workspace) && !known.contains(workspace) {
                        moved.append(workspace)
                    }
                }
                workspaces += moved
                if !moved.isEmpty || words.question != nil {
                    pending = Pending(edits: edits, words: words, workspaces: workspaces, then: then, finally: finally, starting: starting)
                    waits = true
                    return nil
                }
            }
            starting()
            // The files in the workspaces this moves are recorded before
            // anything else, so that updating them after keeps any edits
            // made there on disk, and so that Undo doesn't count it as one
            // of this edit's operations (decision 163).
            let recorded = await session.recordFiles(in: workspaces)
            // Each command's operation, for Undo, unless what any of them
            // recorded is unclear.
            var made: [String]? = words.undo == nil ? nil : []
            var before = session.jjOperationHeads().flatMap { $0.count == 1 ? $0.first : nil }
            do {
                for edit in edits {
                    try await session.run(edit, in: worktree)
                    guard made != nil else { continue }
                    let newest = before == nil ? [] : (try? await session.jjOperations(in: worktree, limit: 3)) ?? []
                    switch before.map({ JJOperation.made(after: $0, newest: newest) }) ?? .unclear {
                    case .nothing: break
                    case .operation(let id): made?.append(id)
                    case .unclear: made = nil
                    }
                    before = newest.first?.id
                }
            } catch {
                // An edit before the one jj refused may have moved them.
                await session.updateFiles(in: recorded)
                throw error
            }
            await session.updateFiles(in: recorded)
            await then()
            if let made, !made.isEmpty, let undo = words.undo {
                branch.undoFinished = BranchModel.FinishedUndo(help: undo.help) { [weak self] in self?.undo(made, undo, updating: recorded) }
            }
            return words.done
        }
    }

    /// Takes back what an edit recorded by reverting each of its operations,
    /// newest first, as the Operation Log's Revert does. Operations since
    /// then stay as they are (decision 154). Reverting moves the working
    /// copies the edit moved back again, so the workspaces it updated are
    /// recorded and updated as they were for the edit (decision 163).
    private func undo(_ operations: [String], _ undo: Words.Undo, updating workspaces: [JJWorkspaceFolder]) {
        let words = Words(action: .undoing, failure: undo.failure, done: undo.done, confirm: "Undo")
        guard canRun else { return }
        start(operations.reversed().map { .revert(operation: $0) }, words, asking: true, workspaces: workspaces, then: {}, finally: {}, starting: {})
    }

    /// The question for an edit that's waiting.
    func dialog(for pending: Pending) -> DialogContent {
        let names = pending.workspaces.map(\.name)
        var sentences: [DialogText] = []
        if let question = pending.words.question {
            sentences.append(question.message)
        }
        if !names.isEmpty {
            let listed = Self.listed(names)
            let whose = names.count == 1 ? "\(listed)'s working copy is" : "The working copies of \(listed) are"
            sentences.append("\(whose) on top of the change this rewrites, so jj will move \(names.count == 1 ? "it" : "them") onto the new one.")
            sentences.append("Edits made there are recorded first, and then \(names.count == 1 ? "its" : "their") files are updated to match.")
        }
        let title = pending.words.question?.title
            ?? (names.count == 1 ? "Update \(names[0])'s working copy?" : "Update \(names.count) working copies?")
        let cancel = { [weak self] in self?.cancel(); return () }
        // What runs in the other workspaces, before and after the edit,
        // shown as someone would type it here.
        func elsewhere(_ arguments: [String]) -> [TerminalLine] {
            pending.workspaces.map { .program(ProgramCommand("jj", ["-R", Self.shownFolder($0.root)] + arguments)) }
        }
        return DialogContent(
            id: "jjEdit",
            title: title,
            message: .sentences(sentences),
            terminal: elsewhere(["util", "snapshot"])
                + pending.edits.map { .program(ProgramCommand("jj", $0.shownArguments)) }
                + elsewhere(["workspace", "update-stale"]),
            buttons: [
                .cancel(cancel),
                DialogButton(
                    title: pending.words.confirm,
                    kind: [.discarding, .deletingBookmark, .deletingFromRemote, .abandoning].contains(pending.words.action) ? .destructive : .primary,
                    pressesWithReturn: names.isEmpty
                ) { [weak self] in self?.confirm() },
            ],
            dismiss: cancel
        )
    }

    /// A workspace's folder in a command someone could type: from the home
    /// folder, as in `~/src/app-agent`, unless that needs quoting, which
    /// would stop the shell from reading `~`.
    nonisolated static func shownFolder(_ folder: String) -> String {
        let abbreviated = (folder as NSString).abbreviatingWithTildeInPath
        return ShellQuoting.quoted(abbreviated) == abbreviated ? abbreviated : folder
    }

    /// Names in a sentence, as in `origin and backup`.
    nonisolated static func listed(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}

extension JJEdits.Words {
    static let squash = Self(action: .squashing, failure: "Can't squash into the parent", done: "Squashed into the parent", confirm: "Squash", undo: .the("squash"))
    static let split = Self(action: .splitting, failure: "Can't split", done: "Split into a change of its own", confirm: "Split", undo: .the("split"))
    static let discard = Self(action: .discarding, failure: "Can't discard", done: "Discarded", confirm: "Discard", undo: .the("discard"))
    static let describe = Self(action: .describing, failure: "Can't describe the change", done: "Described", confirm: "Describe", undo: .the("new description"))
    static let commit = Self(action: .committing, failure: "Can't commit", done: "Committed", confirm: "Commit", undo: .the("commit"))
    static let new = Self(action: .startingChange, failure: "Can't start a new change", done: "Started a new change", confirm: "New Change", undo: .the("new change"))
    // Updating the files is what jj asks for, and its Undo would leave the
    // workspace stale again.
    static let updateStale = Self(action: .updatingWorkspace, failure: "Can't update the working copy", done: "Updated the working copy", confirm: "Update")
    static let revert = Self(action: .revertingOperation, failure: "Can't revert the operation", done: "Reverted the operation", confirm: "Revert")

    /// What `↓` says in a jj workspace, about the trunk by its name, as in
    /// `main@origin` (decision 148), and what rebasing onto a change from
    /// history says, about it by its bookmark or its change ID, as a rebase
    /// that isn't a pull (decision 151).
    static func rebase(onto destination: String, action: BranchModel.Action = .rebasingOntoTrunk) -> Self {
        Self(action: action, failure: "Can't rebase onto \(destination)", done: "Rebased onto \(destination)", confirm: "Rebase", undo: .the("rebase"))
    }

    /// What deleting a bookmark says, by its name, and what it asks first,
    /// naming the remotes it's deleted from too (decision 151). Deleting
    /// from a remote pushes, so the branch row shows it as a push, and Undo
    /// can't take that back (decision 154).
    static func deleteBookmark(_ bookmark: String, remotes: [String]) -> Self {
        let message: DialogText = if remotes.isEmpty {
            "Its changes stay in history."
        } else {
            "jj deletes it here and on \(JJEdits.listed(remotes)). Its changes stay in history."
        }
        return Self(
            action: remotes.isEmpty ? .deletingBookmark : .deletingFromRemote,
            failure: "Can't delete \(bookmark)",
            done: "Deleted \(bookmark)",
            confirm: "Delete",
            question: (title: "Delete \(bookmark)?", message: message),
            undo: remotes.isEmpty ? Undo(help: "Restore \(bookmark)", done: "Restored \(bookmark)", failure: "Can't restore \(bookmark)") : nil
        )
    }

    /// What making a bookmark on a change from history says, by its name and
    /// the change's ID (decision 158).
    static func createBookmark(_ bookmark: String, on change: String) -> Self {
        Self(
            action: .creatingBookmark,
            failure: "Can't create \(bookmark)",
            done: "Created \(bookmark) on \(change)",
            confirm: "Create",
            undo: Undo(help: "Delete \(bookmark)", done: "Deleted \(bookmark)", failure: "Can't delete \(bookmark)")
        )
    }

    /// What moving a bookmark to a change from history says, by its name and
    /// the change's ID (decision 158).
    static func moveBookmark(_ bookmark: String, to change: String) -> Self {
        Self(
            action: .movingBookmark,
            failure: "Can't move \(bookmark) to \(change)",
            done: "Moved \(bookmark) to \(change)",
            confirm: "Move",
            undo: Undo(help: "Move \(bookmark) back", done: "Moved \(bookmark) back", failure: "Can't move \(bookmark) back")
        )
    }

    /// What tracking a remote's bookmark says, by its name, as in
    /// `main@origin` (decision 148).
    static func track(_ bookmark: String) -> Self {
        Self(
            action: .tracking,
            failure: "Can't track \(bookmark)",
            done: "Tracked \(bookmark)",
            confirm: "Track",
            undo: Undo(help: "Stop tracking \(bookmark)", done: "Stopped tracking \(bookmark)", failure: "Can't stop tracking \(bookmark)")
        )
    }

    /// What starting a new change on one from history says, about it by its
    /// bookmark, as in `main`, or by its change ID (decision 149).
    static func new(on change: String) -> Self {
        Self(action: .startingChange, failure: "Can't start a new change on \(change)", done: "Started a new change on \(change)", confirm: "New Change", undo: .the("new change"))
    }

    /// What editing a change from history says, about it by its change ID
    /// (decision 149).
    static func edit(_ change: String) -> Self {
        Self(
            action: .editingChange,
            failure: "Can't edit \(change)",
            done: "Editing \(change)",
            confirm: "Edit",
            undo: Undo(help: "Stop editing \(change)", done: "Stopped editing \(change)", failure: "Can't stop editing \(change)")
        )
    }

    /// What abandoning a change from history says, about it by its change
    /// ID, and what it asks first when jj deletes bookmarks with it, by
    /// their names (decision 155).
    static func abandon(_ change: String, bookmarks: [String]) -> Self {
        let deleted = bookmarks.count == 1 ? "its bookmark \(bookmarks[0])" : "its bookmarks \(JJEdits.listed(bookmarks))"
        return Self(
            action: .abandoning,
            failure: "Can't abandon \(change)",
            done: "Abandoned \(change)",
            confirm: "Abandon",
            question: bookmarks.isEmpty ? nil : (title: "Abandon \(change)?", message: "jj deletes \(deleted) too."),
            undo: Undo(help: "Restore \(change)", done: "Restored \(change)", failure: "Can't restore \(change)")
        )
    }

    static let discardEverything = Self(
        action: .discarding,
        failure: "Can't discard",
        done: "Discarded every change",
        confirm: "Discard All",
        question: (
            title: "Discard every change in the working copy?",
            message: "Every file goes back to how it is in the parent. jj records the files first, so reverting the operation in the Operation Log brings them back."
        ),
        undo: .the("discard")
    )
}
