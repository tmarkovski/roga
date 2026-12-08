import Foundation
import GitRunner
import Testing
import TestSupport
@testable import AgentHooks

/// The worktree hooks of decision 160, run against real colocated
/// repositories with the real jj and git, as Claude Code would run them.
@Suite(.enabled(if: JJRepository.isAvailable), .timeLimit(.minutes(1)))
struct WorktreeHookTests {
    /// The hook's environment: the launcher's `ROGA_GIT` and `ROGA_JJ`, and
    /// jj's configuration kept to the tests' own.
    func environment(_ repository: JJRepository) async throws -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["ROGA_GIT"] = try await SubmoduleRepository.git().installation.executable
        environment["ROGA_JJ"] = JJRepository.executable
        environment["JJ_CONFIG"] = repository.configuration
        environment["CLAUDE_PROJECT_DIR"] = nil
        // Nothing of the Mac's own git configuration, such as a global
        // ignore file that already leaves out .claude/worktrees.
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["XDG_CONFIG_HOME"] = repository.root + "/xdg"
        return environment
    }

    func run(_ action: String, _ input: [String: String], _ environment: [String: String]) throws -> WorktreeHook.Outcome {
        WorktreeHook.run(arguments: [action], input: try JSONSerialization.data(withJSONObject: input), environment: environment)
    }

    func workspaces(_ repository: JJRepository) async throws -> [String] {
        try await repository.jj("workspace", "list", "--ignore-working-copy", "-T", #"name ++ "\n""#)
            .split(separator: "\n").map(String.init)
    }

    func gitWorktrees(_ repository: JJRepository) async throws -> String {
        let git = try await SubmoduleRepository.git()
        return try await git.text(GitCommand("worktree", "list", "--porcelain", in: repository.main))
    }

    @Test func makesAJJWorkspaceInClaudeCodesWorktreesFolder() async throws {
        let repository = try await JJRepository.make()
        let environment = try await environment(repository)
        let folder = repository.main + "/.claude/worktrees/bold-oak-a3f2"

        let outcome = try run("create", ["cwd": repository.main, "name": "bold-oak-a3f2"], environment)
        #expect(outcome == .created(folder))

        // jj knows it, and made it a git worktree too.
        #expect(try await workspaces(repository).contains("bold-oak-a3f2"))
        #expect(FileManager.default.fileExists(atPath: folder + "/.jj"))
        #expect(try await gitWorktrees(repository).contains("worktree " + folder + "\n"))
        // It starts on main, where jj's default puts a new workspace.
        #expect(try await repository.log("bold-oak-a3f2@-", "commit_id") == repository.commits["base"])
        // The main folder's working copy doesn't take its files for new ones.
        #expect(try await !repository.jj("diff", "--name-only", "-r", "@").contains(".claude"))
        let exclude = try String(contentsOfFile: repository.main + "/.git/info/exclude", encoding: .utf8)
        #expect(exclude.hasSuffix("\n.claude/worktrees/\n"))
    }

    @Test func usesTheWorkspaceAgainForASessionOfTheSameName() async throws {
        let repository = try await JJRepository.make()
        let environment = try await environment(repository)
        let input = ["cwd": repository.main, "name": "again"]
        let first = try run("create", input, environment)
        try repository.write("kept\n", to: "kept.txt", in: repository.main + "/.claude/worktrees/again")

        #expect(try run("create", input, environment) == first)
        #expect(FileManager.default.fileExists(atPath: repository.main + "/.claude/worktrees/again/kept.txt"))
        // The exclusion goes in once.
        let exclude = try String(contentsOfFile: repository.main + "/.git/info/exclude", encoding: .utf8)
        #expect(exclude.components(separatedBy: ".claude/worktrees/").count == 2)
    }

    @Test func startsFromTheWorkspaceTheSessionIsIn() async throws {
        let repository = try await JJRepository.make()
        let environment = try await environment(repository)
        // CLAUDE_PROJECT_DIR wins over cwd, as it's where the session started.
        var fromAgent = environment
        fromAgent["CLAUDE_PROJECT_DIR"] = repository.agent
        let outcome = try run("create", ["cwd": repository.main, "name": "feature/auth"], fromAgent)

        // Slashes become dashes, and the folder is in the main folder all the same.
        #expect(outcome == .created(repository.main + "/.claude/worktrees/feature-auth"))
        #expect(try await workspaces(repository).contains("feature-auth"))
    }

    @Test func refusesWhatItCantMake() async throws {
        let repository = try await JJRepository.make()
        let environment = try await environment(repository)

        for name in ["", "../escape", ".hidden", "-flag", "two words", "a:b"] {
            let outcome = try run("create", ["cwd": repository.main, "name": name], environment)
            guard case .failed = outcome else {
                Issue.record("made a workspace named \(name)")
                continue
            }
        }
        // A folder that's in the way and isn't one of jj's workspaces.
        try FileManager.default.createDirectory(atPath: repository.main + "/.claude/worktrees/taken", withIntermediateDirectories: true)
        #expect(try run("create", ["cwd": repository.main, "name": "taken"], environment)
            == .failed("\(repository.main)/.claude/worktrees/taken already exists, and it isn't one of this repository's jj workspaces."))

        // Without jj, it says how to turn the plugin off rather than making a
        // git worktree. Homebrew's jj would be found on this Mac, so the tools
        // are given.
        let git = try await SubmoduleRepository.git().installation.executable
        let withoutJJ = WorktreeHook.create(name: "nojj", from: repository.main, tools: .init(git: git, jj: nil), environment: environment) { _ in }
        guard case .failed(let message) = withoutJJ else {
            Issue.record("made a workspace without jj")
            return
        }
        #expect(message.hasPrefix("Can't find jj."))
        #expect(message.contains("claude plugin uninstall roga-jj-workspaces@roga --scope local"))
        #expect(!FileManager.default.fileExists(atPath: repository.main + "/.claude/worktrees/nojj"))
    }

    @Test func refusesARepositoryJJDoesntShare() async throws {
        let repository = try await JJRepository.make()
        let environment = try await environment(repository)
        let plain = repository.root + "/plain"
        let git = try await SubmoduleRepository.git()
        try FileManager.default.createDirectory(atPath: plain, withIntermediateDirectories: true)
        _ = try await git.run(GitCommand("init", "--quiet", in: plain))

        guard case .failed(let message) = try run("create", ["cwd": plain, "name": "x"], environment) else {
            Issue.record("made a worktree in a repository without jj")
            return
        }
        #expect(message == "\(plain) isn't a jj repository. Turn jj workspaces off in it with `claude plugin uninstall roga-jj-workspaces@roga --scope local`.")
    }

    @Test func removingKeepsTheWorkInTheRepository() async throws {
        let repository = try await JJRepository.make()
        let environment = try await environment(repository)
        guard case .created(let folder) = try run("create", ["cwd": repository.main, "name": "done"], environment) else {
            Issue.record("didn't make the workspace")
            return
        }
        try repository.write("finished\n", to: "work.txt", in: folder)
        // jj hasn't seen the file yet, so removing has to record it.
        let change = try await repository.log("done@", "change_id")

        #expect(try run("remove", ["worktree_path": folder], environment) == .removed)
        #expect(!FileManager.default.fileExists(atPath: folder))
        #expect(try await !workspaces(repository).contains("done"))
        #expect(try await !gitWorktrees(repository).contains(folder))
        #expect(try await repository.jj("file", "show", "--ignore-working-copy", "-r", change, "work.txt") == "finished\n")
    }

    @Test func forgetsAWorkspaceWhoseFolderIsGone() async throws {
        let repository = try await JJRepository.make()
        let environment = try await environment(repository)
        guard case .created(let folder) = try run("create", ["cwd": repository.main, "name": "gone"], environment) else {
            Issue.record("didn't make the workspace")
            return
        }
        try FileManager.default.removeItem(atPath: folder)

        #expect(try run("remove", ["worktree_path": folder], environment) == .removed)
        #expect(try await !workspaces(repository).contains("gone"))
        #expect(try await !gitWorktrees(repository).contains(folder))
    }

    @Test func removesAGitWorktreeOnlyThroughGit() async throws {
        let repository = try await JJRepository.make()
        let environment = try await environment(repository)
        let git = try await SubmoduleRepository.git()
        let folder = repository.main + "/.claude/worktrees/plain"
        _ = try await git.run(GitCommand("worktree", "add", "--quiet", "-b", "worktree-plain", folder, "main", in: repository.main))
        try repository.write("unsaved\n", to: "f.txt", in: folder)

        // git refuses a worktree with changes nobody committed, and it stays.
        guard case .failed(let message) = try run("remove", ["worktree_path": folder], environment) else {
            Issue.record("removed a worktree with uncommitted changes")
            return
        }
        #expect(message.hasPrefix("git kept the worktree: "))
        #expect(FileManager.default.fileExists(atPath: folder + "/f.txt"))
    }

    @Test func neverRemovesAFolderOutsideClaudeCodesWorktrees() async throws {
        let repository = try await JJRepository.make()
        let environment = try await environment(repository)
        #expect(try run("remove", ["worktree_path": repository.agent], environment)
            == .failed("Won't remove \(repository.agent), which isn't in a .claude/worktrees folder."))
        #expect(FileManager.default.fileExists(atPath: repository.agent + "/h.txt"))
        #expect(try run("remove", [:], environment) == .failed("The hook's input has no worktree_path."))
        #expect(try run("delete", [:], environment) == .failed("Usage: roga worktree create|remove, with the hook's JSON on standard input."))
    }
}

/// What doesn't need a repository.
struct WorktreeHookArgumentTests {
    @Test func isAskedOnlyForTheWorktreeCommand() {
        #expect(WorktreeHook.isAsked(arguments: ["/Applications/Roga.app/Contents/Helpers/roga", "worktree", "create"]))
        #expect(!WorktreeHook.isAsked(arguments: ["roga", "hook", "--host", "claude", "--event", "Stop"]))
        #expect(!WorktreeHook.isAsked(arguments: ["roga"]))
    }

    @Test func namesTheFolderAsAWorktreesWouldBe() {
        #expect(WorktreeHook.folderName(for: "bold-oak-a3f2") == "bold-oak-a3f2")
        #expect(WorktreeHook.folderName(for: "feature/auth") == "feature-auth")
        #expect(WorktreeHook.folderName(for: "pr-1234") == "pr-1234")
        #expect(WorktreeHook.folderName(for: "v1.2_rc+1") == "v1.2_rc+1")
        for refused in ["", ".x", "-x", "a..b", "a b", "a:b", "é", String(repeating: "a", count: 201)] {
            #expect(WorktreeHook.folderName(for: refused) == nil, "\(refused)")
        }
    }

    @Test func findsGitAndJJWhereTheLauncherSaysFirst() {
        let tools = WorktreeHook.Tools(environment: ["ROGA_GIT": "/bin/sh", "ROGA_JJ": "/bin/ls", "PATH": "/nonexistent"])
        #expect(tools == WorktreeHook.Tools(git: "/bin/sh", jj: "/bin/ls"))
        #expect(tools.jjGitArguments == ["--config", #"git.executable-path="/bin/sh""#])
        #expect(WorktreeHook.Tools.tomlQuoted(#"/Users/o"neil\bin/git"#) == #""/Users/o\"neil\\bin/git""#)
        let fallback = WorktreeHook.Tools(environment: ["ROGA_GIT": "/nonexistent/git", "PATH": "/usr/bin", "HOME": "/nonexistent"])
        #expect(fallback.git == "/usr/bin/git")
    }
}
