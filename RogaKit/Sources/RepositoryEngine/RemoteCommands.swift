import Foundation
import GitCore
import GitRunner

/// The commands that fetch, pull and push (decisions 19 and 20), which all use
/// the user's own credential helpers and SSH setup.
enum RemoteCommands {
    /// The fetch Roga runs by itself. It leaves `FETCH_HEAD` alone, because the
    /// user or an agent may be about to use it, and it starts no gc in the
    /// background and no fetches in submodules. It can't ask anyone for
    /// anything, so a credential that needs asking for fails instead.
    static func quietFetch(from remote: String, in directory: String) -> GitCommand {
        var command = GitCommand(
            "fetch", "--no-write-fetch-head", "--no-auto-maintenance", "--no-recurse-submodules", remote,
            in: directory
        )
        command.priority = .utility
        command.environment.merge(quietEnvironment) { $1 }
        return command
    }

    /// What stops git, ssh and Git Credential Manager from asking anyone for
    /// anything, for a fetch nobody asked for, which jj's fetch gets too
    /// (decision 148).
    static let quietEnvironment = [
        "GIT_ASKPASS": "/usr/bin/true",
        "SSH_ASKPASS_REQUIRE": "never",
        "GCM_INTERACTIVE": "never",
    ]

    /// A command someone asked for, which changes the repository, so it can
    /// take optional locks. Nobody can answer an editor, so a merge keeps its
    /// message and an interactive rebase runs as it is.
    static func asked(_ arguments: [String], in worktree: String) -> GitCommand {
        var command = GitCommand(arguments, in: worktree)
        command.takesOptionalLocks = true
        command.environment["GIT_MERGE_AUTOEDIT"] = "no"
        command.environment["GIT_EDITOR"] = "true"
        command.environment["GIT_SEQUENCE_EDITOR"] = "true"
        return command
    }

    /// Works out the force push that overwrites the remote branch a branch pushes
    /// to. For a branch that was renamed, it makes sure first that the branch has
    /// had every commit there, which git only does when the names match (decision
    /// 206).
    static func forcePush(of status: BranchStatus, in worktree: String, git: Git) async throws -> Push {
        guard let destination = status.pushDestination, let copy = destination.copy else {
            throw RepositoryError.noSuchRef(status.upstream ?? status.branch)
        }
        var resolve = GitCommand("rev-parse", "--verify", "--quiet", copy + "^{commit}", in: worktree)
        resolve.successStatuses = [0, 1]
        guard let tip = ObjectID(hex: try await git.text(resolve)), let push = status.forcePush(replacing: tip) else {
            throw RepositoryError.noSuchRef(copy)
        }
        guard destination.isFormerName else { return push }
        guard try await hasHad(everythingOn: tip.hex, branch: status.branch, in: worktree, git: git) else {
            throw RepositoryError.notInReflog(branch: status.branch, upstream: copy)
        }
        return push
    }

    /// Whether a branch has ever had every commit on `tip`, going by its reflog,
    /// as `--force-if-includes` does. A rename takes the reflog along.
    ///
    /// - Parameters:
    ///   - tip: A commit's hash, or a ref's full name.
    ///   - branch: The branch's full name.
    static func hasHad(everythingOn tip: String, branch: String, in worktree: String, git: Git) async throws -> Bool {
        // Every commit the branch has been on, and the one it's on now.
        var reflog = GitCommand("rev-list", "--walk-reflogs", branch, "--", in: worktree)
        reflog.environment["GIT_NO_LAZY_FETCH"] = "1"
        let had = try await git.text(reflog).split(separator: "\n")
        let input = ([tip, "^" + branch] + had.map { "^" + $0 }).joined(separator: "\n") + "\n"
        var list = GitCommand("rev-list", "--max-count=1", "--stdin", in: worktree)
        list.environment["GIT_NO_LAZY_FETCH"] = "1"
        return try await git.run(list, input: Array(input.utf8)).output.isEmpty
    }

    /// Says whether a worktree is partway through a merge, a rebase or a revert,
    /// whoever started it. A pull that hit a conflict leaves it that way, and so
    /// does a revert that hit one or was left uncommitted.
    static func stoppedWork(in worktree: String, git: Git) async throws -> StoppedWork? {
        let command = GitCommand(
            "rev-parse", "--path-format=absolute",
            "--git-path", "MERGE_HEAD", "--git-path", "rebase-merge", "--git-path", "rebase-apply", "--git-path", "REVERT_HEAD", "--git-path", "CHERRY_PICK_HEAD",
            in: worktree
        )
        let paths = try await git.text(command).split(separator: "\n").map(String.init)
        guard paths.count == 5 else { return nil }
        return stoppedWork(mergeHead: paths[0], rebaseFolders: [paths[1], paths[2]], revertHead: paths[3], cherryPickHead: paths[4])
    }

    /// Says the same by reading the worktree's own git directory, without git,
    /// for a quick look at every worktree. It's nil when it can't find that
    /// directory.
    static func stoppedWorkFromFiles(in worktree: String) -> StoppedWork? {
        guard let directory = gitDirectory(ofWorktree: worktree) else { return nil }
        return stoppedWork(
            mergeHead: directory + "/MERGE_HEAD",
            rebaseFolders: [directory + "/rebase-merge", directory + "/rebase-apply"],
            revertHead: directory + "/REVERT_HEAD",
            cherryPickHead: directory + "/CHERRY_PICK_HEAD"
        )
    }

    /// A rebase that stopped has a `CHERRY_PICK_HEAD` too, so its folders come first.
    private static func stoppedWork(mergeHead: String, rebaseFolders: [String], revertHead: String, cherryPickHead: String) -> StoppedWork? {
        if FileManager.default.fileExists(atPath: mergeHead) { return .merge }
        for folder in rebaseFolders where FileManager.default.fileExists(atPath: folder) {
            // `git am` uses this folder too, and `git rebase --abort` won't undo it.
            if FileManager.default.fileExists(atPath: folder + "/applying") { return nil }
            let head = (try? String(contentsOfFile: folder + "/head-name", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .rebase(branch: head?.hasPrefix("refs/heads/") == true ? head : nil)
        }
        if let text = try? String(contentsOfFile: revertHead, encoding: .utf8) {
            return .revert(commit: ObjectID(hex: text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        if let text = try? String(contentsOfFile: cherryPickHead, encoding: .utf8) {
            return .cherryPick(commit: ObjectID(hex: text.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        return nil
    }

    /// The git directory that's a worktree's own: its `.git` folder, or the
    /// folder its `.git` file points to, which is how a linked worktree has it.
    static func gitDirectory(ofWorktree worktree: String) -> String? {
        let dotGit = (worktree as NSString).appendingPathComponent(".git")
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isFolder) else { return nil }
        if isFolder.boolValue { return dotGit }
        guard let text = try? String(contentsOfFile: dotGit, encoding: .utf8),
              let line = text.split(whereSeparator: \.isNewline).first,
              line.hasPrefix("gitdir:")
        else { return nil }
        let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        return (path as NSString).isAbsolutePath ? path : (worktree as NSString).appendingPathComponent(path)
    }
}
