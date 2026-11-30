import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// A file's history and blame, against real git.
@Suite(.timeLimit(.minutes(1)))
struct FileHistoryTests {
    /// A repository where `Login/View.swift` is added, changed, moved to
    /// `Auth/View.swift` and changed again, beside a commit that changes
    /// another file. It returns the commits that changed the view, newest first.
    func makeRepository() async throws -> (RepositorySession, String, [ObjectID]) {
        let repository = try makeTemporaryFolder() + "/repository"
        try FileManager.default.createDirectory(atPath: repository, withIntermediateDirectories: true)
        try await runGit("init", "--quiet", "--initial-branch=main", in: repository)
        try await runGit("config", "user.name", "Ana", in: repository)
        try await runGit("config", "user.email", "ana@example.com", in: repository)
        try write("one\ntwo\nthree\n", to: "Login/View.swift", in: repository)
        let added = try await commit("Add the view", in: repository)
        try write("one\nTWO\nthree\nfour\n", to: "Login/View.swift", in: repository)
        let changed = try await commit("Change two", in: repository)
        try write("elsewhere\n", to: "other.txt", in: repository)
        try await commit("Change another file", in: repository)
        try await runGit("mv", "Login", "Auth", in: repository)
        let moved = try await commit("Move it", in: repository)
        try write("zero\none\nTWO\nthree\nfour\n", to: "Auth/View.swift", in: repository)
        let zero = try await commit("Add zero", in: repository)
        return (try await openSession(repository), repository, [zero, moved, changed, added])
    }

    func write(_ text: String, to path: String, in repository: String) throws {
        let file = URL(filePath: repository + "/" + path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    @discardableResult
    func commit(_ message: String, in repository: String) async throws -> ObjectID {
        try await runGit("add", "--all", in: repository)
        try await runGit("commit", "--quiet", "--message=" + message, in: repository)
        return try #require(ObjectID(hex: try await runGit("rev-parse", "HEAD", in: repository)))
    }

    func blame(_ path: String, at commit: ObjectID?, in repository: String, _ session: RepositorySession) async throws -> BlameProgress {
        var last = BlameProgress()
        for try await progress in session.blame(of: path, at: commit, in: repository) {
            last = progress
        }
        return last
    }

    /// The commit each line of a file came from, in order, from what git found.
    func lineCommits(_ progress: BlameProgress) -> [ObjectID?] {
        let count = progress.ranges.map { $0.line + $0.count - 1 }.max() ?? 0
        var commits = [ObjectID?](repeating: nil, count: count)
        for range in progress.ranges {
            for line in range.lines { commits[line - 1] = range.commit }
        }
        return commits
    }

    @Test func listsTheCommitsThatChangedAFileThroughItsRename() async throws {
        let (session, repository, commits) = try await makeRepository()
        let versions = try await session.fileVersions(of: "Auth/View.swift", in: repository)

        #expect(versions.map(\.commit) == commits)
        #expect(versions.map(\.file.path) == ["Auth/View.swift", "Auth/View.swift", "Login/View.swift", "Login/View.swift"])
        #expect(versions[1].file.oldPath == "Login/View.swift")
        #expect(versions[1].file.status == .renamed(similarity: 100))
        #expect(versions.map(\.file.lines) == [
            DiffFile.LineCounts(added: 1, removed: 0),
            DiffFile.LineCounts(added: 0, removed: 0),
            DiffFile.LineCounts(added: 2, removed: 1),
            DiffFile.LineCounts(added: 3, removed: 0),
        ])
    }

    @Test func listsNothingBeforeTheFirstCommit() async throws {
        let repository = try makeTemporaryFolder() + "/empty"
        try FileManager.default.createDirectory(atPath: repository, withIntermediateDirectories: true)
        try await runGit("init", "--quiet", in: repository)
        let session = try await openSession(repository)
        #expect(try await session.fileVersions(of: "a.txt", in: repository).isEmpty)
    }

    @Test func blamesEachLineOnTheCommitThatLastChangedIt() async throws {
        let (session, repository, commits) = try await makeRepository()
        let progress = try await blame("Auth/View.swift", at: commits[0], in: repository, session)

        #expect(progress.isComplete)
        #expect(lineCommits(progress) == [commits[0], commits[3], commits[2], commits[3], commits[2]])
        let first = try #require(progress.commits[commits[0]])
        #expect(first.summary == "Add zero")
        #expect(first.author == "Ana")
        #expect(first.authorEmail == "ana@example.com")
        #expect(first.previous == BlameCommit.Previous(commit: commits[1], path: "Auth/View.swift"))
        #expect(progress.commits[commits[3]]?.isBoundary == true)
        // The lines that came through the move say where they were then.
        #expect(progress.ranges.first { $0.commit == commits[2] }?.path == "Login/View.swift")
    }

    @Test func blamesAnOlderVersionByItsOwnPath() async throws {
        let (session, repository, commits) = try await makeRepository()
        let progress = try await blame("Login/View.swift", at: commits[2], in: repository, session)
        #expect(lineCommits(progress) == [commits[3], commits[2], commits[3], commits[2]])
    }

    @Test func blamesWhatIsNotCommittedOnNobody() async throws {
        let (session, repository, commits) = try await makeRepository()
        try write("zero\none\nTWO\nthree\nfour\nfive\n", to: "Auth/View.swift", in: repository)
        #expect(try await session.hasUncommittedChanges("Auth/View.swift", in: repository))
        #expect(try await !session.hasUncommittedChanges("other.txt", in: repository))

        let progress = try await blame("Auth/View.swift", at: nil, in: repository, session)
        #expect(lineCommits(progress) == [commits[0], commits[3], commits[2], commits[3], commits[2], nil])
        #expect(progress.commits[nil]?.id == nil)
        #expect(progress.commits[nil]?.author == "Not Committed Yet")
    }

    @Test func readsAVersionsLinesAndWhichItChanged() async throws {
        let (session, repository, commits) = try await makeRepository()
        let versions = try await session.fileVersions(of: "Auth/View.swift", in: repository)

        let changed = try await session.fileLines(of: versions[2].file, at: commits[2], in: repository)
        #expect(changed.lines.map { String(decoding: changed.text(of: $0), as: UTF8.self) } == ["one", "TWO", "three", "four"])
        #expect(changed.lines.map(\.kind) == [.context, .added, .context, .added])
        #expect(changed.lines.map(\.newNumber) == [1, 2, 3, 4])

        // Moving the file changed none of its lines, but it still has them.
        let moved = try await session.fileLines(of: versions[1].file, at: commits[1], in: repository)
        #expect(moved.lines.map { String(decoding: moved.text(of: $0), as: UTF8.self) } == ["one", "TWO", "three", "four"])
        #expect(moved.lines.allSatisfy { $0.kind == .context })
    }

    @Test func readsTheWorktreesLinesWithWhatIsNotCommitted() async throws {
        let (session, repository, _) = try await makeRepository()
        try write("zero\none\nTWO\nthree\nfour\nfive\n", to: "Auth/View.swift", in: repository)
        let file = DiffFile(status: .modified, path: "Auth/View.swift", oldMode: 0o100644, newMode: 0o100644)
        let lines = try await session.fileLines(of: file, at: nil, in: repository)
        #expect(lines.lines.count == 6)
        #expect(lines.lines.map(\.kind) == [.context, .context, .context, .context, .context, .added])
    }
}
