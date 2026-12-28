import AgentEngine
import GitCore
import GitRunner
import RepositoryEngine
import SwiftUI

/// What a worktree's window is asking or saying, of which it shows one at a time.
enum RepositoryDialog: Identifiable {
    case message(DialogContent)
    case pull(PullChoice, dismiss: () -> Void)
    case branchChoice(BranchModel.BranchChoice, dismiss: () -> Void)
    case reset(PendingReset, dismiss: () -> Void)
    case ignore(PendingIgnore, dismiss: () -> Void)
    case addRemote(dismiss: () -> Void)
    case credential(dismiss: () -> Void)
    case gitFix(DialogContent)
    case operationLog(dismiss: () -> Void)

    var id: String {
        switch self {
        case .message(let content), .gitFix(let content): content.id
        case .pull: "pull"
        case .branchChoice: "branchChoice"
        case .reset: "reset"
        case .ignore: "ignore"
        case .addRemote: "addRemote"
        case .operationLog: "operationLog"
        case .credential: "credential"
        }
    }

    func dismiss() {
        switch self {
        case .message(let content), .gitFix(let content): content.dismiss()
        case .pull(_, let dismiss), .branchChoice(_, let dismiss), .reset(_, let dismiss), .ignore(_, let dismiss), .addRemote(let dismiss), .operationLog(let dismiss), .credential(let dismiss): dismiss()
        }
    }
}

/// Makes the button that asks an agent about a refusal, when there's a command to
/// ask about and an agent to ask. It's given what failed, what git said, and how to
/// close the refusal's dialog.
typealias GitFixOffer = (_ command: [String]?, _ said: String, _ close: @escaping () -> Void) -> DialogButton?

/// Shows whatever a worktree has to ask or say. One sheet shows all of them, so
/// that two can't get in each other's way: the second waits for the first.
struct RepositoryDialogs: ViewModifier {
    let model: RepositoryModel
    @Environment(AgentProvider.self) private var agents: AgentProvider?

    func body(content: Content) -> some View {
        let dialog = model.dialog(fixingWith: agents?.generation())
        content.sheet(item: Binding {
            dialog
        } set: { newValue in
            if newValue == nil { dialog?.dismiss() }
        }) { dialog in
            Group {
                switch dialog {
                case .message(let content):
                    RepositoryMessageSheet(model: model, agents: agents, shown: content)
                case .pull(let choice, _):
                    PullChoiceSheet(asked: choice, branch: model.branch)
                case .branchChoice(let choice, _):
                    BranchChoiceSheet(asked: choice, branch: model.branch)
                case .reset(let choice, _):
                    ResetChoiceSheet(asked: choice, model: model)
                case .ignore(let choice, _):
                    IgnoreChoiceSheet(asked: choice, changes: model.selectedChanges)
                case .addRemote:
                    AddRemoteSheet(model: model)
                case .credential:
                    CredentialSheet(branch: model.branch)
                case .gitFix(let content):
                    GitFixSheet(model: model.gitFix, agents: agents, shown: content)
                case .operationLog:
                    OperationLogSheet(model: model)
                }
            }
            // For the agent popover under a Fix button's chevron.
            .agentProvider(agents)
        }
    }
}

/// Reads its dialog in its own body, because a sheet's item doesn't update what
/// the sheet shows while its `id` stays the same. A refusal's Fix button then
/// names, and asks, the agent picked from its chevron (decision 91).
private struct RepositoryMessageSheet: View {
    let model: RepositoryModel
    let agents: AgentProvider?
    /// The dialog as it was shown, for while the sheet closes and it's gone.
    let shown: DialogContent

    var body: some View {
        DialogSheet(content: current ?? shown)
    }

    private var current: DialogContent? {
        guard case .message(let content) = model.dialog(fixingWith: agents?.generation()), content.id == shown.id else { return nil }
        return content
    }
}

/// Asks which of the branches on a commit should go. It reads the choice in its own
/// body, so that the switches show what's picked.
private struct BranchChoiceSheet: View {
    /// The question as it was asked, for while the sheet closes and it's gone.
    let asked: BranchModel.BranchChoice
    let branch: BranchModel

    var body: some View {
        DialogSheet(content: branch.dialog(for: branch.branchChoice ?? asked))
    }
}

/// Asks for a remote's name and where it pulls from and pushes to, for a new one
/// or one that's being changed, and shows the commands as they're typed
/// (decision 29).
private struct AddRemoteSheet: View {
    let model: RepositoryModel
    /// What's typed so far, for while the sheet closes and the draft has gone.
    @State private var shown = BranchModel.RemoteDraft()
    @FocusState private var focused: Field?

    private enum Field {
        case name, url, pushURL
    }

    private var draft: BranchModel.RemoteDraft {
        model.branch.remoteDraft ?? shown
    }

    /// One of the draft's fields. Setting it only writes, because reading the draft
    /// while it's being written is a crash.
    private func binding(_ field: WritableKeyPath<BranchModel.RemoteDraft, String>) -> Binding<String> {
        Binding {
            draft[keyPath: field]
        } set: { [branch = model.branch] text in
            branch.remoteDraft?[keyPath: field] = text
        }
    }

    var body: some View {
        DialogSheet(content: model.branch.dialog(for: draft, among: model.remoteNames)) {
            VStack(spacing: 6) {
                row("Name", prompt: "upstream", text: binding(\.name), field: .name)
                row("Pull URL", prompt: "https://github.com/owner/repository.git", text: binding(\.url), field: .url)
                row("Push URL", prompt: "Optional", text: binding(\.pushURL), field: .pushURL)
            }
        }
        .onAppear { focused = .name }
        .onChange(of: model.branch.remoteDraft) { _, new in
            if let new { shown = new }
        }
    }

    private func row(_ title: String, prompt: String, text: Binding<String>, field: Field) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .fontWeight(.medium)
                .frame(width: 64, alignment: .leading)
            TextField(title, text: text, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .focused($focused, equals: field)
        }
        .padding(EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 14))
        .background(DialogColors.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if focused == field {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DialogColors.ink, lineWidth: 1.5)
            }
        }
    }
}

extension RepositoryModel {
    /// What to ask or say now, if anything.
    var dialog: RepositoryDialog? {
        dialog(fixingWith: nil)
    }

    /// What to ask or say now, with a way to ask `setup`'s agent about a refusal
    /// when there's an agent that can be used (decision 63).
    func dialog(fixingWith setup: GenerationSetup?) -> RepositoryDialog? {
        if let content = gitFix.dialog { return .gitFix(content) }
        let fix = gitFixOffer(setup)
        if let checkoutFailure { return .message(dialog(for: checkoutFailure, offering: fix)) }
        if let pendingCommitSwitch { return .message(dialog(for: pendingCommitSwitch)) }
        if let pendingRevert { return .message(dialog(for: pendingRevert)) }
        if let pendingReset { return .reset(pendingReset) { [weak self] in self?.pendingReset = nil } }
        if let pendingCherryPick { return .message(dialog(for: pendingCherryPick)) }
        if let pendingDiscard = selectedChanges.pendingDiscard { return .message(selectedChanges.dialog(for: pendingDiscard)) }
        if let pending = jjEdits.pending { return .message(jjEdits.dialog(for: pending)) }
        if let pendingIgnore = selectedChanges.pendingIgnore { return .ignore(pendingIgnore) { [weak self] in self?.selectedChanges.pendingIgnore = nil } }
        if let dialog = branch.dialog(offering: fix) { return dialog }
        if operationLog != nil { return .operationLog { [weak self] in self?.operationLog = nil } }
        return nil
    }

    private func gitFixOffer(_ setup: GenerationSetup?) -> GitFixOffer {
        { [weak self, worktree] command, said, close in
            guard let setup, let command else { return nil }
            return .agent("Fix", setup.named, choice: AgentChoice(job: .fix, worktree: worktree)) { [weak self] in
                close()
                self?.gitFix.start(command: command, said: said, with: setup)
            }
        }
    }

    /// What going to a commit loses, as the vision asks of destructive operations,
    /// and the ways to save something: pushing the commits first, when git would take
    /// the push, and keeping what they changed, when the branch is going back.
    func dialog(for pending: PendingCommitSwitch) -> DialogContent {
        let commitSwitch = pending.commitSwitch
        let short = commitSwitch.shortCommit
        let cancel = { [weak self] in self?.pendingCommitSwitch = nil; return () }
        // Detaching only loses commits when `HEAD` isn't on a branch to begin with.
        let holders = if case .detaching = commitSwitch.way { "a remote, a branch or a tag" } else { "a remote, another branch or a tag" }
        let lost: DialogText = commitSwitch.lostCount == 1
            ? "1 commit isn't on \(holders), so it would be lost."
            : "\(commitSwitch.lostCount.formatted()) commits aren't on \(holders), so they would be lost."
        let rows = DialogContent.commitRows(pending.commits, total: commitSwitch.lostCount)
        var notes: [DialogText] = ["You can recover \(commitSwitch.lostCount == 1 ? "the commit" : "these commits") with \(code: "git reflog") for a limited time."]
        var terminal: [TerminalLine] = [.command(commitSwitch.arguments)]
        var buttons = [DialogButton.cancel(cancel)]

        switch commitSwitch.way {
        case .detaching:
            let branch = pending.checkout?.branch
            if let branch { terminal = [.command(["switch", branch])] }
            buttons.append(DialogButton(title: "Switch Anyway", kind: .destructive) { [weak self] in self?.confirmCommitSwitch() })
            return DialogContent(
                id: "commitSwitch",
                title: "Switch to \(branch ?? short)?",
                message: .sentences(["You're in detached \(code: "HEAD") state.", lost]),
                cards: rows.isEmpty ? [] : [rows],
                note: .sentences(notes),
                terminal: terminal,
                buttons: buttons,
                dismiss: cancel
            )
        case .movingBranch(let name):
            let name = Ref.shortName(name)
            let push = branch.pushToRun
            // These two skip the push, so they need a line less than the block has room for.
            let room: [TerminalLine] = push == nil ? [] : [.blank]
            buttons.append(DialogButton(title: "Reset Anyway", kind: .destructive, terminal: [.command(commitSwitch.arguments)] + room) { [weak self] in
                self?.confirmCommitSwitch()
            })
            if let keeping = commitSwitch.keepingChanges {
                notes.append("Keep Changes leaves everything since \(code: short) staged.")
                buttons.append(DialogButton(title: "Keep Changes", kind: .partlyDestructive, terminal: [.command(keeping.arguments)] + room) { [weak self] in
                    self?.keepChangesAndConfirmCommitSwitch()
                })
            }
            if let push {
                terminal.insert(.command(push.arguments), at: 0)
                buttons.append(DialogButton(title: "Push, Then Reset", kind: .primary) { [weak self] in self?.pushThenConfirmCommitSwitch() })
            } else if let upstream = branch.status?.branchAheadOfPush.map(Ref.shortName) {
                notes.append("You can't push before resetting because \(code: upstream) has commits that \(code: name) is missing.")
            }
            return DialogContent(
                id: "commitSwitch",
                title: "Reset \(name) to \(short)?",
                message: .sentences(["\(code: name) moves to \(code: short).", lost]),
                cards: rows.isEmpty ? [] : [rows],
                note: .sentences(notes),
                terminal: terminal,
                buttons: buttons,
                dismiss: cancel
            )
        }
    }

    /// What reverting a commit does, and the choice between committing it straight
    /// away and leaving the reversed changes staged (decision 44). It says up front
    /// what git would otherwise refuse or do by surprise.
    func dialog(for revert: CommitRevert) -> DialogContent {
        let short = String(revert.commit.hex.prefix(8))
        let cancel = { [weak self] in self?.pendingRevert = nil; return () }
        let head: DialogText = "\(code: "HEAD")"
        let onto: DialogText = history?.refs.currentBranch.map { "\(code: Ref.shortName($0))" } ?? head

        var sentences: [DialogText] = ["Reverses the changes from \(code: short) on \(onto)."]
        if revert.isMerge {
            let first = String(revert.parents[0].hex.prefix(8))
            let others = revert.parents.dropFirst().map { String($0.hex.prefix(8)) }
            let merged: DialogText = others.count == 1 ? "\(code: others[0])" : "its other parents"
            sentences.append("This reverses the changes from \(merged) relative to the merge's first parent, \(code: first). Git still treats those commits as merged, so merging again won't restore their changes.")
        }
        if !revert.headContains {
            sentences.append("\(code: short) isn't in the history of \(head). Revert it only if the same changes reached this branch another way, such as a cherry-pick.")
        }
        if !revert.canCommit {
            let staged = revert.stagedCount == 1 ? "1 file is staged" : "\(revert.stagedCount.formatted()) files are staged"
            sentences.append("\(staged), and git only commits a revert when nothing is, so this adds the reversed changes to \(revert.stagedCount == 1 ? "it" : "them").")
        }

        var notes: [DialogText] = ["Leave Uncommitted stages the revert and fills in the commit message."]
        if revert.hasCommitHooks {
            notes.append("Git skips pre-commit and commit-msg hooks when it creates a revert commit. To run them, choose Leave Uncommitted, then commit.")
        }

        let way: CommitRevert.Way = revert.canCommit ? .committing : .leavingUncommitted
        // A commit that isn't in `HEAD` is probably a slip, so neither button takes Return.
        let takesReturn = revert.headContains
        return DialogContent(
            id: "revert",
            title: "Revert \(short)?",
            message: .sentences(sentences),
            cards: [[.commit(hash: short, subject: revert.subject)]],
            note: .sentences(notes),
            terminal: [.command(revert.arguments(way))],
            buttons: [
                .cancel(cancel),
                DialogButton(
                    title: "Leave Uncommitted",
                    kind: revert.canCommit ? .secondary : .primary,
                    pressesWithReturn: takesReturn,
                    terminal: [.command(revert.arguments(.leavingUncommitted))]
                ) { [weak self] in
                    self?.confirmRevert(.leavingUncommitted)
                },
                DialogButton(
                    title: "Commit Revert",
                    kind: revert.canCommit ? .primary : .secondary,
                    isEnabled: revert.canCommit,
                    pressesWithReturn: takesReturn,
                    terminal: [.command(revert.arguments(.committing))]
                ) { [weak self] in
                    self?.confirmRevert(.committing)
                },
            ],
            dismiss: cancel
        )
    }

    private func dialog(for failure: CheckoutFailure, offering fix: GitFixOffer) -> DialogContent {
        let close = { [weak self] in self?.checkoutFailure = nil; return () }
        return .refusal(
            id: "checkout",
            title: "Can't check out \(failure.branch)",
            summary: failure.command == nil ? nil : "Nothing changed. Git output is shown below.",
            command: failure.command,
            said: failure.message,
            fix: fix(failure.command, failure.message, close),
            dismiss: close
        )
    }
}

extension CommitSwitch {
    /// The commit, as history shows it.
    var shortCommit: String { String(commit.hex.prefix(8)) }

    /// What a dialog says when this doesn't work.
    var failureTitle: String {
        switch way {
        case .movingBranch(let branch): "Can't reset \(Ref.shortName(branch)) to \(shortCommit)"
        case .detaching: "Can't switch to \(shortCommit)"
        }
    }
}

extension BranchModel {
    /// The button that undoes what stopped on a conflict, in a button's title
    /// case (decision 102), as in Undo Pull or Undo Cherry-Pick, which the
    /// terminal's comment and the note name too.
    static func undoTitle(_ noun: String) -> String {
        "Undo \(noun.capitalized)"
    }

    /// What to ask or say about the branch now, if anything.
    var dialog: RepositoryDialog? {
        dialog(offering: nil)
    }

    /// The same, with a way to ask an agent about a refusal (decision 63).
    func dialog(offering fix: GitFixOffer?) -> RepositoryDialog? {
        // git is waiting for the answer, so it comes before anything else.
        if credentialPrompt != nil { return .credential { [weak self] in self?.answerPrompt(nil) } }
        if let failure { return .message(dialog(for: failure, offering: fix)) }
        if let conflict { return .message(dialog(for: conflict)) }
        if let putBackConflict { return .message(dialog(for: putBackConflict)) }
        if let stashConflict { return .message(dialog(for: stashConflict)) }
        if let pullChoice {
            return .pull(pullChoice) { [weak self] in self?.pullChoice = nil }
        }
        if let pendingAbort { return .message(dialog(forAborting: pendingAbort)) }
        if let forcePush { return .message(dialog(for: forcePush)) }
        if let pendingIntegration { return .message(dialog(for: pendingIntegration)) }
        if let pendingDeletion { return .message(dialog(for: pendingDeletion)) }
        if let remoteRemoval { return .message(dialog(for: remoteRemoval)) }
        if remoteDraft != nil { return .addRemote { [weak self] in self?.remoteDraft = nil } }
        if let branchChoice {
            return .branchChoice(branchChoice) { [weak self] in self?.branchChoice = nil }
        }
        return nil
    }

    private func dialog(for failure: Failure, offering fix: GitFixOffer?) -> DialogContent {
        let summary: DialogText? = failure.summary ?? (failure.command == nil
            ? nil
            : failure.changedNothing ? "Nothing changed. Git output is shown below." : "Git output is shown below.")
        let close = { [weak self] in self?.failure = nil; return () }
        return .refusal(
            id: "failure",
            title: failure.title,
            summary: summary,
            command: failure.command,
            said: failure.message,
            fix: fix?(failure.command, failure.message, close),
            dismiss: close
        )
    }

    /// Which files a pull or a revert stopped on, and what can be done about them.
    private func dialog(for conflict: Conflict) -> DialogContent {
        // A rebase that stopped has detached `HEAD`, so only it can name the branch.
        let name = switch conflict.work {
        case .rebase(let branch): branch.map(Ref.shortName) ?? status.map { Ref.shortName($0.branch) }
        case .merge, .revert, .cherryPick: status.map { Ref.shortName($0.branch) }
        }
        let what = conflict.work.noun
        let started = conflict.startedByPull ? "pull" : what
        let subject: DialogText = name.map { "\(code: $0)" } ?? "The worktree"
        let files = conflict.files.count == 1 ? "1 file" : "\(conflict.files.count.formatted()) files"
        let inConflict: DialogText = conflict.files.isEmpty
            ? "is partway through a \(what)."
            : "is partway through a \(what), with \(files) in conflict."
        var sentences = [subject, inConflict, "You can resolve them here, or undo the \(started)."]
        if conflict.stagedBefore > 0 {
            let staged = conflict.stagedBefore == 1 ? "1 file" : "\(conflict.stagedBefore.formatted()) files"
            sentences.append("Undo also discards the changes in \(staged) staged before the revert.")
        }
        var undo = [conflict.work.abortArguments]
        if let aside = conflict.aside {
            sentences.append("Your uncommitted changes are in the stash \(code: aside.message). Undoing the \(started) puts them back, and so does \(code: ShellCommand.text(ChangesAside.putBackArguments)) once you've finished.")
            undo = aside.undoArguments(stopped: conflict.work) + [ChangesAside.putBackArguments]
        }
        var terminal: [TerminalLine] = []
        if let ran = conflict.ran { terminal += [.ran(ran), .gap] }
        terminal += [.comment("\(Self.undoTitle(started)) runs")] + undo.map(TerminalLine.command)
        let rows = Self.fileRows(conflict.files)
        let leave = { [weak self] in self?.conflict = nil; return () }
        // Resolving is usually what someone wants after a pull, and loses nothing,
        // so Return presses it, and Undo stays a click away (decision 60).
        let resolve = { [weak self] in
            self?.conflict = nil
            self?.showConflicts()
            return ()
        }
        return DialogContent(
            id: "conflict",
            title: "The \(started) stopped on a conflict",
            message: .sentences(sentences),
            cards: rows.isEmpty ? [] : [rows],
            terminal: terminal,
            buttons: [
                // Files that were staged before can't be brought back.
                DialogButton(title: Self.undoTitle(started), kind: conflict.stagedBefore > 0 ? .destructive : .secondary) { [weak self] in
                    self?.undoConflict()
                },
                DialogButton(title: "Resolve", kind: .primary, action: resolve),
            ],
            dismiss: leave
        )
    }

    /// Which files came back with conflicts once uncommitted changes that were set
    /// aside for a move were put back, and what can be done about them (decision 59).
    private func dialog(for conflict: PutBackConflict) -> DialogContent {
        let aside = conflict.aside
        let noun = conflict.noun
        let branch = aside.branch.map(Ref.shortName) ?? "HEAD"
        let operation: DialogText = switch aside.move {
        case .pull: "pulling into \(code: branch)"
        case .merge(let other): "merging \(code: other) into \(code: branch)"
        case .rebase(let other): "rebasing \(code: branch) onto \(code: other)"
        case .cherryPick(let commit): "applying \(code: String(commit.hex.prefix(8))) to \(code: branch)"
        case .reset(let commit): "resetting \(code: branch) to \(code: String(commit.hex.prefix(8)))"
        case .detach(let commit): "switching to \(code: String(commit.hex.prefix(8)))"
        }
        let files = conflict.files.count == 1 ? "1 file" : "\(conflict.files.count.formatted()) files"
        let sentences: [DialogText] = [
            "Restoring your uncommitted changes after \(operation) caused conflicts in \(files).",
            "You can resolve them here, or undo the \(noun).",
        ]
        let note: DialogText? = .sentences([
            "\(Self.undoTitle(noun)) goes back to \(code: String(aside.head.hex.prefix(8))) and puts your changes back as they were, with what you'd staged.",
            "Until you drop it, the stash \(code: aside.message) keeps a copy of them as they were.",
        ])
        let undo = aside.undoArguments(stopped: nil) + [ChangesAside.putBackArguments]
        let terminal: [TerminalLine] = conflict.ran.map(TerminalLine.ran) + [.gap, .comment("\(Self.undoTitle(noun)) runs")] + undo.map(TerminalLine.command)
        let rows = Self.fileRows(conflict.files)
        let leave = { [weak self] in self?.putBackConflict = nil; return () }
        let resolve = { [weak self] in
            self?.putBackConflict = nil
            self?.showConflicts()
            return ()
        }
        return DialogContent(
            id: "putBackConflict",
            title: "Putting your changes back stopped on a conflict",
            message: .sentences(sentences),
            cards: rows.isEmpty ? [] : [rows],
            note: note,
            terminal: terminal,
            buttons: [
                // The stash has everything that was uncommitted, so nothing is lost.
                DialogButton(title: Self.undoTitle(noun), kind: .secondary) { [weak self] in
                    self?.undoPutBack()
                },
                DialogButton(title: "Resolve", kind: .primary, action: resolve),
            ],
            dismiss: leave
        )
    }

    /// Which files came back with conflicts once someone put a stash back, and what
    /// can be done about them (decision 81). It's the dialog of decision 59, for a
    /// stash someone chose rather than one Roga made.
    private func dialog(for conflict: StashConflict) -> DialogContent {
        let isOne = conflict.files.count == 1
        let files = isOne ? "1 file" : "\(conflict.files.count.formatted()) files"
        let conflicts = isOne ? "the conflict" : "the conflicts"
        let sentences: [DialogText] = [
            "Applying \(code: conflict.name) conflicted with \(files) in the worktree.",
            conflict.indexBefore == nil ? "You can resolve \(conflicts) here." : "Resolve \(conflicts) or undo the stash application.",
        ]
        var notes: [DialogText] = []
        if conflict.indexBefore != nil {
            notes.append("Undo restores the affected files to their state before the stash was applied.")
        }
        notes.append(conflict.keeping
            ? "The stash will be kept."
            : "Git keeps the stash when there are conflicts. Delete it from the stash menu after resolving \(conflicts).")
        let rows = Self.fileRows(conflict.files)
        let leave = { [weak self] in self?.stashConflict = nil; return () }
        let resolve = { [weak self] in
            self?.stashConflict = nil
            self?.showConflicts()
            return ()
        }
        var buttons: [DialogButton] = []
        if conflict.indexBefore != nil {
            buttons.append(DialogButton(title: "Undo", kind: .secondary) { [weak self] in self?.undoStashConflict() })
        }
        buttons.append(DialogButton(title: "Resolve", kind: .primary, action: resolve))
        return DialogContent(
            id: "stashConflict",
            title: "Stash application has conflicts",
            message: .sentences(sentences),
            cards: rows.isEmpty ? [] : [rows],
            note: .sentences(notes),
            terminal: [.ran(conflict.ran)],
            buttons: buttons,
            dismiss: leave
        )
    }

    /// Files in a card, as many as a dialog lists.
    private static func fileRows(_ files: [String]) -> [DialogRow] {
        var rows = files.prefix(DialogContent.listLimit).map(DialogRow.name)
        if files.count > DialogContent.listLimit {
            rows.append(.more("and \((files.count - DialogContent.listLimit).formatted()) more"))
        }
        return rows
    }

    /// What aborting loses, as the vision asks of destructive operations, and the
    /// command. git aborts a revert by taking everything staged back to `HEAD`,
    /// which includes anything that was staged before the revert began.
    private func dialog(forAborting work: StoppedWork) -> DialogContent {
        let what = work.noun
        let cancel = { [weak self] in self?.pendingAbort = nil; return () }
        var message: DialogText = "Aborting restores the state before the \(what) and discards any conflict resolutions."
        var cards: [[DialogRow]] = []
        var note: DialogText?
        if case .revert = work {
            message = "Aborting resets staged files to \(code: "HEAD") in the index and worktree. This discards changes staged before the revert and any conflict resolutions."
            let staged = stagedFiles()
            if staged > 0 {
                cards = [[staged == 1 ? .fact("1 staged file", "goes back to HEAD") : .fact("\(staged.formatted()) staged files", "go back to HEAD")]]
            }
            note = "If a staged file has changed since it was staged, git refuses, and nothing changes."
        }
        return DialogContent(
            id: "abort",
            title: "Abort the \(what)?",
            message: message,
            cards: cards,
            note: note,
            terminal: [.command(work.abortArguments)],
            buttons: [
                .cancel(cancel),
                .init(title: "Abort \(what)", kind: .destructive) { [weak self] in self?.confirmAbort() },
            ],
            dismiss: cancel
        )
    }

    /// What a force push overwrites, as the vision asks of destructive operations.
    private func dialog(for push: ForcePush) -> DialogContent {
        let cancel = { [weak self] in self?.forcePush = nil; return () }
        let message: DialogText
        let note: DialogText
        if push.count > 0 {
            let commits = push.count == 1 ? "1 commit" : "\(push.count.formatted()) commits"
            message = "This replaces \(code: push.remoteBranch) with \(code: push.branch), removing \(commits) from the remote branch."
        } else {
            message = "This replaces \(code: push.remoteBranch) with \(code: push.branch). All remote commits are already in \(code: push.branch)."
        }
        // For a renamed branch, git only looks at which commit the remote branch
        // is on. Whether the branch has had those commits is already known.
        let isRenamed = if case .forceFormerName = push.push { true } else { false }
        note = push.count > 0 && !isRenamed
            ? "Git rejects the force push if \(code: push.remoteBranch) has commits that \(code: push.branch) has never contained."
            : "Git rejects the force push if \(code: push.remoteBranch) differs from your local remote-tracking branch."
        let rows = DialogContent.commitRows(push.commits, total: push.count)
        return DialogContent(
            id: "forcePush",
            title: "Force push \(push.branch)?",
            message: message,
            cards: rows.isEmpty ? [] : [rows],
            note: note,
            terminal: [.command(push.push.arguments)],
            buttons: [
                .cancel(cancel),
                .init(title: "Force push", kind: .destructive) { [weak self] in self?.confirmForcePush() },
            ],
            dismiss: cancel
        )
    }

    /// What removing a remote takes with it. The remote itself doesn't change, and
    /// nothing stops someone adding it back, but which branches used it would be gone.
    func dialog(for removal: RemoteRemoval) -> DialogContent {
        let cancel = { [weak self] in self?.remoteRemoval = nil; return () }
        var sentences: [DialogText] = ["This removes \(code: removal.name) from this repository. Nothing changes on the remote itself."]
        switch removal.branchCount {
        case 0: break
        case 1: sentences.append("This also removes the local remote-tracking branch. Add the remote again and fetch to restore it.")
        default: sentences.append("This also removes the \(removal.branchCount.formatted()) local remote-tracking branches. Add the remote again and fetch to restore them.")
        }
        var rows: [DialogRow] = []
        if !removal.branches.isEmpty {
            rows.append(.heading(removal.branches.count == 1 ? "This branch stops pushing and pulling there" : "These branches stop pushing and pulling there", isLost: false))
            rows += removal.branches.prefix(DialogContent.listLimit).map(DialogRow.name)
            if removal.branches.count > DialogContent.listLimit {
                rows.append(.more("and \((removal.branches.count - DialogContent.listLimit).formatted()) more"))
            }
        }
        return DialogContent(
            id: "remoteRemoval",
            title: "Remove \(removal.name)?",
            message: .sentences(sentences),
            cards: rows.isEmpty ? [] : [rows],
            terminal: [.command(RepositorySession.removeRemoteArguments(removal.name))],
            buttons: [
                .cancel(cancel),
                .init(title: "Remove", kind: .destructive) { [weak self] in self?.confirmRemoteRemoval() },
            ],
            dismiss: cancel
        )
    }

    /// What adding a remote runs, which fills in as it's typed. Its note is always
    /// there and its commands have a height of their own, because a sheet can't
    /// change size and URLs can be long.
    func dialog(for draft: RemoteDraft, among remotes: [String]) -> DialogContent {
        if let edit = draft.edit { return dialog(for: edit, among: remotes) }
        let cancel = { [weak self] in self?.remoteDraft = nil; return () }
        let remote = draft.remote
        let note: DialogText = switch remote.problem(among: remotes) {
        case .nameTaken: "\(code: remote.name) is already a remote."
        case .badName: "A remote's name can't have spaces or start with a hyphen."
        case .badURL: "A URL can't start with a hyphen."
        case nil: "Without a push URL, pushes go to the pull URL."
        }
        let shown = NewRemote(name: remote.name.isEmpty ? "name" : remote.name, url: remote.url.isEmpty ? "url" : remote.url, pushURL: remote.pushURL)
        let terminal = shown.commands.map(TerminalLine.command) + [.command(RepositorySession.fetchArguments(from: shown.name))]
        return DialogContent(
            id: "addRemote",
            title: "Add a remote",
            message: "This adds a remote to the repository and fetches its branches.",
            note: note,
            terminal: terminal,
            terminalHeight: Self.addRemoteCommandsHeight,
            buttons: [
                .cancel(cancel),
                .init(title: "Add remote", kind: .primary, isEnabled: remote.canBeAdded(among: remotes) && !isBusy) { [weak self] in
                    self?.addDraftedRemote(among: remotes)
                },
            ],
            dismiss: cancel
        )
    }

    /// Five lines, which is both URLs wrapped once and the fetch. Longer ones scroll.
    private static let addRemoteCommandsHeight: CGFloat = 120

    /// What changing a remote runs, which fills in as it's typed: only what
    /// changes, and a fetch when it's to fetch from somewhere else. A remote
    /// in a repository jj shares is renamed by jj.
    private func dialog(for edit: RemoteEdit, among remotes: [String]) -> DialogContent {
        let cancel = { [weak self] in self?.remoteDraft = nil; return () }
        let note: DialogText = switch edit.problem(among: remotes) {
        case .nameTaken: "\(code: edit.name) is already a remote."
        case .badName: "A remote's name can't have spaces or start with a hyphen."
        case .badURL: "A URL can't start with a hyphen."
        case nil: Self.credentialsNote(for: edit.remote) ?? "Without a push URL, pushes go to the pull URL."
        }
        var terminal: [TerminalLine] = []
        if let rename = edit.renameArguments {
            terminal.append(session.location.isJJ
                ? .program(ProgramCommand("jj", RepositorySession.jjRenameRemoteArguments(edit.remote.name, to: edit.name)))
                : .command(rename))
        }
        terminal += edit.urlCommands.map(TerminalLine.command)
        if edit.changesURL { terminal.append(.command(RepositorySession.fetchArguments(from: edit.name))) }
        if terminal.isEmpty { terminal = [.comment("Nothing to change yet")] }
        return DialogContent(
            id: "editRemote",
            title: "Edit \(edit.remote.name)",
            message: "This changes the remote's name and URLs in this repository. Nothing changes on the remote itself.",
            note: note,
            terminal: terminal,
            terminalHeight: Self.addRemoteCommandsHeight,
            buttons: [
                .cancel(cancel),
                .init(title: "Save", kind: .primary, isEnabled: edit.canBeSaved(among: remotes) && !isBusy) { [weak self] in
                    self?.saveDraftedEdit(among: remotes)
                },
            ],
            dismiss: cancel
        )
    }

    /// What happens to a user name and password saved in a remote's URL, which
    /// the fields leave out so that they stay off the screen.
    private static func credentialsNote(for remote: RemoteSetup) -> DialogText? {
        let fields: [(String, String?)] = [("pull URL", remote.url), ("push URL", remote.pushURL)]
        let saved = fields.compactMap { field, url in url.flatMap { RemoteAddress.credentials(in: $0) }.map { (field, $0) } }
        guard let (field, credentials) = saved.first else { return nil }
        return switch credentials {
        case .userName: "Changing the \(field) drops the user name saved in it."
        case .userNameAndPassword: "Changing the \(field) drops the user name and password saved in it."
        }
    }

    /// What a deletion loses, as the vision asks of destructive operations, and the
    /// command, since it can't be taken back from here.
    private func dialog(for pending: PendingDeletion) -> DialogContent {
        let deletion = pending.deletion
        let cancel = { [weak self] in self?.pendingDeletion = nil; return () }
        var sentences: [DialogText] = []
        let title: String
        if case .remote(let remote, let branch) = deletion.place {
            title = "Delete \(branch) from \(remote)?"
            sentences.append("The branch will be deleted from \(code: remote) for everyone.")
        } else {
            title = "Delete \(deletion.shortName)?"
        }
        switch deletion.lostCount {
        case 0: sentences.append("Its commits are all on other branches or tags, so none are lost.")
        case 1: sentences.append("Deleting this branch leaves 1 commit without a branch or tag.")
        default: sentences.append("Deleting this branch leaves \(deletion.lostCount.formatted()) commits without a branch or tag.")
        }
        let rows = DialogContent.commitRows(pending.commits, total: deletion.lostCount)
        return DialogContent(
            id: "deletion",
            title: title,
            message: .sentences(sentences),
            cards: rows.isEmpty ? [] : [rows],
            note: .stayingCheckedOut(pending.checkedOut),
            terminal: [.command(deletion.arguments)],
            buttons: [
                .cancel(cancel),
                // Only history's menu gets here with something that loses nothing, where
                // the same Delete… asks about everything.
                .init(title: "Delete", kind: deletion.asksFirst ? .destructive : .primary) { [weak self] in self?.confirmDeletion() },
            ],
            dismiss: cancel
        )
    }

    /// Asks which of several branches should go. Everything stays where it is
    /// while the switches flip, because a sheet can't change size.
    func dialog(for choice: BranchChoice) -> DialogContent {
        let cancel = { [weak self] in self?.branchChoice = nil; return () }
        let deletion = choice.deletion
        let staying = deletion.branches.filter { !choice.picked.contains($0.ref) }
        // On one commit, any branch that stays keeps them all. On different
        // commits, they can be on any of the ones that stay.
        let keeper: String? = if case .onCommit = choice.kind {
            staying.first?.shortName
        } else {
            staying.count == 1 ? staying[0].shortName : "the branches switched off"
        }
        let commits = DialogContent.commitRows(
            choice.commits,
            total: deletion.lostCount,
            losing: choice.lostCount,
            stayingOn: keeper
        )
        var message: DialogText?
        var button = "Delete"
        if case .mergedOnRemotes(let main) = choice.kind {
            message = .ofDeletingMergedBranches(into: main, from: choice.remotes, someMayBeInUse: choice.someMayBeInUse)
            // A long list scrolls, so what's on can be out of sight.
            switch choice.deletions.count {
            case 0: break
            case 1: button = "Delete 1 Branch"
            case let count: button = "Delete \(count.formatted()) Branches"
            }
        }
        return DialogContent(
            id: "branchChoice",
            title: choice.title,
            message: message,
            switches: deletion.branches.enumerated().map { index, branch in
                let others = deletion.branches.filter { $0.ref != branch.ref }
                let detail: DialogText = switch choice.kind {
                case .mergedOnRemotes(let main):
                    .ofDeletingMergedBranch(branch, into: main)
                case _ where branch.place != .local:
                    .ofDeletingRemoteBranch(branch)
                case .onCommit:
                    .ofDeletingBranch(losing: 0, losingWithItsRemoteBranch: deletion.lostCount, remoteBranch: others.count == 1 ? others[0] : nil)
                case .merged(let main) where deletion.lostCount == 0:
                    "Its commits are all in \(code: main)."
                case .merged, .folder, .picked:
                    .ofDeletingOneOf(branch.ref, in: deletion)
                }
                return DialogSwitch(
                    title: "\(code: branch.shortName)",
                    detail: detail,
                    isOn: choice.picked.contains(branch.ref),
                    // There's any number of these, so they go by their place in the list.
                    key: index < 9 ? Character(String(index + 1)) : nil,
                    help: "Delete \(branch.shortName)"
                ) { [weak self] in
                    self?.branchChoice?.flip(branch.ref)
                }
            },
            cardsAfterSwitches: commits.isEmpty ? [] : [commits],
            note: .sentences([
                deletion.main.map { "\(code: $0.shortName) is the main branch and will be kept." },
                .stayingCheckedOut(deletion.checkedOut.map(\.shortName)),
            ].compactMap(\.self)),
            terminal: BranchDeletion.commands(deleting: choice.deletions).map(TerminalLine.command),
            terminalRoom: BranchDeletion.commands(deleting: deletion.branches).map(TerminalLine.command),
            buttons: [
                .cancel(cancel),
                .init(title: button, kind: choice.isDestructive ? .destructive : .primary, isEnabled: !choice.deletions.isEmpty) { [weak self] in
                    self?.confirmBranchChoice()
                },
            ],
            dismiss: cancel
        )
    }

    /// Asks whether to rebase or merge. The command and the button follow what's
    /// picked, and remembering it adds the line that writes to the git config.
    func dialog(for choice: PullChoice) -> DialogContent {
        let cancel = { [weak self] in self?.pullChoice = nil; return () }
        let theirs = choice.behind == 1 ? "1 commit" : "\(choice.behind.formatted()) commits"
        // Remembering adds a line, and the sheet has to have room for it.
        var terminal: [TerminalLine] = [.command(choice.pick.arguments), .blank]
        if choice.remembers, let remember = choice.pick.rememberArguments {
            terminal = [.command(remember), .command(choice.pick.arguments)]
        }
        return DialogContent(
            id: "pull",
            title: "Pull \(theirs) into \(choice.branch)",
            message: "\(code: choice.branch) is \(choice.ahead.formatted()) ahead and \(choice.behind.formatted()) behind \(code: choice.upstream). Choose how to combine their commits.",
            terminal: terminal,
            buttons: [
                .cancel(cancel),
                .init(title: choice.pick == .rebase ? "Rebase" : "Merge", kind: .primary) { [weak self] in
                    self?.confirmPull()
                },
            ],
            dismiss: cancel
        )
    }
}

extension WorktreeDeletionModel {
    /// What to ask or say now, if anything.
    var dialog: DialogContent? {
        if let failure {
            return .refusal(
                id: "worktreeFailure",
                title: failure.title,
                summary: failure.summary.map { DialogText(stringLiteral: $0) },
                command: failure.command,
                said: failure.said,
                note: failure.note.map { DialogText(stringLiteral: $0) }
            ) { [weak self] in
                self?.failure = nil
            }
        }
        return pending.map(dialog)
    }

    /// What's lost whatever anyone chooses, how far to go, what that loses, and the
    /// commands, since this can't be taken back from here. Everything stays where it
    /// is while the switches flip, because a sheet can't change size.
    func dialog(for pending: Pending) -> DialogContent {
        let choice = pending.choice
        let deletion = pending.deletion
        let cancel = { [weak self] in self?.pending = nil; return () }

        var facts: [DialogRow] = []
        if deletion.uncommittedFiles > 0 {
            facts.append(deletion.uncommittedFiles == 1
                ? .fact("1 uncommitted file", "will be deleted")
                : .fact("\(deletion.uncommittedFiles.formatted()) uncommitted files", "will be deleted"))
        }
        if deletion.ignoredCount > 0 {
            let others = deletion.ignoredCount - deletion.ignored.count
            let names = deletion.ignored.joined(separator: ", ")
            facts.append(.fact("Ignored files", names + (others > 0 ? " and \(others.formatted()) more" : "")))
        }
        // The words above the card only speak for what's certainly lost.
        let losesSomething = !facts.isEmpty
        // A jj workspace's changed files stay in its working copy's change
        // (decision 146).
        if deletion.keptFiles > 0 {
            facts.append(deletion.keptFiles == 1
                ? .fact("1 changed file", "stays in the working copy's change")
                : .fact("\(deletion.keptFiles.formatted()) changed files", "stay in the working copy's change"))
        }
        if !deletion.submodules.isEmpty {
            let others = deletion.submoduleCount - deletion.submodules.count
            let names = deletion.submodules.joined(separator: ", ")
            facts.append(.fact(deletion.submoduleCount == 1 ? "Submodule" : "Submodules", names + (others > 0 ? " and \(others.formatted()) more" : "")))
        }

        var sentences: [DialogText] = []
        if deletion.isLocked {
            sentences.append(deletion.jjWorkspace == nil
                ? "This worktree is locked and may still be in use. Deleting it requires two force flags."
                : "This workspace is locked and may still be in use. Removing its Git worktree requires two force flags.")
        }
        if deletion.hasSubmodules {
            // The lock's sentence has already said it's forced.
            sentences.append(deletion.isLocked
                ? "Force-deleting also removes the submodules and any changes stored only in this worktree."
                : "Deleting a worktree with submodules requires force. Any changes stored only in its submodules will be lost.")
        }
        if losesSomething { sentences.append("The listed files will be deleted.") }

        var switches: [DialogSwitch] = []
        if let branch = choice.branch {
            switches.append(DialogSwitch(
                title: "Also delete \(code: branch.shortName)",
                detail: .ofDeletingBranch(
                    losing: choice.deletion(for: .worktreeAndBranch).lostCount,
                    losingWithItsRemoteBranch: choice.deletion(for: .everything).lostCount,
                    remoteBranch: choice.remoteBranch
                ),
                isOn: pending.scope.deletesBranch,
                key: "b",
                help: "Also delete \(branch.shortName)"
            ) { [weak self] in
                self?.pending?.scope.deletesBranch.toggle()
            })
        }
        if let remoteBranch = choice.remoteBranch {
            switches.append(DialogSwitch(
                title: "Also delete \(code: remoteBranch.shortName)",
                detail: .ofDeletingRemoteBranch(remoteBranch),
                isOn: pending.scope.deletesRemoteBranch,
                key: "r",
                help: "Also delete \(remoteBranch.shortName)"
            ) { [weak self] in
                self?.pending?.scope.deletesRemoteBranch.toggle()
            })
        }

        let commits = DialogContent.commitRows(
            pending.commits,
            total: choice.deletion(for: choice.widest).lostCount,
            losing: deletion.lostCount,
            stayingOn: pending.scope.deletesBranch ? choice.remoteBranch?.shortName : choice.branch?.shortName
        )
        return DialogContent(
            id: "worktreeDeletion",
            title: pending.title,
            message: .sentences(sentences),
            cards: facts.isEmpty ? [] : [facts],
            switches: switches,
            cardsAfterSwitches: commits.isEmpty ? [] : [commits],
            note: deletion.lockReason.map { "Lock reason · \($0)" },
            terminal: deletion.steps.map(TerminalLine.init),
            terminalRoom: choice.deletion(for: choice.widest).steps.map(TerminalLine.init),
            buttons: [
                .cancel(cancel),
                .init(title: deletion.isLocked || deletion.hasSubmodules ? "Delete Anyway" : "Delete", kind: deletion.asksFirst ? .destructive : .primary) { [weak self] in self?.confirm() },
            ],
            dismiss: cancel
        )
    }
}

extension TerminalLine {
    /// A command a worktree's deletion runs, as it's typed.
    init(_ step: WorktreeDeletion.Step) {
        switch step {
        case .git(let arguments): self = .command(arguments)
        case .jj(let arguments): self = .program(ProgramCommand("jj", arguments))
        }
    }
}

extension DialogText {
    /// What a switch for deleting a branch says, which is true whatever the other
    /// switch says.
    ///
    /// - Parameters:
    ///   - losing: How many commits go if only the branch does.
    ///   - losingWithItsRemoteBranch: How many go if its remote branch does too.
    static func ofDeletingBranch(losing: Int, losingWithItsRemoteBranch: Int, remoteBranch: BranchDeletion?) -> DialogText {
        if losing == 1 { return "1 commit isn't on any other branch or tag." }
        if losing > 1 { return "\(losing.formatted()) commits aren't on any other branch or tag." }
        if losingWithItsRemoteBranch > 0, let remoteBranch { return "Its commits are also on \(code: remoteBranch.shortName)." }
        return "Its commits are all on other branches or tags."
    }

    /// What a switch says for one of several branches on different commits:
    /// how many commits only it has, or else whether some of its commits are on
    /// no branch outside the dialog, which go if the others with them go too.
    static func ofDeletingOneOf(_ ref: String, in deletion: CommitBranchesDeletion) -> DialogText {
        let only = deletion.lostCount(onlyBy: ref)
        if only == 1 { return "1 commit isn't on any other branch or tag." }
        if only > 1 { return "\(only.formatted()) commits aren't on any other branch or tag." }
        if deletion.lostCount(sharedBy: ref) > 0 { return "Some of its commits are only on branches in this list." }
        return "Its commits are all on other branches or tags."
    }

    /// What the dialog for the merged branches that only remotes have says above its
    /// switches, which is true whatever they say.
    ///
    /// - Parameter someMayBeInUse: Whether someone may still be using some of the
    ///   branches, whose switches start off.
    static func ofDeletingMergedBranches(into main: String, from remotes: [String], someMayBeInUse: Bool) -> DialogText? {
        .sentences([
            "Their commits are all in \(code: main).",
            remotes.count == 1
                ? "The branches will be deleted from \(code: remotes[0]) for everyone."
                : "The branches will be deleted from their remotes for everyone.",
            someMayBeInUse ? "Branches that may still be in use start switched off." : nil,
        ].compactMap(\.self))
    }

    /// What a switch says for one of those branches: whose its latest commit is, or
    /// that it's only a name for one of the main branch's own.
    static func ofDeletingMergedBranch(_ branch: BranchDeletion, into main: String, now: Date = Date()) -> DialogText {
        guard let commit = branch.lastCommit else { return .ofDeletingRemoteBranch(branch) }
        let when = commit.date.map { RefDates.relative($0, now: now) }
        if commit.isOnMain { return "Points to a commit on \(code: main)\(when.map { " from " + $0 } ?? "")" }
        return "Last commit\(when.map { " " + $0 } ?? "") by \(commit.isYours ? "you" : commit.author)"
    }

    /// What a switch for deleting a remote branch says.
    static func ofDeletingRemoteBranch(_ deletion: BranchDeletion) -> DialogText {
        if case .remote(let remote, _) = deletion.place {
            return "The branch will be deleted from \(code: remote) for everyone."
        }
        return "The remote is no longer configured. This removes the local remote-tracking branch."
    }
}
