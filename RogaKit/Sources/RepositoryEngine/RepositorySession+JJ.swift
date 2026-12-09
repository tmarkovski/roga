import Foundation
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
    /// Whether the bookmark is a new one, made where `move` says, which jj
    /// refuses to do with a name that's taken (decision 146).
    public var createsBookmark: Bool

    public init(bookmark: String, remote: String, move: Move? = nil, createsBookmark: Bool = false) {
        self.bookmark = bookmark
        self.remote = remote
        self.move = move
        self.createsBookmark = createsBookmark
    }

    /// The commands as someone would type them in the workspace, by their
    /// arguments after `jj`.
    public var shownArguments: [[String]] {
        var commands: [[String]] = []
        if let move {
            let revision = String(move.commit.hex.prefix(12))
            commands.append(createsBookmark
                ? ["bookmark", "create", JJEdit.name(bookmark), "-r", revision]
                : ["bookmark", "set", JJEdit.name(bookmark), "-r", revision] + (move.isBackwards ? ["--allow-backwards"] : []))
        }
        commands.append(["git", "push", "--remote", remote, "-b", bookmark])
        return commands
    }

    /// The commands as someone would type them in the workspace, for the
    /// push's menu and dialogs.
    public var shownCommands: [String] {
        shownArguments.map { (["jj"] + $0).map(ShellQuoting.quoted).joined(separator: " ") }
    }
}

/// A new jj workspace, which goes next to the workspace jj runs in
/// (decision 146).
public struct NewWorkspace: Sendable, Hashable {
    public var name: String
    /// What its working copy starts on, as jj reads a revision, or nil for
    /// where jj's `revsets.workspace-add` setting says. From a git worktree
    /// it's that worktree's branch (decision 147).
    public var revision: String?

    public init(name: String, revision: String? = nil) {
        self.name = name
        self.revision = revision
    }

    /// A branch's name as jj reads it in a revision: as it is when it's
    /// made of letters, digits and `_ / . + -` and ends in a letter, digit
    /// or `_`, and otherwise quoted. jj reads `@` as naming a remote, and a
    /// trailing `-` or `+` as a parent or a child.
    public static func revision(naming name: String) -> String {
        let scalars = name.unicodeScalars
        let isPlain = !scalars.isEmpty && scalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "_/.+-".unicodeScalars.contains($0)) }
            && scalars.last.map { CharacterSet.alphanumerics.contains($0) || $0 == "_" } == true
            && !name.hasPrefix("-") && !name.hasPrefix(".") && !name.contains("..")
        if isPlain { return name }
        return "\"" + name.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") + "\""
    }

    /// Its folder, from the workspace jj runs in, named as a new worktree's
    /// is, with a branch's slashes turned into dashes.
    public var folder: String {
        "../" + name.replacing("/", with: "-")
    }

    /// jj's arguments. Without `-r`, jj starts the working copy where its
    /// `revsets.workspace-add` setting says.
    public var arguments: [String] {
        ["workspace", "add", "--name", name] + (revision.map { ["-r", $0] } ?? []) + [folder]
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

    /// What the working copy's change in a jj workspace changes, cut down for
    /// an agent to describe, and the change's ID (decision 157). jj first
    /// records the files on disk in the change, new ones included, as
    /// Describe would, and git reads the change from its parent. A change on
    /// more than one parent is read from the first.
    @concurrent
    public nonisolated func jjWorkingCopyChanges(in worktree: String, budget: Int = 32_000) async throws -> (change: String, changes: StagedChanges) {
        let workingCopy = try await jjWriter(in: worktree).workingCopy()
        let format = location.format
        // jj's root commit is all zeros, which git has no tree for.
        let base = workingCopy.parents.first.flatMap { $0.hex.allSatisfy { $0 == "0" } ? nil : $0 } ?? format.emptyTree
        let changes = try await StagedChanges.load(from: base, to: workingCopy.commit, in: worktree, budget: budget, git: git)
        return (workingCopy.change, changes)
    }

    /// The other workspaces whose working copies an edit would leave stale,
    /// as of jj's last operation. jj rebases what's on top of a change it
    /// rewrites, and refuses to run in a workspace whose working copy moved
    /// that way until it's updated.
    @concurrent
    public nonisolated func workspacesLeftStale(by edit: JJEdit, in worktree: String) async throws -> [JJWorkspaceFolder] {
        guard let revision = edit.rewritten, let reader = await jjAccess?.reader(in: worktree) else { return [] }
        return try await reader.workspacesMoved(byRewriting: revision)
    }

    /// Records the files on disk in each of these workspaces, before an edit
    /// elsewhere moves their working copies, and returns the ones it
    /// recorded (decision 163). Updating a workspace afterwards would
    /// otherwise put any file jj hadn't recorded into the change as it was
    /// before the edit, which then has two versions, and take it off the
    /// disk. A workspace that's already stale, whose folder is gone, or where
    /// jj fails is left out.
    @concurrent
    public nonisolated func recordFiles(in workspaces: [JJWorkspaceFolder]) async -> [JJWorkspaceFolder] {
        var recorded: [JJWorkspaceFolder] = []
        for workspace in workspaces where FileManager.default.fileExists(atPath: workspace.root) {
            do {
                try await jjWriter(in: workspace.root).snapshot()
                recorded.append(workspace)
            } catch {
                continue
            }
        }
        return recorded
    }

    /// Updates the files in each of these workspaces once an edit elsewhere
    /// has moved their working copies, so that jj runs there again
    /// (decision 163). jj changes nothing in a workspace that isn't stale. A
    /// workspace jj can't update stays stale, and its own window says so.
    @concurrent
    public nonisolated func updateFiles(in workspaces: [JJWorkspaceFolder]) async {
        for workspace in workspaces {
            try? await jjWriter(in: workspace.root).run(.updateStale)
        }
    }

    /// The files a conflicted change has conflicts in, by their paths, or
    /// nil without a jj Roga can run (decision 145).
    @concurrent
    public nonisolated func jjConflictedFiles(in commit: ObjectID, worktree: String) async throws -> [String]? {
        guard let reader = await jjAccess?.reader(in: worktree) else { return nil }
        return try await reader.conflictedFiles(at: commit.hex)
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
        return try await reader.conflictedFile(path, at: commit.hex, limit: ConflictCommands.fileLimit)
    }

    /// Makes a jj workspace next to the workspace jj runs in for a command
    /// started from `worktree`, and returns its folder (decision 146).
    ///
    /// - Throws: `JJError` when jj refuses, as for a name another workspace
    ///   has, or `JJUnavailable` without a jj Roga can run.
    @concurrent
    public nonisolated func create(_ workspace: NewWorkspace, from worktree: String) async throws -> String {
        let folder = try await jjFolder(from: worktree)
        try await jjWriter(in: folder).addWorkspace(workspace)
        return ((folder as NSString).appendingPathComponent(workspace.folder) as NSString).standardizingPath
    }

    /// Names what a workspace made from `worktree` would start on, as in
    /// `main`, or nil when jj can't say (decision 146).
    @concurrent
    public nonisolated func newWorkspaceStart(from worktree: String) async -> [String]? {
        guard let folder = try? await jjFolder(from: worktree), let reader = await jjAccess?.reader(in: folder) else { return nil }
        return try? await reader.workspaceStart()
    }

    /// The workspace jj runs in for a command started from `worktree`: that
    /// worktree when it's a jj workspace, and otherwise the repository's
    /// first, whose folder holds `.jj/repo` (decision 146). A git worktree
    /// made on its own has no `.jj`, and jj run there would find the one in
    /// a folder above it, if any.
    nonisolated func jjFolder(from worktree: String) async throws -> String {
        if RepositoryLocation.isJJWorkspace(worktree) { return worktree }
        if let first = try await worktrees().first(where: { !$0.isBare && RepositoryLocation.isJJWorkspace($0.path) }) {
            return first.path
        }
        return (location.commonDirectory as NSString).deletingLastPathComponent
    }

    nonisolated func jjWriter(in worktree: String) async throws -> JJWriter {
        guard let jjAccess else { throw JJUnavailable.notFound }
        return try await jjAccess.writer(in: worktree, git: git.installation.executable)
    }
}
