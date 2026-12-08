import Foundation
import GitCore
import GitRunner
import Synchronization

/// jj, Jujutsu's command-line tool, which Roga runs to read what only jj knows
/// about a colocated repository (decision 141): its workspaces, the changes no
/// branch points to, its bookmarks' remotes, and its operation log.
///
/// Everything else comes from git, as in any repository, because jj keeps a
/// colocated repository's commits in git's object store and writes each one's
/// change ID and conflict into the commit itself (`CommitInfo`).
///
/// Every command runs with `--ignore-working-copy`. Without it jj would first
/// snapshot the working copy and import git's refs, and each of those is an
/// operation in the user's log. With it, jj only reads what its last operation
/// recorded, so it doesn't see a branch git made since then until jj next runs,
/// and Roga reads branches from git for that reason. `--at-op=@` is no
/// substitute: jj 0.48 imports git's refs with it.
public struct JJ: Sendable, Hashable {
    /// The path of the program that was found.
    public var executable: String
    public var version: JJVersion

    public init(executable: String, version: JJVersion) {
        self.executable = executable
        self.version = version
    }

    /// The oldest jj Roga reads, which is the one its templates were checked
    /// against. jj changes its commands between releases until 1.0, so a newer
    /// minimum is safer than an older one that was never tried.
    public static let minimumVersion = JJVersion(major: 0, minor: 48, patch: 0)

    /// Where jj is installed when the login shell's `PATH` doesn't have it:
    /// Homebrew's folders and Cargo's.
    public static func wellKnownPaths(home: String) -> [String] {
        GitInstallation.homebrewDirectories.map { $0 + "/jj" } + [home + "/.cargo/bin/jj"]
    }

    /// What looking for jj found.
    public enum Lookup: Sendable, Hashable {
        case found(JJ)
        /// jj is there, but older than `minimumVersion`.
        case tooOld(path: String, version: JJVersion)
        /// No jj, or none that said which version it is.
        case notFound
    }

    /// Finds the first jj in `searchPath` or the well-known paths, and checks its
    /// version. The answer for each search path is kept for as long as Roga
    /// runs, because every repository's session asks.
    public static func find(searchPath: String, programs: Programs, home: String = NSHomeDirectory()) async -> Lookup {
        let task = lookups.withLock { tasks in
            if let task = tasks[searchPath] { return task }
            let task = Task { await look(searchPath: searchPath, programs: programs, home: home) }
            tasks[searchPath] = task
            return task
        }
        return await task.value
    }

    private static let lookups = Mutex<[String: Task<Lookup, Never>]>([:])

    @concurrent
    static func look(searchPath: String, programs: Programs, home: String) async -> Lookup {
        let candidates = ExecutableSearch.candidates(named: ["jj"], searchPath: searchPath, wellKnown: wellKnownPaths(home: home))
        guard let path = candidates.first else { return .notFound }
        var command = ProgramCommand(path, ["--version"])
        command.timeout = .seconds(5)
        guard let result = try? await programs.run(command), result.succeeded,
              let version = JJVersion(versionOutput: result.text)
        else { return .notFound }
        guard version >= minimumVersion else { return .tooOld(path: path, version: version) }
        return .found(JJ(executable: path, version: version))
    }
}

/// jj's version, as `jj --version` prints it.
public struct JJVersion: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Reads `jj 0.48.0`, which a build from source follows with a `-` and the
    /// commit it was built from.
    public init?(versionOutput: String) {
        let words = versionOutput.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2, words[0] == "jj" else { return nil }
        let numbers = words[1].prefix { $0 != "-" && $0 != "+" }.split(separator: ".").map { Int($0) }
        guard numbers.count == 3, let major = numbers[0], let minor = numbers[1], let patch = numbers[2] else { return nil }
        self.init(major: major, minor: minor, patch: patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: JJVersion, rhs: JJVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

public enum JJError: Error, Sendable, Hashable, CustomStringConvertible {
    /// jj exited with a status other than 0. The message is what it printed.
    case failed(ProgramCommand, message: String)
    /// jj printed something Roga didn't expect.
    case unexpectedOutput(ProgramCommand, String)

    public var description: String {
        switch self {
        case .failed(_, let message):
            message.isEmpty ? "jj failed." : message
        case .unexpectedOutput(let command, let output):
            "\(command) printed something unexpected: \(output.prefix(200).debugDescription)."
        }
    }

    /// Whether jj refused because the workspace it ran in is stale: another
    /// workspace moved its working copy, but not its files, and jj won't run
    /// there until they're updated. Roga can't always tell that ahead of
    /// time, so it goes by jj's refusal too (decision 152).
    public var saysWorkingCopyIsStale: Bool {
        guard case .failed(_, let message) = self else { return false }
        return message.contains("The working copy is stale")
    }
}

/// How a session reaches jj: it looks for jj the first time it needs it, with
/// the same `PATH` and command log as git.
struct JJAccess: Sendable {
    let searchPath: String
    let programs: Programs

    func lookup() async -> JJ.Lookup {
        await JJ.find(searchPath: searchPath, programs: programs)
    }

    /// A reader for the workspace at `folder`, or nil without a jj Roga can run.
    func reader(in folder: String) async -> JJReader? {
        guard case .found(let jj) = await lookup() else { return nil }
        return JJReader(jj: jj, programs: programs, workspace: folder)
    }

    /// A writer for the workspace at `folder` (decision 142).
    ///
    /// - Parameter git: The git that applies a hunk inside jj's diff editor.
    /// - Throws: `JJUnavailable` without a jj Roga can run.
    func writer(in folder: String, git: String) async throws -> JJWriter {
        switch await lookup() {
        case .found(let jj): JJWriter(jj: jj, programs: programs, workspace: folder, git: git)
        case .tooOld(_, let version): throw JJUnavailable.tooOld(version)
        case .notFound: throw JJUnavailable.notFound
        }
    }
}

/// Why Roga can't change a jj workspace through jj.
public enum JJUnavailable: Error, Sendable, Hashable, CustomStringConvertible {
    case notFound
    case tooOld(JJVersion)

    public var description: String {
        switch self {
        case .notFound: "Roga can't find jj. Install it, or add the folder it's in to your PATH."
        case .tooOld(let version): "jj \(version) is too old. Roga needs jj \(JJ.minimumVersion) or later."
        }
    }
}

/// Reads a colocated repository with jj, from one of its workspaces.
struct JJReader: Sendable {
    let jj: JJ
    let programs: Programs
    /// The folder of the workspace jj runs in.
    let workspace: String

    /// What jj knows that git doesn't, at its last operation. The commands
    /// run at once, and each takes a few tens of milliseconds.
    @concurrent
    func state() async throws -> JJState {
        async let workspaces = run(["workspace", "list", "-T", JJStateParser.workspaceTemplate])
        async let heads = run(["log", "--no-graph", "-r", "visible_heads()", "-T", #"commit_id ++ "\n""#])
        async let bookmarks = self.bookmarks()
        // The changes `jj log` shows by default, which are the ones people work
        // on, with the part of each change ID that's enough to name it, and
        // whether jj lets it be rewritten. These take in every change it does,
        // since they include `ancestors(immutable_heads().., 2)`.
        async let changes = run(["log", "--no-graph", "-r", "builtin_log()", "-T", JJStateParser.logTemplate])
        // The newest changes besides, for the stress on their change IDs'
        // prefixes, which jj works out for any change (decision 159). History
        // waits for these commands, and the limit keeps this one within a
        // tenth of a second of the rest in a large repository.
        async let newest = run(["log", "--no-graph", "--limit", String(Self.prefixLimit), "-r", "all() ~ root()", "-T", JJStateParser.logTemplate])
        // What jj won't rewrite starts here and runs through every ancestor.
        async let immutableHeads = run(["log", "--no-graph", "-r", "immutable_heads()", "-T", #"commit_id ++ "\n""#])
        // The conflicted changes that can still be rewritten (decision 145).
        // jj checks each of `mutable()`, which is what hasn't been pushed to
        // the main bookmark, rather than all of history.
        async let conflicts = run(["log", "--no-graph", "-r", "mutable() & conflicts()", "-T", JJStateParser.conflictTemplate])
        async let trunk = trunk()
        var listed = try JJStateParser.workspaces(try await workspaces.text, command: try await workspaces.command)
        // Read with the rest, so that whether each workspace is stale comes
        // from one look, rather than from a list of worktrees git read at
        // another moment.
        for index in listed.indices {
            listed[index].head = JJWorkspace.gitHead(inWorktree: listed[index].root)
        }
        return JJState(
            workspaces: listed,
            visibleHeads: JJStateParser.commitIDs(try await heads.text),
            bookmarks: try await bookmarks,
            // Where both have a change, they agree.
            shortestPrefixes: JJStateParser.prefixLengths(try await newest.text)
                .merging(JJStateParser.prefixLengths(try await changes.text)) { _, inDefaultLog in inDefaultLog },
            mutable: JJStateParser.mutable(try await changes.text),
            immutableHeads: JJStateParser.commitIDs(try await immutableHeads.text),
            conflicts: JJConflictStacks(try JJStateParser.conflicts(try await conflicts.text, command: try await conflicts.command)),
            trunk: await trunk
        )
    }

    /// Every bookmark, with each remote's copy of it and, for the copies it
    /// tracks, how far apart the two are (decision 150).
    @concurrent
    func bookmarks() async throws -> [JJBookmark] {
        let result = try await run(["bookmark", "list", "--all-remotes", "-T", JJStateParser.bookmarkTemplate])
        return try JJStateParser.bookmarks(result.text, command: result.command)
    }

    /// The most changes ↓ counts (decision 148).
    static let trunkLimit = 10_000

    /// How many of the newest changes history stresses the prefixes of, past
    /// those `jj log` shows by default (decision 159). jj took 0.16 seconds
    /// for 10,000 in a repository of 200,000 commits, 0.09 more than the
    /// other commands history waits for, and 0.01 more in Roga's own, of
    /// about 650.
    static let prefixLimit = 10_000

    /// The trunk, and the changes it has that this workspace's working copy
    /// doesn't, or nil when the folder isn't a workspace or jj has no trunk
    /// (decision 148). It's nil too when jj can't say, as with a `trunk()` the
    /// user's config breaks, which leaves ↓ off rather than history unread.
    @concurrent
    func trunk() async -> JJTrunk? {
        guard RepositoryLocation.isJJWorkspace(workspace),
              let result = try? await run(["log", "--no-graph", "--limit", String(Self.trunkLimit), "-r", "trunk() | (@..trunk())", "-T", JJStateParser.trunkTemplate])
        else { return nil }
        return try? JJStateParser.trunk(result.text, command: result.command)
    }

    /// The files a change has conflicts in, by their paths from the top of
    /// the workspace (decision 145). The revision is a commit's hash, or `@`
    /// for the working copy.
    @concurrent
    func conflictedFiles(at revision: String) async throws -> [String] {
        let result = try await run(["file", "list", "-r", revision, "-T", #"if(conflict, json(path) ++ "\n")"#])
        return try result.text.split(separator: "\n").map { line in
            guard let path = try? JSONDecoder().decode(String.self, from: Data(line.utf8)) else {
                throw JJError.unexpectedOutput(result.command, String(line))
            }
            return path
        }
    }

    /// How many changes conflict under the working copy, leaving out the
    /// working copy itself while it's an empty change with no description,
    /// which only carries its parent's conflict, as of jj's last operation
    /// (decision 145). It counts every conflicted change jj can still rewrite
    /// that the working copy is on.
    @concurrent
    func conflictedChangesUnderWorkingCopy() async throws -> Int {
        let revset = #"(::@ & mutable() & conflicts()) ~ (@ & empty() & description(exact:""))"#
        let result = try await run(["log", "--no-graph", "-r", revset, "-T", #"commit_id ++ "\n""#])
        return result.text.split(separator: "\n").count
    }

    /// A file of a change with its conflicts written out as git writes them,
    /// between `<<<<<<<`, `|||||||`, `=======` and `>>>>>>>`, each followed
    /// by jj's name for that side, as in `ypkrswqy 65f14849 "Main changes c"
    /// (rebase destination)`. That's the style the diff panel reads.
    ///
    /// Without git's markers, it's in the style jj is set to write, as jj
    /// writes the file on disk.
    @concurrent
    func conflictedFile(_ path: String, at revision: String, limit: Int, gitMarkers: Bool = true) async throws -> [UInt8] {
        var command = ProgramCommand(
            jj.executable,
            Self.readOnlyArguments + ["--repository", workspace, "file", "show", "-r", revision]
                + (gitMarkers ? Self.gitConflictMarkers : []) + ["--", JJWriter.fileset(path)],
            in: workspace
        )
        command.timeout = .seconds(20)
        command.outputLimit = limit
        let result = try await programs.run(command)
        guard result.succeeded else {
            throw JJError.failed(command, message: result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result.output
    }

    /// What has jj write conflicts as git does, which Roga reads, rather than
    /// in its own style, which shows one side as a diff.
    static let gitConflictMarkers = ["--config", "ui.conflict-marker-style=git"]

    /// Every workspace, without the rest of `state()`.
    @concurrent
    func workspaces() async throws -> [JJWorkspace] {
        let result = try await run(["workspace", "list", "-T", JJStateParser.workspaceTemplate])
        return try JJStateParser.workspaces(result.text, command: result.command)
    }

    /// What a workspace made from here would start on, named as people know
    /// each change: by its first bookmark here, or else by its change ID's
    /// first eight letters, in the order jj lists them. jj picks with its
    /// `revsets.workspace-add` setting, evaluated in this workspace
    /// (decision 146).
    @concurrent
    func workspaceStart() async throws -> [String] {
        let setting = try? await run(["config", "get", "revsets.workspace-add"]).text.trimmingCharacters(in: .whitespacesAndNewlines)
        let revset = setting.flatMap { $0.isEmpty ? nil : $0 } ?? Self.workspaceStartRevset
        let result = try await run(["log", "--no-graph", "-r", revset, "-T", JJStateParser.workspaceStartTemplate])
        return try JJStateParser.workspaceStart(result.text, command: result.command)
    }

    /// jj's own `revsets.workspace-add`, for a jj that has none.
    static let workspaceStartRevset = "heads(::@ & immutable())"

    /// The newest `limit` operations, newest first.
    @concurrent
    func operations(limit: Int) async throws -> [JJOperation] {
        let result = try await run(["operation", "log", "--no-graph", "--limit", String(limit), "-T", #"json(self) ++ "\n""#])
        return try JJStateParser.operations(result.text, command: result.command)
    }

    /// The descriptions of the commits a revset names, newest first, one for
    /// each.
    @concurrent
    func descriptions(of revset: String) async throws -> [String] {
        let result = try await run(["log", "--no-graph", "-r", revset, "-T", #"json(description) ++ "\n""#])
        return try result.text.split(separator: "\n").map { line in
            guard let description = try? JSONDecoder().decode(String.self, from: Data(line.utf8)) else {
                throw JJError.unexpectedOutput(result.command, String(line))
            }
            return description
        }
    }

    /// The other workspaces whose working copies a rewrite of `revision` would
    /// move, by name. jj rebases what's on top of a change it rewrites, and a
    /// workspace whose working copy moves that way is stale until it's updated:
    /// jj refuses to run there until then (decision 142).
    @concurrent
    func workspacesMoved(byRewriting revision: String) async throws -> [JJWorkspaceFolder] {
        let result = try await run([
            "log", "--no-graph", "-r", "descendants(\(revision)) & working_copies()",
            "-T", #"working_copies.map(|w| "{\"name\":" ++ json(w.name()) ++ ",\"root\":" ++ json(w.root()) ++ "}").join("\n") ++ "\n""#,
        ])
        let own = try await workspaceName()
        var workspaces: [JJWorkspaceFolder] = []
        for line in result.text.split(separator: "\n") {
            guard let workspace = try? JSONDecoder().decode(JJWorkspaceFolder.self, from: Data(line.utf8)) else {
                throw JJError.unexpectedOutput(result.command, String(line))
            }
            if workspace.name != own, !workspaces.contains(where: { $0.name == workspace.name }) { workspaces.append(workspace) }
        }
        return workspaces.sorted { $0.name < $1.name }
    }

    /// Who jj makes changes as here, and how it signs them: its own
    /// `user.*` and `signing.*`, which it doesn't take from git's config.
    /// jj lists one name or all of them, and all of them is one command.
    @concurrent
    func identity() async throws -> CommitIdentity {
        async let settings = run(["config", "list", "--include-overridden", "-T", JJStateParser.configTemplate])
        // Where `jj config set --user` writes, which may not be there yet. jj
        // prints one file for each that `JJ_CONFIG` names, and writes to the
        // first.
        async let userConfig = try? run(["config", "path", "--user"])
        let userFile = await userConfig?.text.split(separator: "\n").first.map(String.init)
        let result = try await settings
        return try JJStateParser.identity(result.text, userConfig: userFile, command: result.command)
    }

    /// What jj's `signing.backends` settings say, by their keys, such as
    /// `signing.backends.ssh.program` (decision 162). jj only warns when
    /// none are set.
    func programSettings() async throws -> [String: String] {
        let result = try await run(["config", "list", "-T", JJStateParser.configTemplate, "signing.backends"])
        return try JJStateParser.settings(result.text, command: result.command)
    }

    /// Writes each change to jj's config, in order, stopping at the first
    /// one jj refuses (decision 162). Neither `jj config set` nor `jj config
    /// unset` touches a change, so they run as reading does, without a
    /// snapshot or an operation. A change that unsets what isn't set does
    /// nothing, rather than failing.
    ///
    /// - Throws: `JJError` when jj refuses, which says why.
    func changeConfig(_ changes: [CommitIdentityCommands.Change]) async throws {
        for change in changes {
            do {
                _ = try await run(change.arguments)
            } catch JJError.failed(_, let message) where change.action == .unset && message.contains("doesn't exist") {
                continue
            }
        }
    }

    /// The name of the workspace jj runs in.
    private func workspaceName() async throws -> String? {
        JJState(workspaces: try await workspaces()).workspace(at: workspace)?.name
    }

    /// The arguments every command starts with: no snapshot and no import of
    /// git's refs, so that reading adds nothing to the operation log, and
    /// nothing meant for a terminal.
    static let readOnlyArguments = ["--ignore-working-copy", "--no-pager", "--color=never"]

    private func run(_ arguments: [String]) async throws -> (command: ProgramCommand, text: String) {
        var command = ProgramCommand(jj.executable, Self.readOnlyArguments + ["--repository", workspace] + arguments, in: workspace)
        command.timeout = .seconds(20)
        command.outputLimit = 64 << 20
        let result = try await programs.run(command)
        guard result.succeeded else {
            throw JJError.failed(command, message: result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return (command, result.text)
    }
}
