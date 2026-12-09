import Foundation
import GitCore
import GitRunner

/// What jj knows about a colocated repository that git doesn't, as of jj's
/// last operation (decision 141).
public struct JJState: Sendable, Hashable {
    /// Every workspace, in jj's order, which is by name.
    public var workspaces: [JJWorkspace]
    /// The commits jj shows that have no visible children. Some of these have
    /// no branch pointing to them, so git can't list them.
    public var visibleHeads: [ObjectID]
    /// Every bookmark, by name, with its copies on each remote.
    public var bookmarks: [JJBookmark]
    /// How many letters of each change ID are enough to name it, as jj works
    /// it out, by their commits: for the changes `jj log` shows by default,
    /// which jj counts within first, so their prefixes stay short, and for
    /// the newest of the rest, whose prefixes are a little longer (decision
    /// 159).
    public var shortestPrefixes: [ObjectID: Int]
    /// The changes jj lets be rewritten, by their commits, which are the ones
    /// history's menu offers to edit (decision 149). They're read with
    /// `shortestPrefixes`, since the changes `jj log` shows by default hold
    /// every one of them.
    public var mutable: Set<ObjectID>
    /// The commits whose ancestors jj won't rewrite, with them, as its
    /// `immutable_heads()` names them: the trunk, tags, and remotes'
    /// bookmarks nothing tracks, unless the user's config says otherwise.
    /// History draws those changes as diamonds (decision 159).
    public var immutableHeads: [ObjectID]
    /// jj's newest operations when this was read, by ID, as its op heads
    /// folder lists them, which every operation changes. An operation that
    /// moves no ref git has, such as describing the working copy, says it
    /// changed this way (decision 142).
    public var operationHeads: [String]
    /// The changes jj recorded with a conflict that can still be rewritten,
    /// and where each one's conflict starts (decision 145).
    public var conflicts: JJConflictStacks
    /// The trunk, and the changes it has that the working copy of the
    /// workspace this was read in doesn't, for ↓ there, or nil outside a
    /// workspace or when jj has no trunk (decision 148).
    public var trunk: JJTrunk?

    public init(
        workspaces: [JJWorkspace] = [],
        visibleHeads: [ObjectID] = [],
        bookmarks: [JJBookmark] = [],
        shortestPrefixes: [ObjectID: Int] = [:],
        mutable: Set<ObjectID> = [],
        immutableHeads: [ObjectID] = [],
        operationHeads: [String] = [],
        conflicts: JJConflictStacks = JJConflictStacks(),
        trunk: JJTrunk? = nil
    ) {
        self.workspaces = workspaces
        self.visibleHeads = visibleHeads
        self.bookmarks = bookmarks
        self.shortestPrefixes = shortestPrefixes
        self.mutable = mutable
        self.immutableHeads = immutableHeads
        self.operationHeads = operationHeads
        self.conflicts = conflicts
        self.trunk = trunk
    }

    /// jj's newest operations, by ID, from its folder beside the git
    /// directory, which takes no jj to read. Concurrent operations leave more
    /// than one until jj next runs.
    public static func operationHeads(inRepository folder: String) -> [String] {
        let heads = (try? FileManager.default.contentsOfDirectory(atPath: folder + "/op_heads/heads")) ?? []
        return heads.filter { !$0.hasPrefix(".") }.sorted()
    }

    /// The workspaces whose working copies are at `commit`, by name.
    public func workspaces(at commit: ObjectID) -> [JJWorkspace] {
        workspaces.filter { $0.workingCopy == commit }
    }

    /// The workspace whose folder is `folder`, compared as real paths, since
    /// git and jj can spell a folder differently, as with `/private/tmp`.
    public func workspace(at folder: String) -> JJWorkspace? {
        let real = ExecutableSearch.realPath(folder)
        return workspaces.first { $0.root == folder || ExecutableSearch.realPath($0.root) == real }
    }

    /// The commits history starts from besides git's refs and `HEAD`: every
    /// visible head, but not the working copy of the workspace at `folder`.
    /// That one's files are on disk, so the uncommitted row stands for it, and
    /// jj's copy of it is only as new as jj's last snapshot. Another workspace's
    /// working copy that folds into its parent's row is left out too, and its
    /// parents start history in its place.
    public func extraTips(besidesWorkspaceAt folder: String) -> [ObjectID] {
        let own = workspace(at: folder)?.workingCopy
        var tips: [ObjectID] = []
        for head in visibleHeads where head != own {
            if let folded = workspaces.first(where: { $0.workingCopy == head && $0.foldsIntoParent }) {
                tips += folded.parents.filter { !tips.contains($0) }
            } else if !tips.contains(head) {
                tips.append(head)
            }
        }
        return tips
    }

    /// The commit whose row in history has `workspace`'s badge: its working
    /// copy's, or its parent's when the working copy folds into that row,
    /// which is when it changes nothing, says nothing and has no children, as
    /// a workspace that's just been made or committed has.
    public func shownCommit(of workspace: JJWorkspace) -> ObjectID? {
        guard workspace.foldsIntoParent, visibleHeads.contains(workspace.workingCopy) else { return workspace.workingCopy }
        return workspace.parents.first
    }
}

/// A jj workspace by its name and its folder, as `jj log` names the
/// workspaces whose working copies a change is.
public struct JJWorkspaceFolder: Sendable, Hashable, Decodable {
    public var name: String
    public var root: String

    public init(name: String, root: String) {
        self.name = name
        self.root = root
    }
}

/// One of a repository's jj workspaces. Since jj 0.46 each one in a colocated
/// repository is also a git worktree, with a detached `HEAD` at the working
/// copy's parent.
public struct JJWorkspace: Sendable, Hashable {
    public var name: String
    /// Its folder.
    public var root: String
    /// The commit that holds its working copy, `@`, as of jj's last snapshot.
    public var workingCopy: ObjectID
    public var change: ChangeID?
    /// The working copy's parents, leaving out jj's root commit, which git
    /// doesn't have.
    public var parents: [ObjectID]
    /// Those of its parents that jj won't rewrite, such as a commit already
    /// on the trunk (decision 148).
    public var immutableParents: Set<ObjectID>
    /// The working copy's description, which is empty until someone writes one.
    public var description: String
    /// Whether the working copy changes nothing from its parent.
    public var isEmpty: Bool
    /// The commit git's `HEAD` names in its folder, read with the rest of the
    /// state, which jj leaves at the working copy's parent as of the last time
    /// it updated the files there. Nil when it wasn't read.
    public var head: ObjectID?

    public init(
        name: String,
        root: String,
        workingCopy: ObjectID,
        change: ChangeID?,
        parents: [ObjectID],
        immutableParents: Set<ObjectID> = [],
        description: String,
        isEmpty: Bool,
        head: ObjectID? = nil
    ) {
        self.name = name
        self.root = root
        self.workingCopy = workingCopy
        self.change = change
        self.parents = parents
        self.immutableParents = immutableParents
        self.description = description
        self.isEmpty = isEmpty
        self.head = head
    }

    /// Whether another workspace rewrote the change the working copy is on,
    /// which leaves it stale: jj moved the working copy, but not the files,
    /// and refuses to run here until they're updated (decision 142). git's
    /// `HEAD` there is then no longer the working copy's parent.
    public var isStale: Bool {
        guard let head, let parent = parents.first else { return false }
        return head != parent
    }

    /// The commit git's `HEAD` names in the worktree at `folder`, read from
    /// its file without running git, or nil when it names a branch or can't
    /// be read. A linked worktree's `.git` is a file that leads to its own
    /// folder in the repository's git directory, by a relative path once jj
    /// has added a workspace.
    public static func gitHead(inWorktree folder: String) -> ObjectID? {
        let dotGit = folder + "/.git"
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isFolder) else { return nil }
        var gitDirectory = dotGit
        if !isFolder.boolValue {
            guard let text = try? String(contentsOfFile: dotGit, encoding: .utf8),
                  let line = text.split(whereSeparator: \.isNewline).first, line.hasPrefix("gitdir:")
            else { return nil }
            let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            gitDirectory = path.hasPrefix("/") ? path : (folder as NSString).appendingPathComponent(path)
        }
        guard let head = try? String(contentsOfFile: gitDirectory + "/HEAD", encoding: .utf8) else { return nil }
        return ObjectID(hex: head.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The description's first line, or empty when there's none.
    public var subject: String {
        description.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }

    /// Whether the working copy changes nothing and has no description, so
    /// that history shows its workspace on its parent's row rather than give it
    /// a row of its own that says nothing, as long as nothing's on top of it.
    /// Its folder's files can have changed since jj's last snapshot, which only
    /// the workspace's own row can show.
    public var foldsIntoParent: Bool {
        isEmpty && description.isEmpty
    }
}

/// A jj bookmark: where it points here, and its copies on remotes.
public struct JJBookmark: Sendable, Hashable {
    public var name: String
    /// Where it points here: one commit, more than one when it moved here and
    /// somewhere else at once, which jj calls a conflict, or none when it was
    /// deleted here.
    public var targets: [ObjectID]
    /// Its copies on remotes, leaving out jj's `git` remote, which stands for
    /// the colocated repository's own branches.
    public var remotes: [Remote]

    public struct Remote: Sendable, Hashable {
        public var name: String
        public var targets: [ObjectID]
        /// Whether the bookmark here follows this copy, so that a fetch moves it
        /// and a push updates it. An untracked copy was fetched, and that's all.
        public var isTracked: Bool
        /// For a tracked copy, how many commits the bookmark here has that
        /// the copy doesn't, as jj counts them, or nil for an untracked one.
        public var ahead: Int?
        /// For a tracked copy, how many commits it has that the bookmark here
        /// doesn't, or nil for an untracked one.
        public var behind: Int?

        public init(name: String, targets: [ObjectID], isTracked: Bool, ahead: Int? = nil, behind: Int? = nil) {
            self.name = name
            self.targets = targets
            self.isTracked = isTracked
            self.ahead = ahead
            self.behind = behind
        }
    }

    public init(name: String, targets: [ObjectID], remotes: [Remote]) {
        self.name = name
        self.targets = targets
        self.remotes = remotes
    }

    public var isConflicted: Bool { targets.count > 1 }

    /// Deleted here while a remote still has it, so the next push deletes it
    /// there.
    public var isDeletedHere: Bool { targets.isEmpty && remotes.contains(where: \.isTracked) }
}

/// jj's trunk, `trunk()`, which is the main bookmark on the main remote unless
/// the user's config says otherwise, and the changes it has that a working
/// copy doesn't, which ↓ rebases the working copy onto (decision 148).
public struct JJTrunk: Sendable, Hashable {
    public var commit: ObjectID
    /// Its name as jj writes it, as in `main@origin`, or nil when no remote's
    /// bookmark is on it.
    public var name: String?
    /// It as jj reads a revision, for the rebase: its remote's bookmark, or
    /// its commit ID when it has none.
    public var revision: String
    /// The changes it has that the working copy doesn't, newest first, as
    /// many as jj was asked for.
    public var missing: [ObjectID]
    /// Whether it has the working copy, as once a pull request with the
    /// working copy's change merges. Rebasing then moves nothing, so ↓ starts
    /// a new change on it instead (decision 148).
    public var hasWorkingCopy: Bool

    public init(commit: ObjectID, name: String?, revision: String, missing: [ObjectID], hasWorkingCopy: Bool = false) {
        self.commit = commit
        self.name = name
        self.revision = revision
        self.missing = missing
        self.hasWorkingCopy = hasWorkingCopy
    }

    /// The names jj's own `trunk()` looks for, in its order, which pick the
    /// trunk's name when more than one remote's bookmark is on it.
    static let usualNames = ["main", "master", "trunk"]
    static let usualRemotes = ["origin", "upstream"]

    /// Names it after the remote bookmark on it that jj's own `trunk()` would
    /// pick, or else the first.
    init(commit: ObjectID, bookmarks: [(name: String, remote: String)], missing: [ObjectID], hasWorkingCopy: Bool = false) {
        let picked = bookmarks.min { left, right in
            func rank(_ bookmark: (name: String, remote: String)) -> Int {
                let name = Self.usualNames.firstIndex(of: bookmark.name) ?? Self.usualNames.count
                let remote = Self.usualRemotes.firstIndex(of: bookmark.remote) ?? Self.usualRemotes.count
                return remote * (Self.usualNames.count + 1) + name
            }
            return rank(left) < rank(right)
        }
        self.init(
            commit: commit,
            name: picked.map { $0.name + "@" + $0.remote },
            revision: picked.map { NewWorkspace.revision(naming: $0.name) + "@" + NewWorkspace.revision(naming: $0.remote) } ?? commit.hex,
            missing: missing,
            hasWorkingCopy: hasWorkingCopy
        )
    }
}

/// One entry in jj's operation log.
public struct JJOperation: Sendable, Hashable, Identifiable {
    public var id: String
    public var started: Date
    public var ended: Date
    /// What jj says the operation did, such as `new empty commit`.
    public var description: String
    /// The command that ran it, as jj recorded it, when it recorded one.
    public var command: String?
    /// The workspace it ran in, which says which agent ran it when each agent
    /// has a workspace.
    public var workspace: String?
    /// Whether it only recorded the files on disk, which jj does before most
    /// commands.
    public var isSnapshot: Bool
    /// The operations it came after, by ID: one, or more where concurrent
    /// operations were merged.
    public var parents: [String]

    public init(id: String, started: Date, ended: Date, description: String, command: String?, workspace: String?, isSnapshot: Bool, parents: [String] = []) {
        self.id = id
        self.started = started
        self.ended = ended
        self.description = description
        self.command = command
        self.workspace = workspace
        self.isSnapshot = isSnapshot
        self.parents = parents
    }

    /// What one command recorded, told from the operation jj was at before
    /// it ran and its newest few after (decision 154).
    public enum Made: Sendable, Equatable {
        /// Nothing but the files on disk, if they'd changed.
        case nothing
        /// This operation.
        case operation(String)
        /// Something else ran meanwhile, such as an agent in this workspace,
        /// so its operations can't be told apart from the command's.
        case unclear
    }

    /// What one command recorded. Before most commands, jj records the files
    /// on disk in an operation of its own when they've changed, and that's
    /// left out, since the files were changed before the command ran. Any
    /// other operation between the two makes it unclear.
    public static func made(after before: String, newest: [JJOperation]) -> Made {
        guard let latest = newest.first else { return .unclear }
        if latest.id == before { return .nothing }
        let snapshot = newest.first { $0.id == latest.parents.first && $0.isSnapshot && $0.parents == [before] }
        guard latest.parents == [before] || (latest.parents.count == 1 && snapshot != nil) else { return .unclear }
        return latest.isSnapshot ? .nothing : .operation(latest.id)
    }
}

/// Reads what jj prints with the templates Roga gives it: JSON on each line,
/// which is output meant for machines (ARCHITECTURE.md).
enum JJStateParser {
    /// Each workspace as one JSON object: its name, folder, whether its
    /// working copy is empty, the working copy's commit as jj writes a
    /// commit in JSON, and which of its parents are immutable.
    static let workspaceTemplate = #""{\"name\":" ++ json(name) ++ ",\"root\":" ++ json(self.root()) ++ ",\"empty\":" ++ json(target.empty()) ++ ",\"target\":" ++ json(target) ++ ",\"immutableParents\":[" ++ target.parents().filter(|p| p.immutable()).map(|p| json(p.commit_id())).join(",") ++ "]}\n""#

    private struct WorkspaceLine: Decodable {
        var name: String
        var root: String
        var empty: Bool
        var target: CommitLine
        var immutableParents: [String]?
    }

    private struct CommitLine: Decodable {
        var commit_id: String
        var parents: [String]
        var change_id: String
        var description: String
    }

    private struct BookmarkLine: Decodable {
        var name: String
        var remote: String?
        var target: [String?]
        var tracking_target: [String?]?
    }

    /// A line of `bookmarkTemplate`: the bookmark as jj writes it in JSON,
    /// and for a remote's copy it tracks, how far apart the two are.
    private struct BookmarkListLine: Decodable {
        var ref: BookmarkLine
        var ahead: Int?
        var behind: Int?
    }

    /// Lists each bookmark, then each remote's copy of it, with jj's counts
    /// for the copies it tracks (decision 150). jj counts from the copy's
    /// side, so its `tracking_behind_count` is what the bookmark here has
    /// that the copy doesn't. Only a tracked copy has counts, since jj fails
    /// on an untracked one and on a bookmark here.
    static let bookmarkTemplate = #""{\"ref\":" ++ json(self) ++ if(remote && tracked, ",\"ahead\":" ++ tracking_behind_count.lower() ++ ",\"behind\":" ++ tracking_ahead_count.lower()) ++ "}\n""#

    private struct OperationLine: Decodable {
        struct Time: Decodable {
            var start: String
            var end: String
        }

        var id: String
        var time: Time
        var description: String
        var workspace_name: String?
        var is_snapshot: Bool?
        var attributes: [String: String]?
        var parents: [String]?
    }

    static func workspaces(_ text: String, command: ProgramCommand) throws -> [JJWorkspace] {
        try lines(text, as: WorkspaceLine.self, command: command).map { line in
            guard let workingCopy = ObjectID(hex: line.target.commit_id) else {
                throw JJError.unexpectedOutput(command, line.target.commit_id)
            }
            return JJWorkspace(
                name: line.name,
                root: line.root,
                workingCopy: workingCopy,
                change: ChangeID(line.target.change_id),
                // jj's root commit, which every other commit descends from, is
                // all zeros, and git has no such commit.
                parents: line.target.parents.filter { !$0.allSatisfy { $0 == "0" } }.compactMap { ObjectID(hex: $0) },
                immutableParents: Set((line.immutableParents ?? []).compactMap { ObjectID(hex: $0) }),
                description: line.target.description,
                isEmpty: line.empty
            )
        }
    }

    /// Each conflicted change on a line of its own: its commit ID, its change
    /// ID and its parents' commit IDs, with tabs between them and spaces
    /// between the parents.
    static let conflictTemplate = #"commit_id ++ "\t" ++ change_id ++ "\t" ++ parents.map(|p| p.commit_id()).join(" ") ++ "\n""#

    static func conflicts(_ text: String, command: ProgramCommand) throws -> [JJConflictedChange] {
        try text.split(separator: "\n").map { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 3, let commit = ObjectID(hex: parts[0]) else {
                throw JJError.unexpectedOutput(command, String(line))
            }
            return JJConflictedChange(
                commit: commit,
                change: ChangeID(parts[1]),
                parents: parts[2].split(separator: " ").filter { !$0.allSatisfy { $0 == "0" } }.compactMap { ObjectID(hex: $0) }
            )
        }
    }

    /// Each change a new workspace would start on, on a line of its own: its
    /// change ID's first eight letters, a tab, and its bookmarks here with
    /// spaces between them, which no bookmark's name has (decision 146).
    static let workspaceStartTemplate = #"change_id.shortest(8) ++ "\t" ++ local_bookmarks.map(|b| b.name()).join(" ") ++ "\n""#

    /// Names each change by its first bookmark, or by its change ID when it
    /// has none.
    static func workspaceStart(_ text: String, command: ProgramCommand) throws -> [String] {
        try text.split(separator: "\n").map { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 2, ChangeID(parts[0]) != nil else {
                throw JJError.unexpectedOutput(command, String(line))
            }
            return String(parts[1].split(separator: " ").first ?? parts[0])
        }
    }

    /// The trunk and each change it has that the working copy doesn't, on a
    /// line each: its commit ID, a tab, 1 when the working copy has it and 0
    /// when it doesn't, a tab, 1 when it has the working copy and 0 when it
    /// doesn't, a tab, and its remotes' bookmarks as a JSON array of
    /// `[name, remote]` pairs (decision 148). jj works out each revset once
    /// for the whole log.
    static let trunkTemplate = #"commit_id ++ "\t" ++ if(self.contained_in("::@"), "1", "0") ++ "\t" ++ if(self.contained_in("@::"), "1", "0") ++ "\t[" ++ remote_bookmarks.map(|b| "[" ++ json(b.name()) ++ "," ++ json(b.remote()) ++ "]").join(",") ++ "]\n""#

    /// Reads `trunk() | (@..trunk())` with `trunkTemplate`. The trunk comes
    /// first, since it's the only change there with no children there. It's
    /// nil when jj has no trunk, which it then says is its root commit.
    static func trunk(_ text: String, command: ProgramCommand) throws -> JJTrunk? {
        var trunk: (commit: ObjectID, bookmarks: [(name: String, remote: String)], hasWorkingCopy: Bool)?
        var missing: [ObjectID] = []
        let flags: Set<Substring> = ["0", "1"]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count == 4, let commit = ObjectID(hex: parts[0]), flags.contains(parts[1]), flags.contains(parts[2]),
                  let pairs = try? JSONDecoder().decode([[String]].self, from: Data(parts[3].utf8)), pairs.allSatisfy({ $0.count == 2 })
            else { throw JJError.unexpectedOutput(command, String(line)) }
            if trunk == nil {
                guard !parts[0].allSatisfy({ $0 == "0" }) else { return nil }
                // jj's `git` remote is the colocated repository's own branch.
                trunk = (commit, pairs.filter { $0[1] != "git" }.map { (name: $0[0], remote: $0[1]) }, parts[2] == "1")
            }
            if parts[1] == "0" { missing.append(commit) }
        }
        return trunk.map { JJTrunk(commit: $0.commit, bookmarks: $0.bookmarks, missing: missing, hasWorkingCopy: $0.hasWorkingCopy) }
    }

    /// One commit ID on each line.
    static func commitIDs(_ text: String) -> [ObjectID] {
        text.split(separator: "\n").compactMap { ObjectID(hex: $0) }
    }

    /// Each change's commit ID, its change ID's shortest prefix, and whether
    /// jj lets it be rewritten.
    static let logTemplate = #"commit_id ++ "\t" ++ change_id.shortest().prefix() ++ "\t" ++ if(immutable, "immutable", "mutable") ++ "\n""#

    /// A commit ID and its change ID's shortest prefix on each line, with a tab
    /// between them, from `logTemplate`.
    static func prefixLengths(_ text: String) -> [ObjectID: Int] {
        var lengths: [ObjectID: Int] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count >= 2, let id = ObjectID(hex: parts[0]), ChangeID(parts[1]) != nil else { continue }
            lengths[id] = parts[1].count
        }
        return lengths
    }

    /// The commits `logTemplate` says jj lets be rewritten.
    static func mutable(_ text: String) -> Set<ObjectID> {
        var commits: Set<ObjectID> = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 3, parts[2] == "mutable", let id = ObjectID(hex: parts[0]) else { continue }
            commits.insert(id)
        }
        return commits
    }

    static func bookmarks(_ text: String, command: ProgramCommand) throws -> [JJBookmark] {
        var order: [String] = []
        var byName: [String: JJBookmark] = [:]
        for listed in try lines(text, as: BookmarkListLine.self, command: command) {
            let line = listed.ref
            if byName[line.name] == nil {
                order.append(line.name)
                byName[line.name] = JJBookmark(name: line.name, targets: [], remotes: [])
            }
            // A conflicted target is where it moved to and from in turn, as in
            // [to, from, to], so only every other one is where it is.
            let targets = line.target.enumerated().compactMap { index, hex in
                index.isMultiple(of: 2) ? hex.flatMap { ObjectID(hex: $0) } : nil
            }
            switch line.remote {
            case nil:
                byName[line.name]!.targets = targets
            case "git":
                // The colocated repository's own branch, which git lists.
                continue
            case let remote?:
                byName[line.name]!.remotes.append(.init(
                    name: remote,
                    targets: targets,
                    isTracked: line.tracking_target != nil,
                    ahead: listed.ahead,
                    behind: listed.behind
                ))
            }
        }
        return order.map { byName[$0]! }
    }

    static func operations(_ text: String, command: ProgramCommand) throws -> [JJOperation] {
        try lines(text, as: OperationLine.self, command: command).map { line in
            guard let started = date(line.time.start), let ended = date(line.time.end) else {
                throw JJError.unexpectedOutput(command, line.time.start)
            }
            return JJOperation(
                id: line.id,
                started: started,
                ended: ended,
                description: line.description,
                command: line.attributes?["args"],
                workspace: line.workspace_name,
                isSnapshot: line.is_snapshot ?? false,
                parents: line.parents ?? []
            )
        }
    }

    /// Each of jj's settings as one JSON object: its name, its value, where
    /// jj found it, and whether a later place sets it again.
    static let configTemplate = #""{\"name\":" ++ json(name) ++ ",\"value\":" ++ json(value) ++ ",\"source\":" ++ json(source) ++ ",\"path\":" ++ json(path) ++ ",\"overridden\":" ++ json(overridden) ++ "}\n""#

    private struct ConfigLine: Decodable {
        var name: String
        /// The value when it's a string, as a name and an email are.
        var value: String?
        /// `user`, `repo`, `workspace`, `env`, `cli` or `default`.
        var source: String
        var path: String?
        /// Whether a later place sets it again, with `--include-overridden`.
        var overridden: Bool

        private enum CodingKeys: String, CodingKey {
            case name, value, source, path, overridden
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            value = try? container.decode(String.self, forKey: .value)
            source = try container.decode(String.self, forKey: .source)
            path = try container.decodeIfPresent(String.self, forKey: .path)
            overridden = try container.decodeIfPresent(Bool.self, forKey: .overridden) ?? false
        }
    }

    /// Who jj makes changes as and how it signs them, from `jj config list
    /// --include-overridden` with `configTemplate`, which lists only what's
    /// set. What the user config says on its own comes too, for Use Global.
    ///
    /// - Parameter userConfig: The file `jj config set --user` writes to.
    static func identity(_ text: String, userConfig: String?, command: ProgramCommand) throws -> CommitIdentity {
        var identity = CommitIdentity(maker: .jj(userConfig: userConfig))
        var user = CommitIdentity(maker: .jj(userConfig: userConfig))
        for line in try lines(text, as: ConfigLine.self, command: command) {
            let setting = CommitIdentity.Setting(line.value, origin: origin(line.source, path: line.path))
            if !line.overridden { identity.set(line.name, to: setting) }
            if line.source == "user" { user.set(line.name, to: setting) }
        }
        identity.maker = .jj(userConfig: userConfig, user: user)
        return identity
    }

    /// The string settings a config list names, by their keys in lowercase.
    static func settings(_ text: String, command: ProgramCommand) throws -> [String: String] {
        var settings: [String: String] = [:]
        for line in try lines(text, as: ConfigLine.self, command: command) where !line.overridden {
            if let value = line.value, !value.isEmpty { settings[line.name.lowercased()] = value }
        }
        return settings
    }

    /// Where jj found a setting, as the place git has that's most like it.
    static func origin(_ source: String, path: String?) -> ConfigOrigin {
        let scope: ConfigOrigin.Scope = switch source {
        case "user": .global
        case "repo": .local
        case "workspace": .worktree
        case "env", "cli": .command
        default: .unknown
        }
        return ConfigOrigin(scope: scope, file: path)
    }

    private static func lines<Line: Decodable>(_ text: String, as type: Line.Type, command: ProgramCommand) throws -> [Line] {
        let decoder = JSONDecoder()
        return try text.split(separator: "\n").map { line in
            do {
                return try decoder.decode(Line.self, from: Data(line.utf8))
            } catch {
                throw JJError.unexpectedOutput(command, String(line))
            }
        }
    }

    /// Reads jj's times, such as `2026-12-06T20:01:10.38-05:00`, which have
    /// between none and nine digits after the seconds. The digits are read
    /// apart, because `ISO8601DateFormatter` only reads up to three.
    static func date(_ text: String) -> Date? {
        guard let dot = text.firstIndex(of: ".") else { return ISO8601DateFormatter().date(from: text) }
        let digits = text[text.index(after: dot)...].prefix(while: \.isNumber)
        guard !digits.isEmpty, let whole = ISO8601DateFormatter().date(from: String(text[..<dot] + text[digits.endIndex...])),
              let fraction = Double("0." + digits)
        else { return nil }
        return whole.addingTimeInterval(fraction)
    }
}

private extension CommitIdentity {
    /// Takes one of jj's settings, when it's one the identity has.
    mutating func set(_ name: String, to setting: Setting) {
        switch name {
        case "user.name": self.name = setting
        case "user.email": email = setting
        case "signing.key": signingKey = setting
        case "signing.behavior": signsCommits = setting
        case "signing.backend": signingFormat = setting
        default: break
        }
    }
}
