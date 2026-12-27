import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// Renaming a branch here and nowhere else, and pushing it afterwards to the
/// upstream it kept (decision 120), against real git.
@Suite(.timeLimit(.minutes(1)))
struct BranchRenameTests {
    struct Clones {
        /// The repository everyone pushes to, whose branch is `main`.
        var remote: String
        /// A clone on `agent/fix`, which has been pushed and tracks
        /// `origin/agent/fix`.
        var work: String
        var session: RepositorySession
    }

    func clones() async throws -> Clones {
        let root = try makeTemporaryFolder()
        let seed = root + "/seed"
        try FileManager.default.createDirectory(atPath: seed, withIntermediateDirectories: true)
        try await runGit("init", "--quiet", "--initial-branch=main", in: seed)
        try await configure(seed)
        try await runGit("commit", "--quiet", "--allow-empty", "--message=First", in: seed)
        try await runGit("clone", "--quiet", "--bare", seed, root + "/remote.git", in: root)
        try await runGit("clone", "--quiet", root + "/remote.git", root + "/work", in: root)
        let work = root + "/work"
        try await configure(work)
        try await runGit("switch", "--quiet", "--create", "agent/fix", in: work)
        try await runGit("commit", "--quiet", "--allow-empty", "--message=Mine", in: work)
        try await runGit("push", "--quiet", "--set-upstream", "origin", "agent/fix", in: work)
        return Clones(remote: root + "/remote.git", work: work, session: try await openSession(work))
    }

    func configure(_ repository: String) async throws {
        try await runGit("config", "user.name", "Ana", in: repository)
        try await runGit("config", "user.email", "ana@example.com", in: repository)
        // What a new clone has anyway, said here so that nobody's own
        // settings change what these tests find.
        try await runGit("config", "push.default", "simple", in: repository)
    }

    /// The remote's branches, by their short names.
    func remoteBranches(_ clones: Clones) async throws -> [String] {
        try await runGit("for-each-ref", "--format=%(refname:short)", "refs/heads/", in: clones.remote)
            .split(separator: "\n").map(String.init)
    }

    @Test func renamesTheBranchHereAndKeepsItsUpstream() async throws {
        let clones = try await clones()
        try await clones.session.rename(BranchRename(branch: "agent/fix", name: "fix-login"), in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.branch == "refs/heads/fix-login")
        #expect(status.upstream == "refs/remotes/origin/agent/fix")
        #expect(status.upstreamOnRemote == "refs/heads/agent/fix")
        #expect(status.tracksFormerName)
        // Nothing happens on the remote.
        #expect(try await remoteBranches(clones) == ["agent/fix", "main"])
    }

    @Test func aRenamedBranchPushesToItsUpstreamByName() async throws {
        let clones = try await clones()
        try await clones.session.rename(BranchRename(branch: "agent/fix", name: "fix-login"), in: clones.work)
        try await runGit("commit", "--quiet", "--allow-empty", "--message=More", in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        // A plain push refuses, since the names differ.
        await #expect(throws: GitError.self) { try await clones.session.push(.toUpstream, in: clones.work) }
        let push = try #require(status.push)
        try await clones.session.push(push, in: clones.work)
        let head = try await runGit("rev-parse", "HEAD", in: clones.work)
        #expect(try await runGit("rev-parse", "agent/fix", in: clones.remote) == head)
        #expect(try await remoteBranches(clones) == ["agent/fix", "main"])
        // The remote branch here has moved too, so there's nothing left to push.
        #expect(try await clones.session.branchStatus(in: clones.work)?.ahead == 0)
    }

    /// How the branch checked out, and the same branch in a menu, say where its
    /// pushes go.
    func tracksFormerName(_ clones: Clones, _ branch: String) async throws -> [Bool?] {
        let head = try #require(ObjectID(hex: try await runGit("rev-parse", "HEAD", in: clones.work)))
        let relations = try await clones.session.refRelations(to: head, in: clones.work)
        return [try await clones.session.branchStatus(in: clones.work)?.tracksFormerName, relations["refs/heads/" + branch]?.upstream?.isFormerName]
    }

    @Test func aRenameIsRememberedThroughAnother() async throws {
        let clones = try await clones()
        // This would otherwise make git look for `^Branch` as it's written.
        try await runGit("config", "grep.patternType", "fixed", in: clones.work)
        try await runGit("branch", "--move", "agent/fix", "mid", in: clones.work)
        try await runGit("branch", "--move", "mid", "fix-login", in: clones.work)
        #expect(try await tracksFormerName(clones, "fix-login") == [true, true])
        // Back to the name the remote has, there's nothing to tell apart.
        try await runGit("branch", "--move", "fix-login", "agent/fix", in: clones.work)
        #expect(try await tracksFormerName(clones, "agent/fix") == [false, false])
        #expect(try await clones.session.branchStatus(in: clones.work)?.pushDestination?.name == "agent/fix")
    }

    /// The remote branch belongs to someone else in each of these, though the
    /// branch tracks it by another name (decision 205).
    @Test func aBranchStartedFromAnotherWasntRenamed() async throws {
        let clones = try await clones()
        try await runGit("switch", "--quiet", "--create", "fix", "--track", "origin/agent/fix", in: clones.work)
        #expect(try await tracksFormerName(clones, "fix") == [false, false])
        // A commit can't pass for a rename.
        try await runGit("commit", "--quiet", "--allow-empty", "--message=Branch: renamed refs/heads/agent/fix to refs/heads/fix", in: clones.work)
        #expect(try await tracksFormerName(clones, "fix") == [false, false])
    }

    @Test func aCopyOfARenamedBranchWasntRenamed() async throws {
        let clones = try await clones()
        try await runGit("branch", "--move", "agent/fix", "fix-login", in: clones.work)
        try await runGit("branch", "--copy", "fix-login", "copy", in: clones.work)
        try await runGit("switch", "--quiet", "copy", in: clones.work)
        #expect(try await tracksFormerName(clones, "copy") == [false, false])
    }

    @Test func aBranchWhoseOldNameIsTakenAgainLeavesItTheRemoteBranch() async throws {
        let clones = try await clones()
        try await runGit("branch", "--move", "agent/fix", "fix-login", in: clones.work)
        try await runGit("branch", "agent/fix", "origin/agent/fix", in: clones.work)
        #expect(try await tracksFormerName(clones, "fix-login") == [false, false])
    }

    /// As someone does who has committed to main by mistake, whatever main is
    /// called.
    @Test(arguments: ["main", "trunk"])
    func aBranchThatWasMainDoesntPushThere(main: String) async throws {
        let clones = try await clones()
        try await runGit("branch", "--move", "main", main == "main" ? "unused" : main, in: clones.remote)
        if main == "main" { try await runGit("branch", "--move", "unused", main, in: clones.remote) }
        try await runGit("fetch", "--quiet", "--prune", "origin", in: clones.work)
        try await runGit("remote", "set-head", "origin", main, in: clones.work)
        try await runGit("switch", "--quiet", "--force-create", main, "--track", "origin/" + main, in: clones.work)
        try await runGit("branch", "--move", main, "oops", in: clones.work)
        try await runGit("commit", "--quiet", "--allow-empty", "--message=Oops", in: clones.work)
        #expect(try await tracksFormerName(clones, "oops") == [false, false])
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.push == .firstTime(remote: "origin"))
    }

    @Test func refusesANameAnotherBranchHas() async throws {
        let clones = try await clones()
        await #expect(throws: GitError.self) {
            try await clones.session.rename(BranchRename(branch: "agent/fix", name: "main"), in: clones.work)
        }
        #expect(try await clones.session.branchStatus(in: clones.work)?.branch == "refs/heads/agent/fix")
    }

    @Test func aBranchWithoutAnUpstreamStaysWithoutOne() async throws {
        let clones = try await clones()
        try await runGit("switch", "--quiet", "--create", "agent/new", in: clones.work)
        try await clones.session.rename(BranchRename(branch: "agent/new", name: "new-idea"), in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.branch == "refs/heads/new-idea")
        #expect(status.upstream == nil)
        #expect(status.upstreamOnRemote == nil)
        #expect(status.push == .firstTime(remote: "origin"))
    }
}
