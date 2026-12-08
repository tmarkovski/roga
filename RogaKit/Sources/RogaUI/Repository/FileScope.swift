import AgentEngine
import AppKit
import DiffUI
import Foundation
import GitCore
import IconUI
import Observation
import RepositoryEngine
import ThemeUI

/// A file whose history shows in place of all of history: the commits that
/// changed it, following it back through its renames, with the panels under
/// history showing what each changed in it, or who last changed each of its
/// lines. Nothing new opens for it, as nothing does for reviewing a branch
/// (decision 56). Each row of history is a version of the file, so the arrow
/// keys go from one version to the next.
@Observable
final class FileScope {
    /// What the panels under history show of the file.
    enum Showing: Hashable {
        /// What the selected version changed in it, beside the version's commit.
        case diff
        /// Who last changed each of its lines, across the panels.
        case blame
    }

    /// The file's path from the top of the worktree, as it is now.
    let path: String
    var showing: Showing
    /// The commits that changed it, newest first, or nil until they're read.
    private(set) var versions: [FileVersion]?
    /// Whether the worktree has changes to it that aren't committed, which
    /// keeps the row for uncommitted changes at the top of its history.
    private(set) var hasUncommittedChanges = false
    /// Why its history couldn't be read.
    private(set) var problem: String?
    /// Who last changed each line of the version showing.
    let blame: FileBlame

    @ObservationIgnored private let session: RepositorySession
    @ObservationIgnored private let worktree: String
    @ObservationIgnored private(set) var loading: Task<Void, Never>?

    init(path: String, showing: Showing, session: RepositorySession, worktree: String) {
        self.path = path
        self.showing = showing
        self.session = session
        self.worktree = worktree
        blame = FileBlame(session: session, worktree: worktree)
    }

    /// The file's name, without its folder.
    var name: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// The path the file had in its oldest version, when that's another one.
    var firstPath: String? {
        guard let first = versions?.last?.file.path, first != path else { return nil }
        return first
    }

    /// The command that lists the file's history, as the strip over history
    /// shows it.
    var command: String {
        "git log --follow -- \(Self.quoted(path))"
    }

    /// A path as a shell would need it, in single quotes when it has anything
    /// but letters, digits and a few marks.
    static func quoted(_ path: String) -> String {
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-+@"))
        guard path.unicodeScalars.contains(where: { !plain.contains($0) }) else { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Reads the file's history again, and whether it has uncommitted changes,
    /// and says once it has.
    func load(then done: @escaping () -> Void) {
        loading?.cancel()
        loading = Task { [session, worktree, path] in
            async let versions = session.fileVersions(of: path, in: worktree)
            async let changed = session.hasUncommittedChanges(path, in: worktree)
            do {
                let (versions, changed) = try await (versions, changed)
                try Task.checkCancellation()
                if versions != self.versions { self.versions = versions }
                if changed != hasUncommittedChanges { hasUncommittedChanges = changed }
                problem = nil
            } catch is CancellationError {
                return
            } catch {
                self.versions = self.versions ?? []
                problem = String(describing: error)
            }
            done()
        }
    }

    /// Looks again at whether the file has uncommitted changes, after the
    /// worktree's did, and says when that changed.
    func checkUncommittedChanges(then changed: @escaping () -> Void) {
        Task { [session, worktree, path] in
            guard let has = try? await session.hasUncommittedChanges(path, in: worktree), has != hasUncommittedChanges else { return }
            hasUncommittedChanges = has
            changed()
        }
    }

    /// Stops reading, because the file's history isn't showing any more.
    func close() {
        loading?.cancel()
        blame.show(nil)
    }
}

/// Who last changed each line of one version of a file, as `git blame` finds
/// out, with the version's lines, the ones it changed in green.
@Observable
final class FileBlame {
    /// A version of the file: a commit and the file as it changed it, or the
    /// file in the worktree, with what isn't committed.
    struct Version: Hashable {
        /// The commit, or nil for the worktree.
        var commit: ObjectID?
        var file: DiffFile
    }

    private(set) var version: Version?
    /// The version's lines, once they're read.
    private(set) var document: DiffDocument?
    /// The blocks of lines from one commit, as git places them.
    private(set) var blocks: [BlameBlock] = []
    /// What git said about the commits the lines came from, by ID, with the
    /// uncommitted lines' under nil.
    private(set) var commits: [ObjectID?: BlameCommit] = [:]
    /// The ranges of lines git has placed, in the order of their lines.
    private(set) var ranges: [BlameRange] = []
    /// The agents that wrote some of the commits with their authors, by the
    /// commit, from their Co-Authored-By trailers.
    private(set) var agents: [ObjectID: AgentKind] = [:]
    /// Whether git has placed every line.
    private(set) var isComplete = false
    /// Why the version couldn't be shown.
    private(set) var problem: String?
    /// Whether the version is taking a while, which the panel says once it
    /// has been for `SelectedFile.patience`.
    private(set) var isWaiting = false
    /// The row to scroll to the top of the view when the next lines show, or
    /// nil to stay as far down as the text was.
    private(set) var topRow: Int?
    /// The block whose popover is open.
    var selectedBlock: Int?
    /// The commit whose blocks are lit, because the pointer is over its row in
    /// history. The uncommitted lines are lit by `.some(nil)`.
    var litCommit: ObjectID??

    @ObservationIgnored private let session: RepositorySession
    @ObservationIgnored private let worktree: String
    @ObservationIgnored private(set) var loading: Task<Void, Never>?
    @ObservationIgnored private var patience: Task<Void, any Error>?
    /// Reading the messages of the commits found so far for their agents.
    @ObservationIgnored private(set) var findingAgents: Task<Void, Never>?
    @ObservationIgnored private let now = Date()
    /// The code font the lines are shown in, which a test can change.
    @ObservationIgnored var codeFont: () -> CodeFont = { CodeFont.current }
    /// What a block calls its commit: its change in a jj workspace, or its
    /// short hash (decision 143).
    @ObservationIgnored var shortID: (ObjectID) -> String = { String($0.hex.prefix(8)) }
    /// Whether it's a jj workspace's, where lines nobody has committed are
    /// in the working copy (decision 143).
    @ObservationIgnored var isJJ = false

    init(session: RepositorySession, worktree: String) {
        self.session = session
        self.worktree = worktree
    }

    /// Shows a version, or none, and blames it.
    ///
    /// - Parameter topRow: The row to scroll to the top of the view, or nil to
    ///   stay as far down as the text was.
    func show(_ version: Version?, topRow: Int? = nil) {
        guard version != self.version else { return }
        self.version = version
        loading?.cancel()
        patience?.cancel()
        selectedBlock = nil
        guard let version else {
            document = nil
            blocks = []
            ranges = []
            commits = [:]
            isComplete = false
            problem = nil
            isWaiting = false
            return
        }
        patience = Task {
            try await Task.sleep(for: SelectedFile.patience)
            try Task.checkCancellation()
            isWaiting = true
        }
        loading = Task { await load(version, topRow: topRow) }
    }

    /// Reads the version again, as after its file changed in the worktree,
    /// keeping the text where it is.
    func refresh() {
        guard let version else { return }
        self.version = nil
        show(version)
    }

    private func load(_ version: Version, topRow: Int?) async {
        let path = version.file.path
        do {
            let lines = try await session.fileLines(of: version.file, at: version.commit, in: worktree)
            try Task.checkCancellation()
            guard !lines.isBinary else {
                finish(problem: "This is a binary file, so there are no lines to blame.")
                return
            }
            let document = await DiffTextBuilder.document(for: lines, layout: .inline, in: codeFont())
            try Task.checkCancellation()
            patience?.cancel()
            isWaiting = false
            problem = nil
            blocks = []
            ranges = []
            commits = [:]
            isComplete = false
            self.topRow = topRow
            self.document = document
            let rows = document.rowCount
            var known = Set<ObjectID>()
            for try await progress in session.blame(of: path, at: version.commit, in: worktree) {
                try Task.checkCancellation()
                commits = progress.commits
                ranges = progress.ranges.sorted { $0.line < $1.line }
                blocks = Self.blocks(from: progress, rows: rows, now: now, agents: agents, shortID: shortID, isJJ: isJJ)
                isComplete = progress.isComplete
                let found = Set(progress.commits.keys.compactMap(\.self)).subtracting(known)
                if !found.isEmpty {
                    known.formUnion(found)
                    findAgents(among: Array(found))
                }
            }
        } catch is CancellationError {
        } catch {
            finish(problem: String(describing: error))
        }
    }

    /// Where a row's line was in the commit it came from, counting from 1, or
    /// nil until git has placed it.
    func sourceLine(ofRow row: Int) -> Int? {
        let line = row + 1
        var low = 0
        var high = ranges.count
        while low < high {
            let middle = (low + high) / 2
            if ranges[middle].lines.upperBound <= line { low = middle + 1 } else { high = middle }
        }
        guard low < ranges.count, ranges[low].lines.contains(line) else { return nil }
        return ranges[low].sourceLine + line - ranges[low].line
    }

    private func finish(problem: String) {
        patience?.cancel()
        isWaiting = false
        document = nil
        blocks = []
        self.problem = problem
    }

    /// Reads the messages of some commits for the agents that wrote them with
    /// their authors, and marks their blocks.
    private func findAgents(among ids: [ObjectID]) {
        let previous = findingAgents
        findingAgents = Task {
            await previous?.value
            guard let infos = try? await session.commits(ids) else { return }
            var found: [ObjectID: AgentKind] = [:]
            for info in infos.compactMap(\.self) {
                if let agent = Self.agent(in: info.message) { found[info.id] = agent }
            }
            guard !found.isEmpty else { return }
            agents.merge(found) { $1 }
            blocks = blocks.map { block in
                var block = block
                if let commit = block.commit, let agent = agents[commit] { block.mark = Self.mark(of: agent) }
                return block
            }
        }
    }

    /// The agent a commit's message says wrote it with its author, in a
    /// Co-Authored-By trailer, such as Claude.
    static func agent(in message: String) -> AgentKind? {
        for line in message.split(whereSeparator: \.isNewline) {
            let lower = line.lowercased()
            guard lower.hasPrefix("co-authored-by:") else { continue }
            if lower.contains("claude") { return .claude }
            if lower.contains("codex") { return .codex }
        }
        return nil
    }

    /// The mark on a block an agent helped write, which is the agent's icon
    /// (decision 161).
    private static func mark(of agent: AgentKind) -> NSImage? {
        agent.icon.nsImage
    }

    /// How a block of lines nobody has committed is described.
    static let uncommittedTitle = "Not committed yet"
    /// How it's described in a jj workspace, where they're in the working
    /// copy's change (decision 143).
    static let workingCopyTitle = "In the working copy"

    /// Joins the ranges git has placed into blocks of lines from one commit, in
    /// the order of their rows, and works out how old each commit is among the
    /// file's: its place from the newest, in `BlameGutter.ages` steps.
    static func blocks(
        from progress: BlameProgress,
        rows: Int,
        now: Date,
        agents: [ObjectID: AgentKind] = [:],
        shortID: (ObjectID) -> String = { String($0.hex.prefix(8)) },
        isJJ: Bool = false
    ) -> [BlameBlock] {
        let newestFirst = progress.commits.values.filter { $0.id != nil }.sorted { $0.authorTime > $1.authorTime }.compactMap(\.id)
        var age: [ObjectID: Int] = [:]
        for (rank, id) in newestFirst.enumerated() {
            age[id] = newestFirst.count <= 1 ? 0 : rank * BlameBlock.ages / newestFirst.count
        }
        var blocks: [BlameBlock] = []
        for range in progress.ranges.sorted(by: { $0.line < $1.line }) {
            let start = range.line - 1
            let rowRange = max(0, start)..<min(rows, start + range.count)
            guard !rowRange.isEmpty else { continue }
            if let last = blocks.last, last.commit == range.commit, last.rows.upperBound == rowRange.lowerBound {
                blocks[blocks.count - 1].rows = last.rows.lowerBound..<rowRange.upperBound
                continue
            }
            let commit = progress.commits[range.commit]
            if let id = range.commit {
                blocks.append(BlameBlock(
                    rows: rowRange,
                    commit: id,
                    subject: commit?.summary ?? "",
                    date: commit.map { RepositoryModel.format($0.authorTime, now: now) } ?? "",
                    shortID: shortID(id),
                    author: commit?.author ?? "",
                    age: age[id] ?? 0,
                    mark: agents[id].flatMap(mark(of:))
                ))
            } else {
                blocks.append(BlameBlock(rows: rowRange, commit: nil, subject: isJJ ? workingCopyTitle : uncommittedTitle))
            }
        }
        return blocks
    }
}
