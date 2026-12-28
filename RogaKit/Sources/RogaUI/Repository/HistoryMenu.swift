import AppKit
import GitCore
import HistoryUI
import MenuUI
import RepositoryEngine

/// What right-clicking a commit or a branch offers, in history and in the refs
/// panel (decision 65). The menu goes by what was clicked: a row with a branch on
/// it acts on that branch, as double-clicking does, a badge acts on its own ref,
/// and any other row acts on the commit.
///
/// This only decides the rows, so that they can be tested without a window.
enum HistoryMenu {
    /// What the menu acts on.
    struct Target {
        var commit: ObjectID
        /// What the heading calls the commit when no ref names it.
        var shortID: String
        /// The commit's subject, once it's been read.
        var subject: String?
        /// The full name of the branch or tag it acts on, or nil for only the commit.
        var ref: String?

        var refIsBranch: Bool {
            ref.map { $0.hasPrefix(Ref.branchPrefix) || $0.hasPrefix(Ref.remoteBranchPrefix) } ?? false
        }

        var refIsLocalBranch: Bool {
            ref?.hasPrefix(Ref.branchPrefix) ?? false
        }

        var refIsTag: Bool {
            ref?.hasPrefix(Ref.tagPrefix) ?? false
        }
    }

    /// What's true of the worktree when the menu opens.
    struct Situation {
        /// The full name of the branch checked out, or nil when `HEAD` is detached.
        var currentBranch: String?
        /// The commit `HEAD` is on, or nil when there's none yet.
        var head: ObjectID?
        /// Whether something that moves `HEAD` could start now: nothing's running
        /// and the worktree isn't partway through anything.
        var canChange = true
        /// Whether anything at all has to wait.
        var isBusy = false
        /// How the target's ref stands against `HEAD`, once that's been read.
        var relation: RefRelation?
        /// Whether `HEAD` already has the commit, when that's known.
        var headContains: Bool?
        /// Whether the target's ref is a remote's copy of the current branch, which
        /// has no local branch of its own to check out.
        var isRemoteCopyOfCurrentBranch = false
        /// What the main branch is called, when the target can be reviewed against it.
        var reviewBase: String?
        /// Where the current branch stands against its upstream, for its own row.
        var status: BranchStatus?
        /// What Push runs for the target's local branch, or nil when there's
        /// nothing to push or git would reject it.
        var push: Push?
        /// The repository's remotes, which Set upstream chooses from.
        var remotes: [String] = []
        /// Where the target's tag would be pushed, when it's a tag and there's a
        /// remote to push it to.
        var tagRemote: String?
        /// Whether the worktree is a jj workspace, where Roga changes nothing
        /// through git (decision 142), so git's commands go, and the rest are in
        /// jj's words (decision 143).
        var isJJ = false
        /// Whether jj shares the repository, where a new folder is a jj
        /// workspace made from a worktree's own menu, so Worktree here… goes
        /// (decision 146).
        var makesJJWorkspaces = false
    }

    /// What the rows do. Each is about the target the menu was made for, because
    /// history can load again while the menu is open, and the rows move.
    struct Actions {
        var checkOut: () -> Void = {}
        /// Goes to the worktree that has the branch, in place of checking it out, when
        /// that's known ahead of time.
        var showOtherWorktree: (() -> Void)?
        var checkOutCommit: () -> Void = {}
        var integrate: (BranchIntegration.Way) -> Void = { _ in }
        var cherryPick: () -> Void = {}
        var reset: () -> Void = {}
        var revert: () -> Void = {}
        var newBranch: () -> Void = {}
        var newWorktree: () -> Void = {}
        var newTag: () -> Void = {}
        var pull: () -> Void = {}
        var push: () -> Void = {}
        /// Asks before it overwrites the current branch's remote branch.
        var forcePush: () -> Void = {}
        var fetch: () -> Void = {}
        /// Pushes the target's branch, when it can be pushed from here.
        var pushBranch: (() -> Void)?
        /// Fast-forwards the target's branch to its upstream.
        var fastForwardBranch: () -> Void = {}
        /// Pushes the target's tag to `Situation.tagRemote`.
        var pushTag: () -> Void = {}
        /// Makes the target's branch push to and pull from a remote, by its name.
        var setUpstream: (String) -> Void = { _ in }
        var copy: (String) -> Void = { _ in }
        var review: () -> Void = {}
        var replay: (() -> Void)?
        /// Opens the popover that renames the target's branch, when it's a local
        /// branch (decision 120).
        var rename: (() -> Void)?
        var delete: Delete?
        /// Deletes each remote's copy of the branch, after `delete`, for a row in
        /// the refs card that stands for the copies too (decision 135).
        var deleteFromRemotes: [Delete] = []
        /// Checks out the branch from one remote or another, in place of Check
        /// out, for a branch only on remotes that more than one remote has, since
        /// git can't tell which to track (decision 135).
        var checkOutFrom: [Choice] = []
        /// Makes the target's bookmark follow a remote's copy that it doesn't
        /// yet, one row for each, titled by that copy's name, as in
        /// `main@origin` (decision 148).
        var track: [Choice] = []
        /// Opens the popover that makes a bookmark on the target's change in
        /// a jj workspace (decision 158).
        var newBookmark: (() -> Void)?
        /// Moves a bookmark here to the target's change, one row for each,
        /// titled by its name (decision 158).
        var moveBookmark: [Choice] = []
        /// Starts a new change on the target in a jj workspace, when it can
        /// have one (decision 149).
        var newChange: (() -> Void)?
        /// Moves a jj workspace's working copy to the target's change, to
        /// work in it, when jj lets that change be rewritten (decision 149).
        var editChange: (() -> Void)?
        /// Moves what a jj workspace's working copy is on onto the target, as
        /// `↓` does onto the trunk, when that would move anything
        /// (decision 151).
        var rebaseOnto: (() -> Void)?
        /// Asks to delete the target's bookmark in a jj workspace, here and
        /// on the remotes that have a copy jj tracks (decision 151).
        var deleteBookmark: (() -> Void)?
        /// Abandons the target's change in a jj workspace, when jj lets it
        /// be rewritten, and whether it asks first, which it does when jj
        /// deletes bookmarks with it (decision 155).
        var abandonChange: (asks: Bool, action: () -> Void)?
        /// Whether jj's rows can run now: Track, New change, Edit, Rebase,
        /// Abandon and Delete.
        var canRunJJ = false
    }

    /// One of the rows of a submenu that says which of a few to act on.
    struct Choice {
        var title: String
        var action: () -> Void
    }

    /// The row that deletes what the menu acts on, which history and the refs card
    /// word differently.
    struct Delete {
        var title: String
        var isEnabled: Bool
        var action: () -> Void
    }

    /// The rows for right-clicking a commit or a branch, in groups with a line
    /// between them.
    static func entries(for target: Target, in situation: Situation, actions: Actions) -> [RefMenu.Entry] {
        if situation.isJJ { return jjEntries(for: target, in: situation, actions: actions) }
        let name = target.ref.map(Ref.shortName)
        let isCurrentBranch = target.ref != nil && target.ref == situation.currentBranch
        let sections: [[RefMenu.Entry]] = [
            isCurrentBranch ? currentBranchRows(target, situation, actions) : goingAndBringingIn(target, name, situation, actions),
            isCurrentBranch ? [] : resettingAndReverting(target, situation, actions),
            moreRows(target, name, situation, actions),
            // A group of its own, so it isn't lost at the end of More.
            actions.replay.map { [.command("Replay history", action: $0)] } ?? [],
            renamingAndDeleting(target, situation, actions),
        ]
        let heading: RefMenu.Title = target.refIsBranch ? .branch(name ?? target.shortID) : RefMenu.Title(name ?? target.shortID)
        var entries: [RefMenu.Entry] = [.header(heading)]
        for (index, section) in sections.filter({ !$0.isEmpty }).enumerated() {
            if index > 0 { entries.append(.divider) }
            entries += section
        }
        return entries
    }

    /// The rows in a jj workspace: moving the working copy, tracking, making
    /// and moving bookmarks, copying, reviewing and replaying. The heading
    /// names a change by its change ID, which is what history's rows show
    /// there, and a remote's bookmark as `name@remote`, as jj does.
    private static func jjEntries(for target: Target, in situation: Situation, actions: Actions) -> [RefMenu.Entry] {
        let name = target.ref.map(Ref.jjName)
        var working: [RefMenu.Entry] = []
        if let newChange = actions.newChange {
            // On a bookmark, by its name, as `jj new main` would be.
            let title: RefMenu.Title = if target.refIsBranch, let name { "New change on \(branch: name)" } else { "New change here" }
            working.append(.command(title, isEnabled: actions.canRunJJ, action: newChange))
        }
        if let editChange = actions.editChange {
            working.append(.command("Edit this change", isEnabled: actions.canRunJJ, action: editChange))
        }
        if let rebaseOnto = actions.rebaseOnto {
            // As `jj rebase -d main` would be, which moves what the working
            // copy is on.
            let title: RefMenu.Title = if target.refIsBranch, let name { "Rebase onto \(branch: name)" } else { "Rebase onto this change" }
            working.append(.command(title, isEnabled: actions.canRunJJ, action: rebaseOnto))
        }
        // Tracking a remote's bookmark, then making or moving one here.
        var bookmarks: [RefMenu.Entry] = actions.track.map { choice in
            .command("Track \(branch: choice.title)", isEnabled: actions.canRunJJ, action: choice.action)
        }
        if let newBookmark = actions.newBookmark {
            bookmarks.append(.command("New bookmark here…", isEnabled: actions.canRunJJ, action: newBookmark))
        }
        if !actions.moveBookmark.isEmpty {
            let rows: [RefMenu.Entry] = actions.moveBookmark.map { choice in .command(.branch(choice.title), action: choice.action) }
            bookmarks.append(.submenu("Move bookmark here", isEnabled: actions.canRunJJ, entries: rows))
        }
        var copy: [RefMenu.Entry] = []
        // A row's short ID is its change ID here, unless jj couldn't say, and
        // the refs card's rows only know the hash.
        if !target.shortID.isEmpty, target.shortID != String(target.commit.hex.prefix(target.shortID.count)) {
            copy.append(.command("Change ID") { actions.copy(target.shortID) })
        }
        copy.append(.command("Commit ID") { actions.copy(target.commit.hex) })
        if let subject = target.subject {
            copy.append(.command("Subject") { actions.copy(subject) })
        }
        if let name {
            copy.append(.command(target.refIsBranch ? "Bookmark name" : "Tag name") { actions.copy(name) })
        }
        var more: [RefMenu.Entry] = [.submenu("Copy", entries: copy)]
        if let reviewBase = situation.reviewBase {
            more.append(.command("Review against \(branch: reviewBase)", action: actions.review))
        }
        var removing: [RefMenu.Entry] = []
        if let abandon = actions.abandonChange {
            // It asks only when jj deletes bookmarks with the change.
            removing.append(.command(abandon.asks ? "Abandon this change…" : "Abandon this change", isDestructive: true, isEnabled: actions.canRunJJ, action: abandon.action))
        }
        if let deleteBookmark = actions.deleteBookmark {
            removing.append(.command("Delete bookmark…", isDestructive: true, isEnabled: actions.canRunJJ, action: deleteBookmark))
        }
        let sections: [[RefMenu.Entry]] = [
            // Where git's menu has Check out.
            working,
            bookmarks,
            more,
            actions.replay.map { [.command("Replay history", action: $0)] } ?? [],
            // At the end, as git's Delete is.
            removing,
        ]
        let heading: RefMenu.Title = target.refIsBranch ? .branch(name ?? target.shortID) : RefMenu.Title(name ?? target.shortID)
        var entries: [RefMenu.Entry] = [.header(heading)]
        for (index, section) in sections.filter({ !$0.isEmpty }).enumerated() {
            if index > 0 { entries.append(.divider) }
            entries += section
        }
        return entries
    }

    /// Renaming a local branch and deleting what the menu acts on, together at
    /// the end, since both are about the name rather than the commits.
    private static func renamingAndDeleting(_ target: Target, _ situation: Situation, _ actions: Actions) -> [RefMenu.Entry] {
        var rows: [RefMenu.Entry] = []
        if target.refIsLocalBranch, let rename = actions.rename {
            rows.append(.command("Rename…", isEnabled: !situation.isBusy, action: rename))
        }
        for delete in [actions.delete].compactMap(\.self) + actions.deleteFromRemotes {
            rows.append(.command(RefMenu.Title(delete.title), isDestructive: true, isEnabled: delete.isEnabled, action: delete.action))
        }
        return rows
    }

    /// What the rows call where `HEAD` is, which is only bold when it's a branch.
    private static func headName(_ situation: Situation) -> RefMenu.Title {
        situation.currentBranch.map { .branch(Ref.shortName($0)) } ?? "HEAD"
    }

    /// Which remote the branch pushes to and pulls from, for a repository that
    /// has more than one to choose from.
    private static func upstreamRow(_ target: Target, _ situation: Situation, _ actions: Actions) -> RefMenu.Entry? {
        guard target.refIsLocalBranch, situation.remotes.count > 1, let relation = situation.relation else { return nil }
        let chosen = relation.remote.flatMap { situation.remotes.contains($0) ? $0 : nil }
        return .submenu("Set upstream", value: chosen ?? "None", isEnabled: !situation.isBusy, entries: situation.remotes.map { remote in
            .option(RefMenu.Title(remote), isChecked: remote == chosen) { actions.setUpstream(remote) }
        })
    }

    /// Pull, Push and Fetch, as the title row's menu has them.
    private static func currentBranchRows(_ target: Target, _ situation: Situation, _ actions: Actions) -> [RefMenu.Entry] {
        guard let status = situation.status else { return [] }
        let asks = status.pull == nil && status.hasDiverged
        var pushes: [RefMenu.Entry] = []
        if !status.needsForcePush {
            pushes.append(.command("Push", isEnabled: !situation.isBusy && situation.push != nil, action: actions.push))
        }
        if status.canChooseForcePush {
            pushes.append(.command("Force push with lease…", isEnabled: !situation.isBusy, action: actions.forcePush))
        }
        return [
            .command(asks ? "Pull…" : "Pull", isEnabled: !situation.isBusy && (status.pull != nil || asks), action: actions.pull),
        ] + pushes + [
            .command("Fetch", isEnabled: !situation.isBusy && status.remote != nil, action: actions.fetch),
        ] + [upstreamRow(target, situation, actions)].compactMap(\.self)
    }

    /// Going to what was clicked, and bringing it into the current branch.
    private static func goingAndBringingIn(_ target: Target, _ name: String?, _ situation: Situation, _ actions: Actions) -> [RefMenu.Entry] {
        var rows: [RefMenu.Entry] = []
        let head = headName(situation)
        if target.refIsBranch, let name {
            if let show = actions.showOtherWorktree {
                rows.append(.command("Show worktree", action: show))
            } else if !actions.checkOutFrom.isEmpty {
                rows.append(.submenu("Check out from", isEnabled: situation.canChange, entries: actions.checkOutFrom.map { choice in
                    .command(RefMenu.Title(choice.title), action: choice.action)
                }))
            } else if !situation.isRemoteCopyOfCurrentBranch {
                rows.append(.command("Check out", isEnabled: situation.canChange, action: actions.checkOut))
            }
            if situation.head != nil { rows += bringingInBranch(name, head, situation, actions) }
        } else if target.commit != situation.head {
            rows.append(.command("Check out this commit", isEnabled: situation.canChange, action: actions.checkOutCommit))
        }
        if situation.head != nil, target.commit != situation.head, situation.headContains != true {
            rows.append(.command("Cherry-pick into \(head)", isEnabled: situation.canChange, action: actions.cherryPick))
        }
        return rows
    }

    /// Fast-forward or a merge commit when `HEAD` has nothing of its own, nothing
    /// when `HEAD` has it all, and otherwise the two ways of combining them
    /// (decision 196). Until the relation has been read, the dialogs say what's what.
    private static func bringingInBranch(_ name: String, _ head: RefMenu.Title, _ situation: Situation, _ actions: Actions) -> [RefMenu.Entry] {
        let isEnabled = situation.canChange
        let merge = RefMenu.Entry.command("Merge \(branch: name) into \(head)…", isEnabled: isEnabled) { actions.integrate(.merge) }
        if let relation = situation.relation {
            if relation.ahead == 0 { return [] }
            if relation.behind == 0 {
                return [.command("Fast-forward \(head) to \(branch: name)", isEnabled: isEnabled) { actions.integrate(.fastForward) }, merge]
            }
        }
        return [
            merge,
            .command("Rebase \(head) onto \(branch: name)…", isEnabled: isEnabled) { actions.integrate(.rebase) },
        ]
    }

    private static func resettingAndReverting(_ target: Target, _ situation: Situation, _ actions: Actions) -> [RefMenu.Entry] {
        var rows: [RefMenu.Entry] = []
        if let current = situation.currentBranch, target.commit != situation.head {
            rows.append(.command("Reset \(branch: Ref.shortName(current)) to here…", isEnabled: situation.canChange, action: actions.reset))
        }
        rows.append(.command("Revert…", isEnabled: situation.canChange, action: actions.revert))
        return rows
    }

    private static func moreRows(_ target: Target, _ name: String?, _ situation: Situation, _ actions: Actions) -> [RefMenu.Entry] {
        var rows: [RefMenu.Entry] = [
            .submenu("Create", isEnabled: !situation.isBusy, entries: [
                .command("Branch here…", action: actions.newBranch),
                situation.makesJJWorkspaces ? nil : .command("Worktree here…", action: actions.newWorktree),
                .command("Tag here…", action: actions.newTag),
            ].compactMap { $0 }),
        ]
        let remote = remoteRows(target, name, situation, actions)
        if !remote.isEmpty { rows.append(.submenu("Remote", isEnabled: !situation.isBusy, entries: remote)) }
        if target.ref != situation.currentBranch, let upstream = upstreamRow(target, situation, actions) { rows.append(upstream) }
        rows.append(.submenu("Copy", entries: copyRows(target, name, actions)))
        if let reviewBase = situation.reviewBase {
            rows.append(.command("Review against \(branch: reviewBase)", action: actions.review))
        }
        return rows
    }

    /// For a local branch other than the current one, which the title row can't
    /// push or pull, and for a tag, which nothing else pushes.
    private static func remoteRows(_ target: Target, _ name: String?, _ situation: Situation, _ actions: Actions) -> [RefMenu.Entry] {
        if target.refIsTag, let remote = situation.tagRemote {
            return [.command("Push to \(remote)", action: actions.pushTag)]
        }
        guard target.refIsLocalBranch, target.ref != situation.currentBranch, let name else { return [] }
        var rows: [RefMenu.Entry] = []
        let upstream = situation.relation?.upstream
        if let push = actions.pushBranch {
            rows.append(.command("Push \(branch: name)", isEnabled: situation.push != nil, action: push))
        }
        if let upstream {
            rows.append(.command(
                "Fast-forward from \(branch: Ref.shortName(upstream.name))",
                isEnabled: upstream.behind > 0 && upstream.ahead == 0,
                action: actions.fastForwardBranch
            ))
        }
        return rows
    }

    private static func copyRows(_ target: Target, _ name: String?, _ actions: Actions) -> [RefMenu.Entry] {
        var rows: [RefMenu.Entry] = [.command("Hash") { actions.copy(target.commit.hex) }]
        if let subject = target.subject {
            rows.append(.command("Subject") { actions.copy(subject) })
        }
        if let name {
            rows.append(.command(target.refIsBranch ? "Branch name" : "Tag name") { actions.copy(name) })
        }
        return rows
    }
}

extension RepositoryModel {
    /// How far back to look for a commit from `HEAD` while a menu opens, which
    /// takes a few milliseconds at most.
    private static let headSearchLimit = 20_000

    /// What right-clicking a row in history offers.
    func menuEntries(
        forRow row: Int,
        badge: CommitRowContent.Badge?,
        pasteboard: NSPasteboard = .general,
        worktreeMenu: (String) -> [RefMenu.Entry] = { _ in [] },
        showWorktree: @escaping (String, ObjectID?) -> Void
    ) -> [RefMenu.Entry] {
        if let worktree = worktreeRows.folder(atRow: row) {
            let commands = worktreeMenu(worktree)
            guard worktree == self.worktree else { return commands }
            // With nothing to stash or discard, only what it does with the
            // worktree is left.
            let changes = hasWorkingTreeRow ? changesMenuEntries : []
            return changes + (changes.isEmpty || commands.isEmpty ? [] : [.divider]) + commands
        }
        let content = rowContent(row)
        guard let commit = commit(atRow: row) else { return [] }
        // A badge says which ref. Elsewhere on the row it's the current branch if
        // that's here, and then local branches, which come first.
        let current = content.badges.first { $0.kind == .currentBranch }?.refName
        let ref = badge?.refName ?? current ?? content.branches.first
        let target = HistoryMenu.Target(commit: commit, shortID: content.shortID, subject: content.subject, ref: ref)
        var actions = actions(for: target, pasteboard: pasteboard, showWorktree: showWorktree)
        // Away from the badges, the ref's own badge says whether there's a remote to choose.
        if let badge = badge ?? ref.flatMap({ ref in content.badges.first { $0.remoteRefs.contains(ref) } }) {
            actions.checkOutFrom = checkingOutFrom(badge, showWorktree: showWorktree)
        }
        // Every branch on a row has the same history.
        if let branch = content.branches.first {
            actions.replay = { [weak self] in self?.replayHistory(ofBranch: branch) }
        }
        if content.hasBranchThatCanGo {
            let branches = content.branches
            actions.delete = HistoryMenu.Delete(title: "Delete…", isEnabled: !branch.isBusy) { [weak self] in
                self?.askToDeleteBranches(branches)
            }
        }
        var situation = situation(for: target)
        situation.headContains = situation.relation.map { $0.ahead == 0 } ?? headContains(row: row)
        return HistoryMenu.entries(for: target, in: situation, actions: actions)
    }

    /// What right-clicking the row of this worktree's uncommitted changes does
    /// with them.
    private var changesMenuEntries: [RefMenu.Entry] {
        // jj has no stashes, and discards through jj (decision 142).
        if isJJWorkspace {
            let canRun = jjEdits.canRun && !workspaceIsStale
            // An empty working copy has nothing to move or take back.
            let hasFiles = uncommittedFiles > 0
            return [
                .command("Squash into parent", isEnabled: canRun && hasFiles) { [jjEdits] in jjEdits.run(.squashEverything, .squash) },
                .command("New change", isEnabled: canRun) { [jjEdits] in jjEdits.run(.new, .new) },
                .divider,
                .command("Discard all changes…", isDestructive: true, isEnabled: canRun && hasFiles) { [jjEdits] in
                    jjEdits.run(.discardEverything, .discardEverything)
                },
            ]
        }
        return [
            .command("Stash changes", isEnabled: canStash) { [weak self] in self?.stashChanges() },
            .divider,
            .command("Discard all changes…", isDestructive: true, isEnabled: selectedChanges.canDiscardEverything()) { [selectedChanges] in
                selectedChanges.askToDiscardEverything()
            },
        ]
    }

    /// The remotes' branches to choose from when checking out a badge that
    /// stands for more than one, since git can't tell which to track, as the
    /// row of a branch only on remotes asks (decision 135). With a branch here
    /// of their name, each one checks that out, so there's nothing to choose.
    func checkingOutFrom(_ badge: CommitRowContent.Badge, showWorktree: @escaping (String, ObjectID?) -> Void) -> [HistoryMenu.Choice] {
        guard badge.kind == .remoteBranch, badge.remoteRefs.count > 1, let first = badge.refName,
              let name = Ref.nameOnItsRemote(first),
              history?.refs.refs.contains(where: { $0.name == Ref.branchPrefix + name }) == false
        else { return [] }
        return badge.remoteRefs.map { ref in
            HistoryMenu.Choice(title: Ref.shortName(ref)) { [weak self] in self?.checkOut(ref: ref, showWorktree: showWorktree) }
        }
    }

    /// What right-clicking a branch's row in the refs card offers. Only the
    /// commit at its tip is known here, and whether `HEAD` has it comes from how
    /// the branch stands against `HEAD`.
    ///
    /// - Parameters:
    ///   - name: The full name of the branch, or for a branch only on remotes,
    ///     of the remote's copy the menu acts on.
    ///   - deleteFromRemotes: The rows that delete each remote's copy, after
    ///     `delete`.
    ///   - checkOutFrom: The remotes' copies to check out from, when there's a
    ///     choice to make.
    func menuEntries(
        forBranch name: String,
        tip: ObjectID,
        otherWorktree: String? = nil,
        review: (() -> Void)? = nil,
        delete: HistoryMenu.Delete?,
        deleteFromRemotes: [HistoryMenu.Delete] = [],
        checkOutFrom: [HistoryMenu.Choice] = [],
        pasteboard: NSPasteboard = .general,
        showWorktree: @escaping (String, ObjectID?) -> Void
    ) -> [RefMenu.Entry] {
        let target = HistoryMenu.Target(commit: tip, shortID: String(tip.hex.prefix(8)), ref: name)
        var situation = situation(for: target)
        situation.headContains = situation.relation.map { $0.ahead == 0 }
        var actions = actions(for: target, pasteboard: pasteboard, showWorktree: showWorktree)
        if let otherWorktree { actions.showOtherWorktree = { showWorktree(otherWorktree, tip) } }
        if let review { actions.review = review }
        actions.replay = { [weak self] in self?.replayHistory(ofBranch: name) }
        actions.delete = delete
        actions.deleteFromRemotes = deleteFromRemotes
        actions.checkOutFrom = checkOutFrom
        return HistoryMenu.entries(for: target, in: situation, actions: actions)
    }

    /// What right-clicking a tag in the refs card offers, which is what its badge
    /// in history offers.
    ///
    /// - Parameter looksForHead: Whether to find out if `HEAD` has the commit, which
    ///   walks back from `HEAD`. Without it, Cherry-pick is offered unless the
    ///   commit is `HEAD`'s, and its dialog says if `HEAD` has it.
    func menuEntries(
        forTag name: String,
        commit: ObjectID,
        looksForHead: Bool = true,
        pasteboard: NSPasteboard = .general,
        showWorktree: @escaping (String, ObjectID?) -> Void
    ) -> [RefMenu.Entry] {
        let target = HistoryMenu.Target(commit: commit, shortID: String(commit.hex.prefix(8)), ref: name)
        var situation = situation(for: target)
        situation.headContains = looksForHead ? headContains(commit: commit) : nil
        let actions = actions(for: target, pasteboard: pasteboard, showWorktree: showWorktree)
        return HistoryMenu.entries(for: target, in: situation, actions: actions)
    }

    private func situation(for target: HistoryMenu.Target) -> HistoryMenu.Situation {
        HistoryMenu.Situation(
            currentBranch: history?.refs.currentBranch,
            head: history?.refs.head,
            canChange: canChangeHistory,
            isBusy: branch.isBusy,
            relation: target.ref.flatMap(relation),
            isRemoteCopyOfCurrentBranch: target.ref.map(isRemoteCopyOfCurrentBranch) ?? false,
            reviewBase: target.refIsBranch ? target.ref.flatMap(reviewBase(for:))?.title : nil,
            status: branch.status,
            push: target.ref.flatMap(pushToRun(for:)),
            remotes: remoteNames,
            tagRemote: target.refIsTag ? branch.tagRemote : nil,
            isJJ: isJJWorkspace,
            makesJJWorkspaces: session.location.isJJ
        )
    }

    /// What Push runs for a local branch, whether or not it's the one checked
    /// out, or nil when there's nothing to push, git would reject it, or what
    /// the branch tracks hasn't been read yet.
    private func pushToRun(for ref: String) -> Push? {
        if ref == history?.refs.currentBranch { return branch.pushToRun }
        guard ref.hasPrefix(Ref.branchPrefix), let relation = relation(of: ref) else { return nil }
        return branch.pushToRun(for: ref, relation)
    }

    /// The remotes' copies of a bookmark that jj doesn't track, each of which
    /// its menu offers to track, by the bookmark's full name in git, as
    /// `refs/heads/main`, or a remote's copy's, as `refs/remotes/origin/main`
    /// (decision 148). jj's bookmarks are as of its last operation.
    func trackChoices(for ref: String) -> [HistoryMenu.Choice] {
        var choices: [HistoryMenu.Choice] = []
        for bookmark in history?.jj?.bookmarks ?? [] {
            for remote in bookmark.remotes where !remote.isTracked {
                let matches = ref.hasPrefix(Ref.branchPrefix)
                    ? ref == Ref.branchPrefix + bookmark.name
                    // A remote's name and a bookmark's can both have slashes.
                    : ref == Ref.remoteBranchPrefix + remote.name + "/" + bookmark.name
                guard matches else { continue }
                let title = bookmark.name + "@" + remote.name
                let edit = JJEdit.track(bookmark: bookmark.name, remote: remote.name)
                choices.append(HistoryMenu.Choice(title: title) { [jjEdits] in jjEdits.run(edit, .track(title)) })
            }
        }
        return choices
    }

    private func actions(
        for target: HistoryMenu.Target,
        pasteboard: NSPasteboard,
        showWorktree: @escaping (String, ObjectID?) -> Void
    ) -> HistoryMenu.Actions {
        let commit = target.commit
        let short = String(commit.hex.prefix(8))
        let label = target.ref.map(Ref.shortName) ?? short
        var actions = HistoryMenu.Actions()
        if isJJWorkspace {
            if let ref = target.ref { actions.track = trackChoices(for: ref) }
            actions.canRunJJ = jjEdits.canRun && !workspaceIsStale
            // On a bookmark, by its name, as in `main@origin`.
            let name = target.refIsBranch ? target.ref.map(Ref.jjName) : nil
            if canStartChange(on: commit) {
                actions.newChange = { [weak self] in self?.startChange(on: commit, named: name) }
            }
            if canEditChange(commit) {
                actions.editChange = { [weak self] in self?.editChange(commit) }
            }
            if canRebase(onto: commit) {
                actions.rebaseOnto = { [weak self] in self?.rebase(onto: commit, named: name) }
            }
            if target.refIsLocalBranch, let name, canDeleteBookmark(name) {
                actions.deleteBookmark = { [weak self] in self?.deleteBookmark(name) }
            }
            if canAbandonChange(commit) {
                actions.abandonChange = (!bookmarksAbandoned(with: commit).isEmpty, { [weak self] in self?.abandonChange(commit) })
            }
            if history?.jj != nil {
                // From the row whose menu asked for it, as git's Branch here…
                // is (decision 83).
                actions.newBookmark = { [weak self] in self?.startBookmark(at: commit, from: MenuAnchor.current) }
            }
            actions.moveBookmark = bookmarksMovable(to: commit).map { bookmark in
                HistoryMenu.Choice(title: bookmark) { [weak self] in self?.moveBookmark(bookmark, to: commit) }
            }
        }
        actions.checkOut = { [weak self] in
            guard let self, let ref = target.ref else { return }
            checkOut(ref: ref, showWorktree: showWorktree)
        }
        actions.checkOutCommit = { [weak self] in self?.checkOutDetached(commit: commit) }
        actions.integrate = { [weak self] way in
            guard let ref = target.ref else { return }
            self?.branch.askToIntegrate(way, ref: ref)
        }
        actions.cherryPick = { [weak self] in self?.askToCherryPick(commit: commit) }
        actions.reset = { [weak self] in self?.askToReset(to: commit, subject: target.subject) }
        actions.revert = { [weak self] in self?.askToRevert(commit: commit) }
        // Their popovers hang from the row whose menu asked for them (decision 83).
        actions.newBranch = { [weak self] in self?.branch.startNewBranch(at: commit, named: label, from: MenuAnchor.current) }
        actions.newWorktree = { [weak self] in self?.branch.startNewBranch(at: commit, named: label, inNewWorktree: true, from: MenuAnchor.current) }
        actions.newTag = { [weak self] in self?.branch.startNewTag(at: commit, named: label, from: MenuAnchor.current) }
        actions.pull = { [weak self] in self?.branch.pull() }
        actions.push = { [weak self] in self?.branch.push() }
        actions.forcePush = { [weak self] in self?.branch.askToForcePush() }
        actions.fetch = { [weak self] in self?.branch.fetch() }
        if let ref = target.ref, target.refIsLocalBranch, ref != history?.refs.currentBranch {
            let upstream = relation(of: ref)?.upstream
            let pushRemote = relation(of: ref)?.pushRemote
            if upstream?.remote != nil || (upstream == nil && (pushRemote ?? branch.status?.pushRemote) != nil) {
                let push = pushToRun(for: ref)
                actions.pushBranch = { [weak self] in
                    if let push { self?.branch.push(branch: ref, by: push) }
                }
            }
            if let upstream {
                actions.fastForwardBranch = { [weak self] in self?.branch.fastForward(branch: ref, toUpstream: upstream.name) }
            }
        }
        if let ref = target.ref, target.refIsLocalBranch {
            let upstream = relation(of: ref)?.upstream
            // The status knows the current branch's upstream before the refs do.
            let isCurrent = ref == history?.refs.currentBranch && branch.status?.branch == ref
            actions.rename = { [weak self] in
                if isCurrent {
                    self?.branch.startRename(from: MenuAnchor.current)
                } else {
                    self?.branch.startRename(of: ref, upstream: upstream, from: MenuAnchor.current)
                }
            }
        }
        if let ref = target.ref, target.refIsTag, let remote = branch.tagRemote {
            actions.pushTag = { [weak self] in self?.branch.push(tag: Ref.shortName(ref), to: remote) }
        }
        actions.copy = { text in
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
        }
        if let ref = target.ref {
            actions.review = { [weak self] in self?.review(branch: ref) }
            actions.setUpstream = { [weak self] remote in self?.setUpstream(of: ref, to: remote) }
        }
        return actions
    }
}
