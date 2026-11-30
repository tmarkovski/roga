import GitCore

/// A file's history and blame.
extension RepositorySession {
    /// Lists the commits that changed a file, newest first, from the worktree's
    /// `HEAD`, following the file back through its renames.
    ///
    /// - Parameters:
    ///   - path: The file's path from the top of the worktree.
    ///   - worktree: The worktree's folder.
    public nonisolated func fileVersions(of path: String, in worktree: String) async throws -> [FileVersion] {
        try await FileHistoryLoader.versions(of: path, git: git, directory: worktree)
    }

    /// Whether a file differs from the worktree's `HEAD`, or isn't tracked.
    public nonisolated func hasUncommittedChanges(_ path: String, in worktree: String) async throws -> Bool {
        try await FileHistoryLoader.hasUncommittedChanges(path, git: git, directory: worktree)
    }

    /// Every line of a file as it is in a commit, with the ones the commit
    /// changed as added lines, or with no commit, as it is in the worktree, with
    /// what isn't committed as added.
    ///
    /// - Throws: `RepositoryError.patchTooLarge` for a file too long to show.
    public nonisolated func fileLines(of file: DiffFile, at commit: ObjectID?, in worktree: String) async throws -> FilePatch {
        try await FileHistoryLoader.lines(of: file, at: commit, git: git, directory: worktree)
    }

    /// Blames a file as it is in a commit, or with no commit, in the worktree,
    /// yielding what git has found every so often. Ending the iteration early,
    /// or cancelling its task, stops git.
    ///
    /// - Parameter path: The file's path in the commit.
    public nonisolated func blame(of path: String, at commit: ObjectID?, in worktree: String) -> AsyncThrowingStream<BlameProgress, any Error> {
        FileHistoryLoader.blame(of: path, at: commit, git: git, directory: worktree)
    }
}
