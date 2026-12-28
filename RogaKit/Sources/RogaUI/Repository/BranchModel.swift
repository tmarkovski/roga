import Askpass
import Foundation
import GitCore
import GitRunner
import MenuUI
import Observation
import RepositoryEngine

/// A worktree's branch in the title row: where it stands against its upstream,
/// and fetching, pulling, pushing and starting a new branch (decisions 19 and
/// 20). All of this acts on the branch the worktree has checked out, whatever is
/// selected in history. Deleting a branch is here because it can't run alongside
/// those, and it acts on whichever branch's menu someone opened.
@Observable
final class BranchModel {
    /// What git is doing because someone asked it to. Nothing else runs until
    /// it finishes.
    enum Action: Equatable {
        case pulling
        case pushing
        case forcePushing
        case fetching
        case undoing
        case aborting
        case deletingFromRemote
        case committing
        case continuingRebase
        case reverting
        case merging
        case fastForwarding
        case rebasing
        case cherryPicking
        /// Checking out the commit that's recorded for a submodule (decision 75).
        case updatingSubmodule
        /// Changing a jj workspace through jj (decision 142).
        case squashing
        case splitting
        case discarding
        case describing
        case startingChange
        case updatingWorkspace
        case revertingOperation
        /// Going back from the fix for a jj conflict and abandoning it
        /// (decision 145).
        case cancellingResolve
        /// Rebasing a jj workspace's working copy onto the trunk, which is how
        /// `↓` brings in what was fetched there (decision 148).
        case rebasingOntoTrunk
        /// Making a jj bookmark follow its copy on a remote (decision 148).
        case tracking
        /// Moving a jj workspace's working copy to a change from history, to
        /// work in it (decision 149).
        case editingChange
        /// Deleting a jj bookmark that no remote has a copy of that jj tracks.
        /// Deleting one that a remote has too is `deletingFromRemote`, since
        /// it pushes (decision 151).
        case deletingBookmark
        /// Abandoning a jj change from history (decision 155).
        case abandoning
        /// Making a jj bookmark on a change from history, or moving one there
        /// (decision 158).
        case creatingBookmark
        case movingBookmark

        /// Whether this sends commits to a remote or brings them from one, as
        /// a push, a force push and deleting from a remote, which pushes too,
        /// and a pull do, or a jj workspace's `↓`. What they did stays in the
        /// branch's row for less time than other notes (decision 127).
        var isPushOrPull: Bool {
            switch self {
            case .pulling, .pushing, .forcePushing, .deletingFromRemote, .rebasingOntoTrunk: true
            default: false
            }
        }

        var title: String {
            switch self {
            case .pulling: "Pulling…"
            case .pushing: "Pushing…"
            case .forcePushing: "Force pushing…"
            case .fetching: "Fetching…"
            case .undoing: "Undoing…"
            case .aborting: "Aborting…"
            case .deletingFromRemote: "Deleting…"
            case .committing: "Committing…"
            case .continuingRebase: "Continuing…"
            case .reverting: "Reverting…"
            case .merging: "Merging…"
            case .fastForwarding: "Fast-forwarding…"
            case .rebasing: "Rebasing…"
            case .cherryPicking: "Cherry-picking…"
            case .updatingSubmodule: "Updating…"
            case .squashing: "Squashing…"
            case .splitting: "Splitting…"
            case .discarding: "Discarding…"
            case .describing: "Describing…"
            case .startingChange: "Starting a change…"
            case .updatingWorkspace: "Updating…"
            case .revertingOperation: "Reverting…"
            case .cancellingResolve: "Going back…"
            case .rebasingOntoTrunk: "Rebasing…"
            case .tracking: "Tracking…"
            case .editingChange: "Switching…"
            case .deletingBookmark: "Deleting…"
            case .abandoning: "Abandoning…"
            case .creatingBookmark: "Creating…"
            case .movingBookmark: "Moving…"
            }
        }
    }

    /// Which way the commits go, for a count in the title row.
    enum Direction: Equatable {
        case pull
        case push
    }

    /// Something git refused, and what it said about that.
    /// A remote as it's being typed. This lives with the question rather than in
    /// the view, because a button that Return presses can keep the action it had
    /// when it was first enabled, so its action has to read this when it runs.
    struct RemoteDraft: Equatable {
        var name = ""
        var url = ""
        var pushURL = ""
        /// The remote being changed, or nil for a new one.
        var editing: RemoteSetup?

        init(name: String = "", url: String = "", pushURL: String = "") {
            self.name = name
            self.url = url
            self.pushURL = pushURL
        }

        /// A remote's own name and URLs, to change them.
        init(editing remote: RemoteSetup) {
            let start = RemoteEdit(remote)
            self.init(name: start.name, url: start.url, pushURL: start.pushURL)
            editing = remote
        }

        var remote: NewRemote {
            NewRemote(name: trimmed(name), url: trimmed(url), pushURL: trimmed(pushURL))
        }

        /// The changes to the remote being changed, or nil for a new one.
        var edit: RemoteEdit? {
            editing.map { RemoteEdit($0, name: trimmed(name), url: trimmed(url), pushURL: trimmed(pushURL)) }
        }

        private func trimmed(_ text: String) -> String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// What removing a remote takes with it.
    struct RemoteRemoval: Equatable {
        var name: String
        /// How many of its remote branches Roga has.
        var branchCount: Int
        /// The short names of the local branches that push to it or pull from it.
        var branches: [String]
    }

    struct Failure: Equatable {
        var title: String
        var message: String
        /// What ran, by its arguments after `git`, which shows above what git said.
        /// Without it, the message goes with the dialog's words.
        var command: [String]? = nil
        /// Whether the dialog can say that nothing changed.
        var changedNothing = false
        /// What the dialog says about how far it got, in place of that.
        var summary: DialogText? = nil

        /// Says what went wrong with something git was asked to run.
        init(title: String, error: any Error, changedNothing: Bool = false) {
            if let refused = error as? RefusedWithChangesAside {
                self.init(title: title, message: refused.refusal.dialogMessage, command: refused.refusal.gitArguments)
                summary = .sentences([
                    "The Git operation failed to complete. Your uncommitted changes are still in \(code: refused.aside.message).",
                    "Git output is shown below.",
                ])
                return
            }
            self.init(title: title, message: error.dialogMessage, command: error.gitArguments, changedNothing: changedNothing)
        }

        init(title: String, message: String, command: [String]? = nil, changedNothing: Bool = false) {
            self.title = title
            self.message = message
            self.command = command
            self.changedNothing = changedNothing
        }
    }

    /// A pull, a merge, a rebase, a revert or a cherry-pick that hit a conflict, which
    /// Roga can't resolve, so it asks whether to undo it or leave it for the command line.
    struct Conflict: Equatable {
        /// The merge or rebase a pull stopped partway through, or the revert.
        var work: StoppedWork
        /// The files in conflict. git prints these to its standard output, which
        /// a failure doesn't keep, so they come from asking it again.
        var files: [String]
        /// What ran and stopped, by its arguments after `git`.
        var ran: [String]? = nil
        /// How many files were staged before a revert that was to leave its changes
        /// uncommitted. Undoing it takes those back to `HEAD` too.
        var stagedBefore = 0
        /// The uncommitted changes that were set aside for the pull, which undoing
        /// it puts back (decision 59).
        var aside: ChangesAside? = nil
        /// Whether someone asked for this merge or rebase by name, rather than a pull
        /// turning into one.
        var isOwnWork = false

        /// Whether a pull stopped, rather than something asked for by name.
        var startedByPull: Bool {
            switch work {
            case .revert, .cherryPick: false
            case .merge, .rebase: !isOwnWork
            }
        }
    }

    /// Uncommitted changes that were set aside for a pull or for going to a commit,
    /// and came back with conflicts, until the user has said what to do (decision 59).
    struct PutBackConflict: Equatable {
        var aside: ChangesAside
        /// The files in conflict.
        var files: [String]
        /// What ran, each by its arguments after `git`: setting the changes aside,
        /// the move, and putting them back.
        var ran: [[String]]

        /// What the move is called in a sentence, as in `the pull`.
        var noun: String {
            switch aside.move {
            case .pull: "pull"
            case .reset: "reset"
            case .detach: "switch"
            case .merge: "merge"
            case .rebase: "rebase"
            case .cherryPick: "cherry-pick"
            }
        }
    }

    /// A stash someone put back that stopped on conflicts, until they've said what
    /// to do (decision 81). git keeps the stash in the list then.
    struct StashConflict: Equatable {
        var stash: ObjectID
        /// What git called it, as in `stash@{1}`.
        var name: String
        /// The files in conflict.
        var files: [String]
        /// What was staged before, which undoing goes back to, or nil when that
        /// couldn't be read and there's no Undo.
        var indexBefore: ObjectID?
        /// What ran, by its arguments after `git`.
        var ran: [String]
        /// Whether it was kept in the list on purpose, rather than by the conflict.
        var keeping: Bool
    }

    /// git refused a move, and the uncommitted changes that were set aside for it
    /// couldn't go back either, which the dialog has to say.
    struct RefusedWithChangesAside: Error {
        var refusal: any Error
        var aside: ChangesAside
    }

    /// A force push that's waiting for someone to agree to what it overwrites.
    struct ForcePush: Equatable {
        var branch: String
        /// The remote branch it overwrites, by its short name.
        var remoteBranch: String
        /// How many commits it overwrites, and the first few.
        var count: Int
        var commits: [ListedCommit]
        /// What agreeing to it runs, which the dialog shows.
        var push: Push
    }

    /// A merge or a rebase that's waiting for someone to agree to it.
    struct PendingIntegration: Equatable {
        var integration: BranchIntegration
        /// The newest commits it's about.
        var commits: [ListedCommit]
    }

    /// Where a new branch or tag starts, when that isn't where the worktree is.
    struct NewRefStart: Equatable {
        var commit: ObjectID
        /// What to call it, such as a branch's name or a short hash.
        var label: String
    }

    /// A deletion that's waiting for someone to agree to it.
    struct PendingDeletion: Equatable {
        var deletion: BranchDeletion
        /// The newest commits it loses.
        var commits: [ListedCommit]
        /// The short names of the branches beside it that are staying because they're
        /// checked out, which the dialog mentions.
        var checkedOut: [String] = []
    }

    /// Deleting some of several branches, while someone chooses which.
    struct BranchChoice: Equatable {
        /// Which branches these are, which says what the dialog is called and
        /// which of them start on.
        enum Kind: Equatable {
            /// The branches on one commit, from history's Delete….
            case onCommit
            /// The merged branches that the button on the refs card's Branches
            /// heading deletes, with the main branch's short name.
            case merged(into: String)
            /// The merged branches that the button on the Only on remotes
            /// heading deletes, with the main branch's short name (decision
            /// 209).
            case mergedOnRemotes(into: String)
            /// The local branches in a folder of the refs card, from the folder's
            /// menu, with the folder's path, as in `tm/`.
            case folder(String)
            /// The local branches picked in the refs card with Command or Shift.
            case picked
        }

        var deletion: CommitBranchesDeletion
        /// The full names of what's picked so far. This lives with the question rather
        /// than in the view, so that a button reads it when it's pressed.
        var picked: Set<String>
        /// The newest commits that deleting all of them loses.
        var commits: [ListedCommit]
        var kind: Kind

        /// A folder's branches and the ones picked in the refs card all start on,
        /// since someone asked for those by name. Otherwise it starts with every
        /// local branch going and every remote branch staying, unless those local
        /// branches are all there is and would take commits with them. There's no
        /// telling then which name to keep, so nothing starts on. Of the branches
        /// merged on remotes, only the ones that look like finished work of yours
        /// start on, since someone may still be using the rest, and those come
        /// first, so that a long list opens on what's going (decision 209).
        init(deletion: CommitBranchesDeletion, commits: [ListedCommit], kind: Kind = .onCommit) {
            self.deletion = deletion
            self.commits = commits
            self.kind = kind
            let local = deletion.branches.filter { $0.place == .local }
            switch kind {
            case .folder, .picked:
                picked = Set(local.map(\.ref))
            case .onCommit, .merged:
                let losesCommits = deletion.lostCount > 0 && local.count == deletion.branches.count
                picked = losesCommits ? [] : Set(local.map(\.ref))
            case .mergedOnRemotes:
                let finished = deletion.branches.filter(Self.isFinished)
                picked = Set(finished.map(\.ref))
                self.deletion.branches = finished + deletion.branches.filter { !Self.isFinished($0) }
            }
        }

        /// Whether a branch looks like finished work of yours: its last commit is
        /// yours, and a merge brought that very commit into the main branch.
        private static func isFinished(_ branch: BranchDeletion) -> Bool {
            branch.lastCommit.map { $0.isYours && $0.wasMerged } ?? false
        }

        /// Whether someone may still be using any of the branches, by the same
        /// measure.
        var someMayBeInUse: Bool { !deletion.branches.allSatisfy(Self.isFinished) }

        /// What the dialog asks.
        var title: String {
            switch kind {
            case .onCommit: "Choose branches to delete"
            case .merged: "Delete merged branches?"
            case .mergedOnRemotes: "Delete merged branches from \(remotes.count == 1 ? remotes[0] : "remotes")?"
            case .folder(let path): "Delete the branches in \(path)?"
            case .picked: deletion.branches.count == 1 ? "Delete 1 branch?" : "Delete \(deletion.branches.count.formatted()) branches?"
            }
        }

        /// The remotes that have any of the branches, from A to Z.
        var remotes: [String] {
            let names = deletion.branches.compactMap { branch -> String? in
                if case .remote(let remote, _) = branch.place { remote } else { nil }
            }
            return Set(names).sorted()
        }

        /// What's picked, with remotes last, because they're shared.
        var deletions: [BranchDeletion] {
            let picked = deletion.branches.filter { self.picked.contains($0.ref) }
            return picked.filter { !$0.reachesRemote } + picked.filter(\.reachesRemote)
        }

        /// How many commits go with what's picked. A commit stays while any branch
        /// that leads to it stays.
        var lostCount: Int {
            deletion.lostCount(deleting: picked)
        }

        /// Whether what's picked can't be brought back, or reaches a remote.
        var isDestructive: Bool {
            lostCount > 0 || deletions.contains(where: \.reachesRemote)
        }

        /// Picks a branch that isn't picked, and the other way around.
        mutating func flip(_ ref: String) {
            if picked.remove(ref) == nil { picked.insert(ref) }
        }
    }

    /// The most commits to list before a force push or a deletion.
    private static let overwrittenLimit = DialogContent.listLimit
    /// The most commits to tint in history while the pointer is over a count,
    /// and to fade because the branch is missing them.
    private static let previewLimit = 1000
    /// How long what happened stays in the title row.
    private static let finishedDuration = Duration.seconds(3)
    /// How long `Pushed` or `Pulled` stays, beside the house that's still
    /// going, before the two go on out together (decision 127).
    private static let pushedOrPulledDuration = Duration.seconds(2)
    /// How long it stays when it comes with a button for undoing it, which takes
    /// a moment to get to.
    private static let undoableDuration = Duration.seconds(8)
    /// What a refusal says above jj's own words when jj won't run because
    /// the workspace is stale (decision 152).
    static let staleSummary: DialogText = "Another workspace changed this working copy, so jj won't run here until its files are updated. Click Update below the tabs."

    /// What kind of note says what just happened, which decides how long it
    /// stays in the title row.
    enum FinishedNote {
        /// What a push or a pull did, as in `Pushed`.
        case pushedOrPulled
        /// Anything else that has no button, as in `Merged`.
        case plain
        /// One with a button for undoing it, or a sentence that takes a moment
        /// to read.
        case lingering
    }

    /// How long a note of this kind stays.
    static func timeToShow(_ note: FinishedNote) -> Duration {
        switch note {
        case .pushedOrPulled: pushedOrPulledDuration
        case .plain: finishedDuration
        case .lingering: undoableDuration
        }
    }

    let session: RepositorySession
    /// The worktree's folder.
    let worktree: String
    /// Where the branch stands, or nil when the worktree isn't on a branch, or
    /// its branch has no commits yet.
    private(set) var status: BranchStatus?
    /// How far the branch is from the main branch on the remote, which the
    /// branch's popover says (decisions 120 and 133), or nil when
    /// the repository has no main branch, this is the main branch, or it
    /// hasn't been worked out yet.
    var mainDistance: MainDistance? {
        measuredBranch == status?.branch ? measuredDistance : nil
    }
    /// What `mainDistance` was last worked out as, and for which branch,
    /// which keeps it from saying one branch's distance for another just
    /// after a checkout.
    private var measuredDistance: MainDistance?
    private var measuredBranch: String?
    /// What became of the repository's latest fetch.
    private(set) var fetchRecord = FetchRecord()
    /// Whether Roga is fetching by itself, which the branch's tooltip says and the
    /// Fetch button shows by dropping the house through it.
    private(set) var isFetchingByItself = false
    /// What git is doing because someone asked it to.
    private(set) var action: Action?

    /// Whether any fetch is running, whoever asked for it, which the Fetch button
    /// shows by dropping the house through it (decisions 45 and 57).
    var isFetching: Bool { action == .fetching || isFetchingByItself }

    /// What just happened, as in `Pulled`, for a moment.
    private(set) var finished: String?
    /// The action that `finished` is about, so that its house can keep going
    /// beside the words, or nil when they were announced rather than run.
    private(set) var finishedAction: Action?
    /// Whether the house plays for `action`, and keeps going beside the words
    /// about what it did: whether it was on in Settings as the action started
    /// and has stayed on since. Turning it off takes it away at once, and
    /// turning it back on waits for the next action, so that the house
    /// doesn't zoom in partway through one (decision 112).
    private(set) var playsHouse = true
    /// What takes back what just happened, as for a commit. It's set before `work`
    /// returns, and it goes along with the words.
    var undoFinished: FinishedUndo?
    /// What to tell the user about something that didn't work, until they've
    /// seen it.
    var failure: Failure?
    /// A password, a token or a passphrase that git or ssh is asking for while
    /// something runs, until someone answers or cancels (issue 187).
    var credentialPrompt: CredentialPrompt?
    /// A pull or a revert that stopped on a conflict, until the user has said what
    /// to do.
    var conflict: Conflict?
    /// Changes set aside for a move that came back with conflicts, until the user
    /// has said what to do.
    var putBackConflict: PutBackConflict?
    /// A stash someone put back that came back with conflicts, until they've said
    /// what to do.
    var stashConflict: StashConflict?
    /// A pull that needs someone to choose between rebasing and merging.
    var pullChoice: PullChoice?
    /// What the worktree is stuck partway through, whoever started it, which
    /// takes the place of the counts. The worktree's model keeps this current.
    var unfinished: UnfinishedWork?
    /// A merge, a rebase or a revert that's waiting for someone to agree to abort it.
    var pendingAbort: StoppedWork?
    /// A force push that's waiting for someone to agree to it.
    var forcePush: ForcePush?
    /// A merge or a rebase that's waiting for someone to agree to it.
    var pendingIntegration: PendingIntegration?
    /// A deletion that's waiting for someone to agree to it.
    var pendingDeletion: PendingDeletion?
    /// What's been typed into the dialog for adding or changing a remote, while
    /// it's open.
    var remoteDraft: RemoteDraft?
    /// The remote being asked about removing.
    var remoteRemoval: RemoteRemoval?
    /// Tells the menus to read the remotes again, since adding or choosing one
    /// needn't move any ref.
    @ObservationIgnored var remotesChanged: () -> Void = {}
    /// The names of the repository's remotes, as the menus last read them.
    @ObservationIgnored var remoteNames: () -> [String] = { [] }
    /// What the main branch may be called on the remotes, as history's refs have
    /// it. Until those have been read, it could be any branch.
    var mainNames = MainNames([])
    /// The order the remotes come in, as history has it, which the branch row
    /// names them in.
    var remoteOrder = RemoteOrder([String]())
    /// A deletion that's waiting for someone to choose what goes.
    var branchChoice: BranchChoice?
    /// Whether the popover for a new branch shows.
    var isCreatingBranch = false
    /// Whether that popover starts with In a new worktree checked, as it does
    /// from Create's Worktree… in history.
    var startsInNewWorktree = false
    /// The commit that popover starts the branch from, when someone chose one.
    var newBranchStart: NewRefStart?
    /// The stash that popover makes the branch from, with `git stash branch`,
    /// when someone chose one (decision 81).
    var newBranchStash: StashDetails?
    /// The commit that the popover for a new tag puts it on, while that shows.
    var newTagStart: NewRefStart?
    /// Where the popover for a new branch or tag hangs when it was asked for from
    /// a row's menu, such as Create in history or New branch from stash… in the
    /// refs card, or nil to hang from the New Branch button (decision 83).
    var newRefPlace: MenuAnchor.Place?
    /// The branch that the popover for renaming is for, while it shows.
    var renameStart: RenameStart?
    /// Where that popover hangs when a row's menu asked for it, or nil to hang
    /// from the branch's name in the branch row.
    var renamePlace: MenuAnchor.Place?

    /// Shows the popover for a new branch under the New Branch button, starting
    /// from where the worktree is.
    func startNewBranch() {
        newRefPlace = nil
        isCreatingBranch = true
    }

    /// Shows the popover for a new branch, starting from a commit.
    ///
    /// - Parameter place: Where the menu that asked for it opened, which the
    ///   popover hangs from, or nil for the New Branch button.
    func startNewBranch(at commit: ObjectID, named label: String, inNewWorktree: Bool = false, from place: MenuAnchor.Place? = nil) {
        guard !isBusy else { return }
        newBranchStash = nil
        newBranchStart = NewRefStart(commit: commit, label: label)
        newRefPlace = place
        startsInNewWorktree = inNewWorktree
        isCreatingBranch = true
    }

    /// Shows the popover for a new branch made where a stash was made, which
    /// switches the worktree to it and puts the stash back there, where it
    /// always fits (decision 81).
    ///
    /// - Parameter place: Where the menu that asked for it opened, which the
    ///   popover hangs from, or nil for the New Branch button.
    func startNewBranch(fromStash stash: StashDetails, from place: MenuAnchor.Place? = nil) {
        guard !isBusy else { return }
        newBranchStart = nil
        newBranchStash = stash
        newRefPlace = place
        startsInNewWorktree = false
        isCreatingBranch = true
    }

    /// Shows the popover for a new tag on a commit.
    ///
    /// - Parameter place: Where the menu that asked for it opened, which the
    ///   popover hangs from, or nil for the New Branch button.
    func startNewTag(at commit: ObjectID, named label: String, from place: MenuAnchor.Place? = nil) {
        guard !isBusy else { return }
        newRefPlace = place
        newTagStart = NewRefStart(commit: commit, label: label)
    }

    /// Whether the user wants Roga to fetch by itself.
    @ObservationIgnored private let fetchesByItself: () -> Bool
    /// Says that the worktree or its branches changed, because of something Roga
    /// did, and returns once the sidebar knows.
    @ObservationIgnored private let reportBranchChange: () async -> Void
    /// Whether a checkout is running, which nothing here may run alongside.
    @ObservationIgnored var isCheckingOut: () -> Bool = { false }
    /// Whether the worktree is a jj workspace, where pulling, merging,
    /// rebasing and switching to a new branch would each move git's `HEAD`
    /// under jj, so none of them start (decision 141). Fetching and pushing
    /// work as they do anywhere.
    @ObservationIgnored var isJJWorkspace = false
    /// Says that jj refused to run here because the workspace is stale,
    /// which Roga can't always tell ahead of time (decision 152).
    @ObservationIgnored var heardWorkingCopyIsStale: () -> Void = {}
    /// Whether a jj workspace is stale, which the branch row says before
    /// anything else, with Update (decision 163).
    @ObservationIgnored var jjIsStale: () -> Bool = { false }
    @ObservationIgnored var updateStaleWorkingCopy: () -> Void = {}
    /// The pushes `↑` offers in a jj workspace, which go through jj, since
    /// there's no branch checked out for git to push (decision 142).
    @ObservationIgnored var jjPushes: () -> [JJPushChoice] = { [] }
    /// What `↓` rebases a jj workspace's working copy onto, when the trunk has
    /// changes it doesn't, and what runs the rebase (decision 148).
    @ObservationIgnored var jjPull: () -> JJPullChoice? = { nil }
    @ObservationIgnored var rebaseOntoTrunk: () -> Void = {}
    /// Where `↑` can push under a new bookmark in a jj workspace, if it can
    /// (decision 146).
    @ObservationIgnored var jjNewBookmark: () -> JJNewBookmark? = { nil }
    /// The new bookmark `↑`'s popover names, while it shows.
    var newBookmark: JJNewBookmark?
    /// The change New bookmark here… makes a bookmark on, from a change's
    /// menu in a jj workspace, while its popover shows. The popover hangs at
    /// `newRefPlace` (decision 158).
    var bookmarkHere: JJBookmarkHere?
    /// Makes a bookmark on a change in a jj workspace, by its name.
    @ObservationIgnored var jjCreateBookmark: (String, JJBookmarkHere) -> Void = { _, _ in }
    /// The conflict a jj workspace's working copy is on, or the one it's
    /// resolving, and what the branch row's buttons for it do (decision 145).
    @ObservationIgnored var jjConflict: () -> JJConflictLine? = { nil }
    @ObservationIgnored var resolveJJConflict: () -> Void = {}
    @ObservationIgnored var cancelJJResolving: () -> Void = {}
    /// Asks the worktree's model to look at what a fetch or a pull may have moved.
    @ObservationIgnored var lookAgain: () -> Void = {}
    /// Asks the worktree's model to select the row for uncommitted changes and
    /// its first conflicted file, for resolving it (decision 60).
    @ObservationIgnored var showConflicts: () -> Void = {}
    /// How many files are staged in the worktree, which aborting a revert takes back.
    @ObservationIgnored var stagedFiles: () -> Int = { 0 }
    /// Asks history to tint these commits, or none.
    @ObservationIgnored var showPreview: ([ObjectID]) -> Void = { _ in }
    /// Asks history to fade these commits, which the branch is missing from its
    /// upstream, or none.
    @ObservationIgnored var showMissing: ([ObjectID]) -> Void = { _ in }
    /// How long the house takes to play once for an action, which is how long
    /// the action stays in the title row when git finishes sooner.
    @ObservationIgnored var timeToPlayHouse: (Action) -> Duration = { $0.timeToPlayHouse }
    /// Whether the house is on in Settings, as an action starts and whenever
    /// a setting changes.
    @ObservationIgnored var animatesHouse: () -> Bool = { UserDefaults.standard.animatesHouse }
    @ObservationIgnored private var defaultsObserver: (any NSObjectProtocol)?
    /// How long what happened stays in the title row, given what kind of note
    /// it is. Tests stretch it, so that a slow run doesn't see it go before
    /// they look.
    @ObservationIgnored var timeToShowFinished: (_ note: FinishedNote) -> Duration = { BranchModel.timeToShow($0) }
    @ObservationIgnored private(set) var running: Task<Void, Never>?
    /// Where the answer to `credentialPrompt` goes.
    @ObservationIgnored var credentialReply: CheckedContinuation<String?, Never>?
    /// The password typed beside a username, for git's next question.
    @ObservationIgnored var heldPassword: (host: String?, password: String)?
    /// Whether someone cancelled a question while `running` ran, so its refusal
    /// needn't show.
    @ObservationIgnored var promptWasCancelled = false
    /// Finding out what deleting a branch would come to.
    @ObservationIgnored private(set) var preparingDeletion: Task<Void, Never>?
    /// Finding out what a merge or a rebase would come to.
    @ObservationIgnored private(set) var preparingIntegration: Task<Void, Never>?
    @ObservationIgnored private(set) var quietFetch: Task<Void, Never>?
    @ObservationIgnored private(set) var previewing: Task<Void, Never>?
    /// Works out `mainDistance`, apart from the look that asked, since a merge
    /// that git tries can take a while in a large repository.
    @ObservationIgnored private(set) var measuring: Task<Void, Never>?
    /// How many times the branch has looked for the commits it's missing.
    @ObservationIgnored private var missingLooks = 0
    @ObservationIgnored private var finishedNote: Task<Void, Never>?

    init(
        session: RepositorySession,
        worktree: String,
        fetchesByItself: @escaping () -> Bool = { UserDefaults.standard.fetchesByItself },
        reportBranchChange: @escaping () async -> Void = {}
    ) {
        self.session = session
        self.worktree = worktree
        self.fetchesByItself = fetchesByItself
        self.reportBranchChange = reportBranchChange
        defaultsObserver = DefaultsChanges.observe { [weak self] in
            self?.houseSettingMayHaveChanged()
        }
    }

    isolated deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    /// Once the house is turned off, it sits out the rest of the action under
    /// way and the words about what it did, even if it's turned back on first.
    func houseSettingMayHaveChanged() {
        if playsHouse, !animatesHouse() { playsHouse = false }
    }

    /// Reads where the branch stands, and which commits it's missing from its
    /// upstream. When git can't say, it keeps what it knew.
    func refresh() async {
        guard let status = try? await session.branchStatus(in: worktree) as BranchStatus??, !Task.isCancelled else { return }
        self.status = status
        measureMainDistance()
        await listMissingCommits()
        if fetchRecord == FetchRecord() { fetchRecord = await session.lastFetch() }
    }

    /// Works out how far the branch is from the main branch on the remote,
    /// again, which comes straight back while neither has moved. A worktree
    /// that isn't on a branch has nothing to say. When git can't say, it
    /// keeps what it knew.
    private func measureMainDistance() {
        measuring?.cancel()
        guard let branch = status?.branch else {
            measuring = nil
            return
        }
        let previous = mainDistance
        measuring = Task { [session, worktree] in
            guard let distance = try? await session.mainDistance(of: branch, after: previous, in: worktree) as MainDistance??,
                  !Task.isCancelled else { return }
            measuredDistance = distance
            measuredBranch = branch
        }
    }

    /// Asks history to fade the commits that `↓` counts, the ones a pull would
    /// bring in, or none when the branch isn't behind. A branch that has no
    /// upstream, or a detached `HEAD`, isn't.
    private func listMissingCommits() async {
        missingLooks += 1
        let look = missingLooks
        guard let status, status.behind > 0, let upstream = status.upstream else {
            showMissing([])
            return
        }
        // A later look knows better, since `HEAD` or the upstream may have moved.
        guard let ids = try? await session.commits(from: "HEAD", to: upstream, limit: Self.previewLimit, in: worktree),
              !Task.isCancelled, look == missingLooks else { return }
        showMissing(ids)
    }

    /// The branch's short name.
    private var branchName: String { status.map { Ref.shortName($0.branch) } ?? "" }

    /// The upstream's short name, or nil when there's none.
    private var upstreamName: String? { status?.upstream.map(Ref.shortName) }

    /// Whether anything that someone asks for has to wait.
    var isBusy: Bool { action != nil || running != nil || isCheckingOut() }

    // MARK: Fetching

    /// Fetches because Roga became active or a window started showing the
    /// repository, unless the user turned that off (decision 20). Nothing shows
    /// while it runs or if it fails, except under the branch's name, in its
    /// tooltip and in its popover. The session decides whether it's been long
    /// enough since the last one, and the Fetch button turns only when it has
    /// been, since even a quick fetch plays a whole drop.
    func fetchByItself() {
        guard fetchesByItself(), action == nil, quietFetch == nil, status?.remote != nil || isJJWorkspace else { return }
        quietFetch = Task {
            // Someone may have started something while the session answered.
            guard await session.quietFetchIsDue(), action == nil, let remote = await remoteToFetch() else {
                quietFetch = nil
                return
            }
            isFetchingByItself = true
            let before = fetchRecord
            let record = await session.fetchQuietly(from: remote)
            fetchRecord = record
            isFetchingByItself = false
            quietFetch = nil
            if record != before { lookAgain() }
        }
    }

    /// Fetches because someone asked to. Nothing opens in the title row, because
    /// the house drops through the Fetch button while it runs, and when it's done
    /// a count appears or ticks up (decisions 45 and 57). A fetch Roga started by
    /// itself stops, so that this one can report what goes wrong.
    func fetch() {
        guard let remote = fetchRemote else { return }
        run(.fetching, failure: "Can't fetch from \(remote)") { [session, worktree] in
            try await session.fetch(from: remote, in: worktree)
            return nil
        }
    }

    /// The remote Fetch fetches from: the branch's, or in a jj workspace,
    /// which is never on a branch, `origin` or else the first remote, as the
    /// menus last read them (decision 148).
    var fetchRemote: String? {
        status?.remote ?? (isJJWorkspace ? Self.workspaceRemote(among: remoteNames()) : nil)
    }

    /// `fetchRemote`, or in a jj workspace whose remotes the menus haven't
    /// read yet, as when a window has only just opened, the one from git's
    /// list.
    private func remoteToFetch() async -> String? {
        if let fetchRemote { return fetchRemote }
        guard isJJWorkspace else { return nil }
        return Self.workspaceRemote(among: (try? await session.remoteNames(in: worktree)) ?? [])
    }

    /// The remote a jj workspace fetches from, among the repository's.
    static func workspaceRemote(among names: [String]) -> String? {
        names.contains("origin") ? "origin" : names.first
    }

    // MARK: Pulling

    /// Pulls the way clicking `↓` does. When the branch has diverged and the user's
    /// configuration doesn't say how, it asks. In a jj workspace it rebases the
    /// working copy onto the trunk instead (decision 148).
    func pull() {
        if isJJWorkspace {
            if !isBusy, jjPull() != nil { rebaseOntoTrunk() }
            return
        }
        guard let status else { return }
        if let pull = status.pull {
            self.pull(pull)
        } else if status.hasDiverged {
            askHowToPull()
        }
    }

    /// Asks whether to rebase or merge.
    private func askHowToPull() {
        guard !isBusy, let status, let upstream = upstreamName else { return }
        // The count under the pointer won't say the pointer has left.
        preview(nil)
        pullChoice = PullChoice(branch: branchName, upstream: upstream, behind: status.behind, ahead: status.ahead)
    }

    /// Runs the pull that someone chose, and makes it the way this repository
    /// pulls from now on if they asked for that.
    func confirmPull() {
        guard let pullChoice else { return }
        self.pullChoice = nil
        pull(pullChoice.pick, remembering: pullChoice.remembers)
    }

    func pull(_ pull: Pull, remembering: Bool = false) {
        guard !isJJWorkspace else { return }
        let move = status?.upstream.map { ChangesAside.Move.pull(upstream: $0, rebases: rebases(pull)) }
        let message = "Roga: before pulling \(branchName)"
        runMove(
            .pulling,
            failure: "Can't pull \(branchName)",
            move: move,
            message: message,
            arguments: pull.arguments,
            done: "Pulled",
            before: { [session, worktree] in if remembering { try await session.remember(pull, in: worktree) } },
            work: { [session, worktree] in try await session.pull(pull, in: worktree) }
        )
    }

    /// Runs something that moves `HEAD` and can stop on a conflict. Uncommitted changes
    /// that git would refuse to overwrite go aside and come back afterward (decision 59).
    ///
    /// - Parameters:
    ///   - move: What it means for uncommitted changes, or nil to leave them to git.
    ///   - message: The stash's message, if they go aside.
    ///   - arguments: What it runs, for the dialog when they come back with conflicts.
    ///   - done: What the title row says afterward.
    ///   - isOwnWork: Whether someone asked for this by name, rather than a pull.
    ///   - before: What has to happen first, and can stop it.
    private func runMove(
        _ action: Action,
        failure title: String,
        move: ChangesAside.Move?,
        message: String,
        arguments: [String],
        done: String,
        isOwnWork: Bool = false,
        before: @escaping () async throws -> Void = {},
        work: @escaping () async throws -> Void
    ) {
        run(action, failure: title, changesNothing: true) { [session, worktree] in
            try await before()
            let wasStopped = (try? await session.stoppedWork(in: worktree)) != nil
            var aside: ChangesAside?
            if let move, !wasStopped {
                aside = try await session.setAsideChanges(inTheWayOf: move, message: message, in: worktree)
            }
            do {
                try await work()
            } catch {
                // git hit a conflict just now, so this is its own mess to clean up,
                // rather than one that was there already.
                if !wasStopped, let stopped = try? await session.stoppedWork(in: worktree) {
                    let status = try? await session.status(in: worktree)
                    self.conflict = Conflict(work: stopped, files: status?.conflicted.map(\.path) ?? [], ran: error.gitArguments, aside: aside, isOwnWork: isOwnWork)
                    return nil
                }
                try await self.putBack(afterRefusing: error, aside)
                throw error
            }
            guard let aside else { return done }
            return try await self.putBack(aside, ran: [ChangesAside.arguments(message: message), arguments], done: done)
        }
    }

    // MARK: Merging and rebasing

    /// Finds out what bringing in a branch would come to. A fast-forward goes
    /// straight away, because it can't lose or rewrite anything, and a merge or a
    /// rebase asks, which is where it says what comes in.
    ///
    /// - Parameter ref: The other branch's full name.
    func askToIntegrate(_ way: BranchIntegration.Way, ref: String) {
        guard !isJJWorkspace, !isBusy, preparingIntegration == nil else { return }
        let name = Self.shortened(Ref.shortName(ref))
        preparingIntegration = Task {
            do {
                let integration = try await session.prepareToIntegrate(way, ref: ref, limit: Self.overwrittenLimit, in: worktree)
                if integration.incomingCount == 0 {
                    let here = integration.branch.map(Ref.shortName) ?? "HEAD"
                    failure = Failure(title: "Already up to date", message: "\(here) already contains all commits from \(name).", changedNothing: true)
                } else if way == .fastForward {
                    integrate(integration)
                } else {
                    pendingIntegration = PendingIntegration(integration: integration, commits: await listed(integration.listed))
                }
            } catch {
                failure = Failure(title: "Can't bring in \(name)", error: error, changedNothing: true)
            }
            preparingIntegration = nil
        }
    }

    /// Runs the merge or the rebase that was asked about.
    func confirmIntegration() {
        guard let pendingIntegration else { return }
        self.pendingIntegration = nil
        integrate(pendingIntegration.integration)
    }

    private func integrate(_ integration: BranchIntegration) {
        let other = Self.shortened(Ref.shortName(integration.ref))
        let here = integration.branch.map { Self.shortened(Ref.shortName($0)) } ?? "HEAD"
        let action: Action
        let title: String
        let message: String
        let done: String
        switch integration.way {
        case .merge:
            (action, title, message, done) = (.merging, "Can't merge \(other) into \(here)", "Roga: before merging \(other) into \(here)", "Merged \(other)")
        case .fastForward:
            (action, title, message, done) = (.fastForwarding, "Can't fast-forward \(here)", "Roga: before fast-forwarding \(here) to \(other)", "Fast-forwarded to \(other)")
        case .rebase:
            (action, title, message, done) = (.rebasing, "Can't rebase \(here) onto \(other)", "Roga: before rebasing \(here) onto \(other)", "Rebased onto \(other)")
        }
        runMove(
            action,
            failure: title,
            move: integration.move,
            message: message,
            arguments: integration.arguments,
            done: done,
            isOwnWork: true,
            before: { [session, worktree] in try await session.checkHead(of: integration, in: worktree) },
            work: { [session, worktree] in try await session.integrate(integration, in: worktree) }
        )
    }

    /// Applies a commit to the branch.
    ///
    /// - Parameter select: Hears the new commit.
    func cherryPick(_ pick: CommitCherryPick, select: @escaping (ObjectID) -> Void) {
        let short = String(pick.commit.hex.prefix(8))
        runMove(
            .cherryPicking,
            failure: "Can't cherry-pick \(short)",
            move: .cherryPick(pick.commit),
            message: "Roga: before cherry-picking \(short)",
            arguments: pick.arguments,
            done: "Cherry-picked \(short)",
            isOwnWork: true,
            work: { [session, worktree] in select(try await session.cherryPick(pick, in: worktree)) }
        )
    }

    /// Whether git will rebase for this pull, which makes it refuse any uncommitted
    /// change rather than only the ones its commits would overwrite. A fast-forward
    /// rebases too when the config says to.
    private func rebases(_ pull: Pull) -> Bool {
        switch pull {
        case .rebase: true
        case .merge: false
        case .fastForward, .configured: status?.pullRebase.map { !["false", "no", "off", "0"].contains($0.lowercased()) } ?? false
        }
    }

    /// Goes to a commit the way `commitSwitch` says. Uncommitted changes that git
    /// would refuse to overwrite go aside and come back afterward (decision 59).
    ///
    /// - Returns: What the title row says about that, or nil when there's nothing
    ///   to say, or a dialog says it.
    /// - Throws: What git said when it refused, once the changes are back where
    ///   they were.
    func go(_ commitSwitch: CommitSwitch) async throws -> String? {
        var move: ChangesAside.Move?
        var message = ""
        switch commitSwitch.way {
        case .movingBranch(let name) where commitSwitch.mode == .keep:
            move = .reset(to: commitSwitch.commit)
            message = "Roga: before resetting \(Ref.shortName(name)) to \(commitSwitch.shortCommit)"
        case .movingBranch:
            // `--soft` and `--mixed` leave the files alone, and `--hard` overwrites
            // them because someone said to, so nothing can be in the way.
            break
        case .detaching:
            move = .detach(at: commitSwitch.commit)
            message = "Roga: before switching to \(commitSwitch.shortCommit)"
        }
        var aside: ChangesAside?
        if let move { aside = try await session.setAsideChanges(inTheWayOf: move, message: message, in: worktree) }
        do {
            try await session.run(commitSwitch, in: worktree)
        } catch {
            try await putBack(afterRefusing: error, aside)
            throw error
        }
        guard let aside else { return nil }
        return try await putBack(aside, ran: [ChangesAside.arguments(message: message), commitSwitch.arguments], done: nil)
    }

    /// Puts back changes that were set aside for a move git refused, which left
    /// `HEAD` where they fit.
    ///
    /// - Throws: `RefusedWithChangesAside` when they couldn't go back.
    private func putBack(afterRefusing refusal: any Error, _ aside: ChangesAside?) async throws {
        guard let aside else { return }
        if (try? await session.putBack(aside, in: worktree)) != .back {
            throw RefusedWithChangesAside(refusal: refusal, aside: aside)
        }
    }

    /// Puts back changes that were set aside for a move that went through.
    ///
    /// - Parameters:
    ///   - ran: What ran so far, for the dialog when they come back with conflicts.
    ///   - done: What the title row says about the move, if anything.
    /// - Returns: What the title row says, or nil when a dialog says how it went.
    private func putBack(_ aside: ChangesAside, ran: [[String]], done: String?) async throws -> String? {
        switch try await session.putBack(aside, in: worktree) {
        case .back:
            return done.map { "\($0) · uncommitted changes restored" } ?? "Uncommitted changes restored"
        case .conflicted(let files):
            putBackConflict = PutBackConflict(aside: aside, files: files, ran: ran + [ChangesAside.putBackArguments])
            return nil
        case .stillAside(let popped, let said):
            failure = Self.stillAside(aside, ran: popped, said: said)
            return nil
        }
    }

    /// Says that git wouldn't put changes back, such as when an agent wrote to one
    /// of the files meanwhile, so they're still in the stash.
    private static func stillAside(_ aside: ChangesAside, ran: [String], said: String) -> Failure {
        var failure = Failure(title: "Your changes are still in a stash", message: said, command: ran)
        failure.summary = .sentences([
            "Git couldn't restore your changes without overwriting files in the worktree. Your changes are saved in \(code: aside.message).",
            "Git output is shown below.",
        ])
        return failure
    }

    /// Goes back to before the pull or the revert that stopped on a conflict, and
    /// puts back any changes that were set aside for the pull.
    func undoConflict() {
        guard let conflict else { return }
        self.conflict = nil
        let what = conflict.startedByPull ? "pull" : conflict.work.noun
        run(.undoing, failure: "Can't undo the \(what)") { [session, worktree] in
            guard let aside = conflict.aside else {
                try await session.abort(conflict.work, in: worktree)
                return "Undid the \(what)"
            }
            let putBack = try await session.undo(puttingBack: aside, stopped: conflict.work, in: worktree)
            return self.finishUndoing(what, putBack, aside)
        }
    }

    /// Goes back to before a move whose changes came back with conflicts, and puts
    /// them back there.
    func undoPutBack() {
        guard let conflict = putBackConflict else { return }
        putBackConflict = nil
        run(.undoing, failure: "Can't undo the \(conflict.noun)") { [session, worktree] in
            let putBack = try await session.undo(puttingBack: conflict.aside, stopped: nil, in: worktree)
            return self.finishUndoing(conflict.noun, putBack, conflict.aside)
        }
    }

    /// Takes back putting a stash back that stopped on conflicts: the files it
    /// had go back to what was staged before, and the stash stays in the list
    /// (decision 81).
    func undoStashConflict() {
        guard let conflict = stashConflict else { return }
        stashConflict = nil
        guard let indexBefore = conflict.indexBefore else { return }
        run(.undoing, failure: "Can't undo applying \(conflict.name)") { [session, worktree] in
            try await session.undoPutBack(stash: conflict.stash, indexBefore: indexBefore, in: worktree)
            return "Stash application undone · stash retained"
        }
    }

    /// What the title row says once an undo has put the changes back, or nil when
    /// a dialog says they couldn't go back.
    private func finishUndoing(_ what: String, _ putBack: ChangesAside.PutBack, _ aside: ChangesAside) -> String? {
        switch putBack {
        case .back:
            return "Undid the \(what)"
        case .conflicted(let files):
            // Only something writing to the files meanwhile could do this.
            putBackConflict = PutBackConflict(aside: aside, files: files, ran: [ChangesAside.putBackArguments])
            return nil
        case .stillAside(let ran, let said):
            failure = Self.stillAside(aside, ran: ran, said: said)
            return nil
        }
    }

    /// Asks whether to abort the merge, rebase or revert the worktree is partway
    /// through.
    func askToAbort() {
        guard !isBusy, let work = unfinished?.work else { return }
        pendingAbort = work
    }

    /// Aborts what someone agreed to abort.
    func confirmAbort() {
        guard let work = pendingAbort else { return }
        pendingAbort = nil
        run(.aborting, failure: "Can't abort") { [session, worktree] in
            try await session.abort(work, in: worktree)
            return work.abortedNote
        }
    }

    // MARK: Pushing

    /// What clicking `↑` runs.
    var pushToRun: Push? { status?.push }

    /// What Push in the menu of a branch other than the one checked out runs,
    /// or nil when there's nothing to push or git would reject it.
    ///
    /// - Parameters:
    ///   - name: The branch's full name.
    ///   - relation: What it tracks, and where git's settings send it.
    func pushToRun(for name: String, _ relation: RefRelation) -> Push? {
        relation.push(Ref.shortName(name), fallback: status?.pushRemote)
    }

    /// Pushes the way clicking `↑` does.
    func push() {
        guard let push = pushToRun else { return }
        run(.pushing, failure: "Can't push \(branchName)", changesNothing: true, fetchesAfterFailing: true) { [session, worktree] in
            try await session.push(push, in: worktree)
            return "Pushed"
        }
    }

    /// Pushes a bookmark through jj, moving it first if that's the choice.
    /// Once it's moved, a refused push leaves it moved.
    /// Shows `↑`'s popover for a new bookmark on the working copy's parent.
    func startNewBookmark() {
        guard !isBusy, let offer = jjNewBookmark() else { return }
        newBookmark = offer
    }

    /// Makes the new bookmark and pushes it, once its popover has a name.
    ///
    /// - Returns: Why it can't, which the popover shows.
    func pushNewBookmark(named name: String) -> String? {
        guard let offer = newBookmark else { return nil }
        if offer.taken.contains(name) { return "A bookmark named \(name) already exists." }
        newBookmark = nil
        push(offer.push(named: name))
        return nil
    }

    /// Shows the popover for a new bookmark on a change, from its menu in a
    /// jj workspace (decision 158).
    ///
    /// - Parameter place: Where the menu that asked for it opened, which the
    ///   popover hangs from, or nil for the branch row's buttons.
    func startBookmarkHere(_ start: JJBookmarkHere, from place: MenuAnchor.Place?) {
        guard !isBusy else { return }
        newRefPlace = place
        bookmarkHere = start
    }

    /// Makes the bookmark that popover names.
    ///
    /// - Returns: Why it can't, which the popover shows.
    func createBookmarkHere(named name: String) -> String? {
        guard let start = bookmarkHere else { return nil }
        if start.taken.contains(name) { return "A bookmark named \(name) already exists." }
        closeBookmarkHere()
        jjCreateBookmark(name, start)
        return nil
    }

    /// Cancel in that popover.
    func closeBookmarkHere() {
        bookmarkHere = nil
        newRefPlace = nil
    }

    func push(_ push: JJPush) {
        guard isJJWorkspace else { return }
        run(.pushing, failure: "Can't push \(push.bookmark)", changesNothing: push.move == nil, fetchesAfterFailing: true) { [session, worktree] in
            try await session.push(push, in: worktree)
            return "Pushed \(push.bookmark)"
        }
    }

    /// Whether the remote has a branch for Force Push to overwrite, as far as the
    /// last fetch knows (decision 206).
    var canForcePush: Bool { status?.pushDestination?.copy != nil }

    /// Finds out what a force push would overwrite, and asks about that, or says
    /// why it can't.
    func askToForcePush() {
        guard !isBusy, let status, let destination = status.pushDestination, let remoteBranch = destination.copy else { return }
        preview(nil)
        Task {
            let push: Push
            do {
                push = try await session.forcePush(of: status, in: worktree)
            } catch {
                failure = Failure(title: "Can't force push \(Ref.shortName(status.branch))", error: error, changedNothing: true)
                return
            }
            let overwritten = (try? await session.commits(from: status.branch, to: remoteBranch, limit: Self.overwrittenLimit, in: worktree)) ?? []
            forcePush = ForcePush(
                branch: Ref.shortName(status.branch),
                remoteBranch: Ref.shortName(remoteBranch),
                count: destination.behind,
                commits: await listed(overwritten),
                push: push
            )
        }
    }

    /// What a dialog needs to name commits.
    func listed(_ ids: [ObjectID]) async -> [ListedCommit] {
        let commits = (try? await session.commits(ids)) ?? []
        return commits.compactMap { $0.map(ListedCommit.init) }
    }

    /// Runs the force push that was asked about.
    func confirmForcePush() {
        guard let asked = forcePush else { return }
        let push = asked.push
        forcePush = nil
        run(.forcePushing, failure: "Can't force push \(asked.branch)", changesNothing: true, fetchesAfterFailing: true) { [session, worktree] in
            try await session.push(push, in: worktree)
            return "Pushed"
        }
    }

    /// Pushes the branch so that its commits aren't lost, then goes to a commit. If
    /// the push is refused, nothing else happens.
    func push(thenGoingTo commitSwitch: CommitSwitch) {
        guard let push = pushToRun else { return }
        run(.pushing, failure: "Can't push \(branchName)", changesNothing: true, fetchesAfterFailing: true) { [session, worktree, weak self, branchName] in
            try await session.push(push, in: worktree)
            var note: String?
            do {
                note = try await self?.go(commitSwitch)
            } catch {
                var failure = Failure(title: commitSwitch.failureTitle, error: error)
                let stayed: DialogText = "The push went through, but \(code: branchName) is still where it was."
                failure.summary = error.gitArguments == nil ? stayed : .sentences([stayed, "Git output is shown below."])
                self?.failure = failure
                return nil
            }
            return note == nil ? "Pushed" : "Pushed · uncommitted changes restored"
        }
    }

    /// Where a tag is pushed to, or nil when there's no remote to push it to.
    var tagRemote: String? {
        Push.remote(forTagWith: status?.pushRemote, among: remoteNames())
    }

    /// Pushes one tag to a remote.
    ///
    /// - Parameters:
    ///   - name: The tag's short name.
    ///   - justMade: Whether Roga made the tag a moment ago, so that a refusal
    ///     can't say nothing changed.
    func push(tag name: String, to remote: String, justMade: Bool = false) {
        let failure = justMade ? "Made \(name), but can't push it" : "Can't push \(name)"
        run(.pushing, failure: failure, changesNothing: !justMade) { [session, worktree] in
            try await session.push(.tag(name, remote: remote), in: worktree)
            return "Pushed \(Self.shortened(name))"
        }
    }

    /// Pushes a branch other than the one checked out.
    ///
    /// - Parameters:
    ///   - name: The branch's full name.
    ///   - push: What `pushToRun(for:_:)` said to run.
    func push(branch name: String, by push: Push) {
        let short = Ref.shortName(name)
        run(.pushing, failure: "Can't push \(short)", changesNothing: true, fetchesAfterFailing: true) { [session, worktree] in
            try await session.push(push, in: worktree)
            return "Pushed \(Self.shortened(short))"
        }
    }

    /// Fast-forwards a branch other than the one checked out to its upstream, by
    /// their full names.
    func fastForward(branch name: String, toUpstream upstream: String) {
        let short = Ref.shortName(name)
        run(.pulling, failure: "Can't fast-forward \(short)", changesNothing: true) { [session, worktree] in
            try await session.fastForward(branch: name, to: upstream, in: worktree)
            return "Fast-forwarded \(Self.shortened(short))"
        }
    }

    /// Makes a branch push to and pull from one of the remotes.
    func setUpstream(_ choice: UpstreamChoice) {
        let short = Self.shortened(choice.branch)
        run(nil, failure: "Can't change the remote of \(choice.branch)", changesNothing: true) { [weak self, session, worktree] in
            try await session.setUpstream(choice, in: worktree)
            self?.remotesChanged()
            return "\(short) now uses \(choice.remote)"
        }
    }

    // MARK: Adding, changing and removing remotes

    /// Adds a remote and fetches from it, which shows its branches and says at once
    /// whether the URL works. The remote stays if it doesn't, and the dialog says so.
    func add(_ remote: NewRemote) {
        remoteDraft = nil
        run(.fetching, failure: "Can't add \(remote.name)", changesNothing: true) { [weak self, session, worktree] in
            try await session.add(remote, in: worktree)
            self?.remotesChanged()
            do {
                try await session.fetch(from: remote.name, in: worktree)
            } catch {
                self?.failure = Failure(title: "Added \(remote.name), but can't fetch from it", error: error)
                return nil
            }
            self?.remotesChanged()
            return "Added \(remote.name)"
        }
    }

    /// Adds what's in the dialog, as it is now.
    ///
    /// - Parameter remotes: The names of the remotes there are.
    func addDraftedRemote(among remotes: [String]) {
        guard let remote = remoteDraft?.remote, remote.canBeAdded(among: remotes), !isBusy else { return }
        add(remote)
    }

    /// Opens the dialog for changing a remote, with its name and URLs as git
    /// has them.
    func startEditing(remote name: String) async {
        do {
            remoteDraft = RemoteDraft(editing: try await session.setup(ofRemote: name, in: worktree))
        } catch {
            failure = Failure(title: "Can't change \(name)", error: error, changedNothing: true)
        }
    }

    /// Changes a remote's name and URLs, then fetches from it when it's to
    /// fetch from somewhere else, which says at once whether that URL works.
    /// What changed stays if it doesn't, and the dialog says so.
    func save(_ edit: RemoteEdit) {
        remoteDraft = nil
        let name = edit.name
        let done = edit.urlCommands.isEmpty ? "Renamed \(edit.remote.name) to \(name)" : "Changed \(name)"
        // One command changes nothing when it fails. After a rename, the next
        // can fail with the new name in place.
        run(edit.changesURL ? .fetching : nil, failure: "Can't change \(edit.remote.name)", changesNothing: edit.commands.count == 1) { [weak self, session, worktree] in
            try await session.edit(edit, in: worktree)
            self?.remotesChanged()
            guard edit.changesURL else { return done }
            do {
                try await session.fetch(from: name, in: worktree)
            } catch {
                self?.failure = Failure(title: "Changed \(name), but can't fetch from it", error: error)
                return nil
            }
            self?.remotesChanged()
            return done
        }
    }

    /// Saves what's in the dialog for changing a remote, as it is now.
    ///
    /// - Parameter remotes: The names of the remotes there are.
    func saveDraftedEdit(among remotes: [String]) {
        guard let edit = remoteDraft?.edit, edit.canBeSaved(among: remotes), !isBusy else { return }
        save(edit)
    }

    /// Removes the remote that was asked about.
    func confirmRemoteRemoval() {
        guard let removal = remoteRemoval else { return }
        remoteRemoval = nil
        run(nil, failure: "Can't remove \(removal.name)", changesNothing: true) { [weak self, session, worktree] in
            try await session.removeRemote(removal.name, in: worktree)
            self?.remotesChanged()
            return "Removed \(removal.name)"
        }
    }

    // MARK: Deleting branches

    /// Deletes a branch or remote branch straight away when that loses nothing,
    /// and otherwise says what it would lose and asks. Deleting from a remote
    /// always asks, because that affects everyone who uses the remote.
    ///
    /// - Parameter name: The branch's full name.
    func askToDelete(ref name: String) {
        guard !isBusy else { return }
        preparingDeletion = Task {
            do {
                let deletion = try await session.prepareToDelete(ref: name, limit: Self.overwrittenLimit, in: worktree)
                if deletion.asksFirst {
                    pendingDeletion = PendingDeletion(deletion: deletion, commits: await listed(deletion.lost))
                } else {
                    delete([deletion])
                }
            } catch {
                failure = Failure(title: "Can't delete \(Ref.shortName(name))", error: error, changedNothing: true)
            }
            preparingDeletion = nil
        }
    }

    /// Asks which of the branches on a commit should go, which is the one way history's
    /// menu deletes anything, so this always opens a dialog. With only one branch that
    /// can go there's nothing to choose, so it only asks about that one. With none, git
    /// says who has it checked out, which says more than anything here could.
    ///
    /// - Parameters:
    ///   - names: The full names of all the branches on the commit.
    ///   - commit: The commit they're on.
    func askToDelete(branches names: [String], on commit: ObjectID) {
        guard !isBusy else { return }
        preparingDeletion = Task {
            do {
                let deletion = try await session.prepareToDelete(branches: names, on: commit, limit: Self.overwrittenLimit, in: worktree)
                if deletion.branches.count > 1 {
                    branchChoice = BranchChoice(deletion: deletion, commits: await listed(deletion.lost))
                } else if let only = deletion.branches.first {
                    pendingDeletion = PendingDeletion(deletion: only, commits: await listed(only.lost), checkedOut: deletion.checkedOut.map(\.shortName))
                } else if let checkedOut = deletion.checkedOut.first {
                    delete([checkedOut])
                } else {
                    failure = Failure(
                        title: "Nothing to delete",
                        message: "The branches pointing to this commit have changed. Reopen the menu to see which branches are available.",
                        changedNothing: true
                    )
                    lookAgain()
                }
            } catch {
                failure = Failure(title: "Can't delete branches", error: error, changedNothing: true)
            }
            preparingDeletion = nil
        }
    }

    /// Asks which of the branches merged into the main branch should go, from the
    /// button on the refs card's Branches heading (decision 119). They're on
    /// different commits, so each is taken wherever it is now. Their commits are all
    /// in the main branch, so nothing should be lost, and every switch starts on.
    ///
    /// - Parameters:
    ///   - names: The full names of the merged branches that no worktree has.
    ///   - main: The main branch's short name, which the dialog names.
    func askToDelete(merged names: [String], into main: String) {
        askToDelete(apart: names, kind: .merged(into: main))
    }

    /// Asks which of the merged branches that only remotes have should go, from the
    /// button on the Only on remotes heading (decision 209). The dialog says whose
    /// the latest commit on each is, and starts with yours.
    ///
    /// - Parameters:
    ///   - names: The full names of the remotes' copies, as in
    ///     `refs/remotes/origin/fix-login`.
    ///   - main: The main branch's short name, which the dialog names.
    func askToDelete(mergedOnRemotes names: [String], into main: String) {
        guard !isBusy, !names.isEmpty else { return }
        preparingDeletion = Task {
            do {
                let deletion = try await session.prepareToDelete(mergedOnRemotes: names, in: worktree)
                if deletion.branches.isEmpty {
                    failure = Failure(
                        title: "Nothing to delete",
                        message: "The merged branches have changed since they were listed.",
                        changedNothing: true
                    )
                    lookAgain()
                } else {
                    branchChoice = BranchChoice(deletion: deletion, commits: [], kind: .mergedOnRemotes(into: main))
                }
            } catch {
                failure = Failure(title: "Can't delete branches", error: error, changedNothing: true)
            }
            preparingDeletion = nil
        }
    }

    /// Asks about deleting some local branches at once, from a folder's menu in
    /// the refs card or the branches picked there with Command or Shift
    /// (decision 121). The dialog has a switch for each, all on. They're on
    /// different commits, so each is taken wherever it is now, and the dialog
    /// says which commits only they have.
    ///
    /// - Parameters:
    ///   - names: The branches' full names, including any that are checked out,
    ///     which the dialog says stay.
    ///   - kind: `.folder` or `.picked`.
    func askToDelete(branches names: [String], as kind: BranchChoice.Kind) {
        askToDelete(apart: names, kind: kind)
    }

    /// Asks which of some branches on different commits should go. The main
    /// branch stays, since deleting it along with others is never what someone
    /// means (decision 121).
    ///
    private func askToDelete(apart names: [String], kind: BranchChoice.Kind) {
        guard !isBusy, !names.isEmpty else { return }
        preparingDeletion = Task {
            do {
                let deletion = try await session.prepareToDelete(
                    branches: names,
                    on: nil,
                    keepingMain: true,
                    limit: Self.overwrittenLimit,
                    in: worktree
                )
                if deletion.branches.isEmpty {
                    let checkedOut = deletion.checkedOut.map(\.shortName)
                    var sentences: [String] = []
                    if let main = deletion.main { sentences.append("\(main.shortName) is the main branch and will be kept.") }
                    if !checkedOut.isEmpty {
                        sentences.append("\(Self.list(checkedOut)) \(checkedOut.count == 1 ? "is" : "are") checked out and will be kept.")
                    }
                    failure = Failure(
                        title: "Nothing to delete",
                        message: sentences.isEmpty
                            ? "The selected branches are no longer available to delete. They may have been deleted or checked out in a worktree."
                            : sentences.joined(separator: " "),
                        changedNothing: true
                    )
                    lookAgain()
                } else {
                    branchChoice = BranchChoice(deletion: deletion, commits: await listed(deletion.lost), kind: kind)
                }
            } catch {
                failure = Failure(title: "Can't delete branches", error: error, changedNothing: true)
            }
            preparingDeletion = nil
        }
    }

    /// Deletes what was picked. Remotes go last, so that git refusing a branch here
    /// stops everything before anyone else sees a change, and each remote's branches
    /// go in one push (decision 209).
    func confirmBranchChoice() {
        guard let choice = branchChoice, !choice.deletions.isEmpty else { return }
        branchChoice = nil
        delete(choice.deletions)
    }

    /// Names in a sentence, as in `a, b and c`.
    private static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// Names in a sentence, or how many branches there are once there are too many
    /// to read, as merged branches on a remote can be.
    private static func listOrCount(_ names: [String]) -> String {
        names.count <= DialogContent.listLimit ? list(names) : "\(names.count.formatted()) branches"
    }

    /// Runs the deletion that was asked about.
    func confirmDeletion() {
        guard let pendingDeletion else { return }
        self.pendingDeletion = nil
        delete([pendingDeletion.deletion])
    }

    /// Runs deletions, and says how far they got when some of the branches are still
    /// there. Only a remote takes long enough for the house, and leaving it out lets
    /// someone delete several branches in a row without waiting for it.
    private func delete(_ deletions: [BranchDeletion]) {
        let action: Action? = deletions.contains(where: \.reachesRemote) ? .deletingFromRemote : nil
        run(action, failure: Self.cantDelete(deletions)) { [session, worktree, weak self] in
            let result = await session.delete(deletions, in: worktree) { [weak self] in await self?.promptWasCancelled == true }
            guard let error = result.error else {
                let count = result.deleted.count
                return deletions.count == 1 ? "Deleted" : "Deleted \(count.formatted()) \(count == 1 ? "branch" : "branches")"
            }
            // Someone who cancelled git's question knows why those are left.
            guard let self, result.changedSomething == true || result.left.count > result.cancelled.count else { return nil }
            var failure = Failure(title: Self.cantDelete(result.left), error: error, changedNothing: result.changedSomething == false)
            failure.summary = Self.summary(of: result, hasOutput: failure.command != nil)
            self.failure = failure
            return nil
        }
    }

    /// What became of each branch, when it isn't the same for all of them.
    ///
    /// - Parameter hasOutput: Whether the dialog shows what git said. Without that,
    ///   it says that the ones that are left have moved.
    private static func summary(of result: DeletedBranches, hasOutput: Bool) -> DialogText? {
        let isMixed = result.changedSomething == true || !result.copiesLeft.isEmpty || (hasOutput && !result.moved.isEmpty)
        guard isMixed else { return nil }
        func names(_ branches: [BranchDeletion]) -> String { listOrCount(branches.map(\.shortName)) }
        var sentences: [String] = []
        if !result.deleted.isEmpty { sentences.append("Deleted \(names(result.deleted)).") }
        if hasOutput {
            if !result.refused.isEmpty { sentences.append("Could not delete \(names(result.refused)).") }
            if !result.copiesLeft.isEmpty { sentences.append(onlyGoneFromRemote(result.copiesLeft.map(\.shortName))) }
            if !result.moved.isEmpty {
                sentences.append(RepositoryError.moved(result.moved.map(\.ref), needsFetch: result.needsFetch).description)
            }
            sentences.append("See the Git output below.")
        } else {
            sentences.append("Could not delete \(names(result.left)).")
        }
        return "\(sentences.joined(separator: " "))"
    }

    /// Says that branches are gone from their remote, but that git couldn't delete
    /// this repository's copies of them.
    static func onlyGoneFromRemote(_ names: [String]) -> String {
        names.count == 1
            ? "\(names[0]) is gone from the remote, but its local remote-tracking branch could not be deleted."
            : "\(listOrCount(names)) are gone from the remote, but their local remote-tracking branches could not be deleted."
    }

    /// What a dialog is called when some branches are still there. git refusing one
    /// here leaves the ones after it, so it's about that one, but a remote answers for
    /// each of its own.
    private static func cantDelete(_ left: [BranchDeletion]) -> String {
        guard left.count > 1 else { return "Can't delete \(left.first?.shortName ?? "branches")" }
        if let here = left.first(where: { !$0.reachesRemote }) { return "Can't delete \(here.shortName)" }
        return "Can't delete \(left.count.formatted()) branches"
    }

    /// A branch's name, short enough to say what just happened in the title row,
    /// which keeps that at its full width. Names usually differ at their ends.
    static func shortened(_ name: String) -> String {
        name.count <= 32 ? name : name.prefix(15) + "…" + name.suffix(16)
    }

    // MARK: New branches

    /// Makes a new branch, and shows its worktree if it gets one.
    ///
    /// - Returns: What git said if it refused, which the popover shows.
    func create(_ branch: NewBranch, showWorktree: @escaping (String, ObjectID?) -> Void) async -> String? {
        guard !isBusy else { return nil }
        if isJJWorkspace, !branch.inNewWorktree {
            return "A jj workspace isn't on a branch and can't be switched to one. Set a bookmark with jj bookmark set."
        }
        do {
            try await session.create(branch, in: worktree)
        } catch {
            return (error as? GitError)?.message ?? String(describing: error)
        }
        isCreatingBranch = false
        newRefPlace = nil
        // The window can only show a worktree the sidebar knows about.
        await reportBranchChange()
        lookAgain()
        if branch.inNewWorktree,
           let created = try? await session.worktrees().first(where: { $0.branch == Ref.branchPrefix + branch.name }) {
            showWorktree(created.path, created.head)
        }
        return nil
    }

    /// Makes a branch where a stash was made, switches to it, and puts the stash
    /// back there.
    ///
    /// - Returns: What git said if it refused, which the popover shows.
    func create(branch name: String, fromStash stash: StashDetails) async -> String? {
        guard !isBusy else { return nil }
        do {
            try await session.branch(named: name, fromStash: stash.commit, in: worktree)
        } catch {
            return (error as? GitError)?.message ?? String(describing: error)
        }
        isCreatingBranch = false
        newRefPlace = nil
        await reportBranchChange()
        lookAgain()
        announce("Switched to \(Self.shortened(name)) · Stash applied", undo: nil)
        return nil
    }

    // MARK: Renaming

    /// A local branch to rename, with what it tracks, which the popover says it
    /// keeps.
    struct RenameStart: Equatable {
        /// The branch's full name.
        var branch: String
        /// The full name of its upstream, or nil when it has none or that's gone.
        var upstream: String?
        /// Whether its pushes go on to that remote branch once it's renamed,
        /// which they don't when it's main or a branch this one was started from.
        var pushesToUpstream = false

        /// The branch's short name, which the popover's field starts with.
        var name: String { Ref.shortName(branch) }
    }

    /// Shows the popover for renaming the worktree's branch, under its name in
    /// the branch row, from the popover about the checkout or the menu bar's
    /// Branch menu.
    ///
    /// - Parameter place: Where the branch's own menu opened, when it's from
    ///   there, which the popover hangs from instead (decision 83).
    func startRename(from place: MenuAnchor.Place? = nil) {
        guard !isBusy, let status else { return }
        renamePlace = place
        renameStart = RenameStart(
            branch: status.branch,
            upstream: status.upstream,
            pushesToUpstream: pushesFollowRename(of: status.branch, to: status.upstreamOnRemote.map(Ref.shortName), isFormerName: status.tracksFormerName)
        )
    }

    /// Shows the popover for renaming a local branch, from its menu in history
    /// or the refs card.
    ///
    /// - Parameters:
    ///   - branch: The branch's full name.
    ///   - upstream: What it tracks, or nil when that's nothing.
    ///   - place: Where the menu that asked for it opened, which the popover
    ///     hangs from (decision 83).
    func startRename(of branch: String, upstream: RefRelation.Upstream?, from place: MenuAnchor.Place?) {
        guard !isBusy, branch.hasPrefix(Ref.branchPrefix) else { return }
        renamePlace = place
        renameStart = RenameStart(
            branch: branch,
            upstream: upstream?.name,
            pushesToUpstream: pushesFollowRename(of: branch, to: upstream?.branchOnRemote, isFormerName: upstream?.isFormerName ?? false)
        )
    }

    /// Whether a branch goes on pushing to its upstream after it's renamed: when
    /// that's the branch's own remote branch, and not main (decision 205).
    ///
    /// - Parameter upstream: What it's called on its remote, without
    ///   `refs/heads/`, or nil when there's none.
    private func pushesFollowRename(of branch: String, to upstream: String?, isFormerName: Bool) -> Bool {
        guard let upstream else { return false }
        return (isFormerName || upstream == Ref.shortName(branch)) && !mainNames.mayInclude(upstream)
    }

    /// Closes the popover for renaming, wherever it hangs.
    func closeRename() {
        renameStart = nil
        renamePlace = nil
    }

    /// Renames a local branch here and nowhere else (decision 120), and says
    /// so in the title row, with a button that renames it back.
    ///
    /// - Returns: What stopped it, which the popover shows, or nil once it's
    ///   renamed, or when the name is the one it has.
    func rename(_ start: RenameStart, to name: String) async -> String? {
        await rename(BranchRename(branch: start.name, name: name))
    }

    /// What the popover for renaming says about the branch's upstream, or nil
    /// when it has none: that it keeps tracking it, and when that's the branch's
    /// own, that pushing it goes there by that name.
    func renameNote(for start: RenameStart) -> String? {
        guard let upstream = start.upstream else { return nil }
        let name = Ref.shortName(upstream)
        guard start.pushesToUpstream else { return "This branch still tracks \(name)." }
        return "This branch still tracks \(name). Pushes go to that same remote branch."
    }

    private func rename(_ rename: BranchRename) async -> String? {
        guard !isBusy, !rename.keepsName else { return nil }
        if rename.problem == .startsWithHyphen { return "A branch's name can't start with a hyphen." }
        do {
            try await session.rename(rename, in: worktree)
        } catch {
            return (error as? GitError)?.message ?? String(describing: error)
        }
        // The sidebar and the worktree's row in history show the branch's name.
        await reportBranchChange()
        lookAgain()
        let back = BranchRename(branch: rename.name, name: rename.branch)
        announce("Renamed to \(Self.shortened(rename.name))", undo: FinishedUndo(help: "Restore branch name to \(rename.branch)") { [weak self] in
            Task { [weak self] in
                guard let refusal = await self?.rename(back) else { return }
                self?.failure = Failure(title: "Can't rename \(Self.shortened(rename.name)) back", message: refusal, changedNothing: true)
            }
        })
        return nil
    }

    /// Makes a tag, and pushes it if someone asked for that too.
    ///
    /// - Parameter remote: Where to push it once it's made, or nil to keep it here.
    /// - Returns: What git said if it refused to make it, which the popover shows.
    ///   A push that's refused opens a dialog instead, since the popover has gone.
    func create(_ tag: NewTag, pushingTo remote: String? = nil) async -> String? {
        guard !isBusy else { return nil }
        do {
            try await session.create(tag, in: worktree)
        } catch {
            return (error as? GitError)?.message ?? String(describing: error)
        }
        newTagStart = nil
        newRefPlace = nil
        lookAgain()
        if let remote { push(tag: tag.name, to: remote, justMade: true) }
        return nil
    }

    // MARK: Running

    /// Runs what someone asked for, unless something's running already, and
    /// looks at what it changed.
    ///
    /// - Parameters:
    ///   - action: What the title row shows while it runs, or nil for something
    ///     too quick to mention, which doesn't wait for the house.
    ///   - title: What a dialog's title says when git refuses.
    ///   - changesNothing: Whether a refusal leaves everything as it was, so that
    ///     the dialog can say so.
    ///   - fetchesAfterFailing: Whether a refusal may mean the counts were stale,
    ///     as a rejected push does, so a fetch should correct them.
    ///   - work: Returns what to say when it's done, if anything.
    func run(
        _ action: Action?,
        failure title: String,
        changesNothing: Bool = false,
        fetchesAfterFailing: Bool = false,
        work: @escaping () async throws -> String?
    ) {
        guard !isBusy else { return }
        // The count under the pointer is about to go, and it won't say the
        // pointer has left.
        preview(nil)
        self.action = action
        finished = nil
        finishedAction = nil
        undoFinished = nil
        playsHouse = animatesHouse()
        let started = ContinuousClock.now
        running = Task {
            promptWasCancelled = false
            do {
                let answering: AskpassListener.Answer = { [weak self] prompt in await self?.ask(prompt) }
                if let message = try await CredentialPrompts.shared.answering(with: answering, work) {
                    // A quick git shouldn't change the words before the house
                    // has played once. Bad news doesn't wait for it, and
                    // nothing waits for a house that isn't there.
                    if let action, playsHouse { try? await Task.sleep(until: started + timeToPlayHouse(action), clock: .continuous) }
                    show(finished: message, by: action)
                }
            } catch {
                // Someone who cancelled git's question knows why it stopped.
                if !promptWasCancelled {
                    failure = Failure(title: title, error: error, changedNothing: changesNothing)
                }
                if (error as? JJError)?.saysWorkingCopyIsStale == true {
                    heardWorkingCopyIsStale()
                    failure?.summary = Self.staleSummary
                }
                if fetchesAfterFailing, fetchesByItself(), let remote = fetchRemote {
                    fetchRecord = await session.fetchQuietly(from: remote, minimumInterval: .zero)
                }
            }
            heldPassword = nil
            fetchRecord = await session.lastFetch()
            self.action = nil
            running = nil
            lookAgain()
            await reportBranchChange()
        }
    }

    /// The button that takes back what the title row says just happened.
    struct FinishedUndo {
        /// What its tooltip says.
        let help: String
        let perform: () -> Void
    }

    /// Says in the title row what just happened, when it didn't go through `run`.
    ///
    /// - Parameter lingers: Whether the words stay as long as ones with a button
    ///   do, for a sentence that takes a moment to read, such as which
    ///   submodule staging left out and why (decision 75).
    func announce(_ message: String, undo: FinishedUndo?, lingers: Bool = false) {
        undoFinished = undo
        show(finished: message, lingers: lingers)
    }

    private func show(finished message: String, by action: Action? = nil, lingers: Bool = false) {
        finished = message
        finishedAction = action
        finishedNote?.cancel()
        let note: FinishedNote = if undoFinished != nil || lingers { .lingering } else if action?.isPushOrPull == true { .pushedOrPulled } else { .plain }
        let duration = timeToShowFinished(note)
        finishedNote = Task {
            guard (try? await Task.sleep(for: duration)) != nil else { return }
            finished = nil
            finishedAction = nil
            undoFinished = nil
        }
    }

    // MARK: Previewing

    /// Tints the commits that a count would move while the pointer is over it, or
    /// none once it has left.
    func preview(_ direction: Direction?) {
        previewing?.cancel()
        // In a jj workspace, `↓` brings in the changes that the trunk has and
        // the working copy doesn't, which jj has listed already (decision 148).
        if isJJWorkspace {
            showPreview(direction == .pull ? Array((jjPull()?.trunk.missing ?? []).prefix(Self.previewLimit)) : [])
            return
        }
        guard let direction, let upstream = status?.upstream else {
            showPreview([])
            return
        }
        let (base, tip) = direction == .pull ? ("HEAD", upstream) : (upstream, "HEAD")
        previewing = Task {
            let ids = (try? await session.commits(from: base, to: tip, limit: Self.previewLimit, in: worktree)) ?? []
            if !Task.isCancelled { showPreview(ids) }
        }
    }

    // MARK: What the title row says

    /// The tooltip of `↓`, which says what clicking it would do.
    var pullHelp: String {
        if isJJWorkspace { return jjPull()?.help ?? "" }
        guard let status else { return "" }
        let upstream = upstreamName ?? ""
        if status.pullBringsBackOldCommits {
            return "\(upstream) has \(Self.commits(status.behind)) that \(branchName) no longer has. Click for pull and push options."
        }
        guard let pull = status.pull else {
            return "\(branchName) has diverged from \(upstream). Click to choose whether to rebase or merge."
        }
        return "\(Self.commits(status.behind, "Pull")) from \(upstream) into \(branchName)\n\(Self.command(pull.arguments))"
    }

    /// The tooltip of `↑`, which says what clicking it would do.
    var pushHelp: String {
        guard let status else { return "" }
        guard let push = pushToRun else {
            if status.needsForcePush, let destination = status.pushDestination, let copy = destination.copy {
                return "Force push \(branchName) to \(Ref.shortName(copy))\nReplaces \(Self.commits(destination.behind)) that \(branchName) no longer has"
            }
            guard let ahead = status.branchAheadOfPush else { return status.pushDestination == nil ? "No remote to push to" : "" }
            return "\(branchName) is behind \(Ref.shortName(ahead)). Click for pull and push options."
        }
        if case .firstTime(let remote) = push {
            // The remote can have it already, when it was pushed from elsewhere
            // without becoming the upstream.
            let what = status.pushDestination?.copy.map { "to \(Ref.shortName($0))" } ?? "to \(remote) for the first time"
            return "Push \(branchName) \(what)\n\(Self.command(push.arguments))"
        }
        return "\(Self.commits(status.ahead, "Push")) from \(branchName) to \(upstreamName ?? "")\n\(Self.command(push.arguments))"
    }

    /// The tooltip of the Fetch button: where it fetches from, when Roga last
    /// did, and the command.
    func fetchHelp(now: Date = Date()) -> String {
        guard let remote = fetchRemote else { return "No remote to fetch from" }
        var lines = [isFetching ? "Fetching from \(remote)…" : "Fetch from \(remote)"]
        let fetched = fetchRecord.lastFetched.map { "Last fetched " + Self.age(of: $0, now: now) }
        if let failure = fetchRecord.failure, !failure.isEmpty, !isFetching {
            lines.append(["Couldn't reach \(remote)", fetched].compactMap(\.self).joined(separator: ". "))
        } else if let fetched, !isFetching {
            lines.append(fetched)
        }
        // A repository jj shares fetches through jj (decision 148).
        lines.append(session.location.isJJ
            ? RepositorySession.jjFetchCommand(from: remote)
            : Self.command(RepositorySession.fetchArguments(from: remote)))
        return lines.joined(separator: "\n")
    }

    private static func commits(_ count: Int, _ verb: String) -> String {
        "\(verb) \(commits(count))"
    }

    private static func commits(_ count: Int) -> String {
        count == 1 ? "1 commit" : "\(count.formatted()) commits"
    }

    /// A command as someone would type it.
    static func command(_ arguments: [String]) -> String {
        ShellCommand.text(arguments)
    }

    /// The upstream, how far the branch is from it, and when Roga last
    /// fetched, which the branch's tooltip says, and the first line of the
    /// menu bar's Branch menu.
    func summary(now: Date = Date()) -> String {
        var parts: [String] = []
        if fetchFailed, let remote = fetchRemote {
            parts.append("couldn't reach \(remote)")
        } else if let status {
            if let upstream = status.upstream {
                parts.append(Ref.shortName(upstream))
                switch (status.behind, status.ahead) {
                case (0, 0): parts.append("up to date")
                case (let behind, 0): parts.append("\(behind.formatted()) behind")
                case (0, let ahead): parts.append("\(ahead.formatted()) ahead")
                case (let behind, let ahead): parts.append("\(behind.formatted()) behind, \(ahead.formatted()) ahead")
                }
            } else if status.upstreamIsGone {
                parts.append("upstream branch missing")
            } else if status.pushRemote != nil {
                parts.append("not pushed yet")
            } else {
                parts.append("no remote")
            }
        }
        if isFetching {
            parts.append("fetching…")
        } else if let date = fetchRecord.lastFetched {
            parts.append("fetched " + Self.age(of: date, now: now))
        }
        return parts.joined(separator: " · ")
    }

    /// What follows the branch's name in the branch row (decision 133): how
    /// far the branch is from its upstream, ahead first, and then which remote
    /// the branch tracks, as in `1 ahead, 2 behind origin`. It's in lowercase,
    /// since it goes on from the name on the same line (decision 138). When
    /// the branch has another name on the remote, as after Rename Branch…, the
    /// line names the whole upstream, as in `2 ahead of origin/agent/fix`. A
    /// line that doesn't fit is cut at its end, so the counts always show. A
    /// branch without an upstream says why instead, as in `not pushed yet`.
    ///
    /// The other remotes that have a branch of its name follow, with how far
    /// it is from each, and remotes it stands the same with share their
    /// counts, as in `3 ahead of ng, up to date with ado` (decision 136).
    ///
    /// It never says when Roga last fetched, or that a fetch failed, which
    /// the Fetch button's tooltip and the branch's popover say.
    func upstreamLine() -> String {
        upstreamLinePieces().map { piece in
            switch piece {
            case .words(let words): words
            case .remote(_, let name, _): name
            }
        }.joined()
    }

    /// One piece of what follows the branch's name: words, or a remote's
    /// branch, which the branch row puts the remote's mark before.
    enum LinePiece: Hashable {
        case words(String)
        /// A remote's branch: which remote it's on, what the line calls it, and
        /// whether the branch tracks it, which puts the mark in ink.
        case remote(String, name: String, isTracked: Bool)
    }

    /// What follows the branch's name, in pieces, the upstream first and then
    /// the other remotes' branches of its name in the remotes' order.
    func upstreamLinePieces() -> [LinePiece] {
        guard let status else { return [] }
        // The remotes' branches, by how far the branch is from them, in the
        // order each count first comes up.
        var groups: [(ahead: Int, behind: Int, remotes: [LinePiece])] = []
        func add(ahead: Int, behind: Int, _ piece: LinePiece) {
            if let index = groups.firstIndex(where: { $0.ahead == ahead && $0.behind == behind }) {
                groups[index].remotes.append(piece)
            } else {
                groups.append((ahead, behind, [piece]))
            }
        }
        var pieces: [LinePiece] = []
        if let fullUpstream = status.upstream {
            let name = if let remote = status.remote, status.upstreamOnRemote == status.branch {
                remote
            } else {
                Ref.shortName(fullUpstream)
            }
            add(ahead: status.ahead, behind: status.behind, .remote(status.remote ?? "", name: name, isTracked: true))
        } else if status.upstreamIsGone {
            pieces.append(.words("upstream branch missing"))
        } else if !status.copies.isEmpty {
            pieces.append(.words("no upstream"))
        } else {
            pieces.append(.words(status.pushRemote == nil ? "no remote" : "not pushed yet"))
        }
        let copies = status.copies.sorted {
            (remoteOrder.slot(of: $0.remote) ?? .max, $0.remote) < (remoteOrder.slot(of: $1.remote) ?? .max, $1.remote)
        }
        for copy in copies {
            add(ahead: copy.ahead, behind: copy.behind, .remote(copy.remote, name: copy.remote, isTracked: false))
        }
        for group in groups {
            let isFirst = pieces.isEmpty
            pieces.append(.words((isFirst ? "" : ", ") + Self.lead(ahead: group.ahead, behind: group.behind, isFirst: isFirst)))
            for (index, remote) in group.remotes.enumerated() {
                if index > 0 { pieces.append(.words(index == group.remotes.count - 1 ? " and " : ", ")) }
                pieces.append(remote)
            }
        }
        return pieces
    }

    /// What the line says before the remotes a branch is that far from. The
    /// first counts start the line, and later ones join theirs with "and",
    /// since commas part the remotes.
    private static func lead(ahead: Int, behind: Int, isFirst: Bool) -> String {
        switch (ahead, behind) {
        case (0, 0): "up to date with "
        case (let ahead, 0): "\(ahead.formatted()) ahead of "
        case (0, let behind): "\(behind.formatted()) behind "
        case (let ahead, let behind): "\(ahead.formatted()) ahead\(isFirst ? "," : " and") \(behind.formatted()) behind "
        }
    }

    // MARK: How far the branch is from main

    /// Whether the latest fetch failed, which leaves the counts as old as the
    /// fetch before it.
    private var fetchFailed: Bool {
        guard let failure = fetchRecord.failure, !failure.isEmpty else { return false }
        return !isFetching
    }

    /// Whether the branch's popover says how far the branch is from the main
    /// branch on the remote. The main branch itself, and a branch whose
    /// upstream is the main branch on the remote, have their upstream to say
    /// it.
    var comparesWithMain: Bool {
        guard let mainDistance, let status else { return false }
        return status.upstream != mainDistance.base
    }

    /// What the branch's popover says about its upstream: what it is, and
    /// how far the branch is from it and when Roga last fetched, or nil for
    /// a worktree that isn't on a branch.
    func upstreamDetail(now: Date = Date()) -> (value: String, detail: String?)? {
        guard let status else { return nil }
        let fetched = isFetching ? "fetching…" : fetchRecord.lastFetched.map { "fetched " + Self.age(of: $0, now: now) }
        guard let upstream = status.upstream else {
            if status.upstreamIsGone { return ("Upstream branch missing", status.pushRemote.map { "Push to \($0) to set a new upstream." }) }
            if let remote = status.pushRemote { return ("Not pushed yet", "Use Push to publish this branch to \(remote).") }
            return ("No remote", nil)
        }
        let how: String
        if fetchFailed, let remote = status.remote {
            how = "Couldn't reach \(remote)"
        } else {
            switch (status.behind, status.ahead) {
            case (0, 0): how = "Up to date"
            case (let behind, 0): how = "\(behind.formatted()) behind"
            case (0, let ahead): how = "\(ahead.formatted()) ahead, not pushed"
            case (let behind, let ahead): how = "\(behind.formatted()) behind, \(ahead.formatted()) ahead"
            }
        }
        return (Ref.shortName(upstream), [how, fetched].compactMap(\.self).joined(separator: " · "))
    }

    /// What the branch's popover says about the main branch on the remote:
    /// how far the branch is from it, then which files a merge would conflict
    /// in, or how many commits it would bring in. It's nil while
    /// `comparesWithMain` is false.
    func mainDetail(now: Date = Date()) -> (value: String, detail: String, conflicts: Bool)? {
        guard comparesWithMain, let distance = mainDistance else { return nil }
        let base = distance.baseName
        let value = "\(distance.ahead.formatted()) ahead, \(distance.behind.formatted()) behind \(base)"
        let conflicts = distance.conflicts ?? []
        var detail: String
        if !conflicts.isEmpty {
            let names = conflicts.map { ($0 as NSString).lastPathComponent }
            let files = names.count < 3 ? names.joined(separator: " and ") : "\(names.count.formatted()) files"
            detail = "Merging it would conflict in \(files)"
        } else if distance.behind > 0 {
            let commits = distance.behind == 1 ? "1 commit" : "\(distance.behind.formatted()) commits"
            detail = "\(base) has \(commits) this branch doesn't"
        } else {
            detail = "Has every commit on \(base)"
        }
        if fetchFailed, let date = fetchRecord.lastFetched {
            detail += "\nAs of the last fetch, " + Self.age(of: date, now: now)
        }
        return (value, detail, !conflicts.isEmpty)
    }

    /// Rebases the branch onto the main branch on the remote, after the
    /// dialog that says what it comes to, as the refs card's menu does.
    func rebaseOntoMain() {
        guard let base = mainDistance?.base else { return }
        askToIntegrate(.rebase, ref: base)
    }

    /// Merges the main branch on the remote into the branch, after the
    /// dialog that says what it comes to.
    func mergeMain() {
        guard let base = mainDistance?.base else { return }
        askToIntegrate(.merge, ref: base)
    }

    /// As in `4 min ago`.
    static func age(of date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "just now"
        case ..<3600: return "\(seconds / 60) min ago"
        case ..<86400: return "\(seconds / 3600) h ago"
        default: return "\(seconds / 86400) d ago"
        }
    }
}
