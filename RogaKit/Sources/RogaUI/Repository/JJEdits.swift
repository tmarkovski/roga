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
/// on, it asks, because jj then refuses to run in that workspace until its
/// files are updated, and an agent working there would be stopped.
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
    }

    /// An edit that's waiting for a yes.
    struct Pending {
        /// The edits it runs, one after another.
        var edits: [JJEdit]
        var words: Words
        /// The workspaces it would leave stale, by name.
        var workspaces: [String]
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

    /// Runs an edit, first asking when it would leave other workspaces stale,
    /// or when its words have a question.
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
        start(edits, words, asking: true, then: then, finally: finally, starting: starting)
    }

    /// Goes ahead with the edit that's waiting.
    func confirm() {
        guard let pending else { return }
        self.pending = nil
        guard canRun else { return pending.finally() }
        start(pending.edits, pending.words, asking: false, then: pending.then, finally: pending.finally, starting: pending.starting)
    }

    func cancel() {
        let finally = pending?.finally
        pending = nil
        finally?()
    }

    private func start(_ edits: [JJEdit], _ words: Words, asking: Bool, then: @escaping () async -> Void, finally: @escaping () -> Void, starting: @escaping () -> Void) {
        branch.run(words.action, failure: words.failure, changesNothing: true) { [self, session, worktree] in
            var waits = false
            defer { if !waits { finally() } }
            if asking {
                // Not knowing isn't a reason to stop: jj itself says nothing
                // about it.
                var stale: [String] = []
                for edit in edits {
                    for name in (try? await session.workspacesLeftStale(by: edit, in: worktree)) ?? [] where !stale.contains(name) {
                        stale.append(name)
                    }
                }
                if !stale.isEmpty || words.question != nil {
                    pending = Pending(edits: edits, words: words, workspaces: stale, then: then, finally: finally, starting: starting)
                    waits = true
                    return nil
                }
            }
            starting()
            for edit in edits {
                try await session.run(edit, in: worktree)
            }
            await then()
            return words.done
        }
    }

    /// The question for an edit that's waiting.
    func dialog(for pending: Pending) -> DialogContent {
        let names = pending.workspaces
        var sentences: [DialogText] = []
        if let question = pending.words.question {
            sentences.append(question.message)
        }
        if !names.isEmpty {
            let listed = Self.listed(names)
            let whose = names.count == 1 ? "\(listed)'s working copy is" : "The working copies of \(listed) are"
            let there = names.count == 1 ? "in that workspace" : "in those workspaces"
            sentences.append("\(whose) on top of the change this rewrites, so jj will move \(names.count == 1 ? "it" : "them") onto the new one.")
            sentences.append("Until \(code: "jj workspace update-stale") runs \(there), jj refuses to run there, and an agent working there would stop. Files on disk stay as they are.")
        }
        let title = pending.words.question?.title
            ?? (names.count == 1 ? "Leave \(names[0]) stale?" : "Leave \(names.count) workspaces stale?")
        let cancel = { [weak self] in self?.cancel(); return () }
        return DialogContent(
            id: "jjEdit",
            title: title,
            message: .sentences(sentences),
            terminal: pending.edits.map { .program(ProgramCommand("jj", $0.shownArguments)) },
            buttons: [
                .cancel(cancel),
                DialogButton(
                    title: pending.words.confirm,
                    kind: [.discarding, .deletingBookmark, .deletingFromRemote].contains(pending.words.action) ? .destructive : .primary,
                    pressesWithReturn: names.isEmpty
                ) { [weak self] in self?.confirm() },
            ],
            dismiss: cancel
        )
    }

    /// Names in a sentence, as in `origin and backup`.
    nonisolated static func listed(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }
}

extension JJEdits.Words {
    static let squash = Self(action: .squashing, failure: "Can't squash into the parent", done: "Squashed into the parent", confirm: "Squash")
    static let split = Self(action: .splitting, failure: "Can't split", done: "Split into a change of its own", confirm: "Split")
    static let discard = Self(action: .discarding, failure: "Can't discard", done: "Discarded", confirm: "Discard")
    static let describe = Self(action: .describing, failure: "Can't describe the change", done: "Described", confirm: "Describe")
    static let commit = Self(action: .committing, failure: "Can't commit", done: "Committed", confirm: "Commit")
    static let new = Self(action: .startingChange, failure: "Can't start a new change", done: "Started a new change", confirm: "New Change")
    static let updateStale = Self(action: .updatingWorkspace, failure: "Can't update the working copy", done: "Updated the working copy", confirm: "Update")
    static let revert = Self(action: .revertingOperation, failure: "Can't revert the operation", done: "Reverted the operation", confirm: "Revert")

    /// What `↓` says in a jj workspace, about the trunk by its name, as in
    /// `main@origin` (decision 148), and what rebasing onto a change from
    /// history says, about it by its bookmark or its change ID, as a rebase
    /// that isn't a pull (decision 151).
    static func rebase(onto destination: String, action: BranchModel.Action = .rebasingOntoTrunk) -> Self {
        Self(action: action, failure: "Can't rebase onto \(destination)", done: "Rebased onto \(destination)", confirm: "Rebase")
    }

    /// What deleting a bookmark says, by its name, and what it asks first,
    /// naming the remotes it's deleted from too (decision 151). Deleting
    /// from a remote pushes, so the branch row shows it as a push.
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
            question: (title: "Delete \(bookmark)?", message: message)
        )
    }

    /// What tracking a remote's bookmark says, by its name, as in
    /// `main@origin` (decision 148).
    static func track(_ bookmark: String) -> Self {
        Self(action: .tracking, failure: "Can't track \(bookmark)", done: "Tracked \(bookmark)", confirm: "Track")
    }

    /// What starting a new change on one from history says, about it by its
    /// bookmark, as in `main`, or by its change ID (decision 149).
    static func new(on change: String) -> Self {
        Self(action: .startingChange, failure: "Can't start a new change on \(change)", done: "Started a new change on \(change)", confirm: "New Change")
    }

    /// What editing a change from history says, about it by its change ID
    /// (decision 149).
    static func edit(_ change: String) -> Self {
        Self(action: .editingChange, failure: "Can't edit \(change)", done: "Editing \(change)", confirm: "Edit")
    }
    static let discardEverything = Self(
        action: .discarding,
        failure: "Can't discard",
        done: "Discarded every change",
        confirm: "Discard All",
        question: (
            title: "Discard every change in the working copy?",
            message: "Every file goes back to how it is in the parent. jj records the files first, so reverting the operation in the Operation Log brings them back."
        )
    )
}
