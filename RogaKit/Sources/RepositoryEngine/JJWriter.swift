import Foundation
import GitCore
import GitRunner

/// What a command that changes the working copy's change takes from it
/// (decision 142).
public enum JJSelection: Sendable, Hashable {
    /// Whole files, by their paths from the top of the workspace.
    case files([String])
    /// One hunk of a modified file. To squash or split it, it's placed on the
    /// parent's version of the file, which is what git's index has in a jj
    /// workspace. To discard it, it's placed on the file on disk.
    case hunk(HunkPatch)
}

/// A change Roga makes through jj in a workspace, each of which is one
/// operation in jj's log (decision 142).
public enum JJEdit: Sendable, Hashable {
    /// Moves the selection into the working copy's parent. The working copy
    /// keeps its change and its description even if nothing's left in it, and
    /// the parent keeps its own description, so jj never asks about them.
    case squash(JJSelection)
    /// Moves everything into the working copy's parent and starts a new change
    /// there, as `jj squash` does. When both have descriptions, the parent's
    /// comes first, then the working copy's, which is where jj's own editor
    /// would start.
    case squashEverything
    /// Splits the selection out of the working copy into a change of its own,
    /// with the message as its description. As in jj, what's selected keeps
    /// the working copy's change ID, and what's left becomes a new working
    /// copy on top of it, which keeps the description.
    case split(JJSelection, message: String)
    /// Takes the selection out of the working copy and off the disk: files go
    /// back to their parent's version, and a hunk comes out of its file.
    case discard(JJSelection)
    /// Takes every file back to its parent's version, as `jj restore` does.
    case discardEverything
    /// Sets the working copy's description.
    case describe(String)
    /// Sets a change's description, by its change ID, as when an agent
    /// describes the change it read, which may no longer be the working copy
    /// by the time it's done (decision 157).
    case describeChange(String, message: String)
    /// Describes the working copy's change and starts a new one on top of it.
    case commit(String)
    /// Starts a new, empty change on top of the working copy's.
    case new
    /// Starts a new, empty change on top of these changes, by their change
    /// IDs, and moves the working copy there.
    case newOn([String])
    /// Moves the working copy to a change, by its change ID, to work in it.
    case edit(String)
    /// Starts a new change on a conflicted one, by its change ID, with the
    /// conflicts written into the files as git writes them, which the diff
    /// panel reads, so that they can be resolved there and squashed into it
    /// (decisions 145 and 153).
    case resolve(String)
    /// Abandons a change, by its change ID. jj moves what's on top of it onto
    /// its parent.
    case abandon(String)
    /// Reverts one operation, whichever workspace ran it, as a new operation.
    case revert(operation: String)
    /// Updates the files of a workspace that another workspace's rewrite left
    /// behind, which jj calls stale.
    case updateStale
    /// Moves every change between a destination and the working copy onto
    /// the destination, with the bookmarks on them, as `jj rebase -b @` does:
    /// onto the trunk from `↓` (decision 148), or onto a change from history
    /// (decision 151). The destination is named as jj reads a revision.
    case rebase(onto: String)
    /// Makes a bookmark here follow its copy on a remote, by their names, so
    /// that every later fetch moves it. jj makes the bookmark here when
    /// there's none, and moves it up when it's behind (decision 148).
    case track(bookmark: String, remote: String)
    /// Deletes a bookmark here, by its name, and leaves its changes where
    /// they are. jj marks the remotes' copies it tracks to be deleted by the
    /// bookmark's next push (decision 151).
    case deleteBookmark(String)
    /// Makes a bookmark on a change, by its name and the change as jj reads
    /// a revision. jj refuses a name that's taken (decision 158).
    case createBookmark(String, at: String)
    /// Points a bookmark here at a change, by its name and the change as jj
    /// reads a revision, whichever way that is from where it was: jj moves
    /// one backwards or sideways with only a warning (decision 158).
    case moveBookmark(String, to: String)
    /// Pushes a bookmark to a remote, by their names, or its deletion once
    /// it's deleted here (decision 151). jj checks that the remote's copy is
    /// where it last saw it, and refuses a change with no description or
    /// with a conflict.
    case push(bookmark: String, remote: String)

    /// jj's arguments, before the selection's.
    var arguments: [String] {
        switch self {
        case .squash: ["squash", "--keep-emptied", "--use-destination-message"]
        case .squashEverything: ["squash"]
        case .split(_, let message): ["split", "--message", message]
        // `jj restore --interactive` has its sides the other way round, so a
        // hunk comes out by editing the working copy's change instead.
        case .discard(.hunk): ["diffedit", "--revision", "@"]
        case .discard(.files), .discardEverything: ["restore"]
        case .describe(let message): ["describe", "--message", message]
        case .describeChange(let change, let message): ["describe", change, "--message", message]
        case .commit(let message): ["commit", "--message", message]
        case .new: ["new"]
        case .newOn(let changes): ["new"] + changes
        case .edit(let change): ["edit", change]
        case .resolve(let change): ["new", change] + JJReader.gitConflictMarkers
        case .abandon(let change): ["abandon", change]
        case .revert(let operation): ["operation", "revert", operation]
        case .updateStale: ["workspace", "update-stale"]
        case .rebase(let destination): ["rebase", "--branch", "@", "--destination", destination]
        case .track(let bookmark, let remote): ["bookmark", "track", Self.pattern(bookmark), "--remote", Self.pattern(remote)]
        case .deleteBookmark(let bookmark): ["bookmark", "delete", Self.pattern(bookmark)]
        case .createBookmark(let bookmark, let change): ["bookmark", "create", Self.name(bookmark), "--revision", change]
        case .moveBookmark(let bookmark, let change): ["bookmark", "set", Self.name(bookmark), "--revision", change]
        case .push(let bookmark, let remote): ["git", "push", "--remote", remote, "--bookmark", "exact:" + bookmark]
        }
    }

    /// A name as jj reads a pattern that matches only that name: as it is,
    /// unless it has something jj's globs or its pattern kinds would read,
    /// which git's names mostly can't have.
    static func pattern(_ name: String) -> String {
        name.contains(where: { "*?[]{}\\:".contains($0) }) ? "exact:" + name : name
    }

    /// A bookmark's name where jj reads one name, as `bookmark create` and
    /// `bookmark set` do, which is as it reads a revision: as it is, unless
    /// it has something else in it, such as `@`, which is then quoted.
    public static func name(_ name: String) -> String {
        NewWorkspace.revision(naming: name)
    }

    var selection: JJSelection? {
        switch self {
        case .squash(let selection), .split(let selection, _), .discard(let selection): selection
        default: nil
        }
    }

    /// What the diff editor does with a hunk: squash and split keep it, and
    /// discarding drops it.
    var editorMode: JJDiffEditor.Mode {
        if case .discard = self { .drop } else { .keep }
    }

    /// The change it rewrites, as a revset, or nil when it rewrites none. jj
    /// rebases whatever is on top of a change it rewrites.
    public var rewritten: String? {
        switch self {
        case .squash, .squashEverything: "@-"
        case .split, .discard, .discardEverything, .describe, .commit: "@"
        case .abandon(let change), .describeChange(let change, _): change
        // What `--branch` moves: the oldest changes the destination doesn't
        // have, and everything on top of them.
        case .rebase(let destination): "roots(\(destination)..@)"
        case .new, .newOn, .edit, .resolve, .revert, .updateStale, .track, .deleteBookmark, .createBookmark, .moveBookmark, .push: nil
        }
    }

    /// jj's arguments as someone would type them in the workspace, for
    /// dialogs, without the diff editor Roga stands in as.
    public var shownArguments: [String] {
        switch selection {
        case .files(let paths): arguments + paths
        case .hunk: arguments + ["--interactive"]
        case nil: arguments
        }
    }

    /// The whole command as someone would type it.
    public var shownCommand: String {
        (["jj"] + shownArguments).map(ShellQuoting.quoted).joined(separator: " ")
    }
}

/// Changes a colocated repository through jj, from one of its workspaces
/// (decision 142).
///
/// Unlike `JJReader`, it runs jj without `--ignore-working-copy`, so jj first
/// records the files on disk in the working copy's change, as it does in a
/// terminal, and afterwards updates them if the change moved.
struct JJWriter: Sendable {
    let jj: JJ
    let programs: Programs
    /// The folder of the workspace jj runs in.
    let workspace: String
    /// The git that applies a hunk while Roga stands in as jj's diff editor.
    let git: String

    /// Makes one change through jj.
    func run(_ edit: JJEdit) async throws {
        var arguments = edit.arguments
        if case .push = edit {
            // jj runs git to push, so it's told the one Roga runs, as `push`
            // explains.
            arguments = Self.gitArguments(git) + arguments
        }
        if case .squashEverything = edit {
            // A squash that empties a change with a description into one with
            // its own asks how to combine them, unless it's told.
            let reader = JJReader(jj: jj, programs: programs, workspace: workspace)
            let source = try await reader.descriptions(of: "@").first ?? ""
            let destination = try await reader.descriptions(of: "@-")
            if destination.count == 1, let message = Self.combinedDescription(destination: destination[0], source: source) {
                arguments += ["--message", message]
            }
        }
        switch edit.selection {
        case nil:
            try await run(arguments)
        case .files(let paths):
            try await run(arguments + ["--"] + paths.map(Self.fileset))
        case .hunk(let hunk):
            // `--tool` makes squash and split ask which hunks to take.
            let editor = try JJDiffEditor(patch: hunk.bytes, mode: edit.editorMode, git: git)
            defer { editor.remove() }
            try await run(arguments + editor.arguments)
        }
        if case .resolve = edit {
            await writeGitConflictMarkers()
        }
    }

    /// Writes git's markers over jj's own in the working copy's conflicted
    /// files (decision 153). Told to use git's markers, `jj new` still only
    /// writes the files that differ from the change it left, so a working
    /// copy that already carried the conflict keeps jj's markers, which
    /// the diff panel can't read. jj reads git's markers back as the same
    /// conflict, so this records no change.
    ///
    /// A file that isn't as jj wrote it stays as it is, and so does one this
    /// fails for: the fix has started either way.
    private func writeGitConflictMarkers() async {
        let reader = JJReader(jj: jj, programs: programs, workspace: workspace)
        guard let paths = try? await reader.conflictedFiles(at: "@") else { return }
        for path in paths {
            guard let jjStyle = try? await reader.conflictedFile(path, at: "@", limit: ConflictCommands.fileLimit, gitMarkers: false),
                  let gitStyle = try? await reader.conflictedFile(path, at: "@", limit: ConflictCommands.fileLimit),
                  gitStyle != jjStyle
            else { continue }
            try? ConflictCommands.write(gitStyle, replacing: jjStyle, at: path, in: workspace)
        }
    }

    /// Records the files on disk in the working copy's change, as jj does
    /// first for most commands, and does nothing else. jj adds no operation
    /// when no file changed, and refuses in a stale workspace.
    func snapshot() async throws {
        try await run(["util", "snapshot"])
    }

    /// Points a bookmark at a commit, making it if there's none. jj refuses to
    /// move one backwards or sideways unless it's allowed.
    func setBookmark(_ name: String, to commit: ObjectID, allowingBackwards: Bool) async throws {
        try await run(["bookmark", "set", JJEdit.name(name), "--revision", commit.description] + (allowingBackwards ? ["--allow-backwards"] : []))
    }

    /// Makes a bookmark at a commit. Unlike `setBookmark`, jj refuses a name
    /// that's taken rather than moving that bookmark (decision 146).
    func createBookmark(_ name: String, at commit: ObjectID) async throws {
        try await run(["bookmark", "create", JJEdit.name(name), "--revision", commit.description])
    }

    /// Makes a workspace next to the one it runs in. jj runs git to make the
    /// workspace's git worktree, so it's told the one Roga runs, as for a
    /// push (decision 146).
    func addWorkspace(_ workspace: NewWorkspace) async throws {
        try await run(Self.gitArguments(git) + workspace.arguments)
    }

    /// Removes a workspace and deletes its folder, once jj has recorded its
    /// files in the working copy's change, which stays in history unless
    /// it's empty. jj also removes the git worktree it made for it, except a
    /// locked one (decision 146).
    func removeWorkspace(_ name: String) async throws {
        try await run(Self.gitArguments(git) + ["workspace", "remove", name])
    }

    /// Fetches from a remote, then writes what moved to git's refs, without
    /// recording the files on disk first, which a fetch has no need of
    /// (decision 148). With `--ignore-working-copy`, jj leaves git's refs as
    /// they were until it next runs without it, and Roga reads branches from
    /// git, so `jj git export` writes them. Neither adds an operation when
    /// nothing changed.
    ///
    /// jj runs git to fetch, so it's told the one Roga runs, as for a push.
    ///
    /// - Parameters:
    ///   - environment: Variables for jj and the git it runs, as the fetch
    ///     Roga runs by itself sets to stop git from asking for anything.
    ///   - priority: How soon the system runs it.
    func fetch(from remote: String, environment: [String: String] = [:], priority: GitCommand.Priority = .normal) async throws {
        let commands = Self.fetchArguments(from: remote)
        try await run(["--ignore-working-copy"] + Self.gitArguments(git) + commands[0], environment: environment, priority: priority)
        try await run(["--ignore-working-copy"] + commands[1], environment: environment, priority: priority)
    }

    /// What a fetch runs, by the arguments after `jj` that someone would type,
    /// for the Fetch button's tooltip too.
    static func fetchArguments(from remote: String) -> [[String]] {
        [["git", "fetch", "--remote", JJEdit.pattern(remote)], ["git", "export"]]
    }

    /// Pushes one bookmark to a remote. jj checks that the remote's copy is
    /// where it last saw it, and refuses a change with no description or with
    /// a conflict.
    ///
    /// jj runs git to push, the first one on the `PATH` unless it's told
    /// which, so it's told the one Roga runs. The first on the `PATH` can be
    /// older than Roga allows, and too old to read the repository at all: a
    /// workspace jj adds makes git's worktrees relative, which git before 2.48
    /// refuses.
    func push(bookmark: String, to remote: String) async throws {
        try await run(.push(bookmark: bookmark, remote: remote))
    }

    /// What tells jj to run a particular git.
    static func gitArguments(_ git: String) -> [String] {
        ["--config", "git.executable-path=" + JJDiffEditor.quoted(git)]
    }

    /// The description of a squash into a change that already has one, or nil
    /// when only one of the two says anything, which jj takes without asking.
    static func combinedDescription(destination: String, source: String) -> String? {
        let destination = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !destination.isEmpty, !source.isEmpty else { return nil }
        return destination + "\n\n" + source
    }

    /// What names a file exactly in jj, from the top of the workspace,
    /// whatever its name has in it.
    static func fileset(_ path: String) -> String {
        var quoted = "root-file:\""
        for scalar in path.unicodeScalars {
            switch scalar {
            case "\"": quoted += "\\\""
            case "\\": quoted += "\\\\"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    quoted += String(format: "\\x%02x", scalar.value)
                } else {
                    quoted.unicodeScalars.append(scalar)
                }
            }
        }
        return quoted + "\""
    }

    /// The arguments every command starts with: nothing meant for a terminal.
    static let ownArguments = ["--no-pager", "--color=never"]

    @discardableResult
    private func run(_ arguments: [String], environment: [String: String] = [:], priority: GitCommand.Priority = .normal) async throws -> (command: ProgramCommand, text: String) {
        var command = ProgramCommand(jj.executable, Self.ownArguments + arguments, in: workspace)
        // jj runs git to fetch and push, and git asks in the window for a
        // credential while someone waits for it, as with git's own commands
        // (decisions 144 and 148).
        command.environment = GitPrompts.environment.merging(environment) { $1 }
        command.priority = priority
        // jj opens an editor for a description it has to ask about, which it
        // can't do here. With this it fails and says why instead.
        command.environment["JJ_EDITOR"] = "/usr/bin/false"
        command.outputLimit = 16 << 20
        let result = try await programs.run(command)
        guard result.succeeded else {
            throw JJError.failed(command, message: result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return (command, result.text)
    }
}

/// The working copy's change as jj recorded it a moment ago, for an agent to
/// describe (decision 157).
public struct JJWorkingCopy: Sendable, Hashable {
    /// Its change ID, in full.
    public var change: String
    public var commit: ObjectID
    /// Its parents' commits. A change on jj's root has the root's, which is
    /// all zeros and isn't in git.
    public var parents: [ObjectID]

    public init(change: String, commit: ObjectID, parents: [ObjectID]) {
        self.change = change
        self.commit = commit
        self.parents = parents
    }
}

extension JJWriter {
    /// The change ID, the commit and the parents' commits, on one line.
    static let workingCopyTemplate = #"change_id ++ " " ++ commit_id ++ " " ++ parents.map(|p| p.commit_id()).join(" ") ++ "\n""#

    /// Records the files on disk in the working copy's change, as any jj
    /// command here does first, and says which change and commit that is now
    /// (decision 157). That's an operation in jj's log only when the files
    /// changed since jj last looked.
    func workingCopy() async throws -> JJWorkingCopy {
        let (command, text) = try await run(["log", "--no-graph", "-r", "@", "-T", Self.workingCopyTemplate])
        let fields = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count >= 2, let commit = ObjectID(hex: fields[1]) else {
            throw JJError.unexpectedOutput(command, text)
        }
        let parents = fields.dropFirst(2).compactMap { ObjectID(hex: $0) }
        guard parents.count == fields.count - 2 else { throw JJError.unexpectedOutput(command, text) }
        return JJWorkingCopy(change: fields[0], commit: commit, parents: parents)
    }
}

/// Roga standing in as jj's diff editor, which is how it picks a hunk for jj
/// (decision 142): jj has nothing like `git apply --cached`.
///
/// jj copies the files the change touches into two folders, left as they
/// were before the change and right as they are in it, and runs the editor
/// with both. What's in the right folder when it exits is what the change
/// keeps, or for `jj squash` and `jj split`, what moves. The editor is a short
/// shell script that `git apply` does the work for, written with its patch and
/// its configuration to a folder of its own for one command, so the user's
/// jj configuration stays as it was.
struct JJDiffEditor {
    enum Mode: String {
        /// The right side becomes the left plus the patch: what's chosen.
        case keep
        /// The patch comes out of the right side.
        case drop
    }

    let folder: URL

    /// What tells jj to use it.
    var arguments: [String] {
        ["--config-file", folder.appending(path: "config.toml").path, "--tool", "roga"]
    }

    init(patch: [UInt8], mode: Mode, git: String) throws {
        let manager = FileManager.default
        folder = manager.temporaryDirectory.appending(path: "roga-jj-\(UUID().uuidString)")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let script = folder.appending(path: "editor.sh")
            let patchFile = folder.appending(path: "hunk.patch")
            try Data(Self.script.utf8).write(to: script)
            try Data(patch).write(to: patchFile)
            let configuration = """
                [ui]
                diff-instructions = false

                [merge-tools.roga]
                program = "/bin/sh"
                edit-args = [\([script.path, mode.rawValue, patchFile.path, git, "$left", "$right"].map(Self.quoted).joined(separator: ", "))]

                """
            try Data(configuration.utf8).write(to: folder.appending(path: "config.toml"))
        } catch {
            remove()
            throw error
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A string as TOML writes one, in double quotes.
    static func quoted(_ text: String) -> String {
        var quoted = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": quoted += "\\\""
            case "\\": quoted += "\\\\"
            case "\n": quoted += "\\n"
            case "\t": quoted += "\\t"
            case "\r": quoted += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    quoted += String(format: "\\u%04X", scalar.value)
                } else {
                    quoted.unicodeScalars.append(scalar)
                }
            }
        }
        return quoted + "\""
    }

    /// jj runs it as `sh editor.sh <mode> <patch> <git> <left> <right>`. It
    /// prints nothing of its own, since jj shows whatever it prints, and it
    /// fails when the patch doesn't apply, which makes jj change nothing.
    static let script = #"""
        set -eu
        PATH=/usr/bin:/bin:$PATH
        mode=$1 patch=$2 git=$3 left=$4 right=$5
        # jj makes both folders side by side, in a folder of its own, and this
        # touches nothing outside them.
        top=$(dirname "$left")
        [ "$top" = "$(dirname "$right")" ] || exit 3
        unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY
        export GIT_CEILING_DIRECTORIES="$top"
        case $mode in
        keep)
            rsync -a --delete "$left/" "$right/"
            chmod -R u+w "$right"
            cd "$right"
            "$git" apply --whitespace=nowarn "$patch"
            ;;
        drop)
            cd "$right"
            "$git" apply --whitespace=nowarn --reverse "$patch"
            ;;
        *)
            exit 2
            ;;
        esac
        """#
}
