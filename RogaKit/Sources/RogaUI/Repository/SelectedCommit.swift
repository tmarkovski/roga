import AppKit
import GitCore
import Observation
import RepositoryEngine

/// What's selected in history or the refs panel, and what the commit panel shows
/// about it: one commit, several commits as one diff, a branch since it left the
/// main branch, a stash (decision 56), or one of the worktree's submodules
/// (decision 75). It's commits rather than rows, so that
/// it stays selected when history loads again in another order. The previous
/// files stay until the new ones arrive, because a list that emptied on every
/// step through history would flash.
@Observable
final class SelectedCommit {
    /// What the panel shows.
    enum Subject: Hashable {
        case commit(ObjectID)
        /// What changed from one commit to another, shown as one diff.
        case comparison(Comparison)
        /// Commits picked in history that aren't one after another on one line,
        /// so that they don't make one diff, and how many.
        case scattered(Int)
        case stash(StashDetails)
        /// One of the worktree's submodules, as the refs panel lists it, which
        /// has no files of the parent's to list.
        case submodule(Submodule)
    }

    /// Commits shown as one diff, from `from` to `to`.
    struct Comparison: Hashable {
        enum Kind: Hashable {
            /// A run of commits on one line, each the first parent of the one
            /// before it, from `oldest` up to `to`.
            case run(count: Int, oldest: ObjectID)
            /// Two commits, from the older to the newer, unless someone swapped them.
            case pair
            /// A branch's commits since it left the branch it's compared with, by
            /// their full names.
            case branch(name: String, against: String, count: Int, hasMore: Bool)
        }

        var kind: Kind
        /// The commit to compare from, or nil for nothing at all, which is the
        /// parent of a root commit, or the base of branches with nothing in common.
        var from: ObjectID?
        var to: ObjectID

        /// The same two commits the other way around.
        var swapped: Comparison? {
            guard case .pair = kind, let from else { return nil }
            return Comparison(kind: .pair, from: to, to: from)
        }
    }

    /// Files under one heading, which only a stash's have.
    struct FileGroup: Equatable {
        var group: WorktreeChanges.Group?
        var files: [DiffFile]
        /// Where their patches come from.
        var source: PatchSource
    }

    /// The files, which take longer to load than a commit's message.
    enum Files: Equatable {
        case loading
        case loaded([FileGroup])
        /// git couldn't list them. The message says why.
        case failed(String)

        /// Every file, in the order the groups list them.
        var all: [DiffFile] {
            if case .loaded(let groups) = self { groups.flatMap(\.files) } else { [] }
        }
    }

    private(set) var subject: Subject?
    /// What the commit says, or nil until it's been read. For a comparison it's
    /// the commit compared to, and for a stash, the stash's own commit.
    private(set) var info: CommitInfo?
    /// For two commits, the one compared from.
    private(set) var fromInfo: CommitInfo?
    /// For a stash, the commit `HEAD` was on when it was made.
    private(set) var stashBase: ObjectID?
    private(set) var files = Files.loading
    /// Why it couldn't be read.
    private(set) var problem: String?
    /// The file selected in the list, and its patch.
    let selectedFile: SelectedFile
    /// What the panel lists of the files.
    let fileList = FileListModel()
    /// Goes up when the user moves through the list of files, so that the list
    /// knows to scroll to the selected file. It stays where it is when a new
    /// commit selects its first file, at the top of its message.
    private(set) var fileSteps = 0

    /// The path of the file to select once a commit's files are listed, rather
    /// than the first, as while a file's history shows. Setting it selects
    /// that file among the files listed already, if they have it.
    var preferredPath: String? {
        didSet {
            guard let preferredPath, preferredPath != oldValue, case .loaded(let groups) = files else { return }
            if let (file, group) = Self.file(preferredPath, in: groups) { select(file, in: group) }
        }
    }

    /// A file with a path among some groups of files, and the group it's in.
    private static func file(_ path: String, in groups: [FileGroup]) -> (DiffFile, WorktreeChanges.Group?)? {
        for group in groups {
            if let file = group.files.first(where: { $0.path == path }) { return (file, group.group) }
        }
        return nil
    }

    /// The load for what's selected, which selecting something else cancels.
    @ObservationIgnored private(set) var loading: Task<Void, Never>?
    /// What says the files are taking a while, which stops as soon as another
    /// commit is selected, as `SelectedFile`'s does.
    @ObservationIgnored private var patience: Task<Void, any Error>?
    @ObservationIgnored private let session: RepositorySession
    @ObservationIgnored private let worktree: String?
    /// Whether the window shows a jj workspace, where a conflicted change
    /// lists its conflicts (decision 145).
    @ObservationIgnored var isJJWorkspace = false
    /// Reading what the rows of the submodules among the files say, which
    /// starts once the files are listed (decision 75).
    @ObservationIgnored private(set) var readingSubmodules: Task<Void, Never>?

    /// - Parameter worktree: The worktree the window shows, which submodules'
    ///   commits are read from the checkouts in, or nil when there's none.
    init(session: RepositorySession, worktree: String? = nil) {
        self.session = session
        self.worktree = worktree
        selectedFile = SelectedFile(session: session, worktree: worktree)
    }

    /// The commit selected, when it's one commit.
    var id: ObjectID? {
        if case .commit(let id) = subject { id } else { nil }
    }

    /// The stash selected, if one is.
    var stash: StashDetails? {
        if case .stash(let stash) = subject { stash } else { nil }
    }

    /// The submodule selected, if one is.
    var submodule: Submodule? {
        if case .submodule(let submodule) = subject { submodule } else { nil }
    }

    /// The comparison selected, if one is.
    var comparison: Comparison? {
        if case .comparison(let comparison) = subject { comparison } else { nil }
    }

    /// The commit whose hash Copy Commit Hash copies.
    var hashToCopy: ObjectID? {
        switch subject {
        case .commit(let id): id
        case .stash(let stash): stash.commit
        case .comparison, .scattered, .submodule, nil: nil
        }
    }

    /// Selects a commit, or none, and loads what the panel shows about it.
    ///
    /// - Parameter keepingFile: Whether to leave the diff panel as it is when
    ///   no commit is selected, because the next thing to fill it is on its way.
    func show(_ id: ObjectID?, keepingFile: Bool = false) {
        show(subject: id.map(Subject.commit), keepingFile: keepingFile)
    }

    /// Selects something to show, or nothing, and loads it.
    func show(subject: Subject?, keepingFile: Bool = false) {
        guard subject != self.subject else { return }
        self.subject = subject
        loading?.cancel()
        loading = nil
        readingSubmodules?.cancel()
        readingSubmodules = nil
        patience?.cancel()
        selectedFile.cancelLoading()
        guard let subject else {
            info = nil
            fromInfo = nil
            stashBase = nil
            files = .loading
            problem = nil
            if !keepingFile { selectedFile.show(nil, in: nil) }
            return
        }
        loading = Task { await load(subject) }
    }

    /// Selects one of the files, from the group it's in.
    func select(_ file: DiffFile, in group: WorktreeChanges.Group? = nil) {
        guard case .loaded(let groups) = files, let source = groups.first(where: { $0.group == group })?.source else { return }
        selectedFile.show(file, from: source)
    }

    /// The rows the panel shows, in order, under every heading.
    private func rows(of groups: [FileGroup]) -> [FileRow] {
        groups.flatMap { fileList.rows(of: $0.files, in: $0.group) }
    }

    /// Selects the file `step` places from the selected one among the rows that
    /// show, and stops at the ends of the list.
    func selectFile(by step: Int) {
        guard case .loaded(let groups) = files,
              let row = rows(of: groups).file(step, from: selectedFile.file?.path, in: selectedFile.group),
              let file = row.file
        else { return }
        select(file, in: row.group)
        fileSteps += 1
    }

    /// Selects the first file among the rows that show.
    func selectFirstFile() {
        guard case .loaded(let groups) = files, let row = rows(of: groups).firstFile, let file = row.file else { return }
        select(file, in: row.group)
        fileSteps += 1
    }

    /// Copies the selected commit's full hash, or the stash's.
    func copyHash(to pasteboard: NSPasteboard = .general) {
        guard let id = hashToCopy else { return }
        pasteboard.clearContents()
        pasteboard.setString(id.hex, forType: .string)
    }

    private func load(_ subject: Subject) async {
        switch subject {
        case .commit(let id):
            guard await read([id]) else { return }
            if isJJWorkspace, let worktree {
                let isConflicted = info?.isConflictedChange == true
                let parent = info?.parents.first
                await loadFiles { [session] in
                    try await Self.jjFiles(of: id, parent: parent, isConflicted: isConflicted, worktree: worktree, session: session)
                }
                return
            }
            await loadFiles { [session] in
                [FileGroup(group: nil, files: try await session.changedFiles(in: id), source: .commit(id))]
            }
        case .comparison(let comparison):
            guard await read([comparison.to] + (comparison.kind == .pair ? [comparison.from].compactMap(\.self) : [])) else { return }
            await loadFiles { [session] in
                let files = try await session.changedFiles(from: comparison.from, to: comparison.to)
                return [FileGroup(group: nil, files: files, source: .commits(from: comparison.from, to: comparison.to))]
            }
        case .scattered:
            info = nil
            fromInfo = nil
            problem = nil
            files = .loaded([])
            selectedFile.show(nil, in: nil)
        case .stash(let stash):
            guard await read([stash.commit]) else { return }
            await loadFiles { [session] in
                let contents = try await session.stashContents(stash.commit)
                self.stashBase = contents.base
                return contents.parts.map { FileGroup(group: $0.group, files: $0.files, source: $0.source) }
            }
        case .submodule(let submodule):
            // Its commits are its own repository's, so there's none of the
            // parent's to read, and no files to list.
            info = nil
            fromInfo = nil
            stashBase = nil
            problem = nil
            files = .loaded([])
            selectedFile.show(submodule.file, from: worktree.map(PatchSource.submodule))
        }
    }

    /// Shows the selected submodule as the refs panel lists it now, since what
    /// it records, what's checked out and how the two stand can all have
    /// changed, as after Update. One that isn't listed any more leaves the
    /// panels with nothing.
    ///
    /// - Parameters:
    ///   - submodules: The worktree's submodules as they were just listed.
    ///   - isRead: Whether each one's own repository has been read for this
    ///     list. Until then, a submodule that lists as it did keeps what the
    ///     panels show of it, so that they don't change twice for one look.
    func follow(_ submodules: [Submodule], isRead: Bool) {
        guard case .submodule(let shown) = subject, let worktree else { return }
        guard let listed = submodules.first(where: { $0.path == shown.path }) else {
            show(nil)
            return
        }
        guard isRead || listed != shown else { return }
        subject = .submodule(listed)
        selectedFile.refresh(listed.file, from: .submodule(worktree: worktree))
    }

    /// Reads the commits the panel says something about, the first of them into
    /// `info` and the second into `fromInfo`, and returns whether to go on to the
    /// files.
    private func read(_ ids: [ObjectID]) async -> Bool {
        do {
            let commits = try await session.commits(ids)
            try Task.checkCancellation()
            info = commits.first ?? nil
            fromInfo = commits.count > 1 ? commits[1] : nil
            stashBase = nil
            problem = commits.contains(nil) ? "This commit is missing from the repository." : nil
            guard !commits.contains(nil) else {
                files = .loaded([])
                selectedFile.show(nil, in: nil)
                return false
            }
            return true
        } catch is CancellationError {
            return false
        } catch {
            info = nil
            fromInfo = nil
            problem = String(describing: error)
            files = .loaded([])
            selectedFile.show(nil, in: nil)
            return false
        }
    }

    /// Reads what the rows of the submodules among some files say, such as how
    /// many commits each one's pointer moves over, and adds that to the rows
    /// (decision 75). It reads each submodule's own repository, in the copy
    /// checked out in the window's worktree, so it waits until the files are
    /// listed. Without a worktree, the rows stay as they are.
    private func readSubmodules(in groups: [FileGroup]) {
        guard let worktree, groups.contains(where: { $0.files.contains { $0.isSubmodule } }) else { return }
        readingSubmodules = Task { [session] in
            for group in groups {
                let submodules = group.files.filter(\.isSubmodule)
                guard !submodules.isEmpty,
                      let read = try? await session.submoduleChanges(of: submodules, from: group.source, in: worktree),
                      !Task.isCancelled, case .loaded(var current) = files,
                      let index = current.firstIndex(where: { $0.group == group.group && $0.source == group.source })
                else { continue }
                current[index].files = current[index].files.map { file in
                    var file = file
                    if let change = read[file.path], file.isSubmodule { file.submodule = change }
                    return file
                }
                files = .loaded(current)
            }
        }
    }

    /// A jj change's files, without the folders jj keeps each side of a
    /// conflict in, which git lists as files of a conflicted change and of
    /// whatever resolves one on top of it. A conflicted change lists the
    /// files it has conflicts in first, under Conflicts, whose diff is the
    /// file with its conflicts between git's markers, and its other changes
    /// under Changes (decision 145).
    private static func jjFiles(
        of id: ObjectID,
        parent: ObjectID?,
        isConflicted: Bool,
        worktree: String,
        session: RepositorySession
    ) async throws -> [FileGroup] {
        let changed = try await session.changedFiles(in: id).filter { !JJConflictStacks.isConflictTree($0.path) }
        guard isConflicted, let paths = try await session.jjConflictedFiles(in: id, worktree: worktree), !paths.isEmpty else {
            return [FileGroup(group: nil, files: changed, source: .commit(id))]
        }
        let conflicted = Set(paths)
        let conflicts = paths.map { path in
            var file = changed.first { $0.path == path } ?? DiffFile(status: .conflicted, path: path, oldMode: 0o100644, newMode: 0o100644)
            // Counts of zero, so the row shows none, as the working copy's
            // conflicted files do: its diff is the file's conflicts.
            file.status = .conflicted
            file.lines = DiffFile.LineCounts(added: 0, removed: 0)
            file.newMode = file.oldMode
            return file
        }
        return [
            FileGroup(group: .conflicted, files: conflicts, source: .commits(from: parent, to: id, group: .conflicted)),
            FileGroup(group: nil, files: changed.filter { !conflicted.contains($0.path) }, source: .commit(id)),
        ]
    }

    /// Loads the files and selects the first that shows.
    private func loadFiles(_ list: @escaping () async throws -> [FileGroup]) async {
        patience = Task {
            try await Task.sleep(for: SelectedFile.patience)
            try Task.checkCancellation()
            files = .loading
            selectedFile.wait()
        }
        do {
            let groups = try await list()
            try Task.checkCancellation()
            patience?.cancel()
            files = .loaded(groups)
            readSubmodules(in: groups)
            // A filter that leaves none of them leaves the diff panel its first.
            if let preferredPath, let (file, group) = Self.file(preferredPath, in: groups) {
                select(file, in: group)
            } else if let row = rows(of: groups).firstFile, let file = row.file {
                select(file, in: row.group)
            } else if let first = groups.first(where: { !$0.files.isEmpty }) {
                selectedFile.show(first.files[0], from: first.source)
            } else {
                selectedFile.show(nil, in: nil)
            }
        } catch is CancellationError {
        } catch {
            patience?.cancel()
            files = .failed(String(describing: error))
            selectedFile.show(nil, in: nil)
        }
    }
}
