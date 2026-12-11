import Darwin
import Foundation

/// `roga worktree create|remove`, which the `roga-jj-workspaces` plugin's
/// `WorktreeCreate` and `WorktreeRemove` hooks run (decision 160).
///
/// Claude Code hands a session's worktree to these hooks in place of its own
/// `git worktree add`. Roga turns the plugin on only in repositories jj
/// shares, so each session there gets a jj workspace of its own, which jj
/// also makes a git worktree, instead of a git worktree jj doesn't know about.
///
/// Claude Code reads the new folder from the last line on standard output,
/// so jj's and git's own output goes to standard error. A failure exits with
/// status 1 and says why on standard error, which Claude Code shows. Claude
/// Code doesn't fall back to its own worktree after that.
///
/// The launcher passes the git and jj Roga runs in `ROGA_GIT` and `ROGA_JJ`.
/// Without them the hook looks in `PATH` and where Homebrew and Cargo put
/// them, as Roga does.
public enum WorktreeHook {
    /// Whether the helper was run as `roga worktree …`.
    public static func isAsked(arguments: [String] = CommandLine.arguments) -> Bool {
        arguments.count > 1 && arguments[1] == "worktree"
    }

    /// Runs the hook with this process's arguments, environment and standard
    /// input, prints the folder for `create`, and exits. It never returns.
    public static func main() -> Never {
        let arguments = Array(CommandLine.arguments.dropFirst(2))
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let outcome = run(arguments: arguments, input: input, environment: ProcessInfo.processInfo.environment) { text in
            FileHandle.standardError.write(Data(text.utf8))
        }
        switch outcome {
        case .created(let folder):
            FileHandle.standardOutput.write(Data((folder + "\n").utf8))
            exit(0)
        case .removed:
            exit(0)
        case .failed(let message):
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }

    /// What a run did, for tests.
    enum Outcome: Hashable {
        /// A workspace is at this folder, made now or by an earlier session
        /// of the same name.
        case created(String)
        /// The folder is gone, and so is jj's or git's record of it.
        case removed
        case failed(String)
    }

    /// Everything `main` does, with what it reads passed in.
    ///
    /// - Parameter log: Gets jj's and git's output, for standard error.
    static func run(arguments: [String], input: Data, environment: [String: String], log: (String) -> Void = { _ in }) -> Outcome {
        let payload = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] ?? [:]
        let tools = Tools(environment: environment)
        switch arguments {
        case ["create"]:
            guard let name = payload["name"] as? String, !name.isEmpty else { return .failed("The hook's input has no name.") }
            guard let start = environment["CLAUDE_PROJECT_DIR"].flatMap({ $0.isEmpty ? nil : $0 }) ?? payload["cwd"] as? String else {
                return .failed("The hook's input has no folder to start from.")
            }
            return create(name: name, from: start, tools: tools, environment: environment, log: log)
        case ["remove"]:
            guard let path = payload["worktree_path"] as? String, path.hasPrefix("/") else {
                return .failed("The hook's input has no worktree_path.")
            }
            return remove(path, tools: tools, environment: environment, log: log)
        default:
            return .failed("Usage: roga worktree create|remove, with the hook's JSON on standard input.")
        }
    }

    // MARK: - Creating

    /// Makes the workspace `.claude/worktrees/<name>` in the repository's
    /// main folder, where Claude Code would have made its worktree. jj runs
    /// in the workspace the session started in, so the new one starts where
    /// jj's `revsets.workspace-add` says, from there: usually `main`, so the
    /// two share no change either one could rewrite (decision 146).
    ///
    /// When the folder is already a workspace of the repository, as when a
    /// session of the same name made it before, it's used again, as Claude
    /// Code does with its own worktrees.
    static func create(name: String, from start: String, tools: Tools, environment: [String: String], log: (String) -> Void) -> Outcome {
        guard let folderName = folderName(for: name) else {
            return .failed("\"\(name)\" can't be a workspace's name. Use letters, digits, dots, dashes and underscores.")
        }
        let repository: Repository
        switch Repository.find(from: start, tools: tools, environment: environment) {
        case .success(let found): repository = found
        case .failure(let failure): return .failed(failure.message)
        }
        guard let jj = tools.jj else {
            return .failed("Can't find jj. Install jj 0.48 or later, or turn jj workspaces off in this repository with `\(turnOffCommand)`.")
        }
        let folder = repository.worktreesFolder + "/" + folderName
        if FileManager.default.fileExists(atPath: folder) {
            let resolved = realPath(folder) ?? folder
            if isDirectory(resolved + "/.jj"), repository.workspace(at: resolved, jj: jj, environment: environment) != nil {
                return .created(resolved)
            }
            return .failed("\(folder) already exists, and it isn't one of this repository's jj workspaces.")
        }
        if let failure = repository.ignoreWorktrees(tools: tools, environment: environment) {
            return .failed(failure)
        }
        do {
            try FileManager.default.createDirectory(atPath: repository.worktreesFolder, withIntermediateDirectories: true)
        } catch {
            return .failed("Couldn't make \(repository.worktreesFolder): \(error.localizedDescription)")
        }
        let added = Command.run(
            jj,
            ["-R", repository.workspace(holding: start, tools: tools, environment: environment)]
                + tools.jjGitArguments + ["workspace", "add", "--name", folderName, folder],
            environment: environment
        )
        log(added.output + added.error)
        guard added.succeeded else {
            return .failed("jj couldn't add the workspace: " + added.said)
        }
        return .created(realPath(folder) ?? folder)
    }

    /// The workspace's name and folder, from Claude Code's name for the
    /// session: a branch-like name's slashes become dashes, as a new
    /// worktree's folder does in Roga (decision 146). Anything that can't be
    /// a folder's name or one of jj's is refused.
    static func folderName(for name: String) -> String? {
        let folder = name.replacing("/", with: "-")
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._+-")
        guard let first = folder.first, first.isLetter || first.isNumber,
              folder.allSatisfy({ allowed.contains($0) }), !folder.contains(".."), folder.count <= 200
        else { return nil }
        return folder
    }

    // MARK: - Removing

    /// Removes a workspace this hook made. jj first records the files in its
    /// folder in the working copy's change, which stays in the repository
    /// unless it's empty, and then deletes the folder and the git worktree
    /// it made (decision 146). A stale workspace is updated first, since jj
    /// won't record its files otherwise (decision 152).
    ///
    /// A folder that isn't a jj workspace, such as a worktree Claude Code
    /// made before the plugin was on, goes through `git worktree remove`,
    /// which refuses when it holds changes nobody committed. Nothing outside
    /// a `.claude/worktrees` folder is ever removed.
    static func remove(_ path: String, tools: Tools, environment: [String: String], log: (String) -> Void) -> Outcome {
        let exists = FileManager.default.fileExists(atPath: path)
        let folder = exists ? realPath(path) ?? path : (path as NSString).standardizingPath
        let worktrees = (folder as NSString).deletingLastPathComponent
        let main = ((worktrees as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        guard (worktrees as NSString).lastPathComponent == "worktrees",
              ((worktrees as NSString).deletingLastPathComponent as NSString).lastPathComponent == ".claude"
        else {
            return .failed("Won't remove \(folder), which isn't in a .claude/worktrees folder.")
        }
        let isJJ = isDirectory(main + "/.jj")

        if !exists {
            // Someone deleted the folder already, so only the records of it go.
            if isJJ, let jj = tools.jj, let name = Repository(main: main).workspace(at: folder, jj: jj, environment: environment) {
                let forgot = Command.run(jj, ["-R", main, "workspace", "forget", name], environment: environment)
                log(forgot.output + forgot.error)
                guard forgot.succeeded else { return .failed("jj couldn't forget the workspace: " + forgot.said) }
            }
            let pruned = Command.run(tools.git, ["-C", main, "worktree", "prune"], environment: environment)
            log(pruned.output + pruned.error)
            return .removed
        }

        guard isJJ, isDirectory(folder + "/.jj") else {
            let removed = Command.run(tools.git, ["-C", main, "worktree", "remove", folder], environment: environment)
            log(removed.output + removed.error)
            return removed.succeeded ? .removed : .failed("git kept the worktree: " + removed.said)
        }
        guard let jj = tools.jj else {
            return .failed("Can't find jj, so the workspace at \(folder) stays.")
        }
        let name = Repository(main: main).workspace(at: folder, jj: jj, environment: environment) ?? (folder as NSString).lastPathComponent
        let updated = Command.run(jj, ["-R", folder] + tools.jjGitArguments + ["workspace", "update-stale"], environment: environment)
        log(updated.output + updated.error)
        let removed = Command.run(jj, ["-R", folder] + tools.jjGitArguments + ["workspace", "remove", name], environment: environment)
        log(removed.output + removed.error)
        guard removed.succeeded else {
            return .failed("jj kept the workspace at \(folder): " + removed.said)
        }
        // jj leaves git's entry for a locked worktree, and only two --force
        // get past a lock.
        let listed = Command.run(tools.git, ["-C", main, "worktree", "list", "--porcelain"], environment: environment)
        if listed.output.split(separator: "\n").contains(Substring("worktree " + folder)) {
            let forced = Command.run(tools.git, ["-C", main, "worktree", "remove", "--force", "--force", folder], environment: environment)
            log(forced.output + forced.error)
        }
        return .removed
    }

    // MARK: - The repository

    /// The command that turns the plugin off in a repository, for the
    /// messages that suggest it.
    static let turnOffCommand = "claude plugin uninstall roga-jj-workspaces@roga --scope local"

    /// A repository jj shares, by its main folder: the one that holds the
    /// git directory every worktree shares, and jj's repository beside it.
    struct Repository: Hashable {
        var main: String

        var worktreesFolder: String { main + "/.claude/worktrees" }

        struct Failure: Error {
            var message: String
        }

        /// The repository a folder is in. It has to be one jj shares.
        static func find(from start: String, tools: Tools, environment: [String: String]) -> Result<Repository, Failure> {
            let common = Command.run(tools.git, ["-C", start, "rev-parse", "--path-format=absolute", "--git-common-dir"], environment: environment)
            guard common.succeeded else {
                return .failure(Failure(message: "\(start) isn't in a git repository: " + common.said))
            }
            let directory = common.output.trimmingCharacters(in: .newlines)
            guard (directory as NSString).lastPathComponent == ".git" else {
                return .failure(Failure(message: "The repository's git directory, \(directory), isn't a .git folder in a working tree."))
            }
            let main = (directory as NSString).deletingLastPathComponent
            let resolved = realPath(main) ?? main
            guard isDirectory(resolved + "/.jj") else {
                return .failure(Failure(message: "\(resolved) isn't a jj repository. Turn jj workspaces off in it with `\(turnOffCommand)`."))
            }
            return .success(Repository(main: resolved))
        }

        /// The jj workspace that holds `start`, where jj runs to add another
        /// one, or the main folder when `start` is in a git worktree jj
        /// doesn't know about.
        func workspace(holding start: String, tools: Tools, environment: [String: String]) -> String {
            let top = Command.run(tools.git, ["-C", start, "rev-parse", "--show-toplevel"], environment: environment)
            let folder = top.output.trimmingCharacters(in: .newlines)
            return top.succeeded && isDirectory(folder + "/.jj") ? folder : main
        }

        /// jj's name for the workspace at `folder`, or nil when jj doesn't
        /// list one there.
        func workspace(at folder: String, jj: String, environment: [String: String]) -> String? {
            let listed = Command.run(
                jj,
                ["-R", main, "--ignore-working-copy", "workspace", "list", "-T", #"name ++ "\t" ++ self.root() ++ "\n""#],
                environment: environment
            )
            guard listed.succeeded else { return nil }
            let wanted = realPath(folder) ?? folder
            for line in listed.output.split(separator: "\n") {
                let fields = line.split(separator: "\t", maxSplits: 1).map(String.init)
                guard fields.count == 2 else { continue }
                if fields[1] == folder || (realPath(fields[1]) ?? fields[1]) == wanted { return fields[0] }
            }
            return nil
        }

        /// Makes sure git ignores `.claude/worktrees`, which jj then ignores
        /// too, so the main folder's working copy never takes a workspace's
        /// files for new ones of its own. Claude Code usually has already, in
        /// the repository's `info/exclude`, which is where this adds it when
        /// it hasn't.
        ///
        /// - Returns: Why it couldn't, or nil.
        func ignoreWorktrees(tools: Tools, environment: [String: String]) -> String? {
            let probe = ".claude/worktrees/probe/file"
            let checked = Command.run(tools.git, ["-C", main, "check-ignore", "--quiet", "--no-index", probe], environment: environment)
            if checked.status == 0 { return nil }
            guard checked.status == 1 else { return "git couldn't check what it ignores: " + checked.said }
            let exclude = main + "/.git/info/exclude"
            let existing = (try? String(contentsOfFile: exclude, encoding: .utf8)) ?? ""
            let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
            do {
                try FileManager.default.createDirectory(atPath: main + "/.git/info", withIntermediateDirectories: true)
                try (existing + separator + ".claude/worktrees/\n").write(toFile: exclude, atomically: true, encoding: .utf8)
            } catch {
                return "Couldn't add .claude/worktrees/ to \(exclude): \(error.localizedDescription)"
            }
            return nil
        }
    }

    // MARK: - Programs

    /// The git and jj the hook runs.
    struct Tools: Hashable {
        var git: String
        var jj: String?

        init(git: String, jj: String?) {
            self.git = git
            self.jj = jj
        }

        /// The ones in `ROGA_GIT` and `ROGA_JJ`, which the launcher sets to
        /// the ones Roga runs, or else the first in `PATH` or where Homebrew
        /// and Cargo install them.
        init(environment: [String: String]) {
            let searchPath = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            let home = environment["HOME"] ?? NSHomeDirectory()
            func find(_ variable: String, _ name: String, _ wellKnown: [String]) -> String? {
                if let given = environment[variable], isExecutable(given) { return given }
                return (searchPath.map { $0 + "/" + name } + wellKnown).first(where: isExecutable)
            }
            let homebrew = ["/opt/homebrew/bin", "/usr/local/bin"]
            git = find("ROGA_GIT", "git", homebrew.map { $0 + "/git" } + ["/usr/bin/git"]) ?? "/usr/bin/git"
            jj = find("ROGA_JJ", "jj", homebrew.map { $0 + "/jj" } + [home + "/.cargo/bin/jj"])
        }

        /// Tells jj to run this git for the git worktree it makes or removes,
        /// as Roga does for a push (decision 142).
        var jjGitArguments: [String] {
            ["--config", "git.executable-path=" + Self.tomlQuoted(git)]
        }

        /// A TOML basic string, as `--config` reads a value.
        static func tomlQuoted(_ text: String) -> String {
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
    }

    /// Runs a program and waits for it, reading what it prints.
    struct Command {
        var status: Int32
        var output: String
        var error: String

        var succeeded: Bool { status == 0 }

        /// What it printed on standard error, or else on standard output, on
        /// one line.
        var said: String {
            let text = error.trimmingCharacters(in: .whitespacesAndNewlines)
            let words = text.isEmpty ? output.trimmingCharacters(in: .whitespacesAndNewlines) : text
            return words.isEmpty ? "it exited with status \(status)." : words.split(separator: "\n").joined(separator: " ")
        }

        static func run(_ executable: String, _ arguments: [String], environment: [String: String]) -> Command {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            let output = Pipe()
            let error = Pipe()
            process.standardOutput = output
            process.standardError = error
            do {
                try process.run()
            } catch {
                return Command(status: 127, output: "", error: "Couldn't run \(executable): \(error.localizedDescription)")
            }
            // Both pipes are read at once, so a program that fills one while
            // nobody reads it can't stop.
            //
            // Standard error is read on a thread of its own rather than a
            // dispatch queue. Called from Swift concurrency, as the tests do,
            // this can be holding one of its shared threads, and once all of
            // them are waiting here, dispatch starts no thread for a global
            // queue's block, so the wait below would never end.
            let errorBytes = Collected()
            let errorHandle = error.fileHandleForReading
            let errorRead = DispatchSemaphore(value: 0)
            Thread {
                errorBytes.data = errorHandle.readDataToEndOfFile()
                errorRead.signal()
            }.start()
            let outputBytes = output.fileHandleForReading.readDataToEndOfFile()
            errorRead.wait()
            process.waitUntilExit()
            return Command(
                status: process.terminationStatus,
                output: String(decoding: outputBytes, as: UTF8.self),
                error: String(decoding: errorBytes.data, as: UTF8.self)
            )
        }

        /// What the other thread read, which `errorRead.wait()` hands over.
        private final class Collected: @unchecked Sendable {
            var data = Data()
        }
    }

    static func isExecutable(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && access(path, X_OK) == 0
    }

    static func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The path with every symbolic link resolved, as Claude Code wants the
    /// folder, or nil when it doesn't exist.
    static func realPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
