import GitCore
import RepositoryEngine
import SwiftUI

/// Moving the branch to a commit, while someone chooses whether to keep the
/// changes (decision 185). Double-clicking a commit always keeps uncommitted
/// changes, so this is where they can be discarded.
struct PendingReset: Equatable {
    var commitSwitch: CommitSwitch
    var subject: String?
    /// The newest commits it loses, if they aren't kept as changes.
    var commits: [ListedCommit]
    /// How many files have uncommitted changes.
    var uncommittedFiles: Int
    /// Whether git couldn't list the uncommitted files, so there may be some
    /// that discarding would throw away.
    var filesAreUnknown: Bool
    /// What's picked so far. This lives with the question rather than in the view,
    /// so that a button reads it when it's pressed.
    var mode: ResetMode

    init(commitSwitch: CommitSwitch, subject: String?, commits: [ListedCommit], uncommittedFiles: Int, filesAreUnknown: Bool = false) {
        self.commitSwitch = commitSwitch
        self.subject = subject
        self.commits = commits
        self.uncommittedFiles = uncommittedFiles
        self.filesAreUnknown = filesAreUnknown
        mode = commitSwitch.goesBack ? .soft : .keep
    }

    /// Whether there are uncommitted changes, or may be.
    private var mayHaveUncommittedChanges: Bool { uncommittedFiles > 0 || filesAreUnknown }

    /// What can be picked: keeping the changes, then discarding them. Going back
    /// keeps the commits' changes too, staged. Across a branch that has diverged,
    /// staging those would also undo whatever's on the other side, so the choice
    /// is only about uncommitted changes, and with none there isn't one.
    var modes: [ResetMode] {
        if commitSwitch.goesBack { return [.soft, .hard] }
        return mayHaveUncommittedChanges ? [.keep, .hard] : [.keep]
    }

    /// Picks the way `step` rows from what's picked, staying where it is at either end.
    mutating func move(by step: Int) {
        guard let index = modes.firstIndex(of: mode), modes.indices.contains(index + step) else { return }
        mode = modes[index + step]
    }

    /// Whether what's picked can't be brought back.
    var isDestructive: Bool {
        switch mode {
        case .keep: commitSwitch.lostCount > 0
        case .soft: false
        case .hard: commitSwitch.lostCount > 0 || mayHaveUncommittedChanges
        }
    }

    /// Whether what's picked gives up commits, but saves what they changed.
    var isPartlyDestructive: Bool {
        mode == .soft && commitSwitch.lostCount > 0
    }

    /// The name of a way's row.
    func title(_ mode: ResetMode) -> String {
        switch mode {
        case .soft: "Keep changes"
        case .keep: "Keep uncommitted changes"
        case .hard: commitSwitch.goesBack ? "Discard changes" : "Discard uncommitted changes"
        }
    }

    /// What a way does to the commits and the files.
    func summary(_ mode: ResetMode) -> String {
        let taken = commitSwitch.takenOff ?? .init(commits: 0, files: 0)
        let commits = taken.commits == 1 ? "1 commit" : "\(taken.commits.formatted()) commits"
        switch mode {
        case .soft:
            return taken.commits == 1
                ? "Turns 1 commit into staged changes. Your files don't change."
                : "Squashes \(commits) into one set of staged changes. Your files don't change."
        case .keep:
            return "Files change to match this commit, and your uncommitted changes stay."
        case .hard where commitSwitch.goesBack:
            let files = taken.files == 1 ? "1 file" : "\(taken.files.formatted()) files"
            return [
                taken.files == 0 ? "Discards \(commits)." : "Discards \(commits) with changes to \(files).",
                whereTheCommitsStay,
                filesAreUnknown ? "Any uncommitted changes are lost." : uncommittedFiles > 0 ? "Your uncommitted changes are lost." : nil,
            ].compactMap(\.self).joined(separator: " ")
        case .hard:
            return "Files change to match this commit, and your uncommitted changes are lost."
        }
    }

    /// Where the commits that come off the branch still are, or nil when some of
    /// them are nowhere else, which the dialog's message says.
    private var whereTheCommitsStay: String? {
        guard let taken = commitSwitch.takenOff, commitSwitch.lostCount == 0 else { return nil }
        let they = taken.commits == 1 ? "The commit is" : "The commits are"
        return switch taken.holder {
        case .remote(let name): "\(they) still on \(name)."
        case .remotes: "\(they) still on a remote."
        case nil: "\(they) still on another branch or a tag."
        }
    }
}

/// Asks whether to keep the changes, with a row for each way, and shows the exact
/// command for what's picked (decision 29). The up and down arrow keys pick, and
/// Return runs it unless it can't be brought back. With nothing to choose, there
/// are no rows.
struct ResetChoiceSheet: View {
    /// The question as it was asked, for while the sheet closes and it's gone.
    let asked: PendingReset
    let model: RepositoryModel

    private var choice: PendingReset { model.pendingReset ?? asked }

    var body: some View {
        DialogSheet(content: model.dialog(for: choice)) {
            if choice.modes.count > 1 {
                VStack(spacing: 6) {
                    ForEach(choice.modes, id: \.self) { mode in
                        row(mode)
                    }
                }
                .background {
                    // Keys with no view of their own, for moving through the rows.
                    Group {
                        Button("") { model.pendingReset?.move(by: -1) }.keyboardShortcut(.upArrow, modifiers: [])
                        Button("") { model.pendingReset?.move(by: 1) }.keyboardShortcut(.downArrow, modifiers: [])
                    }
                    .opacity(0)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private func row(_ mode: ResetMode) -> some View {
        let isPicked = choice.mode == mode
        return Button {
            model.pendingReset?.mode = mode
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.title(mode))
                    .fontWeight(.medium)
                Text(choice.summary(mode))
                    .font(.system(size: 12.5))
                    .foregroundStyle(DialogColors.note)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: 8, leading: 12, bottom: 9, trailing: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isPicked ? DialogColors.surface : DialogColors.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                if isPicked {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(DialogColors.ink, lineWidth: 1.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

extension RepositoryModel {
    /// Says what moving the branch loses, with the choice of keeping the changes
    /// above the buttons. The title already says where the branch goes.
    func dialog(for pending: PendingReset) -> DialogContent {
        let commitSwitch = pending.commitSwitch
        let short = commitSwitch.shortCommit
        let cancel = { [weak self] in self?.pendingReset = nil; return () }
        var name = "HEAD"
        if case .movingBranch(let branch) = commitSwitch.way { name = Ref.shortName(branch) }

        var sentences: [DialogText] = []
        if !commitSwitch.goesBack {
            sentences.append("\(code: short) is outside the current history of \(code: name). Resetting switches the branch to the selected commit's history.")
        }
        if commitSwitch.lostCount > 0 {
            sentences.append(commitSwitch.lostCount == 1
                ? "1 commit isn't on a remote, another branch or a tag, so only \(code: "git reflog") finds it afterward."
                : "\(commitSwitch.lostCount.formatted()) commits aren't on a remote, another branch or a tag, so only \(code: "git reflog") finds them afterward.")
        }
        var cards: [[DialogRow]] = []
        if commitSwitch.lostCount > 0 {
            cards.append(DialogContent.commitRows(pending.commits, total: commitSwitch.lostCount))
        } else if let subject = pending.subject {
            cards.append([.commit(hash: short, subject: subject)])
        }
        var note: DialogText?
        if pending.filesAreUnknown {
            note = "Couldn't check for uncommitted changes."
        } else if pending.uncommittedFiles > 0 {
            note = pending.uncommittedFiles == 1 ? "1 file has uncommitted changes." : "\(pending.uncommittedFiles.formatted()) files have uncommitted changes."
        }
        let kind: DialogButton.Kind = pending.isDestructive ? .destructive : pending.isPartlyDestructive ? .partlyDestructive : .primary
        return DialogContent(
            id: "reset",
            title: "Reset \(name) to \(short)?",
            message: sentences.isEmpty ? nil : .sentences(sentences),
            cards: cards,
            note: note,
            terminal: [.command(commitSwitch.resetting(pending.mode).arguments)],
            buttons: [
                .cancel(cancel),
                DialogButton(title: "Reset", kind: kind) { [weak self] in self?.confirmReset() },
            ],
            dismiss: cancel
        )
    }

    /// Says what applying a commit would do, for the commits that aren't simple
    /// enough to apply without asking.
    func dialog(for pick: CommitCherryPick) -> DialogContent {
        let short = String(pick.commit.hex.prefix(8))
        let cancel = { [weak self] in self?.pendingCherryPick = nil; return () }
        let onto = history?.refs.currentBranch.map(Ref.shortName) ?? "HEAD"
        var sentences: [DialogText] = ["Applies the changes from \(code: short) to \(code: onto) as a new commit."]
        if pick.isMerge {
            sentences.append("This is a merge commit. Git applies its changes relative to its first parent, \(code: String(pick.parents[0].hex.prefix(8))).")
        }
        if pick.headContains {
            sentences.append("\(code: onto) already has this commit, so there may be nothing to apply.")
        }
        return DialogContent(
            id: "cherryPick",
            title: "Cherry-pick \(short) into \(onto)?",
            message: .sentences(sentences),
            cards: [[.commit(hash: short, subject: pick.subject)]],
            terminal: [.command(pick.arguments)],
            buttons: [
                .cancel(cancel),
                // A commit that's already here is probably a slip, so it takes a click.
                DialogButton(title: "Cherry-Pick", kind: .primary, pressesWithReturn: !pick.headContains) { [weak self] in
                    self?.confirmCherryPick()
                },
            ],
            dismiss: cancel
        )
    }
}

extension BranchModel {
    /// Says what merging or rebasing does, with the commits it's about and the
    /// command.
    func dialog(for pending: PendingIntegration) -> DialogContent {
        let integration = pending.integration
        let cancel = { [weak self] in self?.pendingIntegration = nil; return () }
        let here = integration.branch.map(Ref.shortName) ?? "HEAD"
        let other = Ref.shortName(integration.ref)
        let title: String
        let button: String
        var sentences: [DialogText] = []
        var note: DialogText?
        let total: Int
        switch integration.way {
        case .merge, .fastForward:
            title = "Merge \(other) into \(here)?"
            button = "Merge"
            total = integration.incomingCount
            let coming = total == 1 ? "1 commit" : "\(total.formatted()) commits"
            sentences.append("Merge \(coming) from \(code: other) into \(code: here).")
            sentences.append(integration.way == .merge
                ? "Git creates a merge commit."
                : "\(code: here) fast-forwards to \(code: other).")
        case .rebase:
            title = "Rebase \(here) onto \(other)?"
            button = "Rebase"
            total = integration.ownCount
            let yours = total == 1 ? "1 commit" : "\(total.formatted()) commits"
            sentences.append("Git reapplies \(yours) from \(code: here) on top of \(code: other) with new hashes.")
            // A branch that was started from its upstream isn't pushed there
            // (decision 205).
            if integration.pushedCount > 0, status?.tracksAnotherBranch != true {
                note = integration.pushedCount == 1
                    ? "1 of these is already on its upstream, so pushing afterward will need a force push."
                    : "\(integration.pushedCount.formatted()) of these are already on its upstream, so pushing afterward will need a force push."
            }
        }
        let rows = DialogContent.commitRows(pending.commits, total: total)
        return DialogContent(
            id: "integration",
            title: title,
            message: .sentences(sentences),
            cards: rows.isEmpty ? [] : [rows],
            note: note,
            terminal: [.command(integration.arguments)],
            buttons: [
                .cancel(cancel),
                DialogButton(title: button, kind: .primary) { [weak self] in self?.confirmIntegration() },
            ],
            dismiss: cancel
        )
    }
}
