import Foundation
import GitCore
import GitRunner

/// Loads a file's history and who last changed each of its lines.
enum FileHistoryLoader {
    /// Lists the commits that changed a file, newest first, starting from the
    /// worktree's `HEAD` and following the file back through its renames. A
    /// worktree with no commits yet has none to list.
    ///
    /// - Parameter path: The file's path from the top of the worktree, as it
    ///   is in `HEAD` or the worktree.
    @concurrent
    static func versions(of path: String, git: Git, directory: String) async throws -> [FileVersion] {
        var head = GitCommand("rev-parse", "--verify", "--quiet", "HEAD", in: directory)
        head.successStatuses = [0, 1]
        guard !(try await git.text(head)).isEmpty else { return [] }
        var command = GitCommand(["log"] + FileHistoryParser.arguments + ["HEAD", "--", path], in: directory)
        // It's a name rather than a pattern, and a name can hold a `*`.
        command.environment["GIT_LITERAL_PATHSPECS"] = "1"
        do {
            return try FileHistoryParser.parse(try await git.run(command).output)
        } catch let error as ParseError {
            throw RepositoryError.unexpectedOutput(command, error.description)
        }
    }

    /// Whether a file in a worktree differs from `HEAD`, in the index or on disk,
    /// or isn't tracked at all.
    @concurrent
    static func hasUncommittedChanges(_ path: String, git: Git, directory: String) async throws -> Bool {
        var command = GitCommand("status", "--porcelain=v1", "-z", "--untracked-files=all", "--", path, in: directory)
        command.environment["GIT_LITERAL_PATHSPECS"] = "1"
        command.environment["GIT_NO_LAZY_FETCH"] = "1"
        return !(try await git.run(command).output.isEmpty)
    }

    /// Reads every line of a file as it is in a commit, and which of them the
    /// commit changed, as a patch of the whole file with only the lines the file
    /// has then: the ones the commit added, and the ones it kept. With no
    /// commit, it's the file in the worktree, and what isn't committed.
    ///
    /// - Parameter file: The file as the commit changed it, which a rename
    ///   needs both paths of. It's ignored for the worktree.
    @concurrent
    static func lines(
        of file: DiffFile,
        at commit: ObjectID?,
        git: Git,
        directory: String,
        limit: Int = DiffLoader.patchLimit
    ) async throws -> FilePatch {
        let patch: FilePatch
        if let commit {
            patch = try await DiffLoader.patch(of: file, in: commit, wholeFile: true, git: git, directory: directory, limit: limit)
        } else {
            var command = GitCommand(
                ["diff-index", "-r"] + DiffLoader.patchArguments(wholeFile: true) + ["HEAD", "--", file.path],
                in: directory
            )
            command.environment["GIT_LITERAL_PATHSPECS"] = "1"
            patch = try await DiffLoader.readPatch(command, path: file.path, git: git, limit: limit)
        }
        guard patch.lines.isEmpty, !patch.isBinary else { return patch.keepingNewLines() }
        // git prints no lines for a file whose contents didn't change, as when
        // the commit only moved it, so they come from the file itself, and none
        // of them is new.
        let contents: [UInt8]
        if let commit {
            var command = GitCommand("cat-file", "blob", "\(commit.hex):\(file.path)", in: directory)
            command.successStatuses = [0, 128]
            let result = try await git.run(command)
            contents = result.status == 0 ? result.output : []
        } else {
            contents = (try? Array(Data(contentsOf: URL(filePath: directory).appending(path: file.path)))) ?? []
        }
        guard contents.count <= limit else { throw RepositoryError.patchTooLarge(path: file.path, limit: limit) }
        return FilePatch.unchanged(contents)
    }

    /// Blames a file, as it is in a commit or, with no commit, in the worktree.
    /// git works out where lines came from a few at a time, and this yields what
    /// it has found every so often, rather than waiting for the whole file. Ending
    /// the iteration early, or cancelling its task, stops git.
    ///
    /// - Parameter path: The file's path in the commit.
    static func blame(
        of path: String,
        at commit: ObjectID?,
        git: Git,
        directory: String,
        every interval: Duration = .milliseconds(80)
    ) -> AsyncThrowingStream<BlameProgress, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var command = GitCommand(BlameParser.arguments + [commit?.hex].compactMap(\.self) + ["--", path], in: directory)
                command.environment["GIT_LITERAL_PATHSPECS"] = "1"
                var parser = BlameParser()
                var progress = BlameProgress()
                var lastYield = ContinuousClock.now
                do {
                    for try await line in git.stream(command).records(separatedBy: UInt8(ascii: "\n")) {
                        guard let range = try parser.read(line[...]) else { continue }
                        progress.ranges.append(range)
                        if let found = parser.commits[range.commit], progress.commits[range.commit] == nil {
                            progress.commits[range.commit] = found
                        }
                        if ContinuousClock.now - lastYield >= interval {
                            continuation.yield(progress)
                            lastYield = .now
                        }
                    }
                    progress.isComplete = true
                    continuation.yield(progress)
                    continuation.finish()
                } catch let error as ParseError {
                    continuation.finish(throwing: RepositoryError.unexpectedOutput(command, error.description))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// What `git blame` has found so far about a file's lines.
public struct BlameProgress: Sendable, Hashable {
    /// The ranges of lines it has placed, in the order it found them.
    public var ranges: [BlameRange] = []
    /// The commits they came from, by their ID, and the uncommitted lines'
    /// under nil.
    public var commits: [ObjectID?: BlameCommit] = [:]
    /// Whether every line has been placed.
    public var isComplete = false

    public init(ranges: [BlameRange] = [], commits: [ObjectID?: BlameCommit] = [:], isComplete: Bool = false) {
        self.ranges = ranges
        self.commits = commits
        self.isComplete = isComplete
    }
}

extension FilePatch {
    /// The patch with only the lines of the new file: what was added and what
    /// was kept, without what was removed or the hunk's header, which for a
    /// whole file says only where it starts.
    func keepingNewLines() -> FilePatch {
        FilePatch(bytes: bytes, lines: lines.filter { $0.kind == .added || $0.kind == .context }, isBinary: isBinary)
    }

    /// A file's text as lines that nothing changed, numbered from 1. A file that
    /// looks binary, with a NUL byte in its first 8,000 bytes as git looks for,
    /// has none.
    static func unchanged(_ contents: [UInt8]) -> FilePatch {
        guard !contents.prefix(8000).contains(0) else { return FilePatch(bytes: contents, lines: [], isBinary: true) }
        var lines: [Line] = []
        var start = 0
        while start < contents.count {
            let end = contents[start...].firstIndex(of: UInt8(ascii: "\n")) ?? contents.count
            lines.append(Line(kind: .context, oldNumber: lines.count + 1, newNumber: lines.count + 1, text: start..<end))
            start = end + 1
        }
        return FilePatch(bytes: contents, lines: lines)
    }
}
