import CommitGraph
import Foundation
import GitCore
import GitRunner

/// Everything Roga knows about one repository, and the git processes it
/// keeps running for it. All of the repository's worktrees share it.
///
/// For now a session lists worktrees and refs, reads history, the text of
/// commits, the files they changed and their patches, reads what's uncommitted
/// in a worktree, checks out and deletes branches, goes to commits, deletes linked worktrees
/// and mends them when their folders move, fetches, pulls and pushes, keeps the
/// commit-graph files up to date, and watches the repository for changes on disk.
public actor RepositorySession {
    public nonisolated let location: RepositoryLocation
    public nonisolated let git: Git
    /// Where discarded files go that git has no copy of.
    public nonisolated let trash: FileTrash
    private nonisolated let catFile: CatFileSession
    private nonisolated let watcher: RepositoryWatcher
    /// How the session reaches jj, or nil when jj doesn't share the
    /// repository (decision 141).
    nonisolated let jjAccess: JJAccess?
    /// The latest `git status` in each worktree that more than one look can
    /// share, by the worktree's folder.
    private var statusRuns: [String: StatusRun] = [:]
    private var commitGraphUpdate: Task<CommitGraphUpdate, any Error>?
    /// The running fetch. There's only ever one, because every worktree shares
    /// the repository's remote branches, and nothing in `withoutAFetch(_:)`
    /// runs alongside it.
    private var runningFetch: Task<(any Error)?, Never>?
    /// Whether Roga started the running fetch by itself, so nobody needs it.
    private var runningFetchIsQuiet = false
    /// How many of the things that can't run alongside a fetch are running,
    /// in `withoutAFetch(_:)`.
    private var runningWithoutAFetch = 0
    /// Fetches someone asked for, waiting for those to end.
    private var fetchesWaiting: [CheckedContinuation<Void, Never>] = []
    /// When the last quiet fetch started.
    private var lastQuietFetch: ContinuousClock.Instant?
    /// What became of the last fetch.
    private var fetchRecord: FetchRecord?

    public init(location: RepositoryLocation, git: Git, trash: FileTrash = .system) throws {
        self.location = location
        self.git = git
        self.trash = trash
        // The session belongs to the repository rather than to the worktree
        // it was found from, so it runs git in the git directory that every
        // worktree shares.
        catFile = try CatFileSession(git: git, directory: location.commonDirectory)
        watcher = RepositoryWatcher(git: git)
        jjAccess = location.isJJ ? JJAccess(searchPath: git.installation.searchPath, programs: Programs(sharingWith: git)) : nil
    }

    /// Whether jj found a jj Roga can run, for a repository jj shares, or nil
    /// for one it doesn't.
    public nonisolated func jjLookup() async -> JJ.Lookup? {
        await jjAccess?.lookup()
    }

    /// What jj knows that git doesn't, read from the workspace at `worktree`,
    /// or nil when jj doesn't share the repository or Roga has no jj to run.
    @concurrent
    public nonisolated func jjState(in worktree: String) async throws -> JJState? {
        try await jjAccess?.reader(in: worktree)?.state()
    }

    /// jj's newest operations, by ID, as its folder lists them now, or nil
    /// when jj doesn't share the repository. History has them as of when it
    /// was read, so jj ran since when they differ.
    public nonisolated func jjOperationHeads() -> [String]? {
        location.jjRepository.map { JJState.operationHeads(inRepository: $0) }
    }

    /// jj's newest `limit` operations, newest first, or nil when jj doesn't
    /// share the repository or Roga has no jj to run.
    @concurrent
    public nonisolated func jjOperations(in worktree: String, limit: Int = 200) async throws -> [JJOperation]? {
        try await jjAccess?.reader(in: worktree)?.operations(limit: limit)
    }

    /// Finds the repository that `path` is in and starts a session for it.
    public static func open(containing path: String, git: Git, trash: FileTrash = .system) async throws -> RepositorySession {
        try await start(location: try await RepositoryLocation.find(containing: path, git: git), git: git, trash: trash)
    }

    /// Starts a session away from the caller's actor, because that starts git.
    @concurrent
    public static func start(location: RepositoryLocation, git: Git, trash: FileTrash = .system) async throws -> RepositorySession {
        try RepositorySession(location: location, git: git, trash: trash)
    }

    /// Loads history in `sort` order. The stream yields the history once its
    /// first `firstRows` rows are laid out, and again with every row. Ending
    /// the iteration early, or cancelling its task, stops loading.
    ///
    /// - Parameter worktree: The folder of the worktree whose `HEAD` history
    ///   starts from, or nil for the one the session was opened from.
    public nonisolated func history(
        in worktree: String? = nil,
        sort: HistoryOrder.Sort,
        firstRows: Int = 100
    ) -> AsyncThrowingStream<History, any Error> {
        HistoryLoader(git: git, location: location, directory: worktree ?? location.directory, catFile: catFile, jj: jjAccess, firstRows: firstRows)
            .load(sort: sort)
    }

    /// Lists every ref, the commit the worktree's `HEAD` points to, and the
    /// commits that worktrees on no branch are on, which is what history starts
    /// from.
    ///
    /// - Parameter worktree: The worktree's folder, or nil for the one the
    ///   session was opened from.
    @concurrent
    public nonisolated func refs(in worktree: String? = nil) async throws -> RefList {
        try await RefsLoader.load(git: git, in: worktree ?? location.directory, listsWorktrees: true)
    }

    /// Lists every branch, remote, tag and stash, with what the refs card says
    /// about each, including the subject of the commit each tag points to.
    ///
    /// - Parameter worktree: The folder of the worktree whose current branch
    ///   to read.
    @concurrent
    public nonisolated func refDetails(in worktree: String) async throws -> RefDetails {
        async let bookmarks = Self.jjBookmarks(jjAccess, in: worktree)
        var details = try await RefDetailsLoader.load(git: git, in: worktree, commonDirectory: location.commonDirectory, worktrees: try await worktrees())
        if let bookmarks = await bookmarks { details.followJJ(bookmarks) }
        // Reading them in pieces leaves room for the commit list to read the
        // text of its rows in between, in a repository with very many tags.
        let tagged = details.tags.indices.filter { details.tags[$0].commit != nil }
        for start in stride(from: 0, to: tagged.count, by: 1000) {
            let indices = tagged[start..<min(start + 1000, tagged.count)]
            let commits = try await commits(indices.compactMap { details.tags[$0].commit })
            for (index, commit) in zip(indices, commits) {
                details.tags[index].subject = commit?.subject
            }
        }
        return details
    }

    /// jj's bookmarks, for a jj workspace's refs card, or nil for any other
    /// worktree. It's nil too when jj can't be read, which leaves git's
    /// upstreams in the panel rather than no panel.
    @concurrent
    private static func jjBookmarks(_ jj: JJAccess?, in worktree: String) async -> [JJBookmark]? {
        guard RepositoryLocation.isJJWorkspace(worktree), let reader = await jj?.reader(in: worktree) else { return nil }
        return try? await reader.bookmarks()
    }

    /// Lists the main worktree first, then the linked ones in the order of
    /// their names.
    @concurrent
    public nonisolated func worktrees() async throws -> [Worktree] {
        let command = GitCommand(WorktreeListParser.arguments, in: location.commonDirectory)
        let worktrees: [Worktree]
        do {
            worktrees = try WorktreeListParser.parse(try await git.run(command).output)
        } catch let error as ParseError {
            throw RepositoryError.unexpectedOutput(command, error.description)
        }
        guard let jjAccess else { return worktrees }
        return await Self.namingJJWorkspaces(worktrees, jj: jjAccess)
    }

    /// Gives each of the worktrees that's a jj workspace jj's name for it. A
    /// workspace jj has just made has its `HEAD` on jj's own `refs/jj/root`
    /// until jj next runs there, which isn't a branch anyone checked out. When
    /// jj can't say, the worktrees are as git listed them.
    @concurrent
    private static func namingJJWorkspaces(_ worktrees: [Worktree], jj: JJAccess) async -> [Worktree] {
        var worktrees = worktrees
        for index in worktrees.indices where worktrees[index].branch?.hasPrefix("refs/jj/") == true {
            worktrees[index].branch = nil
        }
        guard let folder = worktrees.first(where: { !$0.isBare && RepositoryLocation.isJJWorkspace($0.path) })?.path,
              let reader = await jj.reader(in: folder),
              let workspaces = try? await reader.workspaces()
        else { return worktrees }
        let state = JJState(workspaces: workspaces)
        for index in worktrees.indices {
            worktrees[index].jjWorkspace = state.workspace(at: worktrees[index].path)?.name
        }
        return worktrees
    }

    /// Mends the links between the repository and a linked worktree that moved to
    /// `folder`, or without a folder, every linked worktree that's still where git
    /// last saw it, after the main worktree moved (`WorktreeRepair`).
    ///
    /// - Throws: `GitError` when git can't, as when the folder isn't a linked
    ///   worktree. A folder that's another of the repository's worktrees mends
    ///   nothing and doesn't throw.
    @concurrent
    public nonisolated func repairWorktrees(movedTo folder: String? = nil) async throws {
        _ = try await Self.run(WorktreeRepair.arguments(movedTo: folder), in: location.commonDirectory, git: git)
    }

    /// Takes the lock that `git worktree lock` put on a linked worktree off it,
    /// which also forgets the lock's reason. Nothing in the worktree changes.
    ///
    /// - Throws: `GitError` when git refuses, as when it isn't locked any more.
    @concurrent
    public nonisolated func unlock(worktree path: String) async throws {
        _ = try await Self.run(WorktreeRepair.unlockArguments(path), in: location.commonDirectory, git: git)
    }

    /// Who owns the repository, from its remotes' URLs, with `origin`'s owner
    /// first.
    public nonisolated func owners() async throws -> [String] {
        RemoteAddress.owners(try await remoteURLs())
    }

    /// Each remote's URL, by the remote's name.
    public nonisolated func remoteURLs() async throws -> [String: String] {
        try await RefDetailsLoader.remoteURLs(git: git, in: location.commonDirectory)
    }

    /// Reads commits with the session's `git cat-file`. The result has an
    /// entry for each ID, which is nil when the repository has no such
    /// commit.
    public func commits(_ ids: [ObjectID]) async throws -> [CommitInfo?] {
        let objects = try await catFile.objects(ids.map(\.hex))
        return zip(ids, objects).map { id, object in
            guard let object, object.type == .commit else { return nil }
            return try? CommitParser.parse(object.contents, id: id)
        }
    }

    /// Works out the replay of a branch's history (decision 62). The commits'
    /// text comes from the session's `git cat-file`, and everything else from
    /// `graph`, away from the session's actor so that the commit list can keep
    /// reading text in the meantime.
    ///
    /// - Parameters:
    ///   - tip: The commit the branch points to.
    ///   - mainLineName: The name of the branch being replayed.
    ///   - length: The longest it should play for, in seconds.
    @concurrent
    public nonisolated func replay(
        of tip: CommitGraph.Position,
        in graph: CommitGraph,
        range: HistoryReplay.CommitRange,
        mainLineName: String,
        length: Double
    ) async throws -> HistoryReplay {
        let positions = try HistoryReplay.commits(in: graph, from: tip, range: range)
        return try HistoryReplay(
            graph: graph,
            tip: tip,
            positions: positions,
            messages: try await replayMessages(for: positions, in: graph),
            mainLineName: mainLineName,
            length: length
        )
    }

    /// Reads what a replay needs of each commit's text. A commit the
    /// repository can't produce replays without a subject, rather than
    /// stopping the whole replay.
    public nonisolated func replayMessages(
        for positions: [CommitGraph.Position],
        in graph: CommitGraph
    ) async throws -> [HistoryReplay.Message] {
        var messages: [HistoryReplay.Message] = []
        messages.reserveCapacity(positions.count)
        // Reading them in pieces leaves room for the commit list to read the
        // text of its rows in between.
        for start in stride(from: 0, to: positions.count, by: 1000) {
            try Task.checkCancellation()
            let piece = positions[start..<min(start + 1000, positions.count)]
            let commits = try await commits(piece.map(graph.id(at:)))
            for commit in commits {
                guard let commit else {
                    messages.append(HistoryReplay.Message(subject: ""))
                    continue
                }
                // Only a merge's body says anything to the replay.
                let body = commit.parents.count > 1 ? commit.body.prefix { !$0.isNewline } : ""
                messages.append(HistoryReplay.Message(subject: commit.subject, body: String(body)))
            }
        }
        return messages
    }

    /// Counts the lines each of a replay's commits added and removed, for the
    /// replay to add up as it plays (decision 62). git works out a diff for
    /// each commit, which takes about 2 seconds for 2,000 of Git's own commits
    /// and 47 for all 82,000 of them, so a replay starts playing without them.
    /// A merge is missing from the result, since the commits on its branch
    /// already count the lines it brought in.
    public nonisolated func lineCounts(of commits: [ObjectID]) async throws -> [ObjectID: DiffFile.LineCounts] {
        try await DiffLoader.lineCounts(of: commits, git: git, directory: location.commonDirectory)
    }

    /// Lists the files a commit changed, with the lines added and removed in
    /// each. A merge is compared with its first parent.
    public nonisolated func changedFiles(in commit: ObjectID) async throws -> [DiffFile] {
        try await DiffLoader.changedFiles(in: commit, git: git, directory: location.commonDirectory)
    }

    /// Lists the files that differ from one commit to another, with the lines
    /// added and removed in each.
    ///
    /// - Parameter from: The commit to compare from, or nil for nothing at all,
    ///   which lists every file in `to` as added.
    public nonisolated func changedFiles(from: ObjectID?, to: ObjectID) async throws -> [DiffFile] {
        try await DiffLoader.changedFiles(from: from, to: to, format: location.format, git: git, directory: location.commonDirectory)
    }

    /// Reads what a stash holds, from its commit.
    ///
    /// - Throws: `RepositoryError.notAStash` for a commit that isn't one.
    public func stashContents(_ stash: ObjectID) async throws -> StashContents {
        guard let commit = try await commits([stash]).first ?? nil else { throw RepositoryError.notAStash(stash) }
        return try await StashContents.load(
            stash: stash, parents: commit.parents, format: location.format, git: git, directory: location.commonDirectory
        )
    }

    /// Reads a branch's commits since it left the branches it's compared with, by
    /// their full names, and where it left them.
    ///
    /// - Parameter limit: The most commits to list.
    /// - Throws: `RepositoryError.noSuchRef` when the branch isn't there any more.
    @concurrent
    public nonisolated func review(branch: String, against others: [String], limit: Int = 10_000) async throws -> BranchReview {
        try await BranchReview.load(branch: branch, against: others, limit: limit, git: git, directory: location.commonDirectory)
    }

    /// Reads what a commit changed in one of its files, which is the slower
    /// half of showing a commit, so it waits until someone looks at the file.
    ///
    /// - Parameter wholeFile: Whether the patch has every line of the file
    ///   rather than only its hunks (decision 74).
    /// - Throws: `RepositoryError.patchTooLarge` for a patch too long to show.
    public nonisolated func patch(of file: DiffFile, in commit: ObjectID, wholeFile: Bool = false) async throws -> FilePatch {
        try await DiffLoader.patch(of: file, in: commit, wholeFile: wholeFile, git: git, directory: location.commonDirectory)
    }

    /// Lists a worktree's uncommitted files, without their line counts, which
    /// is enough for saying how many there are.
    ///
    /// - Parameters:
    ///   - worktree: The worktree's folder.
    ///   - isUpkeep: Whether nobody is waiting for the answer, which runs git
    ///     at low priority.
    /// - Throws: `RepositoryError.tooManyChanges` for a list too long to read.
    public nonisolated func status(in worktree: String, isUpkeep: Bool = false) async throws -> WorktreeChanges {
        try await ChangesLoader.status(in: worktree, git: git, isUpkeep: isUpkeep)
    }

    /// A `git status` that more than one look can share.
    private struct StatusRun {
        /// The number of the latest change the watcher had seen when it started.
        var asNewAs: Int
        var task: Task<WorktreeChanges, any Error>
    }

    /// Lists a worktree's uncommitted files as they were after a change on disk,
    /// sharing a `git status` that started after the watcher saw that change.
    /// When the sidebar and a window both look at a worktree because of the
    /// same change, git runs once.
    ///
    /// Cancelling the caller doesn't stop git, because someone else may be
    /// waiting for it.
    ///
    /// - Parameters:
    ///   - worktree: The worktree's folder.
    ///   - isUpkeep: Whether nobody is waiting for the answer, which runs git
    ///     at low priority if it has to run.
    ///   - change: The `RepositoryChanges.number` of the change.
    /// - Throws: `RepositoryError.tooManyChanges` for a list too long to read.
    public func status(in worktree: String, isUpkeep: Bool = false, asNewAs change: Int) async throws -> WorktreeChanges {
        if let run = statusRuns[worktree], run.asNewAs >= change {
            return try await run.task.value
        }
        let task = Task.detached { [git] in
            try await ChangesLoader.status(in: worktree, git: git, isUpkeep: isUpkeep)
        }
        statusRuns[worktree] = StatusRun(asNewAs: watcher.latestChange, task: task)
        do {
            return try await task.value
        } catch {
            if statusRuns[worktree]?.task == task { statusRuns[worktree] = nil }
            throw error
        }
    }

    /// Lists a worktree's uncommitted files, with the lines added and removed
    /// in each that's in the index. It takes longer than `status`, so it waits
    /// until someone looks at the files.
    ///
    /// - Parameter worktree: The worktree's folder.
    public nonisolated func changes(in worktree: String) async throws -> WorktreeChanges {
        try await ChangesLoader.changes(in: worktree, format: location.format, git: git)
    }

    /// Reads the patch of a file from a commit or a worktree.
    ///
    /// - Parameter wholeFile: Whether the patch has every line of the file
    ///   rather than only its hunks (decision 74).
    /// - Throws: `RepositoryError.patchTooLarge` for a patch too long to show.
    public nonisolated func patch(of file: DiffFile, from source: PatchSource, wholeFile: Bool = false) async throws -> FilePatch {
        switch source {
        case .commit(let commit):
            try await patch(of: file, in: commit, wholeFile: wholeFile)
        case .commits(let from, let to, _):
            try await DiffLoader.patch(
                of: file, from: from, to: to, wholeFile: wholeFile, format: location.format, git: git, directory: location.commonDirectory
            )
        case .worktree(let path, let group, let head):
            try await ChangesLoader.patch(of: file, in: group, head: head, wholeFile: wholeFile, directory: path, format: location.format, git: git)
        case .submodule(let path):
            // git's own patch for it, which is what its row under Unstaged has,
            // though the panels show its commits instead.
            try await ChangesLoader.patch(of: file, in: .unstaged, head: nil, wholeFile: wholeFile, directory: path, format: location.format, git: git)
        }
    }

    /// Puts a worktree on a branch, or on the local branch for a remote branch.
    /// git refuses when the worktree's uncommitted changes would be overwritten,
    /// and they stay as they were.
    ///
    /// Cancelling this stops git, which may be partway through writing files, so
    /// it's best left to finish.
    ///
    /// - Parameters:
    ///   - name: The full name of the branch or remote branch.
    ///   - worktree: The worktree's folder.
    /// - Throws: `GitError` when git refuses, which says why.
    @concurrent
    public nonisolated func checkOut(ref name: String, in worktree: String) async throws -> BranchCheckout {
        try await BranchCheckout.run(ref: name, in: worktree, worktrees: try await worktrees(), git: git)
    }

    /// Finds out what going to a commit would come to, without changing anything.
    ///
    /// - Parameters:
    ///   - commit: The commit to go to.
    ///   - limit: The most commits to list of those it would lose.
    ///   - worktree: The worktree's folder.
    @concurrent
    public nonisolated func prepareToSwitch(to commit: ObjectID, limit: Int, in worktree: String) async throws -> CommitSwitch {
        try await CommitSwitch.prepare(to: commit, limit: limit, in: worktree, worktrees: try await worktrees(), git: git)
    }

    /// Finds out what moving the worktree's branch to a commit would come to, wherever
    /// the commit is, without changing anything.
    ///
    /// - Parameters:
    ///   - commit: The commit to move it to.
    ///   - limit: The most commits to list of those it would lose.
    ///   - worktree: The worktree's folder.
    @concurrent
    public nonisolated func prepareToReset(to commit: ObjectID, limit: Int, in worktree: String) async throws -> CommitSwitch {
        try await CommitSwitch.prepare(to: commit, limit: limit, in: worktree, worktrees: try await worktrees(), movingTheBranch: true, git: git)
    }

    /// Finds out what bringing another branch into a worktree's branch would come
    /// to, without changing anything.
    ///
    /// - Parameters:
    ///   - way: How it comes in.
    ///   - ref: The other branch's full name.
    ///   - limit: The most commits to list.
    ///   - worktree: The worktree's folder.
    @concurrent
    public nonisolated func prepareToIntegrate(_ way: BranchIntegration.Way, ref: String, limit: Int, in worktree: String) async throws -> BranchIntegration {
        try await BranchIntegration.prepare(way, ref: ref, limit: limit, in: worktree, git: git)
    }

    /// Says whether `HEAD` is still where it was when something was worked out.
    ///
    /// - Throws: `BranchIntegration.Outdated` when it isn't.
    @concurrent
    public nonisolated func checkHead(of integration: BranchIntegration, in worktree: String) async throws {
        try await integration.checkHead(in: worktree, git: git)
    }

    /// Merges, fast-forwards or rebases, once any fetch that's running has stopped.
    ///
    /// - Throws: `GitError` when git refuses or stops on a conflict, which says why.
    public func integrate(_ integration: BranchIntegration, in worktree: String) async throws {
        try await withoutAFetch {
            try await integration.run(in: worktree, git: git)
        }
    }

    /// Finds out what's worth knowing before applying a commit to a worktree's
    /// branch, without changing anything.
    ///
    /// - Throws: `CommitRevert.Missing` when the repository doesn't have the commit.
    @concurrent
    public nonisolated func prepareToCherryPick(_ commit: ObjectID, in worktree: String) async throws -> CommitCherryPick {
        guard let info = try await commits([commit]).first ?? nil else { throw CommitRevert.Missing(commit: commit) }
        return try await CommitCherryPick.prepare(info, in: worktree, git: git)
    }

    /// Applies a commit to a worktree's branch, and returns the new commit.
    ///
    /// - Throws: `GitError` when git refuses or stops on a conflict, or
    ///   `CommitCherryPick.AlreadyThere`.
    @concurrent
    public nonisolated func cherryPick(_ cherryPick: CommitCherryPick, in worktree: String) async throws -> ObjectID {
        try await cherryPick.run(in: worktree, git: git)
    }

    /// Makes a lightweight tag on a commit.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    @concurrent
    public nonisolated func create(_ tag: NewTag, in worktree: String) async throws {
        _ = try await Self.run(tag.arguments, in: worktree, git: git)
    }

    /// Makes a branch push to and pull from one of the remotes. This only changes
    /// git's settings for the branch, so it doesn't reach the network.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    @concurrent
    public nonisolated func setUpstream(_ choice: UpstreamChoice, in worktree: String) async throws {
        for arguments in choice.commands {
            _ = try await Self.run(arguments, in: worktree, git: git)
        }
    }

    /// Adds a remote, without fetching from it.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    @concurrent
    public nonisolated func add(_ remote: NewRemote, in worktree: String) async throws {
        for arguments in remote.commands {
            _ = try await Self.run(arguments, in: worktree, git: git)
        }
    }

    /// What removing a remote runs, by its arguments after `git`.
    public nonisolated static func removeRemoteArguments(_ name: String) -> [String] {
        ["remote", "remove", name]
    }

    /// Removes a remote, its remote branches, and the settings of the branches
    /// that used it. git does all of that, and the remote itself doesn't change.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    public func removeRemote(_ name: String, in worktree: String) async throws {
        try await withoutAFetch {
            _ = try await Self.run(Self.removeRemoteArguments(name), in: worktree, git: git)
        }
    }

    /// A remote's name and the URLs it fetches from and pushes to, as git has
    /// them set up, for changing them. It fetches from its first URL, and
    /// pushes to its first push URL, if it has one.
    ///
    /// - Throws: `GitError` when the remote has no URL, as for one that isn't
    ///   configured any more.
    @concurrent
    public nonisolated func setup(ofRemote name: String, in worktree: String) async throws -> RemoteSetup {
        let urls = try await git.text(GitCommand(["config", "--get-all", "remote.\(name).url"], in: worktree))
        var pushURLs = GitCommand(["config", "--get-all", "remote.\(name).pushurl"], in: worktree)
        // git exits with status 1 when there's no push URL.
        pushURLs.successStatuses = [0, 1]
        let pushURL = try await git.text(pushURLs).split(separator: "\n").first.map(String.init)
        return RemoteSetup(name: name, url: urls.split(separator: "\n").first.map(String.init) ?? urls, pushURL: pushURL)
    }

    /// What renames a remote in a repository jj shares, by its arguments after
    /// `jj`, for the dialog that shows it.
    public nonisolated static func jjRenameRemoteArguments(_ name: String, to newName: String) -> [String] {
        JJWriter.renameRemoteArguments(name, to: newName)
    }

    /// Changes a remote's name and URLs to what's been typed, without fetching.
    /// In a repository jj shares, jj renames it, so that the bookmarks that
    /// track its bookmarks still do. Either way, the remote-tracking branches
    /// and the settings of the branches that use it follow the new name.
    ///
    /// - Throws: `GitError` when git refuses, or `JJError` when jj does, which
    ///   says why. What ran before that stays done.
    public func edit(_ edit: RemoteEdit, in worktree: String) async throws {
        try await withoutAFetch {
            if let rename = edit.renameArguments {
                if let jj = await jjFetcher(from: worktree) {
                    try await jj.renameRemote(edit.remote.name, to: edit.name)
                } else {
                    _ = try await Self.run(rename, in: worktree, git: git)
                }
            }
            for arguments in edit.urlCommands {
                _ = try await Self.run(arguments, in: worktree, git: git)
            }
        }
    }

    /// The names of the repository's remotes, from A to Z.
    @concurrent
    public nonisolated func remoteNames(in worktree: String) async throws -> [String] {
        try await RefDetailsLoader.remoteURLs(git: git, in: worktree).keys.sorted()
    }

    /// What each of the repository's remotes is on, by the remote's name.
    @concurrent
    public nonisolated func remoteHosts(in worktree: String) async throws -> [String: RemoteHost] {
        try await RefDetailsLoader.remoteURLs(git: git, in: worktree).mapValues(RemoteHost.init(url:))
    }

    /// What fast-forwarding a branch that isn't checked out to its upstream runs,
    /// by its arguments after `git`. git refuses when that isn't a fast-forward, or
    /// when a worktree has the branch checked out.
    public nonisolated static func fastForwardArguments(branch: String, upstream: String) -> [String] {
        ["fetch", ".", "\(upstream):\(branch)"]
    }

    /// Fast-forwards a branch that isn't checked out to its upstream, by their full
    /// names, without a worktree having to go there.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    public func fastForward(branch: String, to upstream: String, in worktree: String) async throws {
        try await withoutAFetch {
            _ = try await Self.run(Self.fastForwardArguments(branch: branch, upstream: upstream), in: worktree, git: git)
        }
    }

    /// Says how every branch and remote branch stands against a commit, which a
    /// menu reads without running git, and which nobody is waiting for.
    ///
    /// - Parameters:
    ///   - head: The commit that `HEAD` is on.
    ///   - worktree: Any of the repository's worktrees.
    @concurrent
    public nonisolated func refRelations(to head: ObjectID, in worktree: String) async throws -> [String: RefRelation] {
        var command = GitCommand(
            "for-each-ref", "--format=" + RefRelationParser.format(comparingWith: head), Ref.branchPrefix, Ref.remoteBranchPrefix,
            in: worktree
        )
        command.environment["GIT_NO_LAZY_FETCH"] = "1"
        let output = try await git.run(command).output
        var relations: [String: RefRelation]
        do {
            relations = try RefRelationParser.parse(output)
        } catch {
            throw RepositoryError.unexpectedOutput(command, error.description)
        }
        // git gives `.` as the remote of a branch that tracks one here.
        let upstreams = relations.compactMapValues { relation in relation.upstream?.remote == "." ? nil : relation.upstream?.branchOnRemote }
        for branch in try await FormerNames.tracked(by: upstreams, git: git, in: worktree, priority: .utility) {
            relations[branch]?.upstream?.isFormerName = true
        }
        return relations
    }

    /// Goes to a commit. git refuses when the worktree's uncommitted changes are in
    /// the way, and nothing changes. Like a checkout, this is best left to finish.
    ///
    /// - Throws: `CommitSwitch.Outdated` when something else has moved `HEAD` since
    ///   this was worked out, or `GitError` when git refuses, which says why.
    @concurrent
    public nonisolated func run(_ commitSwitch: CommitSwitch, in worktree: String) async throws {
        try await commitSwitch.run(in: worktree, git: git)
    }

    /// Says where a worktree's branch stands against its upstream, or nil when
    /// it isn't on a branch, or its branch has no commits yet.
    public nonisolated func branchStatus(in worktree: String) async throws -> BranchStatus? {
        try await BranchStatusLoader.load(git: git, in: worktree)
    }

    /// Says how far a worktree's branch is from the main branch on the remote,
    /// and which files merging that would conflict in (decision 120), at
    /// utility priority, for when nobody waits for the answer.
    ///
    /// - Parameters:
    ///   - branch: The full name of the branch the worktree is on.
    ///   - previous: What this said last time, which comes back as it was
    ///     while neither the branch nor the main branch has moved.
    ///   - worktree: The worktree's folder.
    /// - Returns: How far it is, or nil when the repository has no main
    ///   branch, or `branch` is the main branch.
    public nonisolated func mainDistance(of branch: String, after previous: MainDistance?, in worktree: String) async throws -> MainDistance? {
        try await MainDistanceLoader.load(of: branch, git: git, in: worktree, after: previous)
    }

    /// Says how far each of several branches is from its upstream, or for one
    /// that has never had an upstream, how far it's ahead of the main branch,
    /// at utility priority, for when nobody waits for the answer.
    ///
    /// - Parameters:
    ///   - branches: Their full names.
    ///   - worktree: Any of the repository's worktrees.
    public nonisolated func upstreams(of branches: [String], in worktree: String) async throws -> BranchCounts {
        try await BranchStatusLoader.upstreams(of: branches, git: git, in: worktree)
    }

    /// Lists the commits that `tip` has and `base` doesn't, newest first.
    ///
    /// - Parameters:
    ///   - base: The full name of a ref, or `HEAD`.
    ///   - tip: The full name of a ref, or `HEAD`.
    ///   - limit: The most to list.
    ///   - worktree: The worktree whose `HEAD` to use.
    @concurrent
    public nonisolated func commits(from base: String, to tip: String, limit: Int, in worktree: String) async throws -> [ObjectID] {
        let command = GitCommand("rev-list", "--max-count=\(limit)", "\(base)..\(tip)", "--", in: worktree)
        return try await git.text(command).split(separator: "\n").compactMap { ObjectID(hex: String($0)) }
    }

    /// How long after one of its fetches Roga waits before it fetches by itself
    /// again (decision 20).
    public static let quietFetchInterval: Duration = .seconds(60)

    /// Whether `fetchQuietly(from:minimumInterval:timeLimit:)` would have
    /// anything to do: a fetch to run, or one that's running to wait for. A
    /// window asks first, so that it shows a fetch only when there is one.
    ///
    /// None is due while something that can't run alongside a fetch runs, such
    /// as a pull in another worktree, because nobody would be waiting for this
    /// one (issue 257).
    public func quietFetchIsDue(minimumInterval: Duration = quietFetchInterval) -> Bool {
        if runningFetch != nil { return true }
        if runningWithoutAFetch > 0 { return false }
        guard let lastQuietFetch else { return true }
        return ContinuousClock.now - lastQuietFetch >= minimumInterval
    }

    /// Fetches by itself, without asking anyone, as long as this repository
    /// hasn't done that within `minimumInterval`, and returns what became of the
    /// latest fetch (decision 20). A fetch that's running already is waited for.
    /// It doesn't throw, because nobody asked for it, so the record has what git
    /// said.
    ///
    /// - Parameter timeLimit: How long it can run before Roga stops it, because
    ///   a stalled connection would otherwise hold up every later fetch.
    public func fetchQuietly(
        from remote: String,
        minimumInterval: Duration = quietFetchInterval,
        timeLimit: Duration = .seconds(60)
    ) async -> FetchRecord {
        // Before anything else can start one, so that no other fetch starts
        // while it's found.
        let jj = await jjFetcher(from: (location.commonDirectory as NSString).deletingLastPathComponent)
        if let runningFetch {
            finish(runningFetch, failure: await runningFetch.value)
            return lastFetch()
        }
        guard quietFetchIsDue(minimumInterval: minimumInterval) else { return lastFetch() }
        lastQuietFetch = .now
        let git = git
        let command = RemoteCommands.quietFetch(from: remote, in: location.commonDirectory)
        await runFetch(isQuiet: true) { () async throws(any Error) in
            try await withThrowingTaskGroup { group in
                group.addTask {
                    if let jj {
                        try await jj.fetch(from: remote, environment: RemoteCommands.quietEnvironment, priority: .utility)
                    } else {
                        _ = try await git.run(command)
                    }
                }
                group.addTask {
                    try await Task.sleep(for: timeLimit)
                    throw RepositoryError.fetchTookTooLong
                }
                try await group.next()
                group.cancelAll()
            }
        }
        return lastFetch()
    }

    /// What a fetch someone asks for runs, by its arguments after `git`, which the
    /// Fetch button's tooltip shows.
    public nonisolated static func fetchArguments(from remote: String) -> [String] {
        ["fetch", remote]
    }

    /// What a fetch someone asks for runs in a repository jj shares, as
    /// someone would type it, which the Fetch button's tooltip shows
    /// (decision 148).
    public nonisolated static func jjFetchCommand(from remote: String) -> String {
        (["jj"] + JJWriter.fetchArguments(from: remote)[0]).map(ShellQuoting.quoted).joined(separator: " ")
    }

    /// Fetches because someone asked to, whenever Roga last did, once nothing
    /// that can't run alongside a fetch is running. A fetch Roga started by
    /// itself stops for it, and one that someone else asked for runs to its end
    /// first.
    ///
    /// - Throws: `GitError` when git can't fetch, or `JJError` when jj can't,
    ///   which says why.
    public func fetch(from remote: String, in worktree: String) async throws {
        let git = git
        // Before taking its turn, since finding jj can wait, and something else
        // could start in between.
        let jj = await jjFetcher(from: worktree)
        await takeTurnToFetch()
        let command = RemoteCommands.asked(Self.fetchArguments(from: remote), in: worktree)
        lastQuietFetch = .now
        if let error = await runFetch(isQuiet: false, { () async throws(any Error) in
            if let jj {
                try await jj.fetch(from: remote)
            } else {
                _ = try await git.run(command)
            }
        }) {
            throw error
        }
    }

    /// What fetches in a repository jj shares, so that jj's bookmarks move
    /// with their remotes' copies at once, or nil to fetch with git, outside
    /// one or without a jj Roga can run (decision 148).
    nonisolated func jjFetcher(from worktree: String) async -> JJWriter? {
        guard location.isJJ, let folder = try? await jjFolder(from: worktree) else { return nil }
        return try? await jjWriter(in: folder)
    }

    /// Runs something someone asked for that can't run alongside a fetch, such
    /// as a pull, a push or deleting a branch from a remote, once any fetch
    /// that's running has stopped. No fetch starts until it's done: one that
    /// someone asks for waits, and Roga doesn't start one by itself (issue 257).
    /// Several of these can run at once, as in different worktrees.
    ///
    /// A fetch that Roga started by itself is stopped, since nobody is waiting
    /// for it and it may be on a slow connection, and it can run again as soon
    /// as Roga next has a reason to fetch. One that someone asked for runs to its
    /// end.
    func withoutAFetch<Result: Sendable>(_ work: () async throws -> Result) async rethrows -> Result {
        await stopFetching()
        runningWithoutAFetch += 1
        defer {
            runningWithoutAFetch -= 1
            if runningWithoutAFetch == 0 {
                let waiting = fetchesWaiting
                fetchesWaiting = []
                for fetch in waiting { fetch.resume() }
            }
        }
        return try await work()
    }

    /// Returns once no fetch is running, stopping any that Roga started by
    /// itself and waiting for any that someone asked for. Another fetch can
    /// start while it waits, so it waits until there's none.
    private func stopFetching() async {
        while let fetch = runningFetch {
            if runningFetchIsQuiet {
                fetch.cancel()
                lastQuietFetch = nil
            }
            finish(fetch, failure: await fetch.value)
        }
    }

    /// Returns when a fetch that someone asked for can start: when no other
    /// fetch is running, and nothing in `withoutAFetch(_:)` is either. Both
    /// hold when it returns, and the fetch has to start before anything else
    /// on the session's actor can run.
    private func takeTurnToFetch() async {
        while true {
            await stopFetching()
            guard runningWithoutAFetch > 0 else { return }
            await withCheckedContinuation { fetchesWaiting.append($0) }
        }
    }

    /// Runs a fetch as the running one, records what became of it, and returns
    /// the error if it failed.
    @discardableResult
    private func runFetch(isQuiet: Bool, _ fetch: sending @escaping () async throws(any Error) -> Void) async -> (any Error)? {
        let task = Task(priority: .utility) { () -> (any Error)? in
            do {
                try await fetch()
                return nil
            } catch {
                return error
            }
        }
        runningFetch = task
        runningFetchIsQuiet = isQuiet
        let failure = await task.value
        finish(task, failure: failure)
        return failure
    }

    /// Records what became of a fetch that has ended, unless that's been done.
    /// Whatever was waiting for it can hear that it ended before the fetch's
    /// own caller does, and something else can start a fetch in between, so
    /// whichever hears first records it, and only while it's still the running
    /// fetch (issue 256).
    private func finish(_ fetch: Task<(any Error)?, Never>, failure: (any Error)?) {
        guard runningFetch == fetch else { return }
        runningFetch = nil
        runningFetchIsQuiet = false
        switch failure {
        case nil:
            fetchRecord = FetchRecord(lastFetched: Date())
        case is CancellationError:
            // The session is closing, or a quiet fetch made way for something
            // someone asked for. Neither says anything about the remote.
            break
        case let failure?:
            fetchRecord = FetchRecord(lastFetched: lastFetch().lastFetched, failure: (failure as? GitError)?.message ?? String(describing: failure))
        }
    }

    /// What became of the last fetch. Before Roga has fetched, the date of
    /// `FETCH_HEAD` says when someone else last did.
    public func lastFetch() -> FetchRecord {
        if let fetchRecord { return fetchRecord }
        let attributes = try? FileManager.default.attributesOfItem(atPath: location.commonDirectory + "/FETCH_HEAD")
        return FetchRecord(lastFetched: attributes?[.modificationDate] as? Date)
    }

    /// Pulls a worktree's branch, once any fetch that's running has stopped.
    /// Like a checkout, this is best left to finish.
    ///
    /// - Throws: `GitError` when git refuses or hits a conflict, which says why.
    public func pull(_ pull: Pull, in worktree: String) async throws {
        try await withoutAFetch {
            _ = try await Self.run(pull.arguments, in: worktree, git: git)
        }
    }

    /// Makes this the way the repository pulls from now on, in its own git config,
    /// because someone asked Roga to remember that (decision 29).
    ///
    /// - Throws: `GitError` when git can't write the config, which says why.
    @concurrent
    public nonisolated func remember(_ pull: Pull, in worktree: String) async throws {
        guard let arguments = pull.rememberArguments else { return }
        _ = try await Self.run(arguments, in: worktree, git: git)
    }

    /// Pushes a worktree's branch, once any fetch that's running has stopped.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    public func push(_ push: Push, in worktree: String) async throws {
        try await withoutAFetch {
            _ = try await Self.run(push.arguments, in: worktree, git: git)
        }
    }

    /// Works out the force push that overwrites the remote branch a branch pushes
    /// to, without changing anything.
    ///
    /// - Throws: `RepositoryError.notInReflog` when a branch that was renamed may
    ///   never have had the commits there. git finds that out by itself when the
    ///   names match, and rejects the push. It throws `RepositoryError.noSuchRef`
    ///   when there's no such remote branch any more.
    @concurrent
    public nonisolated func forcePush(of status: BranchStatus, in worktree: String) async throws -> Push {
        try await RemoteCommands.forcePush(of: status, in: worktree, git: git)
    }

    /// Pushes a bookmark through jj from a jj workspace, first moving it to
    /// `commit` when that's given, or making it there when it's new, once any
    /// fetch that's running has stopped (decisions 142 and 146).
    ///
    /// - Throws: `JJError` when jj refuses, as for a change with no
    ///   description, or `JJUnavailable` without a jj Roga can run.
    public func push(_ push: JJPush, in worktree: String) async throws {
        try await withoutAFetch {
            let writer = try await jjWriter(in: worktree)
            if let move = push.move {
                if push.createsBookmark {
                    try await writer.createBookmark(push.bookmark, at: move.commit)
                } else {
                    try await writer.setBookmark(push.bookmark, to: move.commit, allowingBackwards: move.isBackwards)
                }
            }
            try await writer.push(bookmark: push.bookmark, to: push.remote)
        }
    }

    /// Finds out what deleting a branch would come to, without changing anything.
    ///
    /// - Parameters:
    ///   - name: The full name of the branch or remote branch.
    ///   - limit: The most commits to list of those it would lose.
    ///   - worktree: The worktree's folder.
    @concurrent
    public nonisolated func prepareToDelete(ref name: String, limit: Int, in worktree: String) async throws -> BranchDeletion {
        try await BranchDeletion.prepare(ref: name, limit: limit, in: worktree, worktrees: try await worktrees(), git: git)
    }

    /// Finds out what deleting some of the branches on a commit would come to,
    /// without changing anything.
    ///
    /// - Parameters:
    ///   - names: The full names of the branches and remote branches on the commit.
    ///   - commit: The commit they were on when someone asked, or nil for branches
    ///     on different commits, which are taken wherever they are now.
    ///   - keepingMain: Whether the main branch stays when it's among them, as it
    ///     does when several branches are deleted together (decision 121).
    ///   - limit: The most commits to list of those deleting all of them would lose.
    ///   - worktree: The worktree's folder.
    @concurrent
    public nonisolated func prepareToDelete(
        branches names: [String],
        on commit: ObjectID?,
        keepingMain: Bool = false,
        limit: Int,
        in worktree: String
    ) async throws -> CommitBranchesDeletion {
        try await CommitBranchesDeletion.prepare(
            branches: names,
            on: commit,
            keepingMain: keepingMain,
            limit: limit,
            in: worktree,
            worktrees: try await worktrees(),
            git: git
        )
    }

    /// Finds out what deleting merged branches from their remotes would come to,
    /// without changing anything. It leaves out any that has moved since it was
    /// listed and isn't merged there any more (decision 209).
    ///
    /// - Parameters:
    ///   - names: The full names of the copies here, as in
    ///     `refs/remotes/origin/fix-login`.
    ///   - worktree: The worktree's folder.
    @concurrent
    public nonisolated func prepareToDelete(mergedOnRemotes names: [String], in worktree: String) async throws -> CommitBranchesDeletion {
        try await CommitBranchesDeletion.prepare(mergedOnRemotes: names, in: worktree, git: git)
    }

    /// Deletes a branch. Deleting one from a remote first stops any fetch that's
    /// running, because that fetch could bring the branch's copy back.
    ///
    /// - Throws: `GitError` when git refuses, which says why, or
    ///   `RepositoryError.moved` when it's on another commit than the one someone was
    ///   asked about.
    public func delete(_ deletion: BranchDeletion, in worktree: String) async throws {
        if let error = await delete([deletion], in: worktree).error { throw error }
    }

    /// Deletes several branches, the ones here first and then each remote's in one
    /// push (decision 209). git refusing one here stops everything after it, but a
    /// remote refusing some of its own doesn't stop the others. As for one branch, a
    /// remote's are deleted without a fetch running.
    ///
    /// - Parameter wasCancelled: Whether someone has cancelled a question that git
    ///   asked, which stops everything after that.
    public func delete(
        _ deletions: [BranchDeletion],
        in worktree: String,
        wasCancelled: @escaping @Sendable () async -> Bool = { false }
    ) async -> DeletedBranches {
        guard deletions.contains(where: \.reachesRemote) else {
            return await BranchDeletion.run(deletions, in: worktree, git: git)
        }
        return await withoutAFetch {
            await BranchDeletion.run(deletions, in: worktree, git: git, wasCancelled: wasCancelled)
        }
    }

    /// Finds out what each way of deleting a linked worktree would come to, without
    /// changing anything.
    ///
    /// - Parameters:
    ///   - path: The worktree's folder.
    ///   - limit: The most commits and ignored files to list of those it would lose.
    @concurrent
    public nonisolated func prepareToDelete(worktree path: String, limit: Int) async throws -> WorktreeDeletion.Choice {
        let worktrees = try await worktrees()
        let jjWorkspace = try await jjWorkspaceDeletion(of: path, among: worktrees)
        return try await WorktreeDeletion.prepare(worktree: path, limit: limit, in: location.commonDirectory, worktrees: worktrees, jjWorkspace: jjWorkspace, git: git)
    }

    /// The jj workspace a worktree is, which jj removes in place of git, or
    /// nil for a worktree git made, or one jj can't name once its folder is
    /// gone (decision 146).
    private nonisolated func jjWorkspaceDeletion(of path: String, among worktrees: [Worktree]) async throws -> WorktreeDeletion.RemovedWorkspace? {
        guard location.isJJ else { return nil }
        let worktree = worktrees.first { $0.path == path }
        guard worktree?.isMain != true else { return nil }
        guard FileManager.default.fileExists(atPath: path) else {
            guard let name = worktree?.jjWorkspace else { return nil }
            return WorktreeDeletion.RemovedWorkspace(name: name, runsIn: try await jjFolder(from: location.commonDirectory))
        }
        guard RepositoryLocation.isJJWorkspace(path) else { return nil }
        var name = worktree?.jjWorkspace
        if let reader = await jjAccess?.reader(in: path), let workspaces = try? await reader.workspaces(),
           let own = JJState(workspaces: workspaces).workspace(at: path) {
            name = own.name
        }
        // Without a jj to ask, jj's name for a workspace it made is its
        // folder's, and running jj then says it's missing.
        return WorktreeDeletion.RemovedWorkspace(name: name ?? (path as NSString).lastPathComponent, runsIn: path, updatesFirst: true)
    }

    /// Deletes a linked worktree, then its branch, then the branch on its remote.
    /// A remote is shared, so it goes last: a worktree that git refuses to remove
    /// stops all of this before anyone else can see a change.
    ///
    /// It first stops any fetch that's running, which may be running in the
    /// worktree's folder.
    ///
    /// - Throws: `GitError` when git refuses to remove the worktree, so nothing has
    ///   changed, or `WorktreeDeletion.Stopped` when it stopped after that.
    public func delete(_ deletion: WorktreeDeletion) async throws {
        try await withoutAFetch {
            let directory = location.commonDirectory
            if let jjWorkspace = deletion.jjWorkspace {
                try await delete(jjWorkspace, of: deletion)
                return
            }
            _ = try await Self.run(deletion.removeArguments, in: directory, git: git)
            do {
                try await deletion.branch?.run(in: directory, git: git)
            } catch {
                throw WorktreeDeletion.Stopped(at: .branch, error: error)
            }
            guard let remoteBranch = deletion.remoteBranch else { return }
            let result = await delete([remoteBranch], in: directory)
            if let error = result.error {
                throw WorktreeDeletion.Stopped(at: result.copiesLeft.isEmpty ? .remoteBranch : .remoteTrackingBranch, error: error)
            }
        }
    }

    /// Removes a jj workspace through jj, which records its files and
    /// deletes its folder, then takes away git's entry for it when jj left
    /// one, as it does for a locked one (decision 146).
    ///
    /// - Throws: `JJError` when jj refuses, so nothing has changed, or
    ///   `WorktreeDeletion.Stopped` when git's entry couldn't go after that.
    private func delete(_ jjWorkspace: WorktreeDeletion.RemovedWorkspace, of deletion: WorktreeDeletion) async throws {
        let writer = try await jjWriter(in: jjWorkspace.runsIn)
        if jjWorkspace.updatesFirst { try await writer.run(.updateStale) }
        try await writer.removeWorkspace(jjWorkspace.name)
        do {
            if try await worktrees().contains(where: { $0.path == deletion.worktree }) {
                _ = try await Self.run(deletion.lockedWorktreeArguments, in: location.commonDirectory, git: git)
            }
        } catch {
            throw WorktreeDeletion.Stopped(at: .lockedWorktree, error: error)
        }
    }

    /// Finds out what's worth knowing before reverting a commit in a worktree,
    /// without changing anything.
    ///
    /// - Throws: `CommitRevert.Missing` when the repository doesn't have the commit.
    @concurrent
    public nonisolated func prepareToRevert(_ commit: ObjectID, in worktree: String) async throws -> CommitRevert {
        guard let info = try await commits([commit]).first ?? nil else { throw CommitRevert.Missing(commit: commit) }
        return try await CommitRevert.prepare(info, in: worktree, format: location.format, git: git)
    }

    /// Reverts a commit in a worktree, against its `HEAD`.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    @concurrent
    public nonisolated func revert(_ revert: CommitRevert, _ way: CommitRevert.Way, in worktree: String) async throws -> CommitRevert.Outcome {
        try await revert.run(way, in: worktree, git: git)
    }

    /// Says whether a worktree is partway through a merge, a rebase or a revert.
    @concurrent
    public nonisolated func stoppedWork(in worktree: String) async throws -> StoppedWork? {
        try await RemoteCommands.stoppedWork(in: worktree, git: git)
    }

    /// Says the same from the files git keeps for it, without running git, for
    /// a quick look at every worktree. It's nil when it can't find the
    /// worktree's git directory.
    @concurrent
    public nonisolated func stoppedWorkFromFiles(in worktree: String) async -> StoppedWork? {
        RemoteCommands.stoppedWorkFromFiles(in: worktree)
    }

    /// Goes back to before a merge, a rebase or a revert that stopped partway.
    @concurrent
    public nonisolated func abort(_ work: StoppedWork, in worktree: String) async throws {
        _ = try await Self.run(work.abortArguments, in: worktree, git: git)
    }

    /// Sets aside a worktree's uncommitted changes in a stash when some of them are
    /// in the way of a pull or of going to a commit, which git would otherwise
    /// refuse (decision 59).
    ///
    /// - Returns: Where they went, or nil when nothing is in the way.
    /// - Throws: `GitError` when git can't make the stash, which changes nothing.
    @concurrent
    public nonisolated func setAsideChanges(inTheWayOf move: ChangesAside.Move, message: String, in worktree: String) async throws -> ChangesAside? {
        try await ChangesAside.setAside(for: move, message: message, in: worktree, git: git)
    }

    /// Puts back changes that were set aside, where `HEAD` is now.
    ///
    /// - Throws: `ChangesAside.Missing` when the stash has gone, or `GitError`.
    @concurrent
    public nonisolated func putBack(_ aside: ChangesAside, in worktree: String) async throws -> ChangesAside.PutBack {
        try await aside.putBack(in: worktree, git: git)
    }

    /// Goes back to before a move whose changes came back with conflicts, or
    /// that stopped partway with them still aside, and puts them back there.
    ///
    /// - Throws: `ChangesAside.Missing` when the stash has gone, or `GitError`.
    @concurrent
    public nonisolated func undo(puttingBack aside: ChangesAside, stopped: StoppedWork?, in worktree: String) async throws -> ChangesAside.PutBack {
        try await aside.undo(stopped: stopped, in: worktree, git: git)
    }

    /// Stashes everything uncommitted in a worktree, untracked files included
    /// (decision 81).
    ///
    /// - Returns: The new stash, or nil when there was nothing to stash.
    /// - Throws: `GitError` when git refuses, as with a file in conflict.
    @concurrent
    public nonisolated func stashChanges(message: String, in worktree: String) async throws -> ObjectID? {
        try await Stashes.stash(message: message, in: worktree, git: git)
    }

    /// Puts a stash back into a worktree, and deletes it from the list unless
    /// it's kept or git stops on a conflict.
    ///
    /// - Throws: `Stashes.Missing` when the stash has gone, or `GitError` when
    ///   git refuses without leaving a conflict.
    @concurrent
    public nonisolated func putBack(stash: ObjectID, keeping: Bool, in worktree: String) async throws -> Stashes.PutBack {
        try await Stashes.putBack(stash, keeping: keeping, in: worktree, git: git)
    }

    /// Takes back a put back that stopped on conflicts, leaving the stash in the list.
    @concurrent
    public nonisolated func undoPutBack(stash: ObjectID, indexBefore: ObjectID, in worktree: String) async throws {
        try await Stashes.undoPutBack(stash, indexBefore: indexBefore, in: worktree, git: git)
    }

    /// Deletes a stash from the list.
    ///
    /// - Returns: The message it was listed with, for listing it again.
    @concurrent
    public nonisolated func drop(stash: ObjectID, in worktree: String) async throws -> String {
        try await Stashes.drop(stash, in: worktree, git: git)
    }

    /// Lists a deleted stash again, at the top of the list.
    @concurrent
    public nonisolated func restore(stash: ObjectID, message: String, in worktree: String) async throws {
        try await Stashes.store(stash, message: message, in: worktree, git: git)
    }

    /// Makes a branch where a stash was made, switches the worktree to it, and
    /// puts the stash back there.
    @concurrent
    public nonisolated func branch(named name: String, fromStash stash: ObjectID, in worktree: String) async throws {
        try await Stashes.branch(name, from: stash, in: worktree, git: git)
    }

    /// What git calls a stash now, as in `stash@{1}`.
    @concurrent
    public nonisolated func ref(ofStash stash: ObjectID, in worktree: String) async throws -> String {
        try await Stashes.find(stash, in: worktree, git: git).ref
    }

    /// Makes a new branch on the commit a worktree is on, and switches to it
    /// there or in a new worktree.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    @concurrent
    public nonisolated func create(_ branch: NewBranch, in worktree: String) async throws {
        _ = try await Self.run(branch.arguments, in: worktree, git: git)
    }

    /// Renames a branch here and nowhere else (decision 120). It keeps its
    /// upstream, which keeps its name on the remote.
    ///
    /// - Throws: `GitError` when git refuses, as for a name another branch has.
    @concurrent
    public nonisolated func rename(_ rename: BranchRename, in worktree: String) async throws {
        _ = try await Self.run(rename.arguments, in: worktree, git: git)
    }

    /// Puts files into a worktree's index as they are on disk now, including
    /// removing the ones that are gone.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    @concurrent
    public nonisolated func stage(_ files: [DiffFile], in worktree: String) async throws {
        try await IndexCommands.stage(files.map(\.path), in: worktree, git: git)
    }

    /// Puts everything in a worktree into its index, except a submodule that
    /// staging would take commits away from: one whose checkout is behind the
    /// commit that's recorded, or has commits of its own and is missing some
    /// too (decision 75). `git add --all` would record the older commit, which
    /// is how a branch loses an update someone else made.
    ///
    /// - Returns: The submodules it left out, with what was read about each.
    /// - Throws: `GitError` when git refuses, which says why.
    @concurrent
    @discardableResult
    public nonisolated func stageEverything(in worktree: String) async throws -> [DiffFile] {
        let leftOut = try await SubmoduleLoader.leftOutOfStagingAll(in: worktree, git: git)
        try await IndexCommands.stageEverything(in: worktree, leavingOut: leftOut.map(\.path), git: git)
        return leftOut
    }

    /// Takes files back out of a worktree's index, leaving them as they are on
    /// disk. A file that moved takes the place it came from with it, or the old
    /// one would stay staged as deleted.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    @concurrent
    public nonisolated func unstage(_ files: [DiffFile], in worktree: String) async throws {
        try await IndexCommands.unstage(files.flatMap { [$0.path, $0.oldPath].compactMap(\.self) }, in: worktree, git: git)
    }

    /// Puts one hunk of a file's unstaged changes into a worktree's index, from
    /// `hunk(at:placedOn: .old)`.
    ///
    /// - Throws: `GitError` when the index has changed under the hunk since, which
    ///   changes nothing.
    @concurrent
    public nonisolated func stage(_ hunk: HunkPatch, in worktree: String) async throws {
        try await IndexCommands.stage(hunk, in: worktree, git: git)
    }

    /// Takes one hunk of a file's staged changes back out of a worktree's index,
    /// from `hunk(at:)`.
    ///
    /// - Throws: `GitError` when the index has changed under the hunk since, which
    ///   changes nothing.
    @concurrent
    public nonisolated func unstage(_ hunk: HunkPatch, in worktree: String) async throws {
        try await IndexCommands.unstage(hunk, in: worktree, git: git)
    }

    /// Reads a conflicted file in a worktree and finds its conflicts (decision 60).
    /// It's nil when the path isn't a regular file, or is too big to read.
    ///
    /// - Throws: A file error when it can't be read.
    @concurrent
    public nonisolated func conflictedFile(_ path: String, in worktree: String) async throws -> ConflictedFile? {
        try ConflictCommands.read(path, in: worktree)
    }

    /// Writes what resolves some of a file's conflicts, as long as the file still
    /// has exactly what was read.
    ///
    /// - Throws: `ConflictedFileChanged` when it doesn't, which writes nothing, or
    ///   a file error.
    @concurrent
    public nonisolated func write(_ bytes: [UInt8], replacing expected: [UInt8], at path: String, in worktree: String) async throws {
        try ConflictCommands.write(bytes, replacing: expected, at: path, in: worktree)
    }

    /// What both sides of each of a file's conflicts started from, by the
    /// conflict's index, for marking the words each side changed. The file on disk
    /// stays as it is.
    @concurrent
    public nonisolated func conflictBases(of file: ConflictedFile, at path: String, in worktree: String) async throws -> [Int: [UInt8]] {
        try await ConflictCommands.bases(of: file, at: path, in: worktree, git: git)
    }

    /// The two versions of a conflicted file that has no conflict markers, or nil
    /// when what's on disk is already what someone made of it.
    @concurrent
    public nonisolated func conflictVersions(of path: String, in worktree: String) async throws -> ConflictVersions? {
        try await ConflictCommands.versions(of: path, in: worktree, git: git)
    }

    /// Takes a file that was staged after its conflicts were resolved back out of
    /// the index, so that it's conflicted again, and leaves what's on disk alone.
    ///
    /// - Throws: `GitError` when git no longer knows what the conflicts were.
    @concurrent
    public nonisolated func unresolve(_ path: String, in worktree: String) async throws {
        try await ConflictCommands.unresolve([path], in: worktree, git: git)
    }

    /// Takes one side's whole version of a conflicted file and marks it resolved. A
    /// file that side deleted goes.
    ///
    /// - Throws: `GitError` when git refuses.
    @concurrent
    public nonisolated func keep(_ side: ConflictSide, of path: String, in worktree: String) async throws {
        try await ConflictCommands.keep(side, of: [path], in: worktree, git: git)
    }

    /// Writes a file's conflicts back as git first wrote them, even after the file
    /// was staged.
    ///
    /// - Throws: `GitError` when git refuses, such as once the merge is committed.
    @concurrent
    public nonisolated func putConflictsBack(in path: String, in worktree: String) async throws {
        try await ConflictCommands.putBack([path], in: worktree, git: git)
    }

    /// What git would write after the markers on the side coming in, for a file
    /// that has none to read it from.
    @concurrent
    public nonisolated func incomingConflictLabel(in worktree: String) async throws -> String {
        try await ConflictCommands.incomingLabel(in: worktree, git: git)
    }

    /// The commit a rebase that stopped is putting commits onto, or nil when no
    /// rebase is underway.
    @concurrent
    public nonisolated func rebaseOnto(in worktree: String) async throws -> ObjectID? {
        try await ConflictCommands.rebaseOnto(in: worktree, git: git)
    }

    /// Takes one hunk out of a file in a worktree, and says how to bring it back.
    ///
    /// - Throws: `GitError` when the hunk's lines have changed since, which changes
    ///   nothing.
    @concurrent
    public nonisolated func discard(_ hunk: HunkPatch, in worktree: String) async throws -> DiscardedChanges {
        try await DiscardCommands.discard(hunk, in: worktree, git: git)
    }

    /// Takes files of a group back to what git has for them, or moves them to the
    /// Trash when it has nothing, and says how to bring them back.
    ///
    /// - Throws: `GitError` when git refuses, or a file error from the Trash.
    @concurrent
    public nonisolated func discard(_ files: [DiffFile], from group: WorktreeChanges.Group, in worktree: String) async throws -> DiscardedChanges {
        try await DiscardCommands.discard(files, from: group, in: worktree, git: git, trash: trash)
    }

    /// Takes a worktree back to `HEAD`, moves these files to the Trash, and says how
    /// to bring it all back.
    ///
    /// - Throws: `GitError` when git refuses, or a file error from the Trash.
    @concurrent
    public nonisolated func discardEverything(trashing files: [DiffFile], in worktree: String) async throws -> DiscardedChanges {
        try await DiscardCommands.discardEverything(trashing: files, in: worktree, git: git, trash: trash)
    }

    /// Finds out what ignoring a path in a worktree would take: the rules that
    /// can be picked, and the tracked files that would leave the index (decision
    /// 131). It changes nothing.
    ///
    /// - Throws: `PathIgnoring.Refusal` for a submodule, a conflict or a name
    ///   with a line break, or `GitError`.
    @concurrent
    public nonisolated func prepareToIgnore(_ path: String, isFolder: Bool, in worktree: String) async throws -> PathIgnoring {
        try await PathIgnoring.prepare(path, isFolder: isFolder, in: worktree, git: git)
    }

    /// Takes a path's tracked files out of a worktree's index, leaving them on
    /// disk, and adds a rule that ignores it.
    ///
    /// - Parameter pattern: One of the ignoring's patterns, or nil when a rule
    ///   already ignores the path.
    /// - Throws: `GitError` when git refuses, which changes nothing, or a file
    ///   error from writing the rule.
    @concurrent
    public nonisolated func ignore(
        _ ignoring: PathIgnoring,
        with pattern: PathIgnoring.Pattern?,
        writingTo destination: PathIgnoring.Destination,
        in worktree: String
    ) async throws {
        try await ignoring.run(pattern, writingTo: destination, in: worktree, git: git)
    }

    /// Brings back what a discard took.
    ///
    /// - Throws: `GitError` when the file has changed where the lines would go, or a
    ///   file error when a trashed file can't go back.
    @concurrent
    public nonisolated func bringBack(_ discarded: DiscardedChanges, in worktree: String) async throws {
        try await DiscardCommands.bringBack(discarded, in: worktree, git: git)
    }

    /// Makes a commit from a worktree's index, with the user's hooks and signing.
    /// Cancelling it stops git.
    ///
    /// - Throws: `GitError` when git or a hook refuses, which says why.
    @concurrent
    public nonisolated func commit(_ request: CommitRequest, in worktree: String) async throws -> MadeCommit {
        try await IndexCommands.commit(request, in: worktree, git: git)
    }

    /// Takes back a commit Roga made, leaving what it had in the index.
    ///
    /// - Throws: `HeadMoved` when something else has moved `HEAD` since,
    ///   `CommitPushed` when a remote branch has the commit, or `GitError`
    ///   when git refuses.
    @concurrent
    public nonisolated func undo(_ commit: MadeCommit, in worktree: String) async throws {
        try await IndexCommands.undo(commit, in: worktree, git: git)
    }

    /// Goes on with a rebase that stopped, keeping its message.
    ///
    /// - Throws: `GitError` when git refuses or stops again, which says why.
    @concurrent
    public nonisolated func continueRebase(in worktree: String) async throws {
        try await IndexCommands.continueRebase(in: worktree, git: git)
    }

    /// The message git has ready for what a worktree is partway through.
    @concurrent
    public nonisolated func message(for work: StoppedWork, in worktree: String) async throws -> String? {
        try await IndexCommands.message(for: work, in: worktree, git: git)
    }

    private nonisolated static func run(_ arguments: [String], in worktree: String, git: Git) async throws -> GitResult {
        try await git.run(RemoteCommands.asked(arguments, in: worktree))
    }

    /// Writes what the repository's commit-graph files are missing, at low
    /// priority (decision 6). History reads the files when it loads, so the
    /// next load is the one that gets faster.
    ///
    /// Only one update runs at a time, and a call during one waits for it.
    /// Cancelling the caller doesn't stop the update, but closing the session
    /// does.
    ///
    /// - Throws: `GitError` when git can't write the files, which is often
    ///   because another git process is writing them.
    public func updateCommitGraph() async throws -> CommitGraphUpdate {
        if let running = commitGraphUpdate { return try await running.value }
        let upkeep = CommitGraphUpkeep(git: git, location: location, catFile: catFile)
        let update = Task(priority: .background) { try await upkeep.update() }
        commitGraphUpdate = update
        defer { commitGraphUpdate = nil }
        return try await update.value
    }

    /// Ends the session's git processes, and stops watching the repository.
    /// Dropping the session does the same, except that an update of the
    /// commit-graph files runs to its end.
    public func close() {
        commitGraphUpdate?.cancel()
        runningFetch?.cancel()
        catFile.close()
        watcher.stop()
    }

    // MARK: Watching for changes

    /// What changed on disk, a batch at a time, once `watch(_:)` has started
    /// watching. It's for one listener, the list of repositories, and it ends
    /// when the session closes.
    public nonisolated var changes: AsyncStream<RepositoryChanges> { watcher.changes }

    /// Whether the session is watching the repository. When it isn't, as on a
    /// volume that doesn't record changes, Roga looks again when it becomes
    /// the active app instead.
    public nonisolated var isWatching: Bool { watcher.isWatching }

    /// The number of the latest batch of changes the session has seen.
    public nonisolated var latestChange: Int { watcher.latestChange }

    /// Watches the git directory and the folders of these worktrees, or goes
    /// on watching with these as the worktrees, when they've changed.
    @concurrent
    public nonisolated func watch(_ worktrees: [Worktree]) async {
        watcher.watch(WatchedLayout(commonDirectory: location.commonDirectory, worktrees: worktrees))
    }
}

/// Where a file's changes are, which says how to read its patch.
public enum PatchSource: Sendable, Hashable {
    case commit(ObjectID)
    /// What changed from one commit to another. `from` is nil for nothing at
    /// all, such as the parent of a root commit. `group` says which part of a
    /// stash the file is in, and is nil otherwise.
    case commits(from: ObjectID?, to: ObjectID, group: WorktreeChanges.Group? = nil)

    /// The group of a worktree's changes or a stash's that the file is in.
    public var group: WorktreeChanges.Group? {
        switch self {
        case .commit, .submodule: nil
        case .commits(_, _, let group): group
        case .worktree(_, let group, _): group
        }
    }

    /// Whether a submodule's row from here compares what's recorded with the
    /// commit checked out, which a worktree's unstaged changes do, and a
    /// submodule that the refs card lists. Every other row compares two
    /// commits that are recorded.
    public var comparesSubmoduleCheckout: Bool {
        switch self {
        case .worktree(_, .unstaged, _), .submodule: true
        case .commit, .commits, .worktree: false
        }
    }

    /// The worktree whose uncommitted files these are, if they're a worktree's,
    /// or whose submodule this is.
    public var worktree: String? {
        switch self {
        case .worktree(let path, _, _), .submodule(let path): path
        case .commit, .commits: nil
        }
    }
    /// A group of a worktree's uncommitted files. `head` is the commit that
    /// the worktree's staged changes compare with, or nil when there's none yet.
    case worktree(path: String, group: WorktreeChanges.Group, head: ObjectID?)
    /// One of a worktree's submodules as the refs card lists it, which
    /// compares the commit the worktree records with the one checked out, as
    /// its row under Unstaged does, whether or not they differ (decision 75).
    /// It's under no heading, because it may have no uncommitted change at all.
    case submodule(worktree: String)
}

// MARK: - Submodules

extension RepositorySession {
    /// Reads what the rows of some submodules say: how each one's two commits
    /// stand, and how many uncommitted files a checkout has (decision 75). It
    /// reads each submodule's own repository in the copy checked out in a
    /// worktree, so it runs after the list of files shows.
    ///
    /// - Parameters:
    ///   - files: The submodules' rows, all from `source`.
    ///   - worktree: The worktree to read the submodules in, which the source
    ///     says for itself when it's a worktree's uncommitted files.
    /// - Returns: What each row says, by its path. A submodule that isn't
    ///   checked out says so, and one that couldn't be read is missing.
    @concurrent
    public nonisolated func submoduleChanges(of files: [DiffFile], from source: PatchSource, in worktree: String) async throws -> [String: SubmoduleChange] {
        try await SubmoduleLoader.changes(
            of: files, comparingCheckout: source.comparesSubmoduleCheckout, in: source.worktree ?? worktree, git: git
        )
    }

    /// Reads what the diff panel shows of a submodule's row: its own commits
    /// between the two the row compares, and for a row under Unstaged, the
    /// checkout's uncommitted files (decision 75).
    ///
    /// - Parameter worktree: The worktree to read the submodule in, or nil when
    ///   there's none, which shows only the two commits.
    @concurrent
    public nonisolated func submoduleDetails(of file: DiffFile, from source: PatchSource, in worktree: String?) async throws -> SubmoduleDetails {
        try await SubmoduleLoader.details(
            of: file,
            comparingCheckout: source.comparesSubmoduleCheckout,
            countsUnpushed: source.worktree != nil,
            in: source.worktree ?? worktree,
            git: git
        )
    }

    /// Lists a worktree's submodules, from A to Z by path, each with the commit
    /// the worktree records for it, the commit checked out there and where
    /// it's from, for the refs card's section (decision 75). They're the
    /// worktree's own, since each worktree has its own index and checkouts.
    /// A worktree without a `.gitmodules` file has none, and runs nothing.
    ///
    /// - Parameter worktree: The worktree's folder.
    @concurrent
    public nonisolated func submodules(in worktree: String) async throws -> [Submodule] {
        try await SubmoduleLoader.list(in: worktree, git: git)
    }

    /// Reads how each listed submodule's checkout stands against what's
    /// recorded: how far apart the two commits are, and how many uncommitted
    /// files the checkout has. It reads each submodule's own repository, so it
    /// runs after the list shows.
    ///
    /// - Returns: How each one stands, by its path. One that isn't checked out
    ///   or couldn't be read is missing.
    @concurrent
    public nonisolated func submoduleStandings(of submodules: [Submodule], in worktree: String) async throws -> [String: SubmoduleChange] {
        try await SubmoduleLoader.standings(of: submodules, in: worktree, git: git)
    }

    /// What `updateSubmodule` runs, for a tooltip that says so.
    public nonisolated static func updateSubmoduleArguments(_ path: String) -> [String] {
        SubmoduleLoader.updateArguments(path)
    }

    /// Checks out the commit a worktree records for a submodule, with `git
    /// submodule update --init`, which fetches the commit when the checkout
    /// hasn't got it. Cancelling it stops git, which may be partway through
    /// writing files, so it's best left to finish.
    ///
    /// - Throws: `GitError` when git refuses, as it does when the submodule's
    ///   own uncommitted changes are in the way, which says why.
    @concurrent
    public nonisolated func updateSubmodule(_ path: String, in worktree: String) async throws {
        try await SubmoduleLoader.update(path, in: worktree, git: git)
    }
}

// MARK: - Writing commit messages

extension RepositorySession {
    /// What's staged in a worktree, for an agent to write a commit message
    /// about (decision 41). It compares the index with `HEAD`, or with
    /// `HEAD`'s first parent when amending, so the message covers the whole
    /// amended commit, or with the empty tree when there's no such commit.
    ///
    /// It runs `diff-index --cached -r -M --raw --numstat -z` for the list of
    /// files and `diff-index --cached -r -M -p --no-color --no-ext-diff -U3
    /// --submodule=short` for the patch, at normal priority, because someone
    /// is waiting for the message. The patch is cut down to `budget` bytes, as
    /// `StagedChanges` describes.
    ///
    /// - Parameter worktree: The worktree's folder.
    @concurrent
    public nonisolated func stagedChanges(in worktree: String, amending: Bool, budget: Int = 32_000) async throws -> StagedChanges {
        try await StagedChanges.load(in: worktree, amending: amending, budget: budget, format: location.format, git: git)
    }

    /// Everything that's uncommitted in a worktree, staged or not, for an agent
    /// to write the message of a commit that stages it all first (decision
    /// 186). It leaves out the submodules that `stageEverything(in:)` does, and
    /// stages nothing.
    ///
    /// - Parameter worktree: The worktree's folder.
    @concurrent
    public nonisolated func everyChange(in worktree: String, budget: Int = 32_000) async throws -> StagedChanges {
        let leftOut = try await SubmoduleLoader.leftOutOfStagingAll(in: worktree, git: git)
        return try await StagedChanges.loadEverything(in: worktree, leavingOut: leftOut.map(\.path), budget: budget, format: location.format, git: git)
    }

    /// The last `count` subjects on a worktree's `HEAD`, following first
    /// parents and leaving out merges, so an agent can match the repository's
    /// style. It's empty before the first commit.
    ///
    /// - Parameter worktree: The worktree's folder.
    @concurrent
    public nonisolated func recentSubjects(in worktree: String, count: Int = 20) async throws -> [String] {
        try await StagedChanges.recentSubjects(in: worktree, count: count, git: git)
    }
}
