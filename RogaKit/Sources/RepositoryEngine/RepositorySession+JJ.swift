import GitCore
import GitRunner

/// A push of one bookmark through jj, which can move it first (decision 142).
public struct JJPush: Sendable, Hashable {
    /// Where the bookmark moves before it's pushed.
    public struct Move: Sendable, Hashable {
        public var commit: ObjectID
        /// Whether that's behind or beside where it is, which jj only does when
        /// it's told it may.
        public var isBackwards: Bool

        public init(commit: ObjectID, isBackwards: Bool = false) {
            self.commit = commit
            self.isBackwards = isBackwards
        }
    }

    public var bookmark: String
    public var remote: String
    public var move: Move?

    public init(bookmark: String, remote: String, move: Move? = nil) {
        self.bookmark = bookmark
        self.remote = remote
        self.move = move
    }

    /// The commands as someone would type them in the workspace, for the
    /// push's menu and dialogs.
    public var shownCommands: [String] {
        var commands: [[String]] = []
        if let move {
            commands.append(["jj", "bookmark", "set", bookmark, "-r", String(move.commit.hex.prefix(12))] + (move.isBackwards ? ["--allow-backwards"] : []))
        }
        commands.append(["jj", "git", "push", "--remote", remote, "-b", bookmark])
        return commands.map { $0.map(ShellQuoting.quoted).joined(separator: " ") }
    }
}

/// Changing a jj workspace through jj (decision 142).
extension RepositorySession {
    /// Makes one change through jj in a jj workspace.
    ///
    /// - Throws: `JJError` when jj refuses, which changes nothing, or
    ///   `JJUnavailable` without a jj Roga can run.
    @concurrent
    public nonisolated func run(_ edit: JJEdit, in worktree: String) async throws {
        try await jjWriter(in: worktree).run(edit)
    }

    /// The other workspaces whose working copies an edit would leave stale,
    /// by name, as of jj's last operation. jj rebases what's on top of a
    /// change it rewrites, and refuses to run in a workspace whose working
    /// copy moved that way until it's updated.
    @concurrent
    public nonisolated func workspacesLeftStale(by edit: JJEdit, in worktree: String) async throws -> [String] {
        guard let revision = edit.rewritten, let reader = await jjAccess?.reader(in: worktree) else { return [] }
        return try await reader.workspacesMoved(byRewriting: revision)
    }

    /// The files a conflicted change has conflicts in, by their paths, or
    /// nil without a jj Roga can run (decision 145).
    @concurrent
    public nonisolated func jjConflictedFiles(in commit: ObjectID, worktree: String) async throws -> [String]? {
        guard let reader = await jjAccess?.reader(in: worktree) else { return nil }
        return try await reader.conflictedFiles(in: commit)
    }

    /// How many changes conflict under a jj workspace's working copy, for the
    /// sidebar and the tabs, or nil without a jj Roga can run (decision 145).
    @concurrent
    public nonisolated func jjConflictedChanges(in worktree: String) async throws -> Int? {
        guard let reader = await jjAccess?.reader(in: worktree) else { return nil }
        return try await reader.conflictedChangesUnderWorkingCopy()
    }

    /// A conflicted file of a change, with its conflicts written out between
    /// git's markers, which the diff panel reads (decision 145).
    ///
    /// - Throws: `JJUnavailable` without a jj Roga can run.
    @concurrent
    public nonisolated func jjConflictedFile(_ path: String, in commit: ObjectID, worktree: String) async throws -> [UInt8] {
        guard let reader = await jjAccess?.reader(in: worktree) else { throw JJUnavailable.notFound }
        return try await reader.conflictedFile(path, in: commit, limit: ConflictCommands.fileLimit)
    }

    nonisolated func jjWriter(in worktree: String) async throws -> JJWriter {
        guard let jjAccess else { throw JJUnavailable.notFound }
        return try await jjAccess.writer(in: worktree, git: git.installation.executable)
    }
}
