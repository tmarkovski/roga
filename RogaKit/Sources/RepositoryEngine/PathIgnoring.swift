import Foundation
import GitCore
import GitRunner

/// What ignoring a path in a worktree comes to, worked out before the dialog asks
/// (decision 131). git goes on tracking a file that's in the index whatever the
/// ignore files say, so the tracked files at the path leave the index too, with
/// `git rm --cached`, and stay on disk.
public struct PathIgnoring: Sendable, Hashable {
    /// A line that could go in an ignore file, and how much it reaches.
    public struct Pattern: Sendable, Hashable {
        public enum Reach: Sendable, Hashable {
            /// The path and nothing else, or the folder and everything in it.
            case only
            /// Anything with the path's name, in any folder.
            case anyNamed(String)
            /// Any file whose name ends with this extension, such as `log`.
            case anyEnding(String)
            /// Everything in the folder the file is in, by its path.
            case everythingIn(String)
        }

        /// The line, escaped the way git reads ignore files.
        public var rule: String
        public var reach: Reach
    }

    /// Where the rule goes.
    public enum Destination: Sendable, Hashable {
        /// The `.gitignore` at the top of the worktree, which is committed and shared.
        case gitignore
        /// `info/exclude` in the repository's git directory, which only this clone
        /// reads, worktrees included.
        case exclude
    }

    /// The rule that already ignores a tracked path, as `git check-ignore
    /// --no-index --verbose` finds it. It ignores nothing while the path is in
    /// the index, which is often why someone is asking.
    public struct ExistingRule: Sendable, Hashable {
        /// The file it's in, as git names it, such as `.gitignore`.
        public var source: String
        public var line: Int
        public var pattern: String
    }

    /// Why a path can't be ignored from here.
    public struct Refusal: Error, Sendable, Hashable, CustomStringConvertible {
        public enum Reason: Sendable, Hashable {
            /// Taking a submodule out of the index leaves its entry in `.gitmodules`.
            case submodule(String)
            /// `git rm --cached` would resolve the conflict as a deletion.
            case conflicted(String)
            /// An ignore file can't hold a line break in a name.
            case lineBreak
        }

        public var reason: Reason

        public var description: String {
            switch reason {
            case .submodule(let path):
                "\(path) is a submodule. Taking it out of the index would leave its entry in .gitmodules behind, so remove it with git rm instead."
            case .conflicted(let path):
                "\(path) has a conflict. Taking it out of the index now would resolve the conflict as a deletion, so resolve it first."
            case .lineBreak:
                "Its name has a line break, which an ignore file can't hold."
            }
        }
    }

    /// The path from the top of the worktree, without a slash at the end.
    public var path: String
    public var isFolder: Bool
    /// The tracked files at the path, or under it for a folder.
    public var tracked: [String]
    /// How many of those `HEAD` has. Committing their removal deletes them from
    /// the working tree of anyone who pulls it.
    public var committedCount: Int
    /// Tracked files whose staged version differs from both `HEAD` and the file on
    /// disk. `git rm --cached` refuses those without `--force`, which loses that
    /// staged version.
    public var partlyStaged: [String]
    public var existingRule: ExistingRule?
    /// The rules that can be picked, narrowest first. There are none when a rule
    /// already ignores the path.
    public var patterns: [Pattern]
    /// Whether staging the `.gitignore` at the top of the worktree would take
    /// only the new line along: it's tracked and has no unstaged changes, or it
    /// isn't there yet.
    public var canStageGitignore: Bool

    public init(
        path: String,
        isFolder: Bool,
        tracked: [String] = [],
        committedCount: Int = 0,
        partlyStaged: [String] = [],
        existingRule: ExistingRule? = nil,
        patterns: [Pattern]? = nil,
        canStageGitignore: Bool = false
    ) {
        self.path = path
        self.isFolder = isFolder
        self.tracked = tracked
        self.committedCount = committedCount
        self.partlyStaged = partlyStaged
        self.existingRule = existingRule
        self.patterns = patterns ?? (existingRule == nil ? Self.patterns(for: path, isFolder: isFolder) : [])
        self.canStageGitignore = canStageGitignore
    }

    /// The last part of the path.
    public var name: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// What takes the tracked files out of the index, by its arguments after
    /// `git`, or nil when nothing at the path is tracked.
    public var untrackArguments: [String]? {
        guard !tracked.isEmpty else { return nil }
        return ["rm", "--cached"] + (isFolder ? ["-r"] : []) + (partlyStaged.isEmpty ? [] : ["--force"]) + ["--", path]
    }

    /// Whether this loses staged versions of files, which can't be brought back.
    public var losesStagedChanges: Bool {
        !partlyStaged.isEmpty
    }

    /// Whether the new line in `.gitignore` gets staged along with the files
    /// leaving the index, so that one commit carries both. Otherwise others
    /// would lose the files without getting the rule.
    public func stagesRule(writingTo destination: Destination) -> Bool {
        destination == .gitignore && existingRule == nil && committedCount > 0 && canStageGitignore
    }

    /// What stages `.gitignore`, by its arguments after `git`.
    public static let stageRuleArguments = ["add", "--", ".gitignore"]

    // MARK: Rules

    /// The rules that can ignore a path, narrowest first: the path itself,
    /// anything with its name, and for a file, anything with its extension and
    /// everything in its folder.
    static func patterns(for path: String, isFolder: Bool) -> [Pattern] {
        guard !path.contains(where: \.isNewline) else { return [] }
        let parts = path.split(separator: "/").map(String.init)
        guard let name = parts.last else { return [] }
        let folder = parts.dropLast().joined(separator: "/")
        let slash = isFolder ? "/" : ""
        var patterns = [
            Pattern(rule: endingSafely("/" + escaped(path) + slash), reach: .only),
            Pattern(rule: endingSafely(escaped(name, atStart: true) + slash), reach: .anyNamed(name)),
        ]
        if !isFolder, let ending = fileExtension(of: name) {
            patterns.append(Pattern(rule: endingSafely("*." + escaped(ending)), reach: .anyEnding(ending)))
        }
        if !isFolder, !folder.isEmpty {
            patterns.append(Pattern(rule: "/" + escaped(folder) + "/", reach: .everythingIn(folder)))
        }
        return patterns
    }

    /// A name with what git would read as a wildcard escaped, and at the start of
    /// a line, what it would read as a comment or a negation.
    static func escaped(_ text: String, atStart: Bool = false) -> String {
        var escaped = ""
        for (index, character) in text.enumerated() {
            if "\\*?[".contains(character) || (atStart && index == 0 && (character == "#" || character == "!")) {
                escaped.append("\\")
            }
            escaped.append(character)
        }
        return escaped
    }

    /// git drops spaces at the end of a line unless each has a backslash.
    static func endingSafely(_ rule: String) -> String {
        let spaces = rule.reversed().prefix { $0 == " " }.count
        guard spaces > 0 else { return rule }
        return String(rule.dropLast(spaces)) + String(repeating: "\\ ", count: spaces)
    }

    /// What comes after the last dot of a name, unless the name starts with its
    /// only dot, as `.env` does, or ends with one.
    static func fileExtension(of name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        let ending = name[name.index(after: dot)...]
        return ending.isEmpty ? nil : String(ending)
    }

    // MARK: Preparing

    /// Finds out what ignoring a path would take, without changing anything.
    ///
    /// - Parameter path: From the top of the worktree. A folder may end with a
    ///   slash, as a repository inside the worktree does in `git status`.
    /// - Throws: `Refusal` for a submodule, a conflict or a line break, or
    ///   `GitError`.
    static func prepare(_ path: String, isFolder: Bool, in worktree: String, git: Git) async throws -> PathIgnoring {
        let path = path.hasSuffix("/") ? String(path.dropLast()) : path
        guard !path.contains(where: \.isNewline) else { throw Refusal(reason: .lineBreak) }
        let tracked = try await trackedFiles(at: path, in: worktree, git: git)
        guard !tracked.isEmpty else { return PathIgnoring(path: path, isFolder: isFolder) }

        let changes = try await status(of: path, untracked: "no", in: worktree, git: git)
        let staged = Set(changes.staged.map(\.path))
        // git doesn't check a file that's gone from the disk.
        let partlyStaged = changes.unstaged.filter { $0.status != .deleted && staged.contains($0.path) }.map(\.path)
        // A file added with `git add -N` is new too, and only unstaged says so.
        let new = Set(changes.staged.filter(\.status.isNewPath).map(\.path) + changes.unstaged.filter { $0.status == .added }.map(\.path))
        let gitignore = try await status(of: ".gitignore", untracked: "all", in: worktree, git: git)
        return PathIgnoring(
            path: path,
            isFolder: isFolder,
            tracked: tracked,
            committedCount: tracked.count { !new.contains($0) },
            partlyStaged: partlyStaged,
            existingRule: try await existingRule(for: isFolder ? path + "/" : path, in: worktree, git: git),
            canStageGitignore: gitignore.unstaged.isEmpty && gitignore.untracked.isEmpty && gitignore.conflicted.isEmpty
        )
    }

    /// The files the index has at a path, from `git ls-files --stage`.
    ///
    /// - Throws: `Refusal` for a submodule or a conflict.
    private static func trackedFiles(at path: String, in worktree: String, git: Git) async throws -> [String] {
        var command = GitCommand("ls-files", "-z", "--stage", "--", path, in: worktree)
        command.environment["GIT_LITERAL_PATHSPECS"] = "1"
        var tracked: [String] = []
        // Each is `<mode> <object> <stage>\t<path>`.
        for entry in try await git.run(command).output.split(separator: 0) {
            guard let tab = entry.firstIndex(of: UInt8(ascii: "\t")) else { continue }
            let fields = entry[..<tab].split(separator: UInt8(ascii: " "))
            let name = String(decoding: entry[entry.index(after: tab)...], as: UTF8.self)
            guard fields.count == 3 else { continue }
            if fields[0].elementsEqual("160000".utf8) { throw Refusal(reason: .submodule(name)) }
            if !fields[2].elementsEqual("0".utf8) { throw Refusal(reason: .conflicted(name)) }
            tracked.append(name)
        }
        return tracked
    }

    private static func status(of path: String, untracked: String, in worktree: String, git: Git) async throws -> WorktreeChanges {
        var command = GitCommand(StatusParser.arguments + ["--untracked-files=" + untracked, "--", path], in: worktree)
        command.environment["GIT_LITERAL_PATHSPECS"] = "1"
        command.environment["GIT_NO_LAZY_FETCH"] = "1"
        return try StatusParser.parse(try await git.run(command).output)
    }

    /// The rule that ignores a path once it's out of the index, if one does. A
    /// rule that starts with `!` keeps the path, so it doesn't count.
    private static func existingRule(for path: String, in worktree: String, git: Git) async throws -> ExistingRule? {
        // `-z` only works with `--stdin`.
        var command = GitCommand("check-ignore", "--no-index", "--verbose", "--stdin", "-z", in: worktree)
        command.successStatuses = [0, 1]
        // `<source>\0<line>\0<pattern>\0<path>\0`
        let fields = try await git.run(command, input: Array(path.utf8) + [0]).output.split(separator: 0, omittingEmptySubsequences: false)
        guard fields.count >= 3, !fields[0].isEmpty, let line = Int(String(decoding: fields[1], as: UTF8.self)) else { return nil }
        let pattern = String(decoding: fields[2], as: UTF8.self)
        guard !pattern.hasPrefix("!") else { return nil }
        return ExistingRule(source: String(decoding: fields[0], as: UTF8.self), line: line, pattern: pattern)
    }

    // MARK: Ignoring

    /// Takes the tracked files out of the index, adds the rule, and stages
    /// `.gitignore` when `stagesRule(writingTo:)` says to. git goes first, since
    /// it's what can refuse, as when another git holds the index, and then
    /// nothing has changed.
    ///
    /// - Parameter pattern: One of `patterns`, or nil when a rule already
    ///   ignores the path.
    func run(_ pattern: Pattern?, writingTo destination: Destination, in worktree: String, git: Git) async throws {
        if let arguments = untrackArguments {
            var command = RemoteCommands.asked(arguments, in: worktree)
            command.environment["GIT_LITERAL_PATHSPECS"] = "1"
            _ = try await IndexCommands.runningThroughLocks(command, input: nil, git: git)
        }
        guard existingRule == nil, let pattern else { return }
        try Self.append(pattern.rule, to: try await Self.file(for: destination, in: worktree, git: git))
        if stagesRule(writingTo: destination) {
            var command = RemoteCommands.asked(Self.stageRuleArguments, in: worktree)
            command.environment["GIT_LITERAL_PATHSPECS"] = "1"
            _ = try await IndexCommands.runningThroughLocks(command, input: nil, git: git)
        }
    }

    private static func file(for destination: Destination, in worktree: String, git: Git) async throws -> URL {
        switch destination {
        case .gitignore:
            URL(filePath: worktree).appending(path: ".gitignore")
        case .exclude:
            URL(filePath: try await git.text(GitCommand("rev-parse", "--path-format=absolute", "--git-path", "info/exclude", in: worktree)))
        }
    }

    /// Adds a line at the end of a file, after a line break if the file doesn't
    /// end with one, and makes the file if it isn't there. It writes in place, so
    /// that a `.gitignore` that's a link stays one.
    static func append(_ line: String, to file: URL) throws {
        let manager = FileManager.default
        if !manager.fileExists(atPath: file.path(percentEncoded: false)) {
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard manager.createFile(atPath: file.path(percentEncoded: false), contents: nil) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path(percentEncoded: false)])
            }
        }
        let handle = try FileHandle(forUpdating: file)
        defer { try? handle.close() }
        var bytes = Array((line + "\n").utf8)
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([UInt8(ascii: "\n")]) { bytes.insert(UInt8(ascii: "\n"), at: 0) }
            try handle.seekToEnd()
        }
        try handle.write(contentsOf: bytes)
    }
}

private extension DiffFile.Status {
    /// Whether the path is one that `HEAD` doesn't have.
    var isNewPath: Bool {
        switch self {
        case .added, .renamed, .copied: true
        default: false
        }
    }
}
