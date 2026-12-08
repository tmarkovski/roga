import Foundation
import GitRunner

/// A colocated jj repository for the tests of decision 141, built with the
/// real jj, which these tests need on the `PATH` or in Homebrew's folders.
/// Each test gets its own, because jj and git record the workspaces' folders.
///
/// `base` is a commit git made on `main`, which is pushed to `origin` as
/// `main` and `other`. After `jj git init --colocate`:
///
///     on top        default@, empty, described
///     above right   conflicted, bookmark `feature`
///     right         conflicted, where the conflict starts
///     left
///     base          main, main@origin, other@origin
///
/// and beside them, both on `base`:
///
///     agent work    agent@, in the workspace `agent`, with a file
///     side idea     empty, described, no bookmark
public struct JJRepository: Sendable {
    /// The folder that holds `origin.git` and both workspaces.
    public let root: String
    /// The commits, by their descriptions, as full hashes.
    public let commits: [String: String]

    /// The first workspace, `default`, which is also the main git worktree.
    public var main: String { root + "/repo" }
    /// The second workspace, `agent`, which is also a linked git worktree.
    public var agent: String { root + "/agent" }
    public var origin: String { root + "/origin.git" }
    /// jj's configuration for these tests, which keeps the user's out.
    public var configuration: String { root + "/jj-config.toml" }

    /// The jj the tests run, or nil when there's none.
    public static let executable: String? = {
        let searchPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        return ExecutableSearch.candidates(named: ["jj"], searchPath: searchPath, wellKnown: ["/opt/homebrew/bin/jj", "/usr/local/bin/jj"]).first
    }()

    /// The oldest jj these tests run against, which is the oldest Roga reads,
    /// `JJ.minimumVersion`. A test keeps the two the same.
    public static let minimumVersion = [0, 48, 0]

    /// The version `executable` reports, as its three numbers, or nil when
    /// there's no jj or it didn't say.
    public static let version: [Int]? = {
        guard let executable else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["--version"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        // `jj 0.48.0`, or with a build's commit after it, as in `jj 0.48.0-1a2b3c`.
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2, words[0] == "jj" else { return nil }
        let numbers = words[1].prefix { $0.isNumber || $0 == "." }.split(separator: ".").compactMap { Int($0) }
        return numbers.count == 3 ? numbers : nil
    }()

    /// Whether the tests can run jj: it's there, and new enough for Roga to
    /// read. With an older jj, Roga says it's too old, so these tests would
    /// fail for that alone rather than for anything they check.
    public static var isAvailable: Bool {
        guard let version else { return false }
        return !version.lexicographicallyPrecedes(minimumVersion)
    }

    public static func make() async throws -> JJRepository {
        let root = try SubmoduleRepository.temporaryFolder(in: .forThisTest)
        let builder = JJRepository(root: root, commits: [:])
        try #"""
            [user]
            name = "Sam Lee"
            email = "sam.lee@example.com"

            """#.write(toFile: builder.configuration, atomically: true, encoding: .utf8)
        let git = try await SubmoduleRepository.git()
        func runGit(_ arguments: String..., in folder: String) async throws {
            _ = try await git.run(GitCommand(arguments, in: folder))
        }

        try FileManager.default.createDirectory(atPath: builder.main, withIntermediateDirectories: true)
        try await runGit("init", "--quiet", "--bare", builder.origin, in: root)
        try await runGit("init", "--quiet", "--initial-branch=main", in: builder.main)
        try builder.write("one\ntwo\nthree\n", to: "f.txt", in: builder.main)
        try await runGit("add", "f.txt", in: builder.main)
        try await runGit("commit", "--quiet", "--message=base", in: builder.main)
        try await runGit("remote", "add", "origin", builder.origin, in: builder.main)
        try await runGit("push", "--quiet", "--set-upstream", "origin", "main", in: builder.main)
        try await runGit("push", "--quiet", "origin", "main:other", in: builder.main)

        try await builder.jj("git", "init", "--colocate")
        try await builder.jj("new", "main", "--message=left")
        try builder.write("one\nLEFT\nthree\n", to: "f.txt", in: builder.main)
        try await builder.jj("new", "main", "--message=right")
        try builder.write("one\nRIGHT\nthree\n", to: "f.txt", in: builder.main)
        try await builder.jj("new", "--message=above right")
        try builder.write("more\n", to: "g.txt", in: builder.main)
        try await builder.jj("bookmark", "create", "feature", "--revision=@")
        try await builder.jj("rebase", "--source=description(exact:\"right\\n\")", "--destination=description(exact:\"left\\n\")")
        try await builder.jj("new", "--message=on top")
        try await builder.jj("new", "main", "--no-edit", "--message=side idea")
        try await builder.jj("workspace", "add", builder.agent, "--name=agent", "--revision=main")
        try await builder.jj("describe", "--message=agent work", in: builder.agent)
        try builder.write("from the agent\n", to: "h.txt", in: builder.agent)
        try await builder.jj("status", in: builder.agent)

        var commits: [String: String] = [:]
        for description in ["base", "left", "right", "above right", "on top", "side idea", "agent work"] {
            let revision = "description(exact:\"\(description)\\n\")"
            commits[description] = try await builder.jj("log", "--no-graph", "--revisions=" + revision, "--template=commit_id")
        }
        return JJRepository(root: root, commits: commits)
    }

    /// The lines of `f.txt` in `base`, and in the working copy of
    /// `makeForEditing()`, which changes two of them far apart, so that its
    /// diff has two hunks.
    public static let baseLines = (1...20).map { "line \($0)\n" }.joined()
    public static let editedLines = baseLines
        .replacingOccurrences(of: "line 2\n", with: "line 2 changed\n")
        .replacingOccurrences(of: "line 19\n", with: "line 19 changed\n")

    /// A colocated repository for the tests of decision 142, which change it
    /// through jj:
    ///
    ///     @             default@, no description: f.txt's two hunks and a
    ///                   new file, new.txt
    ///     parent        bookmark `feature`, which adds p.txt
    ///     base          main, main@origin, with f.txt's 20 lines
    ///
    /// and beside the working copy, on `parent`:
    ///
    ///     agent work    agent@, in the workspace `agent`, with a file
    public static func makeForEditing() async throws -> JJRepository {
        let root = try SubmoduleRepository.temporaryFolder(in: .forThisTest)
        let builder = JJRepository(root: root, commits: [:])
        try #"""
            [user]
            name = "Sam Lee"
            email = "sam.lee@example.com"

            """#.write(toFile: builder.configuration, atomically: true, encoding: .utf8)
        let git = try await SubmoduleRepository.git()
        func runGit(_ arguments: String..., in folder: String) async throws {
            _ = try await git.run(GitCommand(arguments, in: folder))
        }

        try FileManager.default.createDirectory(atPath: builder.main, withIntermediateDirectories: true)
        try await runGit("init", "--quiet", "--bare", builder.origin, in: root)
        try await runGit("init", "--quiet", "--initial-branch=main", in: builder.main)
        try builder.write(baseLines, to: "f.txt", in: builder.main)
        try await runGit("add", "f.txt", in: builder.main)
        try await runGit("commit", "--quiet", "--message=base", in: builder.main)
        try await runGit("remote", "add", "origin", builder.origin, in: builder.main)
        try await runGit("push", "--quiet", "--set-upstream", "origin", "main", in: builder.main)

        try await builder.jj("git", "init", "--colocate")
        try await builder.jj("new", "main", "--message=parent")
        try builder.write("from the parent\n", to: "p.txt", in: builder.main)
        try await builder.jj("bookmark", "create", "feature", "--revision=@")
        try await builder.jj("new")
        try builder.write(editedLines, to: "f.txt", in: builder.main)
        try builder.write("brand new\n", to: "new.txt", in: builder.main)
        try await builder.jj("status")
        try await builder.jj("workspace", "add", builder.agent, "--name=agent", "--revision=@-")
        try await builder.jj("describe", "--message=agent work", in: builder.agent)
        try builder.write("from the agent\n", to: "h.txt", in: builder.agent)
        try await builder.jj("status", in: builder.agent)

        var commits: [String: String] = [:]
        for description in ["base", "parent", "agent work"] {
            let revision = "description(exact:\"\(description)\\n\")"
            commits[description] = try await builder.jj("log", "--no-graph", "--revisions=" + revision, "--template=commit_id")
        }
        return JJRepository(root: root, commits: commits)
    }

    /// What jj says about a revision in the first workspace, or in `folder`,
    /// through a template, reading only what its last operation recorded.
    public func log(_ revision: String, _ template: String, in folder: String? = nil) async throws -> String {
        try await jj("log", "--ignore-working-copy", "--no-graph", "--revisions=" + revision, "--template=" + template, in: folder)
    }

    public func write(_ text: String, to path: String, in folder: String) throws {
        try text.write(toFile: folder + "/" + path, atomically: true, encoding: .utf8)
    }

    /// Runs jj in `folder`, or in the first workspace, and returns what it
    /// printed, with jj's configuration kept to the tests' own.
    @discardableResult
    public func jj(_ arguments: String..., in folder: String? = nil) async throws -> String {
        guard let executable = Self.executable else { throw JJRepositoryError.noJJ }
        let programs = Programs(searchPath: ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")
        var command = ProgramCommand(executable, arguments, in: folder ?? main)
        command.environment = ["JJ_CONFIG": configuration]
        command.timeout = .seconds(30)
        let result = try await programs.run(command)
        guard result.succeeded else { throw JJRepositoryError.failed(command.description, result.errorOutput) }
        return result.text
    }

    /// How many operations jj has recorded, counted on disk, so that counting
    /// doesn't add one.
    public func operationCount() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: main + "/.jj/repo/op_store/operations").count
    }

    /// Puts a new commit on `main` at `origin`, as someone else's push would,
    /// from a clone of its own beside the workspaces, and returns its hash
    /// (decision 148).
    @discardableResult
    public func pushToOrigin(_ message: String) async throws -> String {
        let git = try await SubmoduleRepository.git()
        let clone = root + "/elsewhere"
        if FileManager.default.fileExists(atPath: clone) {
            _ = try await git.run(GitCommand("pull", "--quiet", "--ff-only", in: clone))
        } else {
            _ = try await git.run(GitCommand("clone", "--quiet", "--branch=main", origin, clone, in: root))
        }
        try write(message + "\n", to: "elsewhere.txt", in: clone)
        _ = try await git.run(GitCommand("add", "elsewhere.txt", in: clone))
        _ = try await git.run(GitCommand("commit", "--quiet", "--message=" + message, in: clone))
        _ = try await git.run(GitCommand("push", "--quiet", "origin", "HEAD:main", in: clone))
        return try await git.text(GitCommand("rev-parse", "HEAD", in: clone))
    }

    /// Merges a branch on the origin into its main, as merging a pull
    /// request on a host does, from the clone `pushToOrigin` commits in, and
    /// returns the merge's commit ID.
    public func mergeOnOrigin(_ branch: String, message: String) async throws -> String {
        let git = try await SubmoduleRepository.git()
        let clone = root + "/elsewhere"
        if FileManager.default.fileExists(atPath: clone) {
            _ = try await git.run(GitCommand("pull", "--quiet", "--ff-only", in: clone))
        } else {
            _ = try await git.run(GitCommand("clone", "--quiet", "--branch=main", origin, clone, in: root))
        }
        _ = try await git.run(GitCommand("fetch", "--quiet", "origin", branch, in: clone))
        _ = try await git.run(GitCommand("merge", "--quiet", "--no-ff", "--message=" + message, "FETCH_HEAD", in: clone))
        _ = try await git.run(GitCommand("push", "--quiet", "origin", "HEAD:main", in: clone))
        return try await git.text(GitCommand("rev-parse", "HEAD", in: clone))
    }
}

public enum JJRepositoryError: Error, CustomStringConvertible {
    case noJJ
    case failed(String, String)

    public var description: String {
        switch self {
        case .noJJ: "There's no jj to run."
        case .failed(let command, let message): "\(command) failed: \(message)"
        }
    }
}
