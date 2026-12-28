import Foundation
import GitCore
import GitRunner

/// Where a repository keeps its files, and how it names its objects.
public struct RepositoryLocation: Sendable, Hashable {
    /// The top folder of the worktree that was opened, or nil when there's
    /// none, as in a bare repository.
    public var worktree: String?
    /// The git directory that all of the repository's worktrees share, which
    /// identifies the repository.
    public var commonDirectory: String
    /// The folder that holds the objects and the commit-graph files.
    public var objectsFolder: String
    public var format: ObjectFormat
    /// Whether the repository is a shallow clone, whose oldest commits leave
    /// out their parents.
    public var isShallow: Bool
    /// The folder where jj keeps its own records of a colocated repository,
    /// `.jj/repo` beside the git directory, or nil when jj doesn't share the
    /// repository (decision 141).
    public var jjRepository: String?

    public init(
        worktree: String?,
        commonDirectory: String,
        objectsFolder: String,
        format: ObjectFormat,
        isShallow: Bool,
        jjRepository: String? = nil
    ) {
        self.worktree = worktree
        self.commonDirectory = commonDirectory
        self.objectsFolder = objectsFolder
        self.format = format
        self.isShallow = isShallow
        self.jjRepository = jjRepository
    }

    /// Whether jj shares the repository with git, as `jj git init --colocate`
    /// sets it up, which is jj's default now.
    public var isJJ: Bool { jjRepository != nil }

    /// jj's folder beside a git directory: `<folder>/.jj/repo` when the git
    /// directory is `<folder>/.git`, and that's a folder. A workspace other
    /// than the first has a `.jj/repo` file that leads to the first one's,
    /// but the git directory every worktree shares is always the first one's.
    public static func jjRepository(besideGitDirectory gitDirectory: String) -> String? {
        let path = gitDirectory as NSString
        guard path.lastPathComponent == ".git" else { return nil }
        let repository = path.deletingLastPathComponent + "/.jj/repo"
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: repository, isDirectory: &isFolder), isFolder.boolValue else { return nil }
        return repository
    }

    /// Whether the worktree at `folder` is a jj workspace, which has a `.jj`
    /// folder at its top. git's commands that write there would leave jj with
    /// things it has to clean up (decision 141), so Roga doesn't offer them.
    public static func isJJWorkspace(_ folder: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder + "/.jj", isDirectory: &isFolder) && isFolder.boolValue
    }

    /// The folder git commands run in.
    public var directory: String { worktree ?? commonDirectory }

    /// The name to show for the repository: the worktree's folder, or the
    /// git directory's folder without `.git` when there's no worktree.
    public var name: String {
        if let worktree { return (worktree as NSString).lastPathComponent }
        return Self.name(gitDirectory: commonDirectory)
    }

    /// The name to show for the repository whose git directory is `path`:
    /// the folder that holds `.git`, or the git directory's own folder
    /// without `.git`, as for a bare repository.
    public static func name(gitDirectory path: String) -> String {
        var folder = path as NSString
        if folder.lastPathComponent == ".git" {
            folder = folder.deletingLastPathComponent as NSString
        }
        let name = folder.lastPathComponent
        return name.hasSuffix(".git") && name.count > 4 ? String(name.dropLast(4)) : name
    }

    /// Finds the repository that `path` is in, which can be any folder of a
    /// worktree, or a git directory.
    @concurrent
    public static func find(containing path: String, git: Git) async throws -> RepositoryLocation {
        let details = GitCommand(
            [
                "rev-parse", "--path-format=absolute", "--git-common-dir", "--git-path", "objects",
                "--show-object-format", "--is-bare-repository", "--is-shallow-repository",
            ],
            in: path
        )
        // git can only name the worktree's top folder when there is one, and
        // fails with status 128 otherwise, as it does outside a repository.
        // Both run at once, and the first one says which it was.
        var topFolder = GitCommand("rev-parse", "--show-toplevel", in: path)
        topFolder.successStatuses = [0, 128]
        async let topFolderResult = git.run(topFolder)

        let lines: [Substring]
        do {
            lines = try await git.text(details).split(separator: "\n", omittingEmptySubsequences: false)
        } catch let error as GitError {
            throw RepositoryError.cannotOpen(path: path, message: Self.message(from: error))
        }
        guard lines.count == 5, let format = ObjectFormat(rawValue: String(lines[2])) else {
            throw RepositoryError.unexpectedOutput(details, lines.joined(separator: "\n"))
        }
        let isBare = lines[3] == "true"
        let top = try await topFolderResult
        var worktree: String?
        if !isBare, top.status == 0 {
            worktree = top.text.hasSuffix("\n") ? String(top.text.dropLast()) : top.text
        }
        let commonDirectory = String(lines[0])
        return RepositoryLocation(
            worktree: worktree,
            commonDirectory: commonDirectory,
            objectsFolder: String(lines[1]),
            format: format,
            isShallow: lines[4] == "true",
            jjRepository: isBare ? nil : jjRepository(besideGitDirectory: commonDirectory)
        )
    }

    /// git's own explanation of why it failed, without its `fatal:` prefix.
    private static func message(from error: GitError) -> String {
        guard case .failed(_, _, let errorOutput) = error else { return error.description }
        var message = errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.hasPrefix("fatal: ") { message.removeFirst("fatal: ".count) }
        return message.isEmpty ? error.description : message
    }
}

public enum RepositoryError: Error, Sendable, Hashable, CustomStringConvertible {
    /// git couldn't open a repository at the path. The message is git's.
    case cannotOpen(path: String, message: String)
    /// git printed something Roga didn't expect.
    case unexpectedOutput(GitCommand, String)
    /// A file's patch has more text than Roga reads.
    case patchTooLarge(path: String, limit: Int)
    /// A worktree's list of changed files has more text than Roga reads.
    case tooManyChanges(limit: Int)
    /// A fetch that nobody asked for ran for longer than Roga lets it.
    case fetchTookTooLong
    /// A commit that was taken for a stash doesn't have the parents a stash has.
    case notAStash(ObjectID)
    /// A ref isn't in the repository any more, by its full name.
    case noSuchRef(String)
    /// A force push would overwrite commits that the branch's reflog doesn't
    /// have, so a fetch may have brought them in from someone else. Both are by
    /// their full names.
    case notInReflog(branch: String, upstream: String)
    /// These branches are on other commits than the ones someone was asked about, so
    /// they weren't deleted. They're by the full names of the copies here, which a
    /// fetch may have moved already.
    case moved([String], needsFetch: Bool)

    public var description: String {
        switch self {
        case .cannotOpen(let path, let message):
            "Couldn't open \(path) as a repository: \(message)"
        case .unexpectedOutput(let command, let output):
            "\(command) printed something unexpected: \(output.prefix(200).debugDescription)."
        case .patchTooLarge(let path, let limit):
            "The changes to \(path) take more than \(limit >> 20) MB of text, which is too much to show."
        case .tooManyChanges(let limit):
            "The list of files that changed takes more than \(limit >> 20) MB of text, which is too much to show. A folder of generated files may need to be ignored."
        case .fetchTookTooLong:
            "git fetch took too long and was stopped."
        case .notAStash(let id):
            "\(id.hex.prefix(8)) isn't a stash, because it doesn't have the parents git gives a stash."
        case .noSuchRef(let name):
            "\(Ref.shortName(name)) isn't in the repository any more."
        case .notInReflog(let branch, let upstream):
            "\(Ref.shortName(upstream)) has commits that aren't in the reflog of \(Ref.shortName(branch)), so they may be someone else's. Pull them first, or if they're yours, force push from a terminal."
        case .moved(let names, needsFetch: true):
            names.count == 1
                ? "\(Ref.shortName(names[0])) has changed on the remote. Fetch, then try again."
                : "\(names.count.formatted()) branches have changed on the remote. Fetch, then try again."
        case .moved(let names, needsFetch: false):
            names.count == 1
                ? "\(Ref.shortName(names[0])) has changed since it was listed. Try again."
                : "\(names.count.formatted()) branches have changed since they were listed. Try again."
        }
    }
}
