import Foundation
import GitCore
import GitRunner
import Observation
import RepositoryEngine

/// Where the message of a worktree's next commit is kept while someone is writing
/// it, so that switching between agents or quitting Roga doesn't lose it. It's
/// what someone typed rather than anything about the repository, so it lives with
/// Roga's own settings and not in the repository.
struct CommitDrafts {
    var read: (_ worktree: String) -> String
    var write: (_ worktree: String, _ message: String) -> Void

    static let standard = CommitDrafts { worktree in
        UserDefaults.standard.string(forKey: key(worktree)) ?? ""
    } write: { worktree, message in
        if message.isEmpty {
            UserDefaults.standard.removeObject(forKey: key(worktree))
        } else {
            UserDefaults.standard.set(message, forKey: key(worktree))
        }
    }

    /// Keeps nothing, for tests.
    static let none = CommitDrafts { _ in "" } write: { _, _ in }

    private static func key(_ worktree: String) -> String {
        "commitDraft " + worktree
    }
}

extension CommitComposer.Action {
    /// What the button says when the box's row is short of room: the verb
    /// without its count, as `Commit` for `Commit 2 Files`.
    var shortTitle: String {
        switch title {
        case "Stage All and Commit": "Commit All"
        case "Amend Commit": "Amend"
        case "Continue Rebase": "Continue"
        case _ where title.hasPrefix("Commit "): "Commit"
        default: title
        }
    }

    /// What its item in Commit's menu says, in the sentence case of a menu
    /// in the window, as `Commit 2 files`.
    var menuTitle: String {
        String(title.prefix(1)) + title.dropFirst().lowercased()
    }
}

/// Stage All and Commit staged nothing, because all there was to stage were
/// submodules that staging would take commits away from (decision 75).
struct NothingToCommit: Error, CustomStringConvertible {
    let leftOut: [DiffFile]

    var description: String {
        let it = leftOut.count == 1 ? "it" : "them"
        return "There's nothing to commit, because Stage All \(SubmoduleWords.leftOut(leftOut) ?? "left out a submodule"). "
            + "Update \(it), or stage \(it) from the diff panel's menu if you mean to go back."
    }
}

/// The message of a worktree's next commit, and making that commit (decision 30).
@Observable
final class CommitComposer {
    enum Phase: Equatable {
        case idle
        /// git is committing, which takes as long as the user's hooks and signing do.
        case committing
        /// git or a hook refused, and this is what it printed.
        case failed(String)
    }

    /// The button at the right of the box's row.
    struct Action: Equatable {
        var title: String
        var isEnabled: Bool
    }

    /// What kind of commit the box makes, which its row says and Amend changes
    /// (decision 180).
    enum Kind: Equatable {
        case new
        /// The first commit of a repository or of an orphan branch, with
        /// nothing before it to amend.
        case first
        /// The one that takes the place of the commit `HEAD` is on, by its
        /// short hash.
        case amend(String)

        /// What the row says.
        var title: String {
            switch self {
            case .new: "New commit"
            case .first: "First commit"
            case .amend(let hash): "Amend \(hash)"
            }
        }

        /// What it says when the row is short of room.
        var shortTitle: String {
            switch self {
            case .new: "New"
            case .first: "First"
            case .amend: "Amend"
            }
        }

        /// What the menu's item for amending says. The hash comes once it's
        /// chosen, since a hash there doesn't say which commit it is.
        static let amendItem = "Amend the last commit"
    }

    /// The message, which is what the box edits.
    var message = "" {
        didSet {
            guard message != oldValue else { return }
            saveDraft()
            generator.messageChanged(to: message)
        }
    }
    /// Whether the next commit replaces the one `HEAD` is on.
    private(set) var isAmending = false
    /// Whether Amend is still reading the message of the commit `HEAD` is on.
    /// Until that message is in the box, the box holds the draft for a new
    /// commit, so Describe waits rather than rewrite the wrong message.
    private(set) var isReadingAmendedMessage = false
    private(set) var phase = Phase.idle
    /// Whether committing has taken long enough to say what it's waiting for.
    private(set) var isSlow = false
    /// The latest commit made here, which can be taken back.
    private(set) var lastCommit: MadeCommit?
    /// Goes up when something asks for the keyboard to go to the box.
    private(set) var focusRequests = 0
    /// What the worktree is partway through, if anything.
    private(set) var stoppedWork: StoppedWork?
    /// The message of the commit a rebase stopped on, which the box shows as it is
    /// and can't change yet.
    private(set) var rebaseMessage = ""
    /// Has an agent write the message, for the box's Describe button and the
    /// Changes menu (decision 41). It's another one once a box made for the
    /// worktree again has taken over the agent that was writing here.
    private(set) var generator: MessageGenerator

    /// The full name of the branch the next commit goes on, which is the
    /// current branch, or before a branch's first commit the one `HEAD`
    /// names. It's nil for a detached `HEAD`.
    @ObservationIgnored var currentBranch: () -> String? = { nil }
    /// Whether the worktree is a jj workspace, where a git commit would leave
    /// the old working copy behind as a change with no description, so Commit
    /// runs `jj commit`, and the box writes the working copy's description
    /// (decisions 141 and 142).
    @ObservationIgnored var isJJWorkspace = false
    /// Runs Commit, Describe and New Change in a jj workspace.
    @ObservationIgnored var jjEdits: JJEdits?
    /// The working copy's description in a jj workspace, which the box shows
    /// in gray while it's empty, and which Commit keeps then.
    @ObservationIgnored var workingCopyDescription: () -> String = { "" }
    /// Whether the jj workspace is stale, so that jj refuses to run until its
    /// files are updated.
    @ObservationIgnored var workspaceIsStale: () -> Bool = { false }
    /// Whether the jj workspace's working copy changes any files, without
    /// which Commit would only make an empty change.
    @ObservationIgnored var workingCopyChangesFiles: () -> Bool = { true }
    /// The fix being made for a conflict, while the jj workspace's working
    /// copy is one, which the box gives way to, and what its buttons do
    /// (decision 145).
    @ObservationIgnored var jjFix: () -> JJFix? = { nil }
    @ObservationIgnored var squashFix: () -> Void = {}
    @ObservationIgnored var cancelResolving: () -> Void = {}
    /// Whether the changes can be stashed now, and what stashes them
    /// (decision 81), for the menu of the box's count.
    @ObservationIgnored var canStash: () -> Bool = { false }
    @ObservationIgnored var stash: () -> Void = {}
    /// Selects a commit that was just made, when nothing's left to commit.
    @ObservationIgnored var select: (ObjectID) -> Void = { _ in }
    /// Selects the row for uncommitted changes, as soon as it's there.
    @ObservationIgnored var showChanges: () -> Void = {}
    /// How long committing runs before the box says what it's waiting for.
    @ObservationIgnored var slowDelay = Duration.milliseconds(600)

    /// The repository, which the generator reads the staged changes from.
    @ObservationIgnored let session: RepositorySession
    /// The worktree's folder, which the command that writes its message runs in.
    @ObservationIgnored let worktree: String
    @ObservationIgnored private let branch: BranchModel
    /// The worktree's files, which the generator tells whether anything's
    /// staged from.
    @ObservationIgnored let changes: SelectedChanges
    @ObservationIgnored private let drafts: CommitDrafts
    /// The agents writing in every worktree, one of which this box takes
    /// over when it's made while an agent writes for its worktree.
    @ObservationIgnored private let generators: MessageGenerators
    /// What was in the box before Amend replaced it with the commit's own message.
    @ObservationIgnored private var draftBeforeAmending: String?
    /// The message git had ready for a merge or a revert, while it hasn't been changed.
    @ObservationIgnored private var mergeMessage: String?
    /// The message of the latest commit made here, for putting back.
    @ObservationIgnored private var lastMessage = ""
    @ObservationIgnored private(set) var readingMessage: Task<Void, Never>?
    /// Counts Amend's reads of `HEAD`'s message, so that one Amend has since
    /// left behind doesn't say the latest one is done.
    @ObservationIgnored private var amendReads = 0
    @ObservationIgnored private var slowNote: Task<Void, Never>?

    init(
        session: RepositorySession,
        worktree: String,
        branch: BranchModel,
        changes: SelectedChanges,
        drafts: CommitDrafts,
        generators: MessageGenerators = .shared
    ) {
        self.session = session
        self.worktree = worktree
        self.branch = branch
        self.changes = changes
        self.drafts = drafts
        self.generators = generators
        let writing = generators.writing(in: worktree)
        generator = writing ?? MessageGenerator(generators: generators)
        message = drafts.read(worktree)
        if let writing {
            takeOver(writing)
        } else {
            generator.attach(to: self)
        }
    }

    /// Takes over an agent that's writing for this worktree in a box that
    /// was made before, whose window has closed or forgotten it, so that the
    /// message comes here. This box shows what that one did meanwhile: the
    /// text from before the agent started, under the bars, and Amend when
    /// the agent is rewriting the message of the commit `HEAD` is on. The
    /// draft for a new commit is then the one Amend saved.
    private func takeOver(_ writing: MessageGenerator) {
        let previous = writing.composer
        writing.attach(to: self)
        if writing.amends {
            draftBeforeAmending = message
            isAmending = true
        }
        message = writing.before
        previous?.letGo(of: writing)
    }

    /// Lets the agent that's writing here go to a newer box for the worktree,
    /// and starts again with a generator of its own.
    private func letGo(of writing: MessageGenerator) {
        guard generator === writing else { return }
        generator = MessageGenerator(generators: generators)
        generator.attach(to: self)
    }

    private var isMerging: Bool { stoppedWork == .merge }
    private var isReverting: Bool {
        if case .revert = stoppedWork { true } else { false }
    }
    private var isCherryPicking: Bool {
        if case .cherryPick = stoppedWork { true } else { false }
    }
    private var isRebasing: Bool {
        if case .rebase = stoppedWork { true } else { false }
    }

    /// Whether the box has more than blank lines and spaces in it.
    var hasMessage: Bool {
        !message.allSatisfy(\.isWhitespace)
    }

    /// Whether there's a commit to amend, and nothing partway through in the way.
    var canAmend: Bool {
        !isJJWorkspace && stoppedWork == nil && changes.loaded?.head != nil
    }

    /// Whether Amend can be turned on or off now: there's a commit to amend, and
    /// no commit is being made and no agent is writing, either of which would
    /// end with the wrong message in the box.
    var canToggleAmend: Bool {
        canAmend && phase != .committing && !generator.isWriting
    }

    /// Whether the box shows text that can't be changed, because it isn't the
    /// message of a commit that's being made.
    var isMessageReadOnly: Bool {
        isRebasing || phase == .committing || generator.isWriting
    }

    /// The text the box shows.
    var shownMessage: String {
        isRebasing ? rebaseMessage : message
    }

    /// How long the first line is, which turns red past `subjectLimit`.
    var subjectLength: Int {
        shownMessage.prefix { !$0.isNewline }.count
    }

    /// As long as a subject should be, by git's own habit.
    static let subjectLimit = 72

    /// What kind of commit the box makes, or nil while there's no choosing:
    /// in a jj workspace, which is always on a change, and while a merge, a
    /// revert, a cherry-pick or a rebase is partway, which Commit's own words
    /// and the branch's row say.
    var kind: Kind? {
        guard !isJJWorkspace, stoppedWork == nil, let loaded = changes.loaded else { return nil }
        guard let head = loaded.head else { return .first }
        return isAmending ? .amend(String(head.hex.prefix(8))) : .new
    }

    /// How much is uncommitted, or nil until git has listed it, and while
    /// nothing is.
    var changeCount: ChangeCount? {
        changes.loaded.flatMap(ChangeCount.init)
    }

    /// Whether Commit has a chevron, whose menu has Commit and Push. While a
    /// merge, a revert, a cherry-pick or a rebase is partway, that can't run,
    /// so there'd be nothing in it to choose.
    var hasMoreWaysToCommit: Bool {
        stoppedWork == nil
    }

    /// What the box says while it's empty: the working copy's description in
    /// a jj workspace, which Commit keeps, and otherwise what to write and how
    /// many files it covers, which Commit's words leave out in a narrow row.
    var placeholder: String {
        guard isJJWorkspace else {
            guard stoppedWork == nil, !isAmending, let loaded = changes.loaded, loaded.fileCount > 0 else { return "Message" }
            let staged = loaded.staged.count
            let count = staged > 0 ? staged : loaded.fileCount
            return "Describe the changes in \(count.formatted()) \(staged > 0 ? "staged " : "")\(count == 1 ? "file" : "files")"
        }
        let description = workingCopyDescription().trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? "Description" : description
    }

    /// Whether the chevron can be opened, which it can while its menu has
    /// something to choose: Commit and Push while Commit can be pressed, and
    /// New Change in a jj workspace all along.
    var canChooseMoreWaysToCommit: Bool {
        if isJJWorkspace { return canRunJJ }
        return hasMoreWaysToCommit && action.isEnabled
    }

    /// A sentence about something worth knowing before committing.
    var note: String? {
        if isJJWorkspace { return nil }
        // A branch that tracks main goes to the remote under its own name, so
        // main isn't what its next push has to overwrite (decision 205).
        if isAmending, branch.forcePushTarget != nil, let status = branch.status, let upstream = status.upstream, status.ahead == 0, let head = changes.loaded?.head {
            return "\(head.hex.prefix(8)) is on \(Ref.shortName(upstream)), so pushing this afterward will need a force push."
        }
        if stoppedWork == nil, currentBranch() == nil, changes.loaded != nil {
            return "No branch will point to this commit until you start one from it."
        }
        return nil
    }

    /// What the button says and whether it can be pressed.
    var action: Action {
        if phase == .committing { return Action(title: "Committing…", isEnabled: false) }
        if isJJWorkspace {
            // jj refuses a change with no description when it's pushed, so
            // Commit wants one, from the box or already on the change. An
            // empty change has nothing to commit, as in git, and New Change
            // starts another (decision 142).
            let hasDescription = hasMessage || !workingCopyDescription().allSatisfy(\.isWhitespace)
            return Action(title: "Commit", isEnabled: canRunJJ && !generator.isWriting && hasDescription && workingCopyChangesFiles())
        }
        // Nothing commits while git is busy, while an agent is still writing
        // the message, or while Amend hasn't put the commit's message in the
        // box, which until then has the draft for a new commit.
        guard !branch.isBusy, !generator.isWriting, !isReadingAmendedMessage else {
            return Action(title: buttonTitle, isEnabled: false)
        }
        let conflicts = changes.conflictsLeft
        if conflicts > 0 {
            return Action(title: conflicts == 1 ? "1 Conflict Left" : "\(conflicts.formatted()) Conflicts Left", isEnabled: false)
        }
        if isRebasing { return Action(title: "Continue Rebase", isEnabled: true) }
        return Action(title: buttonTitle, isEnabled: hasMessage && (hasSomethingToCommit || isAmending))
    }

    /// Whether Commit stages everything before it commits, which it does with
    /// nothing staged.
    private var stagesFirst: Bool {
        !isJJWorkspace && !isAmending && !isMerging && !isRebasing && changes.loaded?.staged.isEmpty == true
    }

    /// Whether the next commit takes every change, staged or not, so that an
    /// agent describes them all (decision 186).
    var commitsEverything: Bool {
        stagesFirst && changes.loaded?.conflicted.isEmpty == true && hasSomethingToCommit
    }

    /// Whether a commit would have anything in it: something staged, or with
    /// nothing staged, something that staging everything would stage. That
    /// leaves out a submodule that's behind what's recorded, and one with only
    /// files of its own changed (decision 75), so a worktree with nothing else
    /// has nothing to commit.
    private var hasSomethingToCommit: Bool {
        guard let loaded = changes.loaded, loaded.fileCount > 0 else { return false }
        if !loaded.staged.isEmpty || !loaded.untracked.isEmpty || isMerging { return true }
        return loaded.unstaged.contains { file in
            // One that hasn't been read yet may have commits to record.
            switch file.submoduleStaging {
            case nil, .recordsNewCommits, .unknown: true
            case .takesCommitsAway, .takesSomeAndAddsSome, .nothingToStage: false
            }
        }
    }

    private var buttonTitle: String {
        if case .failed = phase { return "Try Again" }
        if isRebasing { return "Continue Rebase" }
        if isAmending { return "Amend Commit" }
        if isMerging { return "Commit Merge" }
        if isReverting { return "Commit Revert" }
        if isCherryPicking { return "Commit Cherry-Pick" }
        let staged = changes.loaded?.staged.count ?? 0
        if staged == 0 { return "Stage All and Commit" }
        return staged == 1 ? "Commit 1 File" : "Commit \(staged.formatted()) Files"
    }

    /// Whether a failure could have been a hook's, so that skipping hooks could help.
    /// git says the same few words when signing fails, which hooks have nothing to do with.
    var canSkipHooks: Bool {
        guard case .failed(let output) = phase else { return false }
        return !output.contains("failed to sign") && !output.contains("failed to write commit object")
    }

    func askForFocus() {
        focusRequests += 1
    }

    /// Whether the box takes the keyboard as it shows, for a click that brings
    /// the box back, since only a box that's there hears `askForFocus`.
    @ObservationIgnored var takesFocusAsItShows = false

    /// Fills the box with the message of the commit `HEAD` is on, or puts back what
    /// was there before.
    func setAmending(_ isOn: Bool) {
        guard isOn != isAmending, phase != .committing, !generator.isWriting else { return }
        if case .failed = phase { phase = .idle }
        guard isOn else {
            isAmending = false
            isReadingAmendedMessage = false
            message = draftBeforeAmending ?? ""
            draftBeforeAmending = nil
            return
        }
        guard let head = changes.loaded?.head else { return }
        draftBeforeAmending = message
        isAmending = true
        isReadingAmendedMessage = true
        amendReads += 1
        let read = amendReads
        readingMessage = Task {
            let commit = try? await session.commits([head]).first ?? nil
            guard read == amendReads else { return }
            defer { isReadingAmendedMessage = false }
            guard let commit, isAmending else { return }
            message = commit.message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Hears what the worktree is partway through whenever someone looks, and shows
    /// the message git has ready for it.
    func worktreeIsPartway(through work: StoppedWork?) {
        guard work != stoppedWork else { return }
        stoppedWork = work
        if work != nil {
            // An agent was writing for a commit that isn't the one being made
            // now, so it stops before Amend goes off, which it would otherwise
            // refuse while the agent writes.
            generator.stop()
            setAmending(false)
        }
        // A merge or a revert that was aborted takes its message along, unless
        // someone changed it.
        if work == nil, let mergeMessage, message == mergeMessage { message = "" }
        mergeMessage = nil
        rebaseMessage = ""
        guard let work else { return }
        readingMessage = Task {
            let text = try? await session.message(for: work, in: worktree)
            guard work == stoppedWork, let text else { return }
            if work.leavesAMessage {
                if hasMessage { return }
                mergeMessage = text
                message = text
            } else {
                rebaseMessage = text
            }
        }
    }

    /// Does what the button says. With nothing staged, that's staging everything
    /// first, all of which is listed right above the box. Your hooks and signing run.
    ///
    /// - Parameter skippingHooks: Whether to leave out the user's hooks, which is
    ///   only offered once one has failed.
    func commit(skippingHooks: Bool = false) {
        guard action.isEnabled else { return }
        if isJJWorkspace { return commitThroughJJ() }
        if isRebasing {
            branch.run(.continuingRebase, failure: "Can't continue the rebase") { [session, worktree] in
                try await session.continueRebase(in: worktree)
                return "Continued"
            }
            return
        }
        let request = CommitRequest(message: message, amends: isAmending, skipsHooks: skippingHooks)
        // An agent's note is about the message, which is now on its way into a commit.
        generator.forget()
        let stagesFirst = stagesFirst
        let wasAmending = isAmending
        phase = .committing
        isSlow = false
        slowNote = Task {
            guard (try? await Task.sleep(for: slowDelay)) != nil else { return }
            isSlow = true
        }
        branch.run(.committing, failure: "Can't commit") { [self, session, worktree] in
            defer {
                slowNote?.cancel()
                isSlow = false
            }
            do {
                // A press of Space may still be on its way to git.
                await changes.applyingIndexChanges?.value
                // Staging everything leaves out a submodule that it would take
                // commits away from, which the title row then says (decision 75).
                var leftOut: [DiffFile] = []
                if stagesFirst {
                    leftOut = try await session.stageEverything(in: worktree)
                    // With nothing else to stage, git would only say that
                    // there's nothing to commit, and not why.
                    if !leftOut.isEmpty, try await session.status(in: worktree).staged.isEmpty {
                        throw NothingToCommit(leftOut: leftOut)
                    }
                }
                let made = try await session.commit(request, in: worktree)
                finish(made, message: request.message)
                if (try? await session.status(in: worktree).fileCount) == 0 { select(made.id) }
                let committed = "\(wasAmending ? "Amended" : "Committed") \(made.id.hex.prefix(8))"
                return SubmoduleWords.leftOut(leftOut).map { "\(committed) · \($0)" } ?? committed
            } catch is CancellationError {
                phase = .idle
            } catch {
                phase = .failed(error.dialogMessage)
            }
            return nil
        }
    }

    // MARK: jj

    /// Whether jj can run here now: nothing else is running, and the
    /// workspace isn't stale.
    var canRunJJ: Bool {
        isJJWorkspace && jjEdits?.canRun == true && !workspaceIsStale()
    }

    /// Whether Describe can run, which writes what's in the box as the working
    /// copy's description.
    var canDescribe: Bool {
        canRunJJ && hasMessage && !generator.isWriting
    }

    /// Whether an agent describing the working copy starts from words: the
    /// box's, or else the change's own description (decision 157).
    var hasDescriptionDraft: Bool {
        hasMessage || !workingCopyDescription().allSatisfy(\.isWhitespace)
    }

    /// Whether New Change can run, which leaves the working copy as it is and
    /// starts an empty change on top of it.
    var canStartChange: Bool { canRunJJ }

    /// Describes the working copy with what's in the box, or with its own
    /// description when the box is empty, and starts a new change on top of
    /// it: `jj commit`.
    private func commitThroughJJ() {
        let text = hasMessage ? message : workingCopyDescription()
        generator.forget()
        jjEdits?.run(.commit(text), .commit) { [weak self] in self?.emptyBox(ifStill: text) }
    }

    /// Writes what's in the box as the working copy's description:
    /// `jj describe`.
    func describe() {
        guard canDescribe else { return }
        let text = message
        generator.forget()
        jjEdits?.run(.describe(text), .describe) { [weak self] in self?.emptyBox(ifStill: text) }
    }

    /// Writes an agent's description on the change it read, by its change ID,
    /// since the working copy may have moved meanwhile, and empties the box
    /// once jj has it, unless the box has changed from `draft` since
    /// (decision 157).
    ///
    /// - Returns: Whether jj could start, which it can't while something
    ///   else runs it or the workspace is stale.
    func describe(_ change: String, with text: String, replacing draft: String) -> Bool {
        guard canRunJJ, let jjEdits else { return false }
        jjEdits.run(.describeChange(change, message: text), .describe) { [weak self] in self?.emptyBox(ifStill: draft) }
        return true
    }

    /// Moves everything the working copy changes into its parent: `jj squash`.
    func squashChanges() {
        guard canRunJJ else { return }
        jjEdits?.run(.squashEverything, .squash)
    }

    /// Starts an empty change on top of the working copy: `jj new`. What's in
    /// the box stays there, for the new change.
    func startChange() {
        guard canStartChange else { return }
        jjEdits?.run(.new, .new)
    }

    /// Empties the box once jj has what was in it, unless it's been changed
    /// since, which would be the start of the next description.
    func emptyBox(ifStill text: String) {
        if message == text { message = "" }
    }

    /// Commits, then pushes the way `↑` does.
    func commitAndPush() {
        commit()
        guard phase == .committing, let running = branch.running else { return }
        Task {
            await running.value
            guard phase == .idle, lastCommit != nil else { return }
            await branch.refresh()
            branch.push()
        }
    }

    /// Stops a commit that's taking too long, as when a hook has hung.
    func stop() {
        branch.running?.cancel()
    }

    private func finish(_ made: MadeCommit, message: String) {
        lastMessage = message
        lastCommit = made.previous == nil ? nil : made
        isAmending = false
        draftBeforeAmending = nil
        phase = .idle
        self.message = ""
        branch.undoFinished = made.previous == nil ? nil : .init(help: "Undo Last Commit") { [weak self] in self?.undoLastCommit() }
    }

    /// Whether Changes > Undo Commit can take back the latest commit made here.
    /// It can't once the title row's counts say the branch has nothing to
    /// push, because its upstream has the commit then, or `HEAD` has moved,
    /// which undoing refuses anyway. Undoing asks git in any case, which also
    /// refuses when the commit went to some other remote branch.
    var canUndoLastCommit: Bool {
        guard !isJJWorkspace, lastCommit != nil, !branch.isBusy else { return false }
        guard let status = branch.status, status.upstream != nil else { return true }
        return status.ahead > 0
    }

    /// Takes back the latest commit made here, leaving its files staged, and puts
    /// its message back in the box. It won't if anything has moved `HEAD` since,
    /// or once a remote branch has the commit, since the branch would then be
    /// behind what's been pushed.
    ///
    /// An agent that's writing stops, since it's describing what was staged
    /// before the commit's files came back, and its message would take the
    /// place of the one this puts back.
    func undoLastCommit() {
        guard let commit = lastCommit, !branch.isBusy else { return }
        let restored = lastMessage
        branch.run(nil, failure: "Can't undo the commit", changesNothing: true) { [self, session, worktree] in
            try await session.undo(commit, in: worktree)
            lastCommit = nil
            generator.stop()
            // A note's Undo would put back what was there before the agent
            // wrote, rather than the message this brings back.
            generator.forget()
            message = restored
            showChanges()
            return "Last commit undone"
        }
    }

    private func saveDraft() {
        if isAmending {
            drafts.write(worktree, draftBeforeAmending ?? "")
        } else if message == mergeMessage {
            drafts.write(worktree, "")
        } else {
            drafts.write(worktree, message)
        }
    }
}
