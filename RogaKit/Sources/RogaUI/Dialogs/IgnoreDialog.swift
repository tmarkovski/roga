import GitCore
import RepositoryEngine
import SwiftUI

/// Ignoring a path from the uncommitted files, while someone picks the rule and
/// where it goes (decision 131).
struct PendingIgnore: Equatable {
    var ignoring: PathIgnoring
    /// The rule picked so far, which starts on the narrowest. It's nil when a
    /// rule already ignores the path, so there's nothing to add. This lives with
    /// the question rather than in the view, so that a button reads it when it's
    /// pressed.
    var pattern: PathIgnoring.Pattern?
    var destination = PathIgnoring.Destination.gitignore

    init(_ ignoring: PathIgnoring) {
        self.ignoring = ignoring
        pattern = ignoring.patterns.first
    }

    /// Picks the rule `step` rows from the one picked, staying where it is at
    /// either end.
    mutating func move(by step: Int) {
        let patterns = ignoring.patterns
        guard let pattern, let index = patterns.firstIndex(of: pattern), patterns.indices.contains(index + step) else { return }
        self.pattern = patterns[index + step]
    }
}

/// Asks which rule to add, with a row for each, and whether it goes in
/// `.gitignore` or only this clone's exclude file, and shows the exact command
/// (decision 29). The up and down arrow keys pick, C flips the switch, and
/// Return runs it unless it loses staged changes.
struct IgnoreChoiceSheet: View {
    /// The question as it was asked, for while the sheet closes and it's gone.
    let asked: PendingIgnore
    let changes: SelectedChanges

    private var choice: PendingIgnore { changes.pendingIgnore ?? asked }

    var body: some View {
        DialogSheet(content: changes.dialog(for: choice)) {
            if !choice.ignoring.patterns.isEmpty {
                VStack(spacing: 6) {
                    ForEach(choice.ignoring.patterns, id: \.self) { pattern in
                        DialogChoiceRow(summary: pattern.summary(isFolder: choice.ignoring.isFolder), isPicked: choice.pattern == pattern) {
                            changes.pendingIgnore?.pattern = pattern
                        } title: {
                            Text(verbatim: pattern.rule)
                                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        }
                    }
                }
                .background {
                    // Keys with no view of their own, for moving through the rows.
                    Group {
                        Button("") { changes.pendingIgnore?.move(by: -1) }.keyboardShortcut(.upArrow, modifiers: [])
                        Button("") { changes.pendingIgnore?.move(by: 1) }.keyboardShortcut(.downArrow, modifiers: [])
                    }
                    .opacity(0)
                    .accessibilityHidden(true)
                }
                DialogSwitchCard(switches: [changes.destinationSwitch(for: choice)])
            }
        }
    }
}

extension PathIgnoring.Pattern {
    /// What the rule matches, under it in its row.
    func summary(isFolder: Bool) -> String {
        switch reach {
        case .only: isFolder ? "This folder and everything in it." : "This file only."
        case .anyNamed(let name): isFolder ? "Any folder named \(name), at any depth." : "Any file named \(name), at any depth."
        case .anyEnding(let ending): "Any file ending in .\(ending), at any depth."
        case .everythingIn(let folder): "Everything in \(folder)."
        }
    }
}

extension PathIgnoring.Destination {
    /// The file as someone would find it from the top of the worktree.
    var fileName: String {
        switch self {
        case .gitignore: ".gitignore"
        case .exclude: ".git/info/exclude"
        }
    }
}

extension SelectedChanges {
    /// Says what ignoring a path does: which tracked files leave the index, who
    /// else that reaches, and what's lost, with the rule's choices above the
    /// buttons. The words and lines don't change with the choices, because a
    /// sheet can't change size, apart from the comment that names the rule.
    func dialog(for pending: PendingIgnore) -> DialogContent {
        let ignoring = pending.ignoring
        let cancel = { [weak self] in self?.pendingIgnore = nil; return () }
        let what = ignoring.isFolder ? "the \(ignoring.name) folder" : ignoring.name
        let isTracked = !ignoring.tracked.isEmpty

        var sentences: [DialogText] = []
        if !isTracked {
            sentences.append("Untracked files that the rule matches stop showing here. Files that git already tracks aren't affected.")
        } else {
            let count = ignoring.tracked.count
            sentences.append(!ignoring.isFolder
                ? "\(code: ignoring.path) leaves the index and stays on disk."
                : count == 1
                    ? "1 tracked file in \(code: ignoring.path) leaves the index and stays on disk."
                    : "\(count.formatted()) tracked files in \(code: ignoring.path) leave the index and stay on disk.")
            if ignoring.committedCount == 0 {
                sentences.append(count == 1 ? "It isn't in a commit yet, so nobody else is affected." : "None of them are in a commit yet, so nobody else is affected.")
            } else if ignoring.committedCount == count {
                sentences.append(count == 1
                    ? "Once that's committed and pushed, anyone who pulls it loses the file from their working tree."
                    : "Once that's committed and pushed, anyone who pulls it loses these files from their working tree.")
            } else {
                sentences.append("\(ignoring.committedCount.formatted()) of them are in a commit. Once that's committed and pushed, anyone who pulls it loses those files from their working tree.")
            }
            if let first = ignoring.partlyStaged.first {
                sentences.append(ignoring.partlyStaged.count == 1
                    ? "The staged changes to \(code: first) differ from the file on disk, and they'll be lost."
                    : "\(ignoring.partlyStaged.count.formatted()) files have staged changes that differ from the files on disk, and those changes will be lost.")
            }
            if let rule = ignoring.existingRule {
                sentences.append("\(code: rule.pattern) on line \(rule.line.formatted()) of \(code: rule.source) already ignores it, so no rule is added.")
            }
        }

        var cards: [[DialogRow]] = []
        if ignoring.isFolder, isTracked {
            var rows = ignoring.tracked.prefix(DialogContent.listLimit).map { DialogRow.name($0) }
            if ignoring.tracked.count > DialogContent.listLimit {
                rows.append(.more("and \((ignoring.tracked.count - DialogContent.listLimit).formatted()) more"))
            }
            cards.append(rows)
        }

        var terminal: [TerminalLine] = []
        if let arguments = ignoring.untrackArguments {
            terminal.append(.command(arguments))
        }
        if let pattern = pending.pattern {
            terminal.append(.comment("Adds \(pattern.rule) to \(pending.destination.fileName)"))
        }
        // It keeps its room while the rule goes to the exclude file instead.
        if ignoring.stagesRule(writingTo: .gitignore) {
            let arguments = PathIgnoring.stageRuleArguments
            terminal.append(ignoring.stagesRule(writingTo: pending.destination) ? .command(arguments) : .room(arguments))
        }

        var note: DialogText?
        if ignoring.existingRule == nil, ignoring.committedCount > 0, !ignoring.canStageGitignore {
            note = "\(code: ".gitignore") has changes of its own, so Roga leaves it unstaged."
        }

        return DialogContent(
            id: "ignore",
            title: isTracked ? "Stop tracking and ignore \(what)?" : "Ignore \(what)?",
            message: .sentences(sentences),
            cards: cards,
            note: note,
            terminal: terminal,
            buttons: [
                .cancel(cancel),
                DialogButton(
                    title: isTracked ? "Stop Tracking and Ignore" : "Ignore",
                    kind: ignoring.losesStagedChanges ? .destructive : .primary,
                    isEnabled: pending.pattern != nil || ignoring.existingRule != nil
                ) { [weak self] in self?.confirmIgnore() },
            ],
            dismiss: cancel
        )
    }

    /// The switch for writing the rule only where this clone reads it.
    func destinationSwitch(for pending: PendingIgnore) -> DialogSwitch {
        DialogSwitch(
            title: "Only in this clone",
            detail: "Adds the rule to \(code: PathIgnoring.Destination.exclude.fileName), which isn't committed.",
            isOn: pending.destination == .exclude,
            key: "c",
            help: "Only in this clone"
        ) { [weak self] in
            guard let pending = self?.pendingIgnore else { return }
            self?.pendingIgnore?.destination = pending.destination == .exclude ? .gitignore : .exclude
        }
    }
}
