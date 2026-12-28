import Foundation
import GitRunner

/// The git that the tests run.
public enum TestGit {
    /// Variables that keep the user's and the system's configuration out of
    /// the tests, git's and jj's, and make git's messages English. jj runs
    /// with git's environment, so this is jj's too.
    public static let isolatedEnvironment = [
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "LC_ALL": "C",
        "JJ_CONFIG": jjConfiguration,
    ]

    /// jj's configuration for the tests, which names who makes changes.
    private static let jjConfiguration: String = {
        let path = FileManager.default.temporaryDirectory.appending(path: "roga-tests-jj-config.toml").path
        try? #"""
            [user]
            name = "Sam Lee"
            email = "sam.lee@example.com"

            """#.write(toFile: path, atomically: true, encoding: .utf8)
        return path
    }()

    /// The first supported git on the `PATH` the tests run with. CI puts the
    /// git it's testing first.
    public static func installation() async throws -> GitInstallation {
        try await located.value
    }

    /// A `Git` for the tests, which keeps the user's configuration out.
    public static func make(log: CommandLog = CommandLog()) async throws -> Git {
        Git(installation: try await installation(), log: log, environment: isolatedEnvironment)
    }

    private static let located = Task { () throws -> GitInstallation in
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        return try await GitInstallation.locate(configuredPath: nil, searchPath: path)
    }
}

/// The arguments of the push that deletes a branch from a remote as long as it's
/// still on the commit its copy in `folder` is on (decision 209).
public func pushDeleting(_ branch: String, from remote: String = "origin", in folder: String) async throws -> [String] {
    let tip = try await TestGit.make().text(GitCommand("rev-parse", "refs/remotes/\(remote)/\(branch)", in: folder))
    return ["push", "--delete", "--force-with-lease=refs/heads/\(branch):\(tip)", remote, "refs/heads/\(branch)"]
}
