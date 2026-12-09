import CommitGraph
import DiffUI
import Foundation
import GitCore
import GitRunner
import HistoryUI
import Observation
import RepositoryEngine

/// Connects a worktree's history, from its repository's session, to the
/// views that show it.
@Observable
final class RepositoryModel {
    enum Phase {
        case loading
        case ready
        case failed(String)

        /// Whether history and the panels under it show.
        var isReady: Bool {
            if case .ready = self { true } else { false }
        }
    }

    /// What history to load: in which order, and how many times the user
    /// asked to load it again.
    struct LoadRequest: Equatable {
        var sort: HistoryOrder.Sort
        var reloads: Int
    }

    /// A branch that couldn't be checked out, and what git said about it.
    struct CheckoutFailure: Equatable {
        var branch: String
        var message: String
        /// What ran, by its arguments after `git`.
        var command: [String]? = nil
    }

    /// Going to a commit that's waiting for someone to agree to what it loses.
    struct PendingCommitSwitch {
        /// A branch's badge, when checking that out is what leaves the commits behind.
        struct Checkout {
            /// The local branch's short name.
            var branch: String
            var run: () async -> Void
        }

        var commitSwitch: CommitSwitch
        /// The newest commits it loses.
        var commits: [ListedCommit]
        var checkout: Checkout? = nil
    }

    /// Where the repository's commit-graph files stand (decision 6).
    enum CommitGraphState: Equatable {
        case unknown
        case updating
        case finished(CommitGraphUpdate)
        /// The user turned off keeping the files up to date.
        case turnedOff
        /// git couldn't write the files. The message says why.
        case failed(String)
    }

    /// How many commits it takes for loading history without commit-graph
    /// files to be slow enough to mention. Linux's 1.5 million take about 21
    /// seconds, so this many take about 0.7.
    static let largeHistory = 50_000

    let session: RepositorySession
    /// The worktree's folder.
    let worktree: String
    private(set) var phase = Phase.loading
    private(set) var history: History?
    /// Goes up each time `history` changes, so the commit list knows to show
    /// the new rows.
    private(set) var historyVersion = 0
    var sort = HistoryOrder.Sort.topological
    /// Goes up when the user asks to load history again.
    private(set) var reloads = 0
    private(set) var commitGraphState = CommitGraphState.unknown
    /// The commit selected in history, and what the commit panel shows of it.
    let selectedCommit: SelectedCommit
    /// The worktree's uncommitted changes, when their row is selected.
    let selectedChanges: SelectedChanges
    /// What the refs panel lists.
    let refs: RefsModel
    /// The branch in the title row, and what can be done with it.
    let branch: BranchModel
    /// Asking an agent about something git refused (decision 63).
    let gitFix: GitFixModel
    /// Goes up when the refs panel should read its lists again, if it's showing.
    private(set) var refsChecks = 0
    /// Goes up whenever the worktree has been looked at again, whether its refs
    /// moved or only its files changed. The refs panel reads the worktree's
    /// submodules again then, if it's showing, because how a submodule stands
    /// changes with either (decision 75).
    private(set) var worktreeLooks = 0
    /// How many files have uncommitted changes. While there are any, a row for
    /// them comes before the first commit.
    private(set) var uncommittedFiles = 0
    /// How many of them have staged changes, which their row says too.
    private(set) var stagedFiles = 0
    /// What git said the last time it couldn't list the uncommitted files, or
    /// nil when it could. The row for uncommitted changes stays while it's
    /// set, so that a worktree git can't look at doesn't pass for one with
    /// nothing to commit, and selecting the row shows git's message.
    private(set) var statusFailure: String?
    /// The message of the next commit, and making it.
    let composer: CommitComposer
    /// Changes a jj workspace through jj (decision 142).
    let jjEdits: JJEdits
    /// The selected rows: usually one, and several when commits are picked
    /// together or a branch is reviewed (decision 56). It's empty while the
    /// history being loaded hasn't reached the selected commit yet, and the commit
    /// stays selected, and while a stash shows.
    /// The file whose history shows in place of all of history, while one
    /// does: after Show History of File, or Blame.
    private(set) var fileScope: FileScope?
    /// The places in history's graph of the file's versions that history
    /// has, newest first, and those versions.
    @ObservationIgnored private var fileRows: [CommitGraph.Position] = []
    @ObservationIgnored private(set) var fileRowVersions: [FileVersion] = []
    /// The commit whose row is lit, because the pointer is over a block of its
    /// lines in a blame, or nil for none. The uncommitted lines light the row
    /// for uncommitted changes, with `.some(nil)`.
    @ObservationIgnored private var litCommit: ObjectID??
    /// The row a blame should scroll to the top of its view when the version
    /// that's about to be selected shows.
    @ObservationIgnored private var nextBlameTopRow: Int?
    private(set) var selectedRows = IndexSet()
    /// The commit history marks while the panels show what it's the base of, such
    /// as a branch's merge base or the commit a stash was made on, and what the
    /// mark says.
    private(set) var mark: (commit: ObjectID, title: String)?
    /// The branch being checked out, once that's taken long enough to mention.
    private(set) var slowCheckout: String?
    /// What to tell the user about a checkout that didn't work, until they've
    /// seen it.
    var checkoutFailure: CheckoutFailure?
    /// Going to a commit that's waiting for someone to agree to it.
    var pendingCommitSwitch: PendingCommitSwitch?
    /// Reverting a commit, while someone chooses whether to commit it.
    var pendingRevert: CommitRevert?
    /// Moving the branch to a commit, while someone chooses how far that goes.
    var pendingReset: PendingReset?
    /// Applying a commit that's waiting for someone to agree to it.
    var pendingCherryPick: CommitCherryPick?

    /// The request whose history has loaded completely.
    @ObservationIgnored private var loaded: LoadRequest?
    /// The rows the commit list has in view, which it says while it's showing.
    @ObservationIgnored var rowsInView: () -> Range<Int> = { 0..<0 }
    /// The text of commits the list has drawn, by commit. A commit's message
    /// never changes, so the text stays when history loads again, and the rows
    /// that were showing have theirs at once.
    @ObservationIgnored private var texts: [ObjectID: RowText] = [:]
    @ObservationIgnored private var graphGeneration = 0
    @ObservationIgnored private var badges: [CommitGraph.Position: [CommitRowContent.Badge]] = [:]
    /// The badges jj's other workspaces put on commits, by commit, which a
    /// commit has whatever row it's on (decision 141).
    @ObservationIgnored private var workspaceBadges: [ObjectID: [CommitRowContent.Badge]] = [:]
    /// jj's conflicted bookmarks, by name, with the commits each is on, which
    /// history marks in a jj workspace (decision 142).
    @ObservationIgnored private var conflictedBookmarks: [String: Set<ObjectID>] = [:]
    /// The full names of the remotes' branches whose bookmark was deleted
    /// here, which jj deletes on the remote at a push (decision 142).
    @ObservationIgnored private var deletedBookmarkCopies: Set<String> = []
    /// The rows each of jj's conflict stacks runs over in history, counting
    /// the working copy's, for the red line beside them (decision 145).
    @ObservationIgnored var conflictStackRows: [ClosedRange<Int>] = []
    /// The conflict being resolved in this jj workspace, as remembered, which
    /// counts only while the working copy is still its fix (decision 145).
    var rememberedResolving: JJResolving?
    /// Where that's remembered.
    @ObservationIgnored let resolves: JJResolves
    /// Finding where the working copy goes back to before a resolve starts,
    /// which tests wait for.
    @ObservationIgnored var startingResolve: Task<Void, Never>?
    /// What agents are doing in this worktree, which resolving a conflict
    /// asks about first.
    @ObservationIgnored var agentState: () -> AgentSummary.State? = { nil }
    /// The badge this jj workspace puts on the row for uncommitted changes,
    /// which are its working copy, and the working copy's description.
    @ObservationIgnored private var workingCopy: (badge: CommitRowContent.Badge, subject: String)?
    /// The commits that the count under the pointer would move, which history
    /// tints.
    @ObservationIgnored private var previewedCommits: Set<CommitGraph.Position> = []
    /// The commits the checked-out branch is missing from its upstream, which
    /// a pull would bring in. They're IDs, since history may not have them yet.
    @ObservationIgnored private var missingCommits: [ObjectID] = []
    /// The missing commits that history fades, which leaves out the ones the
    /// count under the pointer lights up.
    @ObservationIgnored private var fadedCommits: Set<CommitGraph.Position> = []
    /// Their lines in the graph.
    @ObservationIgnored private var fadedLines = FadedLines()
    /// The commits of the selected rows while there's more than one, from the
    /// newest, so that they can be found again when history loads.
    @ObservationIgnored private var selectedCommits: [ObjectID] = []
    /// Where the marked commit is in the loaded graph.
    @ObservationIgnored private var markedPosition: CommitGraph.Position?
    /// What branches are reviewed against: the main branch and its upstream, by
    /// their full names, and the main branch's short name. It's observed, so that
    /// the refs panel's buttons show once history knows the main branch.
    private var reviewMain: (refs: [String], title: String)?
    /// Reading what's needed for a review or a stash, which selecting something
    /// else cancels.
    @ObservationIgnored private(set) var selecting: Task<Void, Never>?
    @ObservationIgnored private let now = Date()
    /// Whether the user wants commit-graph files kept up to date.
    @ObservationIgnored private let keepsCommitGraphCurrent: () -> Bool
    /// Says how many files are uncommitted, or what git said when it couldn't
    /// list them, whenever that's been checked.
    @ObservationIgnored private let reportUncommittedFiles: (_ count: Int, _ failure: String?) -> Void
    /// Whether the worktree is a bare repository's entry, which has no files,
    /// so there's nothing to list.
    @ObservationIgnored private let isBare: Bool
    /// Whether the worktree is a jj workspace (decision 141). git's commands
    /// that move `HEAD`, write the index or commit there would each leave jj
    /// something to clean up, so Roga offers none of them until it can run jj
    /// for them. Fetching, pushing and reading go on as in any worktree.
    @ObservationIgnored let isJJWorkspace: Bool

    /// The change this jj workspace's working copy is, as of jj's last
    /// operation, or nil outside a jj workspace and until history has read it.
    var workingCopyChange: ShownChangeID? {
        guard let jj = history?.jj, let own = jj.workspace(at: worktree), let change = own.change else { return nil }
        return ShownChangeID(change, shortest: jj.shortestPrefixes[own.workingCopy])
    }

    /// jj's operation log, while it's open (decision 141).
    var operationLog: OperationLog?
    /// Reads the operation log once it's open, which tests wait for.
    @ObservationIgnored var readingOperationLog: Task<Void, Never>?

    /// Whether another workspace left this jj workspace stale: jj has moved
    /// the working copy, but not the files on disk, and refuses to run here
    /// until they're updated (decision 142).
    ///
    /// When another workspace rewrote the change the working copy is on,
    /// Roga tells ahead of time: jj keeps git's `HEAD` at the working copy's
    /// parent as of the last time it updated the files, so it's stale when
    /// that's no longer the parent. When it put another working copy on the
    /// same parent, as `jj abandon` and `jj op restore` can, `HEAD` stays as
    /// it was, so Roga goes by jj's refusal instead (decision 152).
    var workspaceIsStale: Bool {
        guard isJJWorkspace else { return false }
        if staleRecord != nil { return true }
        guard let history, let own = history.jj?.workspace(at: worktree),
              let parent = own.parents.first, let head = history.refs.head
        else { return false }
        return head != parent
    }

    /// What jj's record of this workspace's files said when jj refused to
    /// run here because the working copy is stale, for as long as it still
    /// says that (decision 152). jj rewrites the record whenever it updates
    /// the files here, through Update or anywhere else.
    private(set) var staleRecord: Data?

    /// jj's record of which operation the files at `folder` were last
    /// updated at, or nil when it can't be read.
    nonisolated static func workingCopyRecord(in folder: String) -> Data? {
        FileManager.default.contents(atPath: folder + "/.jj/working_copy/checkout")
    }

    /// Takes jj's word that this workspace is stale, which it says when it
    /// refuses to run here.
    func heardWorkingCopyIsStale() {
        guard isJJWorkspace else { return }
        staleRecord = Self.workingCopyRecord(in: worktree) ?? Data()
    }

    /// Stops going by jj's refusal once jj has updated the files here since,
    /// which rewrites its record of them.
    private func forgetStaleRecordIfUpdated() {
        guard let staleRecord, (Self.workingCopyRecord(in: worktree) ?? Data()) != staleRecord else { return }
        self.staleRecord = nil
    }

    /// Stops going by jj's refusal once Update has run here: jj doesn't
    /// rewrite its record when the working copy turned out not to be stale
    /// after all, as when the operation that left it stale was undone.
    func workingCopyWasUpdated() {
        staleRecord = nil
    }

    /// Whether Update in the branch row can run now (decision 163).
    var canUpdateStale: Bool { workspaceIsStale && jjEdits.canRun }

    /// Brings a stale working copy's files up to date: `jj workspace
    /// update-stale`, from Update in the branch row (decision 163).
    func updateStaleWorkingCopy() {
        guard canUpdateStale else { return }
        jjEdits.run(.updateStale, .updateStale) { [weak self] in self?.workingCopyWasUpdated() }
    }

    /// The description of this jj workspace's working copy, as of jj's last
    /// operation, which is empty until someone writes one.
    var workingCopyDescription: String {
        history?.jj?.workspace(at: worktree)?.description ?? ""
    }

    /// What the branch row says in a jj workspace, or nil in any other
    /// worktree (decision 141).
    var jjBranchLine: JJBranchLine? {
        guard isJJWorkspace else { return nil }
        let own = history?.jj?.workspace(at: worktree)
        return JJBranchLine(change: workingCopyChange, description: own?.subject ?? "", bookmark: bookmarkBehindWorkingCopy())
    }

    /// The pushes `↑` offers in a jj workspace, for the nearest bookmark
    /// behind the working copy: as it is, when the remote doesn't have it
    /// there yet, and moved up to the working copy's parent, when it's further
    /// back. Never to the working copy itself, whose files jj would record
    /// again first, so the commit to move to isn't known until then. A
    /// conflicted bookmark has to be sorted out in jj first (decision 142).
    var jjPushChoices: [JJPushChoice] {
        guard isJJWorkspace, !workspaceIsStale, let history, let jj = history.jj, let own = jj.workspace(at: worktree),
              let behind = bookmarkBehindWorkingCopy(), let bookmark = jj.bookmarks.first(where: { $0.name == behind.name }),
              bookmark.targets.count == 1, let target = bookmark.targets.first,
              // jj won't push a conflicted change (decision 145).
              !jj.conflicts.contains(target), resolving == nil
        else { return [] }
        let names = remoteNames
        guard let remote = bookmark.remotes.first(where: \.isTracked)?.name ?? (names.contains("origin") ? "origin" : names.first) else { return [] }
        var choices: [JJPushChoice] = []
        if bookmark.remotes.first(where: { $0.name == remote })?.targets != [target] {
            choices.append(JJPushChoice(title: "Push \(bookmark.name)", push: JJPush(bookmark: bookmark.name, remote: remote)))
        }
        if let parent = own.parents.first, parent != target, !jj.conflicts.contains(parent) {
            let change = shortName(of: parent)
            choices.append(JJPushChoice(
                title: "Move \(bookmark.name) to \(change) and push",
                push: JJPush(bookmark: bookmark.name, remote: remote, move: JJPush.Move(commit: parent))
            ))
        }
        return choices
    }

    /// What `↓` rebases the working copy onto in a jj workspace: the trunk,
    /// while it has changes the working copy doesn't. Not while the workspace
    /// is stale or partway through resolving a conflict, as with `↑`
    /// (decision 148).
    var jjPullChoice: JJPullChoice? {
        guard isJJWorkspace, !workspaceIsStale, resolving == nil, let trunk = history?.jj?.trunk, !trunk.missing.isEmpty else { return nil }
        return JJPullChoice(trunk: trunk)
    }

    /// Rebases the working copy onto the trunk, as `↓` does in a jj workspace,
    /// or starts a new change on it when it already has the working copy
    /// (decision 148).
    func rebaseOntoTrunk() {
        guard let choice = jjPullChoice else { return }
        // As New change on the trunk's row in history says.
        jjEdits.run(choice.edit, choice.startsNewChange ? .new(on: choice.name) : .rebase(onto: choice.name))
    }

    /// Where `↑` can push the working copy's parent under a new bookmark,
    /// when no bookmark is there yet and nothing stops a push (decision 146).
    /// An immutable parent, such as one on the trunk that a fetch moved past,
    /// isn't new work to push, so it gets none (decision 148).
    var jjNewBookmark: JJNewBookmark? {
        guard isJJWorkspace, !workspaceIsStale, let history, let jj = history.jj, let own = jj.workspace(at: worktree),
              let parent = own.parents.first, !own.immutableParents.contains(parent),
              !jj.conflicts.contains(parent), resolving == nil,
              bookmarkBehindWorkingCopy()?.distance != 1
        else { return nil }
        let names = remoteNames
        guard let remote = names.contains("origin") ? "origin" : names.first else { return nil }
        return JJNewBookmark(commit: parent, change: shortName(of: parent), remote: remote, taken: Set(jj.bookmarks.map(\.name)))
    }

    /// How far back along first parents history looks for a bookmark behind
    /// the working copy.
    private static let bookmarkSearchLimit = 200

    /// The nearest bookmark on the working copy's first parents, from its
    /// parent, which is where git's `HEAD` is. jj's bookmarks say where they
    /// point here, and without jj, git's branches are its bookmarks.
    private func bookmarkBehindWorkingCopy() -> JJBranchLine.Bookmark? {
        guard let history, var position = history.head else { return nil }
        var bookmarks: [ObjectID: [String]] = [:]
        for bookmark in history.jj?.bookmarks ?? [] {
            for target in bookmark.targets { bookmarks[target, default: []].append(bookmark.name) }
        }
        for distance in 1...Self.bookmarkSearchLimit {
            let names = history.jj != nil
                ? bookmarks[history.graph.id(at: position)] ?? []
                : (history.refsByCommit[position] ?? []).filter { $0.kind == .branch }.map { Ref.shortName($0.name) }
            if let name = names.min() { return JJBranchLine.Bookmark(name: name, distance: distance) }
            guard let parent = try? history.graph.parent(of: position, at: 0) else { return nil }
            position = parent
        }
        return nil
    }

    /// Says whether the worktree has conflicts, whenever that's been checked.
    @ObservationIgnored private let reportConflicts: (Bool) -> Void
    /// Says that the worktree is on another branch, or the repository has a new
    /// worktree, because of something Roga did, and returns once the sidebar knows.
    @ObservationIgnored private let reportBranchChange: () async -> Void
    /// The line from the row for uncommitted changes down to `HEAD`.
    @ObservationIgnored private var workingTreeLine: WorkingTreeLine?
    /// Whether the row for uncommitted changes should be selected once it's there,
    /// as after undoing a commit that left no row behind.
    @ObservationIgnored private var selectsChangesWhenTheyShow = false
    /// The check that Roga becoming active started, which a newer one replaces.
    @ObservationIgnored private(set) var check: Task<Void, Never>?
    /// What changed on disk that the next look reads.
    @ObservationIgnored private var diskChanges = DiskChanges()
    /// The look at what changed on disk that's running. Unlike `check`, a newer
    /// one never replaces it, because changes that keep coming would then stop
    /// every `git status` before it finished.
    @ObservationIgnored private(set) var diskLook: Task<Void, Never>?
    /// When the last look at changes on disk started and finished, which the
    /// next one waits for, as `ChangePacing` says.
    @ObservationIgnored private var lastDiskLook: (started: ContinuousClock.Instant, finished: ContinuousClock.Instant)?
    /// The reload that a look at the worktree asked for. That look carries on
    /// reading the uncommitted files and the branch while history loads, so
    /// the window loading history needn't read them too.
    @ObservationIgnored private var reloadForALook: Int?

    /// What changed on disk since the model last looked.
    private struct DiskChanges {
        /// The latest change to the worktree's uncommitted files, by its number.
        var files: Int?
        /// The latest change that moved a ref or `HEAD`, by its number.
        var refs: Int?

        var isEmpty: Bool { files == nil && refs == nil }
    }
    /// The running update of the commit-graph files, which isn't tied to any
    /// view, so that it carries on when the window shows another worktree.
    @ObservationIgnored private(set) var commitGraphUpdate: Task<Void, Never>?
    /// The running checkout. It isn't tied to any view either, because cancelling
    /// it would stop git while it may be writing the worktree's files.
    @ObservationIgnored private(set) var checkout: Task<Void, Never>?
    /// Finding out what reverting a commit would come to.
    @ObservationIgnored private(set) var preparingRevert: Task<Void, Never>?
    /// Finding out what resetting to a commit or applying one would come to.
    @ObservationIgnored private(set) var preparingAction: Task<Void, Never>?
    /// How every branch stands against the commit `HEAD` was on, for the menus.
    @ObservationIgnored private var refRelations: (head: ObjectID, relations: [String: RefRelation])?
    @ObservationIgnored private(set) var refRelationsUpdate: Task<Void, Never>?
    /// The repository's remotes, from A to Z, as of the last time history loaded.
    /// They come after history, and in a jj workspace `↑` needs them to know
    /// where a bookmark goes, so the branch row watches them.
    private(set) var remoteNames: [String] = []
    /// The order the remotes take colors in, which history's badges and the
    /// ring around `HEAD` go by (decision 134). It's the remotes named so far
    /// and any that only have branches left, as the refs panel has them.
    @ObservationIgnored private(set) var remoteOrder = RemoteOrder([String]()) {
        didSet {
            if remoteOrder != branch.remoteOrder { branch.remoteOrder = remoteOrder }
        }
    }

    private struct RowText {
        var subject: String
        var body: String
        var author: String
        var date: String
        /// Whether the commit carries a signature, which its row marks by its
        /// hash (decision 104).
        var isSigned = false
        /// Whether the commit was missing from the repository. A fetch may bring
        /// it, so it's read again with the next history.
        var isMissing = false
        /// The commit's jj change, which its row shows in place of its hash in
        /// a repository jj shares (decision 141).
        var change: ChangeID?
        /// Whether jj recorded the commit as a conflicted change.
        var isConflicted = false
    }

    /// The most commits whose text is kept. Text for others is read again
    /// when they scroll back into view, which takes about a millisecond for
    /// a screen.
    private static let textLimit = 20_000

    init(
        session: RepositorySession,
        worktree: String,
        isBare: Bool = false,
        keepsCommitGraphCurrent: @escaping () -> Bool = { UserDefaults.standard.keepsCommitGraphCurrent },
        reportUncommittedFiles: @escaping (_ count: Int, _ failure: String?) -> Void = { _, _ in },
        reportConflicts: @escaping (Bool) -> Void = { _ in },
        reportBranchChange: @escaping () async -> Void = {},
        fetchesByItself: @escaping () -> Bool = { UserDefaults.standard.fetchesByItself },
        drafts: CommitDrafts = .standard,
        resolves: JJResolves = .standard,
        generators: MessageGenerators = .shared
    ) {
        self.session = session
        self.worktree = worktree
        self.isBare = isBare
        let isJJWorkspace = !isBare && RepositoryLocation.isJJWorkspace(worktree)
        self.isJJWorkspace = isJJWorkspace
        self.resolves = resolves
        rememberedResolving = isJJWorkspace ? resolves.read(worktree) : nil
        self.keepsCommitGraphCurrent = keepsCommitGraphCurrent
        self.reportUncommittedFiles = reportUncommittedFiles
        self.reportConflicts = reportConflicts
        self.reportBranchChange = reportBranchChange
        selectedCommit = SelectedCommit(session: session, worktree: worktree)
        selectedChanges = SelectedChanges(session: session, worktree: worktree, selectedFile: selectedCommit.selectedFile, fileList: selectedCommit.fileList)
        refs = RefsModel(session: session, worktree: worktree)
        branch = BranchModel(session: session, worktree: worktree, fetchesByItself: fetchesByItself, reportBranchChange: reportBranchChange)
        gitFix = GitFixModel(session: session, worktree: worktree)
        composer = CommitComposer(session: session, worktree: worktree, branch: branch, changes: selectedChanges, drafts: drafts, generators: generators)
        jjEdits = JJEdits(session: session, worktree: worktree, branch: branch)
        selectedChanges.isJJWorkspace = isJJWorkspace
        selectedCommit.selectedFile.isJJWorkspace = isJJWorkspace
        selectedCommit.isJJWorkspace = isJJWorkspace
        branch.isJJWorkspace = isJJWorkspace
        composer.isJJWorkspace = isJJWorkspace
        selectedChanges.jjEdits = jjEdits
        composer.jjEdits = jjEdits
        composer.workingCopyDescription = { [weak self] in self?.workingCopyDescription ?? "" }
        composer.workspaceIsStale = { [weak self] in self?.workspaceIsStale ?? false }
        branch.heardWorkingCopyIsStale = { [weak self] in self?.heardWorkingCopyIsStale() }
        branch.jjIsStale = { [weak self] in self?.workspaceIsStale ?? false }
        branch.updateStaleWorkingCopy = { [weak self] in self?.updateStaleWorkingCopy() }
        composer.workingCopyChangesFiles = { [weak self] in (self?.uncommittedFiles ?? 0) > 0 }
        composer.jjFix = { [weak self] in self?.jjFix }
        composer.squashFix = { [weak self] in self?.squashFix() }
        composer.cancelResolving = { [weak self] in self?.cancelResolving() }
        selectedChanges.jjWorkspaceIsStale = { [weak self] in self?.workspaceIsStale ?? false }
        selectedChanges.jjFixTarget = { [weak self] in self?.resolvingChange?.letters }
        selectedChanges.jjMessage = { [weak composer] in
            guard let composer else { return "" }
            return composer.hasMessage ? composer.message : composer.workingCopyDescription()
        }
        selectedChanges.jjMessageUsed = { [weak composer] text in composer?.emptyBox(ifStill: text) }
        branch.jjPushes = { [weak self] in self?.jjPushChoices ?? [] }
        branch.jjPull = { [weak self] in self?.jjPullChoice }
        branch.rebaseOntoTrunk = { [weak self] in self?.rebaseOntoTrunk() }
        branch.jjNewBookmark = { [weak self] in self?.jjNewBookmark }
        branch.jjCreateBookmark = { [weak self] name, start in self?.createBookmark(name, at: start) }
        branch.jjConflict = { [weak self] in self?.jjConflictLine }
        branch.resolveJJConflict = { [weak self] in self?.resolveConflictUnderWorkingCopy() }
        branch.cancelJJResolving = { [weak self] in self?.cancelResolving() }
        selectedChanges.onLoad = { [weak self] changes in self?.show(uncommittedFiles: changes.fileCount, staged: changes.staged.count) }
        selectedChanges.onFailure = { [weak branch] title, error in branch?.failure = BranchModel.Failure(title: title, error: error, changedNothing: true) }
        selectedChanges.onDiscard = { [weak self] words, canUndo in
            guard let self else { return }
            let undo = BranchModel.FinishedUndo(help: "Undo the Discard") { [weak self] in self?.selectedChanges.undoDiscard() }
            branch.announce(words, undo: canUndo ? undo : nil)
        }
        selectedChanges.canDiscardEverything = { [weak self, weak branch] in
            guard let self, let branch else { return false }
            if isJJWorkspace { return uncommittedFiles > 0 && selectedChanges.canRunJJEdit }
            return !branch.isBusy && branch.unfinished == nil
        }
        selectedChanges.lookAgain = { [weak self] in self?.lookAgain() }
        selectedChanges.onLeftOut = { [weak branch] words in branch?.announce(words, undo: nil, lingers: true) }
        selectedChanges.onIgnore = { [weak branch] words in branch?.announce(words, undo: nil) }
        selectedChanges.runSubmoduleUpdate = { [weak self] file in self?.updateSubmodule(file) }
        refs.onSubmodules = { [weak self] submodules, isRead in self?.selectedCommit.follow(submodules, isRead: isRead) }
        gitFix.lookAgain = { [weak self] in self?.lookAgain() }
        selectedChanges.showChanges = { [weak self] in self?.selectChangesOnceTheyShow() }
        composer.currentBranch = { [weak self] in
            guard let refs = self?.history?.refs else { return nil }
            return refs.currentBranch ?? refs.unbornBranch
        }
        composer.select = { [weak self] commit in self?.selectNewCommit(commit) }
        composer.showChanges = { [weak self] in self?.selectChangesOnceTheyShow() }
        branch.isCheckingOut = { [weak self] in self?.checkout != nil }
        branch.lookAgain = { [weak self] in self?.lookAgain() }
        branch.remotesChanged = { [weak self] in self?.updateRefRelations(head: self?.history?.refs.head) }
        branch.remoteNames = { [weak self] in self?.remoteNames ?? [] }
        branch.showConflicts = { [weak self] in
            guard let self, hasWorkingTreeRow else { return }
            if !showsWorkingTreeRow { leaveFileScope() }
            selectRow(0)
            // When the row was selected already, another file may be showing.
            // Otherwise this waits for the files, and the first one is a conflict.
            selectedChanges.selectFirstFile()
        }
        branch.showPreview = { [weak self] commits in self?.preview(commits) }
        branch.showMissing = { [weak self] commits in self?.showMissing(commits) }
        selectedCommit.selectedFile.nameConflicts = { [weak self] labels in
            guard let self else { return ConflictNaming().sides(oursLabel: labels?.ours ?? "HEAD", theirsLabel: labels?.theirs ?? "") }
            return await nameConflicts(labels)
        }
        branch.stagedFiles = { [weak self] in self?.stagedFiles ?? 0 }
    }

    /// Checks out the commit that the worktree records for a submodule, with
    /// `git submodule update --init`, which fetches the commit first when the
    /// checkout hasn't got it (decision 75). It runs like a pull, with nothing
    /// else alongside it, and git's refusal shows in a dialog, as when the
    /// submodule's own uncommitted changes are in the way.
    func updateSubmodule(_ file: DiffFile) {
        branch.run(.updatingSubmodule, failure: "Can't update \(file.path)") { [session, worktree] in
            try await session.updateSubmodule(file.path, in: worktree)
            return "Updated \(file.name)"
        }
    }

    /// Records the commit that's checked out in a submodule that the refs
    /// panel lists, which is what **Stage** does for one with new commits
    /// (decision 75). It goes to git behind any staging that's waiting, and the
    /// worktree is looked at again afterward.
    func stageSubmodule(_ file: DiffFile) {
        selectedChanges.stageSubmodule(file)
    }

    /// The file selected in whichever panel is showing, which the diff panel
    /// shows.
    var selectedFile: SelectedFile { selectedCommit.selectedFile }

    /// What whichever panel is showing lists of its files.
    var fileList: FileListModel { selectedCommit.fileList }

    /// Whether a panel has files to list, or will have once they're read.
    var canFilterFiles: Bool {
        if selectedChanges.isSelected { return true }
        switch selectedCommit.subject {
        case nil, .scattered, .submodule: return false
        case .commit, .comparison, .stash: return true
        }
    }

    /// Selects the file `step` places from the selected one.
    func selectFile(by step: Int) {
        if selectedChanges.isSelected {
            selectedChanges.selectFile(by: step)
        } else {
            selectedCommit.selectFile(by: step)
        }
    }

    var loadRequest: LoadRequest { LoadRequest(sort: sort, reloads: reloads) }

    /// The name of the current branch, or a short ID for a detached `HEAD`.
    var headDescription: String? {
        guard let history else { return nil }
        if let branch = history.refs.currentBranch { return Ref.shortName(branch) }
        guard let head = history.refs.head else { return nil }
        return "detached at " + head.hex.prefix(8)
    }

    /// How many commits history has once it has read them all, and that it's
    /// still reading them until then. Nothing when history couldn't load.
    var commitCountDescription: String? {
        if let history, history.isComplete {
            return words.counted(history.rows.count)
        }
        if case .failed = phase { return nil }
        return "Loading \(words.commits)…"
    }

    /// Names the sides of a conflicted file by where they came from, from the labels
    /// after its first conflict's markers, or from what the worktree is partway
    /// through when it has no markers (decision 60).
    private func nameConflicts(_ labels: (ours: String, theirs: String, base: String?)?) async -> ConflictSides {
        let work = branch.unfinished?.work
        let oursLabel = labels?.ours ?? "HEAD"
        var theirsLabel = labels?.theirs ?? "Stashed changes"
        if labels == nil, let label = try? await session.incomingConflictLabel(in: worktree) { theirsLabel = label }
        var naming = ConflictNaming(
            branch: history?.refs.currentBranch.map(Ref.shortName),
            head: history?.refs.head,
            work: work,
            refs: history?.refs.refs ?? [],
            upstream: branch.status?.upstream
        )
        if isJJWorkspace, let labels, let sides = naming.jjSides(oursLabel: labels.ours, theirsLabel: labels.theirs, baseLabel: labels.base) {
            return sides
        }
        if case .rebase = work { naming.onto = try? await session.rebaseOnto(in: worktree) }
        let ids = naming.commitsToDescribe(oursLabel: oursLabel, theirsLabel: theirsLabel)
        if let commits = try? await session.commits(ids) {
            for commit in commits.compactMap(\.self) { naming.subjects[commit.id] = commit.subject }
        }
        return naming.sides(oursLabel: oursLabel, theirsLabel: theirsLabel)
    }

    /// Goes to the row for uncommitted changes, if there is one.
    func goToChanges() {
        guard hasWorkingTreeRow else { return }
        if !showsWorkingTreeRow { leaveFileScope() }
        selectRow(0)
        selectedChanges.askForFocus()
    }

    func reload() {
        reloads += 1
        refsChecks += 1
    }

    /// Writes what the repository's commit-graph files are missing, in the
    /// background, unless the user turned that off. History on screen stays
    /// as it is, because the files would only change how quickly it loads.
    func updateCommitGraph() {
        guard keepsCommitGraphCurrent() else {
            commitGraphState = .turnedOff
            return
        }
        guard commitGraphUpdate == nil else { return }
        // An answer stays until there's a new one, which usually takes a
        // moment, so that what the panel says about it doesn't flicker.
        if case .finished = commitGraphState {} else { commitGraphState = .updating }
        commitGraphUpdate = Task {
            do {
                commitGraphState = .finished(try await session.updateCommitGraph())
            } catch is CancellationError {
                commitGraphState = .unknown
            } catch {
                commitGraphState = .failed(String(describing: error))
            }
            commitGraphUpdate = nil
        }
    }

    /// Why history takes long to load without commit-graph files, and what
    /// Roga is doing about it, or nil when there's nothing to say.
    var slowHistoryExplanation: String? {
        let slow = "History loads slowly without a commit-graph file"
        switch commitGraphState {
        case .unknown, .finished(.upToDate), .finished(.written):
            return nil
        case .updating:
            return slow + ". One is being written in the background, so this repository opens faster next time."
        case .turnedOff:
            return slow + ". To write one, turn on Keep commit-graph files up to date in Settings."
        case .finished(.skipped(let reason)):
            return slow + ", and none is written here. " + reason.description
        case .failed(let message):
            return slow + ", and git couldn't write one. " + message
        }
    }

    /// Whether the history on screen was slow to load because it didn't come
    /// from commit-graph files.
    var historyWasSlowToLoad: Bool {
        guard let history else { return false }
        return !history.readCommitGraphFiles && history.rows.count >= Self.largeHistory
    }

    /// Loads what the window shows of the worktree. It returns when that's
    /// done, or when the task is cancelled, as it is when the order changes or
    /// the window shows another worktree. A worktree that was showing before
    /// has its history already, so it only needs checking.
    func appear() async {
        // Only the window's first try at the reload can count on the look,
        // since a worktree that shows again may have changed while it wasn't
        // showing.
        let isReloadForALook = loadRequest.reloads == reloadForALook
        reloadForALook = nil
        if loadRequest == loaded {
            await checkForChanges(keepsLooking: false)
        } else if isReloadForALook {
            await load()
        } else {
            async let status: Void = updateUncommittedFiles()
            async let branchStatus: Void = branch.refresh()
            await load()
            await status
            await branchStatus
        }
        if !Task.isCancelled { branch.fetchByItself() }
    }

    /// Fetches, if it's been long enough, because Roga became active (decision
    /// 20). When the session isn't watching the repository, as on a volume that
    /// doesn't record changes, it also looks at the worktree again, because
    /// whatever the user was doing elsewhere may have changed it.
    func becameActive() {
        if !session.isWatching { lookAgain() }
        branch.fetchByItself()
    }

    /// Looks at the worktree again, because something Roga did elsewhere, such as
    /// deleting another worktree and its branch from the sidebar, moved its refs.
    func refsChanged() {
        lookAgain()
    }

    /// Looks at the worktree's uncommitted files again, because they changed on
    /// disk. The list of repositories hears that from the session and passes it on.
    ///
    /// - Parameter change: The change's number, which lets the window share a
    ///   `git status` with the sidebar.
    func filesChangedOnDisk(asNewAs change: Int) {
        // Updating a stale working copy rewrites its files, without always
        // recording an operation that history would be read again for.
        forgetStaleRecordIfUpdated()
        diskChanges.files = max(diskChanges.files ?? change, change)
        lookAtDiskChanges()
    }

    /// Looks at the refs and history again, because a ref or a worktree's `HEAD`
    /// moved on disk.
    ///
    /// - Parameter change: The change's number.
    func refsChangedOnDisk(asNewAs change: Int) {
        diskChanges.refs = max(diskChanges.refs ?? change, change)
        lookAtDiskChanges()
    }

    /// Reads what changed on disk, unless a look is running, which then looks
    /// once more when it's done. Changes that keep coming are paced, as
    /// `ChangePacing` says.
    private func lookAtDiskChanges() {
        guard diskLook == nil else { return }
        diskLook = Task {
            while !diskChanges.isEmpty {
                // The look before may have been in another task, since each ends
                // when nothing more changed while it ran.
                if let last = lastDiskLook { await ChangePacing.wait(afterLookFrom: last.started, to: last.finished) }
                let changes = diskChanges
                diskChanges = DiskChanges()
                let started = ContinuousClock.now
                if let refs = changes.refs {
                    refsChecks += 1
                    async let moved: Void = reloadIfRefsMoved(keepsLooking: true)
                    async let branchStatus: Void = branch.refresh()
                    // A commit moves the branch without always writing the
                    // index, and what's staged compares with the branch's commit.
                    await updateUncommittedFiles(asNewAs: max(refs, changes.files ?? refs))
                    await branchStatus
                    await moved
                } else if let files = changes.files {
                    await updateUncommittedFiles(asNewAs: files)
                }
                lastDiskLook = (started, .now)
            }
            diskLook = nil
        }
    }

    private func lookAgain() {
        refsChecks += 1
        check?.cancel()
        check = Task { await checkForChanges(keepsLooking: true) }
    }

    /// Checks out a badge's branch, unless a checkout is running already, and
    /// shows what that changed, with the branch's commit selected. For a remote
    /// branch, that may not be the commit that was clicked. When another
    /// worktree has the branch checked out, that's the one to look at, so it asks
    /// to show it instead, with the commit to select there. A remote's copy of the
    /// current branch has nothing to check out, so that goes to its commit instead.
    func checkOut(_ badge: CommitRowContent.Badge, showWorktree: @escaping (String, ObjectID?) -> Void) {
        guard let name = badge.refName else { return }
        checkOut(ref: name, showWorktree: showWorktree)
    }

    /// Checks out a branch by its full name, as its badge does. The refs panel's
    /// rows come here, since they have no badge. In a jj workspace, it starts a
    /// new change where the bookmark is (decision 149).
    func checkOut(ref name: String, showWorktree: @escaping (String, ObjectID?) -> Void) {
        if isJJWorkspace { return startChange(onBookmark: name) }
        guard checkout == nil, branch.action == nil else { return }
        let commit = history?.refs.refs.first { $0.name == name }?.peeled
        if isRemoteCopyOfCurrentBranch(name) {
            if let commit { goTo(commit: commit) }
            return
        }
        let isDetached = history?.refs.currentBranch == nil
        checkout = Task {
            // Only a detached `HEAD` can leave commits behind this way, since a branch
            // keeps its own.
            if isDetached, let commit,
               let commitSwitch = try? await session.prepareToSwitch(to: commit, limit: DialogContent.listLimit, in: worktree),
               commitSwitch.asksFirst {
                pendingCommitSwitch = PendingCommitSwitch(
                    commitSwitch: commitSwitch,
                    commits: await branch.listed(commitSwitch.lost),
                    checkout: .init(branch: Ref.nameOnItsRemote(name) ?? Ref.shortName(name)) { [weak self] in
                        await self?.run(ref: name, showWorktree: showWorktree)
                    }
                )
            } else {
                await run(ref: name, showWorktree: showWorktree)
            }
            checkout = nil
        }
    }

    /// Runs the checkout of a branch and shows what that changed.
    private func run(ref name: String, showWorktree: @escaping (String, ObjectID?) -> Void) async {
        let title = Ref.shortName(name)
        await sayingIfSlow(title) {
            do {
                switch try await session.checkOut(ref: name, in: worktree) {
                case .checkedOut(_, let commit):
                    if let commit { select(commit: commit) }
                    lookAgain()
                    await reportBranchChange()
                case .inOtherWorktree(let folder, let commit):
                    showWorktree(folder, commit)
                }
            } catch {
                checkoutFailure = CheckoutFailure(branch: title, message: error.dialogMessage, command: error.gitArguments)
            }
        }
    }

    /// Whether a ref is what the current branch tracks, or another remote's branch
    /// of the same name.
    func isRemoteCopyOfCurrentBranch(_ name: String) -> Bool {
        guard let refs = history?.refs, let current = refs.currentBranch, name.hasPrefix(Ref.remoteBranchPrefix) else { return false }
        return name == refs.refs.first { $0.name == current }?.upstream || Ref.nameOnItsRemote(name) == Ref.shortName(current)
    }

    /// Goes to the commit of a row someone double-clicked away from its badges
    /// (decision 37). The commit `HEAD` is on, and the row for uncommitted changes,
    /// have nowhere to go. A row with another branch on it goes to that branch, as
    /// the branch's badge does. In a jj workspace, it starts a new change on
    /// the row's, named by the first bookmark on it, if any (decision 149).
    func goToRow(_ row: Int, showWorktree: @escaping (String, ObjectID?) -> Void) {
        guard let history, row >= rowOffset, row - rowOffset < listedRows.count else { return }
        let position = listedRows[row - rowOffset]
        guard position != history.head else { return }
        if isJJWorkspace {
            let bookmark = badges[position]?.first { $0.canCheckOut }?.refName.map(Ref.jjName)
            return startChange(on: history.graph.id(at: position), named: bookmark)
        }
        // Colored, so that a badge for more than one remote's branch goes to
        // the first in the order remotes take colors in, as double-clicking it does.
        let other = badges[position]?.lazy.map { $0.colored(by: self.remoteOrder) }.first { badge in
            badge.canCheckOut && !(badge.refName.map(isRemoteCopyOfCurrentBranch) ?? false)
        }
        if let other {
            checkOut(other, showWorktree: showWorktree)
        } else {
            goTo(commit: history.graph.id(at: position))
        }
    }

    /// Goes to a commit straight away when that loses nothing, and otherwise says
    /// what it would lose and asks. A worktree stuck partway through a merge or a
    /// rebase has to finish that first, which git would say anyway, but only after
    /// a question about commits that aren't really at risk.
    func goTo(commit id: ObjectID) {
        guard !isJJWorkspace, !branch.isBusy, branch.unfinished == nil, id != history?.refs.head else { return }
        checkout = Task {
            do {
                let commitSwitch = try await session.prepareToSwitch(to: id, limit: DialogContent.listLimit, in: worktree)
                if commitSwitch.asksFirst {
                    pendingCommitSwitch = PendingCommitSwitch(commitSwitch: commitSwitch, commits: await branch.listed(commitSwitch.lost))
                } else {
                    await run(commitSwitch)
                }
            } catch {
                branch.failure = BranchModel.Failure(title: "Can't go to \(id.hex.prefix(8))", error: error, changedNothing: true)
            }
            checkout = nil
        }
    }

    /// Goes to the commit that was asked about, whatever that loses.
    func confirmCommitSwitch() {
        guard let pending = pendingCommitSwitch, !branch.isBusy else { return }
        pendingCommitSwitch = nil
        checkout = Task {
            if let checkout = pending.checkout {
                await checkout.run()
            } else {
                await run(pending.commitSwitch)
            }
            checkout = nil
        }
    }

    /// Pushes the commits that were asked about, then goes to the commit.
    func pushThenConfirmCommitSwitch() {
        guard let pending = pendingCommitSwitch, !branch.isBusy else { return }
        pendingCommitSwitch = nil
        branch.push(thenGoingTo: pending.commitSwitch)
    }

    /// Moves the branch back to the commit that was asked about, and leaves everything
    /// since then staged.
    func keepChangesAndConfirmCommitSwitch() {
        guard let pending = pendingCommitSwitch, !branch.isBusy, let keeping = pending.commitSwitch.keepingChanges else { return }
        pendingCommitSwitch = nil
        checkout = Task {
            await run(keeping)
            checkout = nil
        }
    }

    // MARK: Reverting

    /// Whether something that moves `HEAD` can start now. git won't start one while
    /// the worktree is partway through something, and nothing runs alongside what's
    /// running. In a jj workspace none of them can, because each moves git's
    /// `HEAD` under jj (decision 141).
    var canChangeHistory: Bool {
        !isJJWorkspace && !branch.isBusy && branch.unfinished == nil && checkout == nil && preparingRevert == nil && preparingAction == nil
            && branch.preparingIntegration == nil
    }

    /// Whether a commit can be reverted now.
    var canRevert: Bool { canChangeHistory }

    /// What the window calls what's in the repository, which is jj's words in
    /// a jj workspace (decision 143).
    var words: RepositoryWords { RepositoryWords(isJJ: isJJWorkspace) }

    /// A commit's change, as history's row shows it, in a jj workspace whose
    /// history has read the commit's text. Elsewhere, and before then, it's
    /// nil, and the commit goes by its hash.
    func shownChange(of id: ObjectID) -> ShownChangeID? {
        guard showsChangeIDs, let change = texts[id]?.change else { return nil }
        return ShownChangeID(change, shortest: history?.jj?.shortestPrefixes[id])
    }

    /// What a commit is called: its change in a jj workspace, or its short hash.
    func shortName(of id: ObjectID) -> String {
        shownChange(of: id)?.letters ?? String(id.hex.prefix(8))
    }

    /// The commit of a row, or nil for the row for uncommitted changes.
    func commit(atRow row: Int) -> ObjectID? {
        guard let history, row >= rowOffset, row - rowOffset < listedRows.count else { return nil }
        return history.graph.id(at: listedRows[row - rowOffset])
    }

    /// Finds out what reverting a commit in this worktree would come to, and asks
    /// about it. It always asks, because that's where the choice is.
    func askToRevert(commit id: ObjectID) {
        guard canRevert else { return }
        preparingRevert = Task {
            do {
                pendingRevert = try await session.prepareToRevert(id, in: worktree)
            } catch {
                branch.failure = BranchModel.Failure(title: "Can't revert \(id.hex.prefix(8))", error: error, changedNothing: true)
            }
            preparingRevert = nil
        }
    }

    /// Reverts the commit that was asked about, the way someone chose. A revert that
    /// commits selects its commit. One that leaves its changes staged selects the
    /// row for them, where the commit box starts with git's message.
    func confirmRevert(_ way: CommitRevert.Way) {
        guard let revert = pendingRevert, !branch.isBusy, way == .leavingUncommitted || revert.canCommit else { return }
        pendingRevert = nil
        let short = String(revert.commit.hex.prefix(8))
        branch.run(.reverting, failure: "Can't revert \(short)", changesNothing: true) { [weak self, session, worktree] in
            switch try await session.revert(revert, way, in: worktree) {
            case .committed(let id):
                self?.selectNewCommit(id)
                return "Reverted \(short)"
            case .leftUncommitted:
                self?.selectChangesOnceTheyShow()
                self?.composer.askForFocus()
                return nil
            case .stoppedOnConflicts:
                let status = try? await session.status(in: worktree)
                self?.branch.conflict = BranchModel.Conflict(
                    work: .revert(commit: revert.commit),
                    files: status?.conflicted.map(\.path) ?? [],
                    ran: revert.arguments(way),
                    stagedBefore: way == .leavingUncommitted ? revert.stagedCount : 0
                )
                return nil
            }
        }
    }

    // MARK: Resetting, checking out and cherry-picking from a menu

    /// Finds out what moving the branch to a commit would come to, and asks how far
    /// to go. It always asks, because that's where the choice is (decision 33).
    func askToReset(to id: ObjectID, subject: String?) {
        guard canChangeHistory else { return }
        preparingAction = Task {
            do {
                let commitSwitch = try await session.prepareToReset(to: id, limit: DialogContent.listLimit, in: worktree)
                pendingReset = PendingReset(
                    commitSwitch: commitSwitch,
                    subject: subject,
                    commits: await branch.listed(commitSwitch.lost),
                    uncommittedFiles: uncommittedFiles,
                    filesAreUnknown: statusFailure != nil
                )
            } catch {
                branch.failure = BranchModel.Failure(title: "Can't reset to \(id.hex.prefix(8))", error: error, changedNothing: true)
            }
            preparingAction = nil
        }
    }

    /// Moves the branch the way someone chose.
    func confirmReset() {
        guard let pending = pendingReset, !branch.isBusy else { return }
        pendingReset = nil
        checkout = Task {
            await run(pending.commitSwitch.resetting(pending.mode))
            checkout = nil
        }
    }

    /// Puts `HEAD` on a commit, away from any branch, which leaves every branch
    /// where it is.
    func checkOutDetached(commit id: ObjectID) {
        guard canChangeHistory, id != history?.refs.head else { return }
        checkout = Task {
            do {
                var commitSwitch = try await session.prepareToSwitch(to: id, limit: DialogContent.listLimit, in: worktree)
                commitSwitch.way = .detaching
                if commitSwitch.asksFirst, history?.refs.currentBranch == nil {
                    // Only a detached `HEAD` can leave commits behind this way.
                    pendingCommitSwitch = PendingCommitSwitch(commitSwitch: commitSwitch, commits: await branch.listed(commitSwitch.lost))
                } else {
                    commitSwitch.lostCount = 0
                    await run(commitSwitch)
                }
            } catch {
                branch.failure = BranchModel.Failure(title: "Can't check out \(id.hex.prefix(8))", error: error, changedNothing: true)
            }
            checkout = nil
        }
    }

    /// Finds out what's worth knowing before applying a commit. It goes straight away
    /// unless there's something to say, as with a merge.
    func askToCherryPick(commit id: ObjectID) {
        guard canChangeHistory else { return }
        preparingAction = Task {
            do {
                let pick = try await session.prepareToCherryPick(id, in: worktree)
                if pick.asksFirst {
                    pendingCherryPick = pick
                } else {
                    run(pick)
                }
            } catch {
                branch.failure = BranchModel.Failure(title: "Can't cherry-pick \(id.hex.prefix(8))", error: error, changedNothing: true)
            }
            preparingAction = nil
        }
    }

    /// Applies the commit that was asked about.
    func confirmCherryPick() {
        guard let pick = pendingCherryPick, !branch.isBusy else { return }
        pendingCherryPick = nil
        run(pick)
    }

    private func run(_ pick: CommitCherryPick) {
        branch.cherryPick(pick) { [weak self] in self?.selectNewCommit($0) }
    }

    // MARK: What the menus know

    /// Reads how every branch stands against `HEAD`, for the menus, which can't wait
    /// for git as they open.
    private func updateRefRelations(head: ObjectID?) {
        refRelationsUpdate?.cancel()
        guard let head else {
            refRelations = nil
            return
        }
        refRelationsUpdate = Task {
            async let remotes = session.remoteNames(in: worktree)
            guard let relations = try? await session.refRelations(to: head, in: worktree), !Task.isCancelled else { return }
            refRelations = (head, relations)
            if let remotes = try? await remotes, remotes != remoteNames {
                remoteNames = remotes
            }
            // A remote that was added or removed since can move the others'
            // colors, and one with no branches yet comes into the order only now.
            let order = RemoteOrder(configured: remoteNames, refs: history?.refs.refs ?? [])
            if order != remoteOrder {
                remoteOrder = order
                historyVersion += 1
            }
        }
    }

    /// Makes a branch push to and pull from one of the remotes.
    ///
    /// - Parameter ref: The branch's full name.
    func setUpstream(of ref: String, to remote: String) {
        guard let current = relation(of: ref), current.remote != remote else { return }
        let choice = UpstreamChoice(branch: Ref.shortName(ref), remote: remote, upstream: current.upstream) { relation(of: $0) != nil }
        branch.setUpstream(choice)
    }

    /// Asks about removing a remote, saying what goes with it.
    func askToRemove(remote: RemoteDetails) {
        let using = (refRelations?.relations ?? [:]).filter { name, relation in
            name.hasPrefix(Ref.branchPrefix) && (relation.upstream?.remote == remote.name || relation.pushRemote == remote.name)
        }
        branch.remoteRemoval = BranchModel.RemoteRemoval(
            name: remote.name,
            branchCount: remote.branches.count,
            branches: using.keys.map(Ref.shortName).sorted()
        )
    }

    /// How a branch stands against `HEAD`, unless `HEAD` has moved since that was read.
    func relation(of ref: String) -> RefRelation? {
        guard let refRelations, refRelations.head == history?.refs.head else { return nil }
        return refRelations.relations[ref]
    }

    /// Whether `HEAD` has a row's commit, when that doesn't take long to find out.
    func headContains(row: Int) -> Bool? {
        guard let history, let head = history.head, row >= rowOffset, row - rowOffset < listedRows.count else { return nil }
        return history.graph.reaches(listedRows[row - rowOffset], from: head, visitLimit: 20_000)
    }

    /// Whether `HEAD` has a commit, when history has it and that doesn't take long
    /// to find out.
    func headContains(commit id: ObjectID) -> Bool? {
        guard let history, let head = history.head, let position = history.graph.position(of: id) else { return nil }
        return history.graph.reaches(position, from: head, visitLimit: 20_000)
    }

    private func run(_ commitSwitch: CommitSwitch) async {
        await sayingIfSlow(commitSwitch.shortCommit) {
            do {
                let note = try await branch.go(commitSwitch)
                select(commit: commitSwitch.commit)
                if let note { branch.announce(note, undo: nil) }
                lookAgain()
                await reportBranchChange()
            } catch {
                branch.failure = BranchModel.Failure(title: commitSwitch.failureTitle, error: error, changedNothing: true)
            }
        }
    }

    /// Says in the title row what's being checked out, once that's taken long enough
    /// to mention.
    private func sayingIfSlow(_ name: String, while work: () async -> Void) async {
        let note = Task {
            guard (try? await Task.sleep(for: Self.slowCheckoutDelay)) != nil else { return }
            slowCheckout = name
        }
        await work()
        note.cancel()
        slowCheckout = nil
    }

    /// How long a checkout runs before the title row says so, so that a quick
    /// one doesn't flicker there.
    private static let slowCheckoutDelay = Duration.milliseconds(500)

    /// Updates the uncommitted files, and loads history again if a ref moved,
    /// such as after a commit. History has to change then too, because a row
    /// for uncommitted changes leads to `HEAD`.
    ///
    /// - Parameter keepsLooking: Whether the check carries on once history
    ///   loads again, as `reloadIfRefsMoved(keepsLooking:)` says.
    private func checkForChanges(keepsLooking: Bool) async {
        async let moved: Void = reloadIfRefsMoved(keepsLooking: keepsLooking)
        async let branchStatus: Void = branch.refresh()
        await updateUncommittedFiles()
        await branchStatus
        await moved
    }

    /// Loads history again if any ref moved, or `HEAD` did. A look runs this
    /// alongside `git status` and the branch's upstream rather than after them,
    /// because they can take much longer than reading the refs, and history
    /// needn't wait for either.
    ///
    /// - Parameter keepsLooking: Whether the look carries on reading the
    ///   uncommitted files and the branch while history loads again, so the
    ///   window loading it needn't. A window's own check doesn't, because
    ///   loading history again restarts the window's task, which stops it.
    private func reloadIfRefsMoved(keepsLooking: Bool) async {
        guard let history, let refs = try? await session.refs(in: worktree), !Task.isCancelled else { return }
        // jj can change what history shows without moving a ref git has, as
        // describing the working copy does (decision 142).
        let jjRan = history.jj != nil && session.jjOperationHeads() != history.jj?.operationHeads
        guard refs != history.refs || jjRan else { return }
        reload()
        if keepsLooking { reloadForALook = reloads }
    }

    /// Reads the worktree's uncommitted files and what it's stuck partway through.
    ///
    /// - Parameter change: For a look because of a change on disk, the change's
    ///   number, which lets it share a `git status` with the sidebar. Nil runs
    ///   git afresh.
    private func updateUncommittedFiles(asNewAs change: Int? = nil) async {
        var status: WorktreeChanges?
        var failure: String?
        if !isBare {
            do {
                status = if let change {
                    try await session.status(in: worktree, asNewAs: change)
                } else {
                    try await session.status(in: worktree)
                }
            } catch {
                // Too many files to read, a damaged index, a partial clone
                // that would have to download what it's missing, or anything
                // else git refuses. A cancelled look stops below.
                failure = String(describing: error)
            }
        }
        let stopped = try? await session.stoppedWork(in: worktree)
        // The tooltip names the commit being reverted.
        var subject: String?
        if case .revert(let commit?) = stopped { subject = (try? await session.commits([commit]))?.first??.subject }
        if case .cherryPick(let commit?) = stopped { subject = (try? await session.commits([commit]))?.first??.subject }
        var unfinished = UnfinishedWork(work: stopped, conflicts: status?.conflicted.count ?? 0, subject: subject)
        if isJJWorkspace, let status, let work = await RepositoryList.jjUnfinishedWork(in: worktree, status: status, session: session) {
            unfinished = work
        }
        guard !Task.isCancelled else { return }
        show(uncommittedFiles: status?.fileCount ?? 0, staged: status?.staged.count ?? 0, failure: failure)
        show(unfinished: unfinished)
        composer.worktreeIsPartway(through: stopped)
        selectedChanges.refresh()
        worktreeLooks += 1
        // The refs panel reads the submodules while it's showing. One that's
        // showing in the panels has to follow whether or not the refs panel
        // is there, as it isn't while the panels are maximized.
        if selectedCommit.submodule != nil { refs.readSubmodules(asOf: worktreeLooks) }
    }

    /// Says what the worktree is stuck partway through, which the row for
    /// uncommitted changes says too.
    private func show(unfinished: UnfinishedWork?) {
        reportConflicts(unfinished?.hasConflicts ?? false)
        guard unfinished != branch.unfinished else { return }
        branch.unfinished = unfinished
        historyVersion += 1
    }

    /// Adds or removes the row for uncommitted changes, which moves the rows
    /// below it.
    ///
    /// - Parameter failure: What git said when it couldn't list the files,
    ///   which keeps the row there to say so.
    private func show(uncommittedFiles count: Int, staged: Int, failure: String? = nil) {
        reportUncommittedFiles(count, failure)
        guard count != uncommittedFiles || staged != stagedFiles || failure != statusFailure else {
            selectChangesIfAsked()
            return
        }
        let hadRow = hasWorkingTreeRow
        let showedRow = showsWorkingTreeRow
        uncommittedFiles = count
        stagedFiles = staged
        statusFailure = failure
        if hasWorkingTreeRow != hadRow {
            workingTreeLine = history.map { WorkingTreeLine(layout: $0.lanes, head: $0.head) }
        }
        if showsWorkingTreeRow != showedRow {
            if selectedChanges.isSelected {
                selectRow(nil)
            } else if !selectedRows.isEmpty {
                selectedRows = IndexSet(selectedRows.map { $0 + (showsWorkingTreeRow ? 1 : -1) })
            }
        }
        historyVersion += 1
        selectChangesIfAsked()
        // The file whose history shows may be what changed.
        fileScope?.checkUncommittedChanges { [weak self] in self?.fileChangesCameOrWent() }
    }

    func selectChangesOnceTheyShow() {
        selectsChangesWhenTheyShow = true
        selectChangesIfAsked()
    }

    private func selectChangesIfAsked() {
        guard selectsChangesWhenTheyShow, hasWorkingTreeRow else { return }
        selectsChangesWhenTheyShow = false
        if !showsWorkingTreeRow { leaveFileScope() }
        selectRow(0)
    }

    /// Selects a commit that history doesn't have yet, because Roga just made it,
    /// which the next load of history finds a row for.
    private func selectNewCommit(_ id: ObjectID) {
        selectedRows = []
        leaveSeveralCommits()
        selectedChanges.deselect()
        selectedCommit.show(id)
    }

    /// Loads history in the current order, unless it has loaded already. It
    /// returns once history is loaded, or when the task is cancelled.
    func load() async {
        let request = loadRequest
        guard request != loaded else { return }
        // A history loading again in the same order shows its first screen only
        // when that holds what the list shows, and otherwise stays on screen
        // until the new one is complete. Another order moves every row anyway,
        // so its first screen shows at once.
        let isLoadingAgain = history?.sort == request.sort
        do {
            var firstSnapshot = true
            var isComplete = false
            for try await history in session.history(in: worktree, sort: request.sort) {
                if isLoadingAgain, !history.isComplete, !holdsWhatsShowing(history) { continue }
                if firstSnapshot {
                    firstSnapshot = false
                    graphGeneration += 1
                    texts = texts.filter { !$0.value.isMissing }
                    badges = Self.badges(history, isJJ: isJJWorkspace)
                    remoteOrder = RemoteOrder(configured: remoteNames, refs: history.refs.refs)
                    previewedCommits = []
                    reviewMain = Self.reviewMain(history.refs)
                    updateRefRelations(head: history.refs.head)
                }
                self.history = history
                forgetStaleRecordIfUpdated()
                updateWorkspaceBadges(history.jj)
                updateBookmarkMarks(history.jj)
                updateConflictStacks(history)
                updateFileRows()
                if hasWorkingTreeRow { workingTreeLine = WorkingTreeLine(layout: history.lanes, head: history.head) }
                updateFading()
                findSelectedRows(in: history)
                historyVersion += 1
                phase = .ready
                isComplete = history.isComplete
            }
            // The stream ends early when the task is cancelled.
            if isComplete {
                loaded = request
                // A new commit may have changed the file whose history shows.
                if isLoadingAgain { reloadFileScope() }
            }
        } catch is CancellationError {
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    /// Tints these commits in history, or none. Missing commits among them
    /// come back to full strength while they're tinted.
    private func preview(_ commits: [ObjectID]) {
        guard let history else { return }
        let positions = Set(commits.compactMap { history.graph.position(of: $0) })
        guard positions != previewedCommits else { return }
        previewedCommits = positions
        updateFading()
        historyVersion += 1
    }

    /// Fades these commits in history, because the checked-out branch is
    /// missing them, or none.
    private func showMissing(_ commits: [ObjectID]) {
        guard commits != missingCommits else { return }
        missingCommits = commits
        guard updateFading() else { return }
        historyVersion += 1
    }

    /// Works out which commits and lines history fades, for the history that's
    /// loaded, and returns whether that changed.
    @discardableResult
    private func updateFading() -> Bool {
        let faded = history.map { history in
            Set(missingCommits.compactMap { history.graph.position(of: $0) }).subtracting(previewedCommits)
        } ?? []
        // The layout grows as history loads, and has more of the lines.
        guard faded != fadedCommits || !faded.isEmpty else { return false }
        fadedCommits = faded
        fadedLines = history.map { FadedLines(layout: $0.lanes, commits: faded) } ?? FadedLines()
        return true
    }

    /// The selected row, while only one is.
    var selectedRow: Int? {
        selectedRows.count == 1 ? selectedRows.first : nil
    }

    /// Whether the panels show what the selected rows are, rather than a branch,
    /// a stash or a submodule, which select rows of their own or none.
    private var panelsFollowRows: Bool {
        switch selectedCommit.subject {
        case nil, .commit, .scattered: true
        case .comparison(let comparison):
            if case .branch = comparison.kind { false } else { true }
        case .stash, .submodule: false
        }
    }

    /// Selects a row, or none.
    func selectRow(_ row: Int?) {
        let rows = row.map { IndexSet(integer: $0) } ?? IndexSet()
        guard rows != selectedRows || !panelsFollowRows else { return }
        selectedRows = rows
        leaveSeveralCommits()
        defer { showSelectedVersion() }
        if showsWorkingTreeRow, row == 0 {
            selectedCommit.show(nil, keepingFile: true)
            selectedChanges.preferredPath = fileScope?.path
            selectedChanges.select()
            return
        }
        selectedChanges.deselect()
        guard let row, let history, row >= rowOffset, row - rowOffset < listedRows.count else {
            selectedCommit.show(nil)
            selectedFile.show(nil, in: nil)
            return
        }
        selectedCommit.preferredPath = fileVersion(atRow: row)?.file.path
        selectedCommit.show(history.graph.id(at: listedRows[row - rowOffset]))
    }

    /// Selects the rows someone picked in history. Several commits show as one
    /// diff when they're a run on one line, or compared when there are two
    /// (decision 56). The row for uncommitted changes isn't one of several.
    func selectRows(_ rows: IndexSet) {
        var rows = rows
        if showsWorkingTreeRow, rows.count > 1 { rows.remove(0) }
        guard rows.count > 1, let history else {
            selectRow(rows.first)
            return
        }
        guard rows != selectedRows || !panelsFollowRows else { return }
        selectedRows = rows
        leaveSeveralCommits()
        selectedChanges.deselect()
        let positions = rows.map { listedRows[$0 - rowOffset] }
        selectedCommits = positions.map { history.graph.id(at: $0) }
        selectedCommit.show(subject: Self.subject(of: positions, in: history.graph))
        showSelectedVersion()
    }

    /// What several commits show as, from the newest, as history lists them, where
    /// a commit always comes before its parents. A run on one line, each the first
    /// parent of the one before, is one diff from the oldest one's parent. Two
    /// others are compared, from the older to the newer.
    static func subject(of positions: [CommitGraph.Position], in graph: CommitGraph) -> SelectedCommit.Subject {
        let isRun = zip(positions, positions.dropFirst()).allSatisfy { child, parent in
            (try? graph.parent(of: child, at: 0)) == parent
        }
        if isRun, let newest = positions.first, let oldest = positions.last {
            let base = try? graph.parent(of: oldest, at: 0)
            return .comparison(SelectedCommit.Comparison(
                kind: .run(count: positions.count, oldest: graph.id(at: oldest)),
                from: base.map { graph.id(at: $0) },
                to: graph.id(at: newest)
            ))
        }
        if positions.count == 2 {
            return .comparison(SelectedCommit.Comparison(kind: .pair, from: graph.id(at: positions[1]), to: graph.id(at: positions[0])))
        }
        return .scattered(positions.count)
    }

    /// Shows a comparison with the rows as they are, as when swapping two commits.
    func compare(_ comparison: SelectedCommit.Comparison) {
        selectedCommit.show(subject: .comparison(comparison))
    }

    /// Forgets the commits that were selected together, the review or stash that
    /// was showing, and the mark that went with them.
    private func leaveSeveralCommits() {
        selecting?.cancel()
        selecting = nil
        selectedCommits = []
        setMark(nil)
    }

    /// Marks a commit in history, or none.
    private func setMark(_ mark: (commit: ObjectID, title: String)?) {
        guard mark?.commit != self.mark?.commit || mark?.title != self.mark?.title else { return }
        self.mark = mark
        markedPosition = mark.flatMap { history?.graph.position(of: $0.commit) }
        historyVersion += 1
    }

    /// Selects a commit. While history hasn't reached it, which includes when
    /// history hasn't started loading, the commit is selected without a row until
    /// loading finds one. Once history is complete, it has to have the commit.
    func select(commit id: ObjectID) {
        if let row = history.flatMap({ self.row(of: id, in: $0) }) {
            selectRow(row + rowOffset)
        } else if history?.isComplete != true {
            selectedRows = []
            leaveSeveralCommits()
            selectedChanges.deselect()
            selectedCommit.show(id)
        }
    }

    /// Shows what a stash holds in the panels, with no row selected and the commit
    /// it was made on marked in history (decision 56).
    func select(stash: StashDetails) {
        refs.select(ref: stash.name)
        guard selectedCommit.stash != stash else { return }
        selectedRows = []
        leaveSeveralCommits()
        selectedChanges.deselect()
        selectedCommit.show(subject: .stash(stash))
        selecting = Task {
            guard let base = (try? await session.commits([stash.commit]))?.first??.parents.first, !Task.isCancelled else { return }
            setMark((base, stash.name))
        }
    }

    /// Shows one of the worktree's submodules in the panels, with no row
    /// selected, as a stash shows (decision 75): what the worktree records for
    /// it and what's checked out in the commit panel, and what its row under
    /// Unstaged would show in the diff panel.
    func select(submodule: Submodule) {
        refs.select(ref: submodule.refsRow)
        guard selectedCommit.submodule?.path != submodule.path else { return }
        selectedRows = []
        leaveSeveralCommits()
        selectedChanges.deselect()
        selectedCommit.show(subject: .submodule(submodule))
    }

    /// The branches a branch is reviewed against: the main branch and its upstream,
    /// by their full names, and the main branch's short name. A branch that is the
    /// main branch, or its upstream, has nothing to review against.
    func reviewBase(for name: String) -> (refs: [String], title: String)? {
        guard let reviewMain, !reviewMain.refs.contains(name) else { return nil }
        return reviewMain
    }

    /// The main branch's full name, which deleting a folder of branches or the
    /// ones picked in the refs panel leaves out (decision 121), or nil until
    /// history has read the refs, or when there's no main branch.
    var mainBranch: String? {
        reviewMain?.refs.first
    }

    /// Works out what branches are reviewed against, once for each history,
    /// because every branch's row in the refs panel asks.
    private static func reviewMain(_ refs: RefList) -> (refs: [String], title: String)? {
        guard let main = refs.mainBranch else { return nil }
        let upstream = main.upstream.flatMap { upstream in refs.refs.contains { $0.name == upstream } ? upstream : nil }
        return ([main.name] + [upstream].compactMap(\.self), main.shortName)
    }

    /// Selects a branch's commits since it left the main branch, marks where it
    /// left, and shows them as one diff (decision 56).
    func review(branch name: String) {
        guard let base = reviewBase(for: name) else { return }
        refs.select(ref: name)
        leaveSeveralCommits()
        selecting = Task {
            do {
                let review = try await session.review(branch: name, against: base.refs)
                try Task.checkCancellation()
                show(review, against: base.refs[0])
            } catch is CancellationError {
            } catch {
                branch.failure = BranchModel.Failure(title: "Can't review \(Ref.shortName(name))", error: error, changedNothing: true)
            }
        }
    }

    /// Whether there's a history to replay yet.
    var canReplayHistory: Bool { history?.head != nil }

    /// Opens a window that replays a branch's history (decision 62), or with
    /// no name, whatever the worktree is on.
    ///
    /// - Parameter name: The branch's full name, such as `refs/heads/main`.
    func replayHistory(ofBranch name: String? = nil) {
        guard let history, let head = history.head else { return }
        let ref = name.flatMap { name in history.refs.refs.first { $0.name == name } }
        guard let tip = ref.map({ history.graph.position(of: $0.peeled) }) ?? head else { return }
        // A jj workspace is never on a branch, so it's the change git's HEAD
        // is on, by its change ID.
        let title = name.map(words.name(of:)) ?? history.refs.currentBranch.map(Ref.shortName)
            ?? (isJJWorkspace ? shortName(of: history.graph.id(at: head)) : "HEAD")
        ReplayWindows.show(ReplayModel(
            session: session,
            graph: history.graph,
            tip: tip,
            branchName: title,
            tags: Self.replayTags(history)
        ))
    }

    /// The newest tags, for replaying everything since one of them.
    private static func replayTags(_ history: History) -> [ReplayModel.Tag] {
        let tags = history.refs.refs.filter { $0.kind == .tag }.compactMap { ref in
            history.graph.position(of: ref.peeled).map { ReplayModel.Tag(name: Ref.shortName(ref.name), commit: $0) }
        }
        return Array(tags.sorted { history.graph.commitTime(at: $0.commit) > history.graph.commitTime(at: $1.commit) }.prefix(20))
    }

    /// Reviews the branch the worktree is on, from the menu bar.
    func reviewCurrentBranch() {
        guard let current = history?.refs.currentBranch else { return }
        review(branch: current)
    }

    /// The short name of the branch that the branch the worktree is on would be
    /// reviewed against, or nil when it can't be.
    var currentReviewBase: String? {
        history?.refs.currentBranch.flatMap(reviewBase(for:))?.title
    }

    /// Selects a review's commits and shows them as one diff.
    private func show(_ review: BranchReview, against main: String) {
        selectedChanges.deselect()
        selectedCommits = review.commits
        selectedRows = history.map { rows(of: review.commits, in: $0) } ?? []
        selectedCommit.show(subject: .comparison(SelectedCommit.Comparison(
            kind: .branch(name: review.branch, against: main, count: review.commits.count, hasMore: review.hasMore),
            from: review.base,
            to: review.tip
        )))
        setMark(review.base.map { ($0, "merge base") })
    }

    /// The branch whose review is showing, by its full name.
    var reviewedBranch: String? {
        guard case .branch(let name, _, _, _) = selectedCommit.comparison?.kind else { return nil }
        return name
    }

    /// Reviews the branch again once history has loaded, because what moved may
    /// have been the branch, as when an agent commits. A branch that's gone leaves
    /// nothing selected.
    private func refreshReview() {
        guard let name = reviewedBranch, case .comparison(let shown) = selectedCommit.subject else { return }
        guard let base = reviewBase(for: name), history?.refs.refs.contains(where: { $0.name == name }) == true else {
            selectRow(nil)
            return
        }
        selecting?.cancel()
        selecting = Task {
            guard let review = try? await session.review(branch: name, against: base.refs), !Task.isCancelled else { return }
            guard review.tip != shown.to || review.base != shown.from || review.commits.count != selectedCommits.count else { return }
            show(review, against: base.refs[0])
        }
    }

    /// The rows of some commits in history, going through history once.
    private func rows(of commits: [ObjectID], in history: History) -> IndexSet {
        let positions = Set(commits.compactMap { history.graph.position(of: $0) })
        guard !positions.isEmpty else { return [] }
        var rows = IndexSet()
        for (row, position) in (fileScope == nil ? history.rows : fileRows).enumerated() where positions.contains(position) {
            rows.insert(row + rowOffset)
        }
        return rows
    }

    /// Selects the commit a ref points to, and the ref's row in the refs panel.
    func select(ref name: String, commit id: ObjectID) {
        refs.select(ref: name)
        select(commit: id)
    }

    /// Whether history has a commit. A shallow clone doesn't have the parents
    /// of its oldest commits, for example.
    func hasCommit(_ id: ObjectID) -> Bool {
        history?.graph.position(of: id) != nil
    }

    /// Finds the selected commits in a history that has just loaded, where they
    /// can be in other rows, and the marked one. Once history is complete, a
    /// commit that isn't in it is gone, such as after deleting its branch. A
    /// review is read again then, because the branch may have moved.
    private func findSelectedRows(in history: History) {
        markedPosition = mark.flatMap { history.graph.position(of: $0.commit) }
        if !selectedCommits.isEmpty {
            selectedRows = rows(of: selectedCommits, in: history)
            if history.isComplete, reviewedBranch != nil { refreshReview() }
            return
        }
        guard let id = selectedCommit.id else { return }
        selectedRows = row(of: id, in: history).map { IndexSet(integer: $0 + rowOffset) } ?? []
        if selectedRows.isEmpty, history.isComplete { selectedCommit.show(nil) }
    }

    /// Whether the first rows of a history that's loading again hold what the
    /// list shows of the one on screen: the rows in view, and the selected
    /// commits wherever they are. Showing them early then changes only what
    /// moved, as it does after a checkout at the top of a large history, which
    /// takes about a second more to complete. Otherwise the list would shrink to
    /// those rows, which moves it, and a selected commit would lose its highlight
    /// and be scrolled to once the rest arrived.
    private func holdsWhatsShowing(_ first: History) -> Bool {
        // A file's history is worked out from all of history, once it's there.
        guard fileScope == nil else { return false }
        guard rowsInView().upperBound <= first.rows.count + rowOffset else { return false }
        if !selectedCommits.isEmpty {
            return rows(of: selectedCommits, in: first).count == selectedCommits.count
        }
        guard !selectedRows.isEmpty, !selectedChanges.isSelected, let id = selectedCommit.id else { return true }
        return row(of: id, in: first) != nil
    }

    /// Goes through the rows, which takes up to a millisecond for as many as
    /// Linux has, so it's only for when history loads or a commit is selected
    /// by its ID.
    private func row(of id: ObjectID, in history: History) -> Int? {
        history.graph.position(of: id).flatMap { (fileScope == nil ? history.rows : fileRows).firstIndex(of: $0) }
    }

    /// Whether there's a row for uncommitted changes: while there are some, or
    /// git can't list them, and always in a jj workspace, where the working
    /// copy is a change even before it changes a file, as `jj log` has it,
    /// and can be described then (decision 142).
    var hasWorkingTreeRow: Bool { uncommittedFiles > 0 || statusFailure != nil || isJJWorkspace }

    /// What the row for uncommitted changes says while git can't list them,
    /// as the sidebar's mark does in its tooltip.
    static let statusFailureTitle = "Can't list uncommitted files"

    /// How many rows come before the first commit.
    private var rowOffset: Int { showsWorkingTreeRow ? 1 : 0 }

    /// Whether history's first row is the one for uncommitted changes: whenever
    /// there are some, except in a file's history, where the file needs some
    /// of its own.
    var showsWorkingTreeRow: Bool {
        hasWorkingTreeRow && (fileScope?.hasUncommittedChanges ?? true)
    }

    /// The commits history lists, by their places in the graph: all of them, or
    /// a file's versions.
    private var listedRows: [CommitGraph.Position] {
        fileScope == nil ? history?.rows ?? [] : fileRows
    }

    var rowCount: Int { (history == nil ? 0 : listedRows.count) + rowOffset }

    /// What a row shows, with whatever text has loaded.
    func rowContent(_ row: Int) -> CommitRowContent {
        if showsWorkingTreeRow, row == 0 {
            let unfinished = branch.unfinished
            if statusFailure != nil {
                // In red, since nobody can tell what's uncommitted until it's
                // fixed. The panel has git's message.
                return CommitRowContent(
                    shortID: "",
                    subject: [unfinished?.verb, Self.statusFailureTitle].compactMap(\.self).joined(separator: " · "),
                    lanes: fileScope == nil ? workingTreeLine?.row : fileWorkingTreeLanes,
                    isWorkingTree: true,
                    isWarning: true
                )
            }
            if isJJWorkspace {
                // jj's working copy is a change, which has a description once
                // someone writes one (decision 141).
                let files = switch uncommittedFiles {
                case 0: "no changed files"
                case 1: "1 changed file"
                default: "\(uncommittedFiles.formatted()) changed files"
                }
                // A fix for a conflict says which (decision 145).
                let resolving = resolvingChange.map { "Resolving \($0.letters)" }
                let subject = resolving ?? workingCopy?.subject ?? ""
                return CommitRowContent(
                    shortID: "",
                    badges: workingCopy.map { [$0.badge] } ?? [],
                    subject: subject.isEmpty ? files.prefix(1).uppercased() + files.dropFirst() : subject,
                    body: subject.isEmpty ? nil : "· \(files)",
                    lanes: fileScope == nil ? workingTreeLine?.row : fileWorkingTreeLanes,
                    isWorkingTree: true,
                    isLit: litCommit == .some(nil),
                    conflict: workingCopyConflict,
                    stackLine: stackLine(atRow: 0)
                )
            }
            var files = uncommittedFiles == 1 ? "1 uncommitted file" : "\(uncommittedFiles.formatted()) uncommitted files"
            if stagedFiles > 0 { files += ", \(stagedFiles.formatted()) staged" }
            let isWarning = unfinished?.hasConflicts == true
            return CommitRowContent(
                shortID: "",
                subject: isWarning ? unfinished?.title : [unfinished?.verb, files].compactMap(\.self).joined(separator: " · "),
                body: isWarning ? "· \(files)" : nil,
                lanes: fileScope == nil ? workingTreeLine?.row : fileWorkingTreeLanes,
                isWorkingTree: true,
                isWarning: isWarning,
                isLit: litCommit == .some(nil)
            )
        }
        let row = row - rowOffset
        guard let history, row >= 0, row < listedRows.count else { return CommitRowContent(shortID: "") }
        let position = listedRows[row]
        let id = history.graph.id(at: position)
        let text = texts[id]
        var badges = (badges[position] ?? []).map { $0.colored(by: remoteOrder) }
        if !conflictedBookmarks.isEmpty || !deletedBookmarkCopies.isEmpty {
            badges = markedForJJ(badges, on: id)
        }
        // Their tooltips say bookmark, and name a remote's as `x@origin`.
        if isJJWorkspace {
            for index in badges.indices { badges[index].isJJ = true }
        }
        badges += workspaceBadges[id] ?? []
        // In a file's history the working copy only has a row while it changes
        // the file, so otherwise this workspace's badge, and the ring that says
        // you're here, fold into its parent's row, where git's HEAD is, as
        // another workspace's do.
        if !showsWorkingTreeRow, let workingCopy, position == history.head {
            badges.insert(workingCopy.badge, at: 0)
        }
        if position == markedPosition, let mark { badges.append(CommitRowContent.Badge(title: mark.title, kind: .mark)) }
        // A change ID waits for the commit's text, which has it, since a commit
        // jj made has one of its own rather than the one its hash gives.
        var shortID = String(id.hex.prefix(8))
        var stress = 0
        var subject = text?.subject
        var isUndescribed = false
        if showsChangeIDs {
            let change = text?.change.map { ShownChangeID($0, shortest: history.jj?.shortestPrefixes[id]) }
            shortID = change?.letters ?? ""
            stress = change?.stressed ?? 0
            // Where `jj log` says (no description set) (decision 142).
            if subject?.isEmpty == true {
                subject = Self.noDescription
                isUndescribed = true
            }
        }
        return CommitRowContent(
            shortID: shortID,
            shortIDStress: stress,
            badges: badges,
            subject: subject,
            body: text?.body,
            author: text?.author,
            date: text?.date,
            isSigned: text?.isSigned ?? false,
            lanes: fileScope != nil
                ? fileLanes(atRow: row)
                : hasWorkingTreeRow
                ? workingTreeLine?.adding(to: fadedLines.marking(history.lanes.row(row), at: row), at: row)
                : fadedLines.marking(history.lanes.row(row), at: row),
            isPreviewed: previewedCommits.contains(position),
            isFaded: fadedCommits.contains(position),
            isLit: litCommit == .some(id),
            // As `jj log` draws ◆ (decision 159).
            isImmutable: showsChangeIDs && history.immutable.contains(position),
            conflict: conflictMark(for: id, isConflicted: text?.isConflicted ?? false),
            stackLine: stackLine(atRow: row + rowOffset),
            isUndescribed: isUndescribed
        )
    }

    /// What a jj change's row says while it has no description, in gray, as
    /// the branch row does (decision 141).
    static let noDescription = "No description"

    /// What the commit panel says of a commit with no message, which in a jj
    /// workspace is a change with no description.
    var noMessage: String {
        showsChangeIDs ? "This change has no description." : "This commit has no message."
    }

    /// Asks which of the branches on a commit should go. The commit is the one history
    /// shows them on, which is what someone was looking at when they asked.
    ///
    /// - Parameter names: The full names of all the branches on the commit.
    func askToDeleteBranches(_ names: [String]) {
        guard let commit = history?.refs.refs.first(where: { names.contains($0.name) })?.peeled else { return }
        branch.askToDelete(branches: names, on: commit)
    }

    /// Reads the text of the rows that don't have it yet, and returns the
    /// rows that got it.
    func loadText(for rows: Range<Int>) async -> IndexSet {
        guard let history else { return [] }
        let generation = graphGeneration
        let offset = rowOffset
        let listed = listedRows
        let rows = (rows.lowerBound - offset..<rows.upperBound - offset).clamped(to: 0..<listed.count)
        let wanted = rows.compactMap { row in
            let id = history.graph.id(at: listed[row])
            return texts[id] == nil ? (row: row, id: id) : nil
        }
        guard !wanted.isEmpty else { return [] }

        let commits: [CommitInfo?]
        do {
            commits = try await session.commits(wanted.map(\.id))
        } catch {
            return []
        }
        let messages = await Self.subjectsAndBodies(of: commits)

        if texts.count + wanted.count > Self.textLimit {
            // Keep only the rows around the ones being shown.
            let keep = Set(rows.map { history.graph.id(at: listed[$0]) })
            texts = texts.filter { keep.contains($0.key) }
        }
        for (index, commit) in wanted.enumerated() {
            texts[commit.id] = commits[index].map { info in
                RowText(subject: messages[index].subject, body: messages[index].body, author: info.author.name, date: Self.format(info.author.time, now: now), isSigned: info.isSigned, change: info.changeID, isConflicted: info.isConflictedChange)
            } ?? RowText(subject: "This commit is missing from the repository.", body: "", author: "", date: "", isMissing: true)
        }
        // The text belongs to the commits whatever history shows now, but these
        // rows are numbered as they were before another history arrived.
        guard generation == graphGeneration else { return [] }
        return IndexSet(wanted.map { $0.row + offset })
    }

    /// Reads the subject and the body line of each commit, away from the main
    /// thread, because going through the messages of a screen's commits takes
    /// a few milliseconds on a repository like Linux.
    @concurrent private static func subjectsAndBodies(of commits: [CommitInfo?]) async -> [(subject: String, body: String)] {
        commits.map { commit in commit.map { ($0.subject, $0.bodyLine) } ?? ("", "") }
    }

    /// - Parameter isJJ: Whether it's a jj workspace. A detached `HEAD` has no
    ///   badge there, since it's always detached, at the working copy's parent,
    ///   and the working copy's row has the workspace's badge. A remote's
    ///   branch that nothing tracks has a badge of its own there, as jj lists
    ///   it, and so does one a bookmark tracks besides its upstream, with a
    ///   filled cloud (decision 150).
    private static func badges(_ history: History, isJJ: Bool = false) -> [CommitGraph.Position: [CommitRowContent.Badge]] {
        let remoteBranches = Set(history.refs.refs.lazy.filter { $0.kind == .remoteBranch }.map(\.name))
        var tracked = Set(history.refs.refs.lazy.filter { $0.kind == .branch }.compactMap(\.upstream))
        if isJJ, let jj = history.jj { tracked.formUnion(jj.trackedRemoteBranches) }
        var badges = history.refsByCommit.mapValues {
            Self.badges(for: $0, currentBranch: history.refs.currentBranch, remoteBranches: remoteBranches, tracked: tracked, joinsUntrackedCopies: !isJJ)
        }
        if !isJJ, history.refs.currentBranch == nil, let head = history.head {
            badges[head, default: []].insert(CommitRowContent.Badge(title: "HEAD", kind: .detachedHead), at: 0)
        }
        return badges
    }

    /// Puts each jj workspace's badge where history shows its working copy:
    /// this one's on the row for uncommitted changes, and the others' on their
    /// working copies' rows, or their parents' when they fold into them.
    private func updateWorkspaceBadges(_ jj: JJState?) {
        workspaceBadges = [:]
        workingCopy = nil
        guard let jj else { return }
        let own = jj.workspace(at: worktree)
        for workspace in jj.workspaces where workspace != own {
            guard let commit = jj.shownCommit(of: workspace) else { continue }
            workspaceBadges[commit, default: []].append(CommitRowContent.Badge(title: workspace.name + "@", kind: .workspace))
        }
        if let own, isJJWorkspace {
            workingCopy = (CommitRowContent.Badge(title: own.name + "@", kind: .currentWorkspace), own.subject)
        }
    }

    /// Reads which of jj's bookmarks history marks, in a jj workspace.
    private func updateBookmarkMarks(_ jj: JJState?) {
        conflictedBookmarks = [:]
        deletedBookmarkCopies = []
        guard let jj, isJJWorkspace else { return }
        for bookmark in jj.bookmarks {
            if bookmark.isConflicted { conflictedBookmarks[bookmark.name] = Set(bookmark.targets) }
            if bookmark.isDeletedHere {
                for remote in bookmark.remotes where remote.isTracked {
                    deletedBookmarkCopies.insert("refs/remotes/\(remote.name)/\(bookmark.name)")
                }
            }
        }
    }

    /// A commit's badges, with jj's bookmarks marked where they're more than
    /// git's branches can say (decision 142). A conflicted bookmark has a red
    /// badge on each change it's on, as `foo??` in `jj log`. git's branch of
    /// its name is wherever jj last wrote it, so its badge becomes that one
    /// when it's on one of those changes, and elsewhere gives way to the
    /// remotes' branches it stood for. A remote's branch whose bookmark was
    /// deleted here is struck through.
    private func markedForJJ(_ badges: [CommitRowContent.Badge], on id: ObjectID) -> [CommitRowContent.Badge] {
        var marked: [CommitRowContent.Badge] = []
        var conflicted: Set<String> = []
        for var badge in badges {
            if badge.kind == .branch, let refName = badge.refName, let targets = conflictedBookmarks[Ref.shortName(refName)] {
                let name = Ref.shortName(refName)
                if targets.contains(id) {
                    badge.title = name + "??"
                    badge.jjBookmark = .conflicted
                    conflicted.insert(name)
                    marked.append(badge)
                } else if let first = badge.cloudRefs.first {
                    marked.append(CommitRowContent.Badge(
                        title: Ref.shortName(first),
                        kind: .remoteBranch,
                        refName: first,
                        otherRemoteBranches: Array(badge.cloudRefs.dropFirst()),
                        tracked: Set([badge.upstream].compactMap(\.self))
                    ).colored(by: remoteOrder))
                }
                continue
            }
            if badge.kind == .remoteBranch, badge.cloudRefs.contains(where: deletedBookmarkCopies.contains) {
                badge.jjBookmark = .deletedHere
            }
            marked.append(badge)
        }
        for name in conflictedBookmarks.keys.sorted() where !conflicted.contains(name) && conflictedBookmarks[name]?.contains(id) == true {
            marked.append(CommitRowContent.Badge(title: name + "??", kind: .branch, jjBookmark: .conflicted))
        }
        return marked
    }

    /// Whether history's rows show jj's change IDs in place of hashes, which
    /// they do in a jj workspace (decision 141). A worktree git made on its
    /// own in a repository jj shares isn't one, and jj doesn't run there, so
    /// it looks as it would without jj.
    private var showsChangeIDs: Bool {
        isJJWorkspace
    }

    /// The badges for the refs on one commit. A branch and its upstream share a
    /// badge when they have the same name, because they're the same thing here,
    /// and every other remote's branch of that name joins them, whether the
    /// upstream is on the commit or not. The remotes' branches of a name that no
    /// branch here has share a badge of their own (decision 135).
    ///
    /// A local branch's badge takes its color from the remote branch it
    /// tracks, wherever that is, so `remoteBranches` says which ones exist,
    /// and a remote's branch fills its cloud when one of the branches here
    /// tracks it, which `tracked` says (decision 134).
    ///
    /// - Parameter joinsUntrackedCopies: Whether a remote's branch that
    ///   nothing tracks joins the badge of the branch here of its name. In a
    ///   jj workspace it doesn't, and only the copies `tracked` has join, each
    ///   with a filled cloud, since jj tracks a bookmark's copy by its name
    ///   (decision 150).
    static func badges(
        for refs: [Ref],
        currentBranch: String?,
        remoteBranches: Set<String> = [],
        tracked: Set<String> = [],
        joinsUntrackedCopies: Bool = true
    ) -> [CommitRowContent.Badge] {
        var upstreams: Set<String> = []
        if refs.contains(where: { $0.upstream != nil }) {
            let names = Set(refs.map(\.name))
            upstreams = Set(refs.compactMap(\.upstreamOfSameName)).intersection(names)
        }
        // Other remotes' branches, by the name of the branch here whose badge they join.
        var others: [String: [String]] = [:]
        let sharing = Set(refs.lazy.filter { $0.kind == .branch }.map(\.shortName))
        if !sharing.isEmpty {
            for ref in refs where ref.kind == .remoteBranch && !upstreams.contains(ref.name) && (joinsUntrackedCopies || tracked.contains(ref.name)) {
                if let name = Ref.nameOnItsRemote(ref.name), sharing.contains(name) {
                    others[name, default: []].append(ref.name)
                }
            }
        }
        var onBadges = Set(others.values.joined()).union(upstreams)
        // The remotes' branches of one name that are left share the badge of
        // the first of them, in the order refs come in, which is by name, until
        // `colored(by:)` puts them in the order remotes take colors in.
        var copies: [String: [String]] = [:]
        for ref in refs where ref.kind == .remoteBranch && !onBadges.contains(ref.name) {
            if let name = Ref.nameOnItsRemote(ref.name) { copies[name, default: []].append(ref.name) }
        }
        var joined: [String: [String]] = [:]
        for list in copies.values where list.count > 1 {
            joined[list[0]] = Array(list.dropFirst())
            onBadges.formUnion(list.dropFirst())
        }
        return refs.compactMap { ref -> CommitRowContent.Badge? in
            guard !onBadges.contains(ref.name) else { return nil }
            let kind: CommitRowContent.Badge.Kind = switch ref.kind {
            case .branch: ref.name == currentBranch ? .currentBranch : .branch
            case .remoteBranch: .remoteBranch
            case .tag, .other: .tag
            }
            let upstream = ref.upstreamOfSameName.flatMap { upstreams.contains($0) ? $0 : nil }
            let otherRemoteBranches: [String] = switch ref.kind {
            case .remoteBranch: joined[ref.name] ?? []
            case .branch: others[ref.shortName] ?? []
            case .tag, .other: []
            }
            let trackedCopies: Set<String> = switch ref.kind {
            case .remoteBranch: tracked.intersection([ref.name] + otherRemoteBranches)
            case .branch where !joinsUntrackedCopies: tracked.intersection(otherRemoteBranches)
            case .branch, .tag, .other: []
            }
            return CommitRowContent.Badge(
                title: ref.shortName,
                kind: kind,
                refName: ref.name,
                upstream: upstream,
                otherRemoteBranches: otherRemoteBranches,
                tracks: ref.kind == .branch ? ref.upstream.flatMap { remoteBranches.contains($0) ? $0 : nil } : nil,
                tracked: trackedCopies
            )
        }
    }

    /// Shows the day and time for dates this year, and the day and year for
    /// older ones.
    static func format(_ time: Int64, now: Date) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(time))
        if Calendar.current.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

// MARK: A file's history

extension RepositoryModel {
    /// The file selected in the panels, when it has a history to show: one of a
    /// commit's files, or an uncommitted one that git tracks, but not a
    /// submodule or a file the commit deleted.
    var fileWithHistory: String? {
        guard let file = selectedFile.file, !file.isSubmodule else { return nil }
        switch file.status {
        case .deleted, .untracked: return nil
        default: return file.path
        }
    }

    /// Shows a file's history in place of all of history, and in the panels,
    /// what each version changed in it, or who last changed each of its lines.
    /// The version that was selected stays selected, if it's one of the file's,
    /// and otherwise the newest is.
    ///
    /// - Parameter path: The file's path from the top of the worktree.
    func showHistory(ofFile path: String, showing: FileScope.Showing) {
        if let scope = fileScope, scope.path == path {
            guard scope.showing != showing else { return }
            scope.showing = showing
            showSelectedVersion()
            return
        }
        fileScope?.close()
        let wasChanges = selectedChanges.isSelected
        let selected = selectedCommit.id
        let scope = FileScope(path: path, showing: showing, session: session, worktree: worktree)
        if isJJWorkspace {
            scope.blame.isJJ = true
            scope.blame.shortID = { [weak self] id in self?.shortName(of: id) ?? String(id.hex.prefix(8)) }
        }
        fileScope = scope
        fileRows = []
        fileRowVersions = []
        litCommit = nil
        selectedRows = []
        historyVersion += 1
        scope.load { [weak self, weak scope] in
            guard let self, let scope, scope === fileScope else { return }
            updateFileRows()
            historyVersion += 1
            if wasChanges, showsWorkingTreeRow {
                selectRow(0)
            } else if let selected, let index = fileRowVersions.firstIndex(where: { $0.commit == selected }) {
                selectRow(index + rowOffset)
            } else {
                selectRow(rowCount > 0 ? 0 : nil)
            }
        }
    }

    /// Shows the history of the file selected in the panels.
    func showHistoryOfSelectedFile() {
        guard let path = fileWithHistory else { return }
        showHistory(ofFile: path, showing: .diff)
    }

    /// Shows who last changed each line of the file selected in the panels, in
    /// the file's history, or goes back to its diff when that's showing.
    func toggleBlame() {
        if let scope = fileScope, scope.showing == .blame {
            showHistory(ofFile: scope.path, showing: .diff)
        } else if let path = fileWithHistory ?? fileScope?.path {
            showHistory(ofFile: path, showing: .blame)
        }
    }

    /// Goes back to all of history, with the commit that was selected still
    /// selected, wherever it is in it.
    func leaveFileScope() {
        guard let scope = fileScope else { return }
        scope.close()
        fileScope = nil
        fileRows = []
        fileRowVersions = []
        litCommit = nil
        selectedCommit.preferredPath = nil
        selectedChanges.preferredPath = nil
        if selectedChanges.isSelected {
            selectedRows = hasWorkingTreeRow ? [0] : []
        } else if let history {
            selectedRows = []
            findSelectedRows(in: history)
        }
        historyVersion += 1
    }

    /// Leaves the file's history for one of its commits, with all its files.
    func showCommit(_ id: ObjectID) {
        leaveFileScope()
        select(commit: id)
    }

    /// Reads the file's history again, as after a commit, keeping the version
    /// that was selected.
    private func reloadFileScope() {
        guard let scope = fileScope else { return }
        let selected = selectedRows.count == 1 ? selectedCommit.id : nil
        let wasChanges = selectedChanges.isSelected
        scope.load { [weak self, weak scope] in
            guard let self, let scope, scope === fileScope else { return }
            let before = fileRowVersions
            updateFileRows()
            guard fileRowVersions != before || wasChanges != showsWorkingTreeRow else { return }
            historyVersion += 1
            if wasChanges {
                selectedRows = showsWorkingTreeRow ? [0] : []
                if !showsWorkingTreeRow { selectRow(rowCount > 0 ? 0 : nil) }
            } else if let selected, let index = fileRowVersions.firstIndex(where: { $0.commit == selected }) {
                selectedRows = [index + rowOffset]
            } else {
                selectedRows = []
                selectRow(rowCount > 0 ? 0 : nil)
            }
        }
    }

    /// Finds the places in history's graph of the file's versions, which change
    /// whenever history loads again.
    private func updateFileRows() {
        guard let scope = fileScope, let history, let versions = scope.versions else {
            fileRows = []
            fileRowVersions = []
            return
        }
        var rows: [CommitGraph.Position] = []
        var listed: [FileVersion] = []
        rows.reserveCapacity(versions.count)
        for version in versions {
            guard let position = history.graph.position(of: version.commit) else { continue }
            rows.append(position)
            listed.append(version)
        }
        fileRows = rows
        fileRowVersions = listed
    }

    /// The row for uncommitted changes came or went in the file's history,
    /// because the file's own changes did, which moves the rows below it.
    private func fileChangesCameOrWent() {
        guard hasWorkingTreeRow else { return }
        if selectedChanges.isSelected, !showsWorkingTreeRow {
            selectRow(rowCount > 0 ? 0 : nil)
        } else if !selectedRows.isEmpty, !selectedChanges.isSelected {
            selectedRows = IndexSet(selectedRows.map { $0 + (showsWorkingTreeRow ? 1 : -1) })
        }
        historyVersion += 1
    }

    /// The version of the file at a row of its history, or nil for the row for
    /// uncommitted changes, or outside a file's history.
    func fileVersion(atRow row: Int) -> FileVersion? {
        guard fileScope != nil else { return nil }
        let index = row - rowOffset
        return fileRowVersions.indices.contains(index) ? fileRowVersions[index] : nil
    }

    /// The graph of a file's history: one line down through its versions, from
    /// the row for uncommitted changes when it has one.
    private func fileLanes(atRow row: Int) -> LaneLayout.Row {
        var lines: [LaneLayout.Line] = []
        if row > 0 || showsWorkingTreeRow { lines.append(LaneLayout.Line(top: .column(0), bottom: .commit)) }
        if row < fileRows.count - 1 { lines.append(LaneLayout.Line(top: .commit, bottom: .column(0))) }
        return LaneLayout.Row(column: 0, lines: lines)
    }

    /// The row for uncommitted changes in a file's history, which leads down to
    /// its newest version.
    private var fileWorkingTreeLanes: LaneLayout.Row {
        LaneLayout.Row(column: 0, lines: fileRows.isEmpty ? [] : [LaneLayout.Line(top: .commit, bottom: .column(0))])
    }

    /// Shows the selected version of the file in its blame, while that's
    /// showing: the file in the worktree for the row for uncommitted changes,
    /// and nothing while several rows or none are selected.
    private func showSelectedVersion() {
        guard let scope = fileScope else { return }
        let topRow = nextBlameTopRow
        nextBlameTopRow = nil
        guard scope.showing == .blame else {
            scope.blame.show(nil)
            return
        }
        var version: FileBlame.Version?
        if showsWorkingTreeRow, selectedRows == [0] {
            version = FileBlame.Version(commit: nil, file: DiffFile(status: .modified, path: scope.path, oldMode: 0, newMode: 0))
        } else if let row = selectedRow, let found = fileVersion(atRow: row) {
            version = FileBlame.Version(commit: found.commit, file: found.file)
        }
        scope.blame.show(version, topRow: topRow)
    }

    /// Lights the row of a commit in a file's history, because the pointer is
    /// over a block of its lines in the blame, or none.
    ///
    /// - Parameter commit: The commit, `.some(nil)` for the uncommitted lines,
    ///   or nil for none.
    func light(commit: ObjectID??) {
        guard commit != litCommit else { return }
        litCommit = commit
        historyVersion += 1
    }

    /// Lights the blocks of a row's commit in the blame, because the pointer is
    /// over the row in history, or none.
    func pointAt(row: Int?) {
        guard let scope = fileScope, scope.showing == .blame else { return }
        var lit: ObjectID??
        if let row {
            if showsWorkingTreeRow, row == 0 {
                lit = .some(nil)
            } else if let id = commit(atRow: row) {
                lit = .some(id)
            }
        }
        if scope.blame.litCommit != lit { scope.blame.litCommit = lit }
    }

    /// Blames the version of the file before the one whose lines a block is,
    /// which is the next row down, keeping the block's lines about where they
    /// were in the view.
    ///
    /// - Parameter topRow: The row at the top of the blame's view now.
    func blameBefore(_ block: BlameBlock, topRow: Int) {
        guard let row = rowBefore(block) else { return }
        let source = fileScope?.blame.sourceLine(ofRow: block.rows.lowerBound) ?? block.rows.lowerBound + 1
        nextBlameTopRow = max(0, source - 1 - (block.rows.lowerBound - topRow))
        selectRow(row)
    }

    /// The row of the version before the one that a block's lines come from,
    /// or nil when that commit added the file, or isn't in its history.
    func rowBefore(_ block: BlameBlock) -> Int? {
        guard let commit = block.commit, let index = fileRowVersions.firstIndex(where: { $0.commit == commit }),
              index + 1 < fileRowVersions.count else { return nil }
        return index + 1 + rowOffset
    }
}
