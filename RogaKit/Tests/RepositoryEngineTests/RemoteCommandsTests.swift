import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// Fetching, pulling and pushing, between clones of a bare copy of the `basic`
/// repository. `other` stands for someone else pushing to the remote.
@Suite(.timeLimit(.minutes(1)))
struct RemoteCommandsTests {
    struct Clones {
        var folder: String
        var remote: String
        var work: String
        var other: String
        var log: CommandLog
        var session: RepositorySession
    }

    func clones() async throws -> Clones {
        let fixture = try await Fixture.repository("basic")
        let folder = try makeTemporaryFolder()
        let remote = folder + "/remote.git"
        try await runGit("clone", "--quiet", "--bare", "--no-local", fixture, remote, in: fixture)
        try await runGit("clone", "--quiet", remote, folder + "/work", in: folder)
        try await runGit("clone", "--quiet", remote, folder + "/other", in: folder)
        let log = CommandLog()
        let session = try await RepositorySession.open(containing: folder + "/work", git: try await TestGit.make(log: log))
        return Clones(folder: folder, remote: remote, work: folder + "/work", other: folder + "/other", log: log, session: session)
    }

    @discardableResult
    func commit(_ message: String, in folder: String, file: String? = nil, text: String = "") async throws -> String {
        if let file { try text.write(toFile: folder + "/" + file, atomically: true, encoding: .utf8) }
        try await runGit("add", "--all", in: folder)
        try await runGit("-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "--quiet", "--allow-empty", "-m", message, in: folder)
        return try await runGit("rev-parse", "HEAD", in: folder)
    }

    /// Puts a commit on the remote's `main`, from someone else.
    @discardableResult
    func pushFromOther(_ clones: Clones, _ message: String = "From someone else", file: String? = nil, text: String = "") async throws -> String {
        let id = try await commit(message, in: clones.other, file: file, text: text)
        try await runGit("push", "--quiet", in: clones.other)
        return id
    }

    func head(of clones: Clones) async throws -> String {
        try await runGit("rev-parse", "HEAD", in: clones.work)
    }

    func fetchCount(_ clones: Clones) -> Int {
        clones.log.entries.filter { $0.arguments.contains("fetch") }.count
    }

    /// Starts a quiet fetch that won't finish by itself, because the remote takes
    /// longer to answer than a test may run, and returns once git has started.
    func startStuckQuietFetch(_ clones: Clones) async throws -> Task<FetchRecord, Never> {
        let script = clones.folder + "/slow-upload-pack"
        try "#!/bin/sh\nsleep 120\n".write(toFile: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        try await runGit("config", "remote.origin.uploadpack", script, in: clones.work)
        let session = clones.session
        let fetch = Task { await session.fetchQuietly(from: "origin") }
        while fetchCount(clones) == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        return fetch
    }

    /// Makes the remote take `seconds` to answer each fetch, pull and push
    /// from `work`.
    func slowDownTheRemote(_ clones: Clones, by seconds: Double) async throws {
        let script = clones.folder + "/slow-upload-pack"
        try "#!/bin/sh\nsleep \(seconds)\nexec git-upload-pack \"$@\"\n".write(toFile: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        try await runGit("config", "remote.origin.uploadpack", script, in: clones.work)
    }

    /// Returns once git has started `count` commands that have `verb` among
    /// their arguments.
    func waitForGit(_ verb: String, _ clones: Clones, count: Int = 1) async throws {
        while clones.log.entries.filter({ $0.arguments.contains(verb) }).count < count {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: Where a branch stands

    @Test func readsWhatEachBranchTracks() async throws {
        let clones = try await clones()
        try await runGit("branch", "--no-track", "agent", in: clones.work)
        let refs = try await clones.session.refs(in: clones.work).refs
        #expect(refs.first { $0.name == "refs/heads/main" }?.upstream == "refs/remotes/origin/main")
        #expect(refs.first { $0.name == "refs/heads/agent" }?.upstream == nil)
        #expect(refs.first { $0.name == "refs/remotes/origin/main" }?.upstream == nil)
    }

    @Test func saysHowFarABranchIsFromItsUpstream() async throws {
        let clones = try await clones()
        var status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.branch == "refs/heads/main")
        #expect(status.upstream == "refs/remotes/origin/main")
        #expect(status.ahead == 0 && status.behind == 0)
        #expect(status.remote == "origin")
        #expect(status.pullRebase == nil)

        try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        try await commit("Mine too", in: clones.work)
        try await runGit("fetch", "--quiet", in: clones.work)
        status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.ahead == 2 && status.behind == 1)
    }

    @Test func aDetachedHeadHasNoStatus() async throws {
        let clones = try await clones()
        try await runGit("switch", "--quiet", "--detach", in: clones.work)
        #expect(try await clones.session.branchStatus(in: clones.work) == nil)
    }

    @Test func aBranchWithoutCommitsHasNoStatus() async throws {
        let clones = try await clones()
        try await runGit("switch", "--quiet", "--orphan", "fresh", in: clones.work)
        #expect(try await clones.session.branchStatus(in: clones.work) == nil)
    }

    @Test func aBranchThatWasNeverPushedKnowsWhereItWouldGo() async throws {
        let clones = try await clones()
        try await runGit("switch", "--quiet", "-c", "agent", in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.upstream == nil && !status.upstreamIsGone)
        #expect(status.remote == "origin")
        #expect(status.push == .firstTime(remote: "origin"))
    }

    @Test func aRepositoryWithoutRemotesHasNothingToFetch() async throws {
        let clones = try await clones()
        try await runGit("remote", "remove", "origin", in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.remote == nil && status.pushRemote == nil && status.push == nil)
    }

    @Test func noticesAnUpstreamThatsGone() async throws {
        let clones = try await clones()
        try await runGit("switch", "--quiet", "-c", "agent", in: clones.work)
        try await runGit("push", "--quiet", "--set-upstream", "origin", "agent", in: clones.work)
        try await runGit("push", "--quiet", "--delete", "origin", "agent", in: clones.other)
        try await runGit("fetch", "--quiet", "--prune", in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.upstream == nil && status.upstreamIsGone)
        #expect(status.push == .firstTime(remote: "origin"))
    }

    @Test func aBranchsOwnRebaseSettingComesFirst() async throws {
        let clones = try await clones()
        try await runGit("config", "pull.rebase", "true", in: clones.work)
        #expect(try await clones.session.branchStatus(in: clones.work)?.pullRebase == "true")
        try await runGit("config", "branch.main.rebase", "false", in: clones.work)
        #expect(try await clones.session.branchStatus(in: clones.work)?.pullRebase == "false")
    }

    @Test func listsTheCommitsBetweenTwoRefs() async throws {
        let clones = try await clones()
        let theirs = try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        let mine = try await head(of: clones)
        try await runGit("fetch", "--quiet", in: clones.work)
        let upstream = "refs/remotes/origin/main"
        #expect(try await clones.session.commits(from: "HEAD", to: upstream, limit: 10, in: clones.work).map(\.hex) == [theirs])
        #expect(try await clones.session.commits(from: upstream, to: "HEAD", limit: 10, in: clones.work).map(\.hex) == [mine])
    }

    // MARK: Fetching by itself

    @Test func fetchesQuietlyWithoutWritingFetchHead() async throws {
        let clones = try await clones()
        let theirs = try await pushFromOther(clones)
        let record = await clones.session.fetchQuietly(from: "origin")
        #expect(record.failure == nil)
        #expect(record.lastFetched != nil)
        #expect(try await runGit("rev-parse", "origin/main", in: clones.work) == theirs)
        #expect(!FileManager.default.fileExists(atPath: clones.work + "/.git/FETCH_HEAD"))
    }

    @Test func fetchesQuietlyAtMostOnceAMinute() async throws {
        let clones = try await clones()
        _ = await clones.session.fetchQuietly(from: "origin")
        _ = await clones.session.fetchQuietly(from: "origin")
        #expect(fetchCount(clones) == 1)
        _ = await clones.session.fetchQuietly(from: "origin", minimumInterval: .zero)
        #expect(fetchCount(clones) == 2)
    }

    @Test func aQuietFetchIsDueOnceAMinute() async throws {
        let clones = try await clones()
        #expect(await clones.session.quietFetchIsDue())
        _ = await clones.session.fetchQuietly(from: "origin")
        #expect(await !clones.session.quietFetchIsDue())
        #expect(await clones.session.quietFetchIsDue(minimumInterval: .zero))
    }

    /// A window that asks while another's fetch runs waits for it, and shows
    /// that a fetch is running.
    @Test func aQuietFetchIsDueWhileOneRuns() async throws {
        let clones = try await clones()
        let fetch = try await startStuckQuietFetch(clones)
        #expect(await clones.session.quietFetchIsDue())
        // A push stops it, since the remote would take longer than the test.
        try await commit("Mine", in: clones.work)
        try await clones.session.push(.toUpstream, in: clones.work)
        _ = await fetch.value
    }

    @Test func fetchingQuietlyWhileOneRunsWaitsForIt() async throws {
        let clones = try await clones()
        let session = clones.session
        async let first = session.fetchQuietly(from: "origin", minimumInterval: .zero)
        async let second = session.fetchQuietly(from: "origin", minimumInterval: .zero)
        let (one, other) = await (first, second)
        #expect(fetchCount(clones) == 1)
        // The one that waited hears what became of the fetch too.
        #expect(one == other)
    }

    @Test func aQuietFetchRecordsItsFailureAndKeepsTheLastDate() async throws {
        let clones = try await clones()
        let worked = await clones.session.fetchQuietly(from: "origin")
        try await runGit("remote", "set-url", "origin", clones.folder + "/gone.git", in: clones.work)
        let failed = await clones.session.fetchQuietly(from: "origin", minimumInterval: .zero)
        #expect(failed.failure?.isEmpty == false)
        #expect(failed.lastFetched == worked.lastFetched)
    }

    @Test func stopsAQuietFetchThatTakesTooLong() async throws {
        let clones = try await clones()
        let record = await clones.session.fetchQuietly(from: "origin", timeLimit: .zero)
        #expect(record.failure == RepositoryError.fetchTookTooLong.description)
    }

    @Test func aPushStopsAQuietFetchRatherThanWaitingForIt() async throws {
        let clones = try await clones()
        let fetch = try await startStuckQuietFetch(clones)
        try await commit("Mine", in: clones.work)

        try await clones.session.push(.toUpstream, in: clones.work)

        // Stopping it says nothing about the remote.
        #expect(await fetch.value.failure == nil)
        let local = try await head(of: clones)
        #expect(try await runGit("rev-parse", "main", in: clones.remote) == local)
    }

    @Test func aStoppedQuietFetchDoesntCountTowardTheMinute() async throws {
        let clones = try await clones()
        let fetch = try await startStuckQuietFetch(clones)
        try await commit("Mine", in: clones.work)
        try await clones.session.push(.toUpstream, in: clones.work)
        _ = await fetch.value

        try await runGit("config", "--unset", "remote.origin.uploadpack", in: clones.work)
        _ = await clones.session.fetchQuietly(from: "origin")
        #expect(fetchCount(clones) == 2)
    }

    @Test func aFetchSomeoneAskedForThrows() async throws {
        let clones = try await clones()
        try await clones.session.fetch(from: "origin", in: clones.work)
        #expect(await clones.session.lastFetch().failure == nil)
        try await runGit("remote", "set-url", "origin", clones.folder + "/gone.git", in: clones.work)
        await #expect(throws: GitError.self) {
            try await clones.session.fetch(from: "origin", in: clones.work)
        }
        #expect(await clones.session.lastFetch().failure != nil)
    }

    @Test func aFetchSomeoneAskedForCountsTowardTheMinute() async throws {
        let clones = try await clones()
        try await clones.session.fetch(from: "origin", in: clones.work)
        _ = await clones.session.fetchQuietly(from: "origin")
        #expect(fetchCount(clones) == 1)
    }

    /// A fetch someone asks for while Roga's own runs stops that one and takes
    /// its place, and stays the running fetch until it ends (issue 256).
    @Test func aFetchSomeoneAsksForTakesOverFromAQuietOne() async throws {
        let clones = try await clones()
        try await slowDownTheRemote(clones, by: 1)
        let session = clones.session
        let quiet = Task { await session.fetchQuietly(from: "origin", minimumInterval: .zero) }
        try await waitForGit("fetch", clones)
        let asked = Task { try await session.fetch(from: "origin", in: clones.work) }
        try await waitForGit("fetch", clones, count: 2)
        try await Task.sleep(for: .milliseconds(100))
        // Due whatever the interval, because a fetch is running.
        #expect(await session.quietFetchIsDue(minimumInterval: .seconds(3600)))
        try await asked.value
        // Stopping it says nothing about the remote.
        #expect(await quiet.value.failure == nil)
        #expect(await !session.quietFetchIsDue())
    }

    /// Roga doesn't fetch by itself while a pull runs, since the two can't run
    /// together and nobody is waiting for the fetch (issue 257).
    @Test func noQuietFetchStartsWhileAPullRuns() async throws {
        let clones = try await clones()
        try await slowDownTheRemote(clones, by: 1)
        let session = clones.session
        let pull = Task { try await session.pull(.fastForward, in: clones.work) }
        try await waitForGit("pull", clones)
        #expect(await !session.quietFetchIsDue())
        _ = await session.fetchQuietly(from: "origin")
        #expect(fetchCount(clones) == 0)
        try await pull.value
        #expect(await session.quietFetchIsDue())
    }

    /// A fetch someone asks for while a pull runs waits for the pull to end (issue 257).
    @Test func aFetchSomeoneAsksForWaitsForAPull() async throws {
        let clones = try await clones()
        try await slowDownTheRemote(clones, by: 1)
        let session = clones.session
        let pull = Task { try await session.pull(.fastForward, in: clones.work) }
        try await waitForGit("pull", clones)
        try await session.fetch(from: "origin", in: clones.work)
        try await pull.value
        let entries = clones.log.entries
        let pulled = try #require(entries.first { $0.arguments.contains("pull") })
        let fetched = try #require(entries.first { $0.arguments.contains("fetch") })
        #expect(fetched.started.timeIntervalSince(pulled.started) > 0.8)
    }

    @Test func beforeFetchingItSaysWhenSomeoneElseDid() async throws {
        let clones = try await clones()
        #expect(await clones.session.lastFetch().lastFetched == nil)
        try await runGit("fetch", "--quiet", in: clones.work)
        #expect(await clones.session.lastFetch().lastFetched != nil)
    }

    // MARK: Pulling

    @Test func fastForwardsABranchThatsBehind() async throws {
        let clones = try await clones()
        let theirs = try await pushFromOther(clones)
        try await clones.session.pull(.fastForward, in: clones.work)
        #expect(try await head(of: clones) == theirs)
    }

    @Test func aFastForwardRefusesADivergedBranchAndChangesNothing() async throws {
        let clones = try await clones()
        try await pushFromOther(clones)
        let mine = try await commit("Mine", in: clones.work)
        await #expect(throws: GitError.self) {
            try await clones.session.pull(.fastForward, in: clones.work)
        }
        #expect(try await head(of: clones) == mine)
        #expect(try await clones.session.stoppedWork(in: clones.work) == nil)
    }

    @Test func rebasesADivergedBranch() async throws {
        let clones = try await clones()
        let theirs = try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        try await clones.session.pull(.rebase, in: clones.work)
        #expect(try await runGit("rev-parse", "HEAD~1", in: clones.work) == theirs)
        #expect(try await runGit("log", "-1", "--format=%s", in: clones.work) == "Mine")
    }

    @Test func mergesADivergedBranchWithoutAskingForAMessage() async throws {
        let clones = try await clones()
        let theirs = try await pushFromOther(clones)
        let mine = try await commit("Mine", in: clones.work)
        try await runGit("config", "user.name", "T", in: clones.work)
        try await runGit("config", "user.email", "t@example.com", in: clones.work)
        // Merging was asked for, whatever this says.
        try await runGit("config", "pull.ff", "only", in: clones.work)
        try await clones.session.pull(.merge, in: clones.work)
        #expect(try await runGit("rev-parse", "HEAD^1", in: clones.work) == mine)
        #expect(try await runGit("rev-parse", "HEAD^2", in: clones.work) == theirs)
    }

    @Test func followsTheUsersConfiguration() async throws {
        let clones = try await clones()
        let theirs = try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        try await runGit("config", "pull.rebase", "true", in: clones.work)
        try await clones.session.pull(.configured, in: clones.work)
        #expect(try await runGit("rev-parse", "HEAD~1", in: clones.work) == theirs)
    }

    @Test func undoesAPullThatStoppedOnAConflict() async throws {
        for (pull, stopped) in [(Pull.merge, StoppedWork.merge), (.rebase, .rebase(branch: "refs/heads/main"))] {
            let clones = try await clones()
            try await pushFromOther(clones, file: "conflict.txt", text: "theirs\n")
            let mine = try await commit("Mine", in: clones.work, file: "conflict.txt", text: "mine\n")
            try await runGit("config", "user.name", "T", in: clones.work)
            try await runGit("config", "user.email", "t@example.com", in: clones.work)

            await #expect(throws: GitError.self) {
                try await clones.session.pull(pull, in: clones.work)
            }
            #expect(try await clones.session.stoppedWork(in: clones.work) == stopped)

            try await clones.session.abort(stopped, in: clones.work)
            #expect(try await clones.session.stoppedWork(in: clones.work) == nil)
            #expect(try await head(of: clones) == mine)
            #expect(try String(contentsOfFile: clones.work + "/conflict.txt", encoding: .utf8) == "mine\n")
        }
    }

    @Test func aPatchBeingAppliedIsntARebase() async throws {
        let clones = try await clones()
        let folder = try await runGit("rev-parse", "--path-format=absolute", "--git-path", "rebase-apply", in: clones.work)
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        #expect(try await clones.session.stoppedWork(in: clones.work) == .rebase(branch: nil))
        FileManager.default.createFile(atPath: folder + "/applying", contents: nil)
        #expect(try await clones.session.stoppedWork(in: clones.work) == nil)
        #expect(await clones.session.stoppedWorkFromFiles(in: clones.work) == nil)
    }

    /// The sidebar reads it for every worktree without git, from the folder a
    /// linked worktree's `.git` file points to.
    @Test func readsWhatStoppedFromItsFilesAsGitDoes() async throws {
        for (pull, stopped) in [(Pull.merge, StoppedWork.merge), (.rebase, .rebase(branch: "refs/heads/agent"))] {
            let clones = try await clones()
            let linked = clones.folder + "/linked"
            try await runGit("worktree", "add", "--quiet", "-b", "agent", "--track", linked, "origin/main", in: clones.work)
            try await runGit("config", "user.name", "T", in: clones.work)
            try await runGit("config", "user.email", "t@example.com", in: clones.work)
            #expect(await clones.session.stoppedWorkFromFiles(in: linked) == nil)

            try await pushFromOther(clones, file: "conflict.txt", text: "theirs\n")
            try await commit("Mine", in: linked, file: "conflict.txt", text: "mine\n")
            await #expect(throws: GitError.self) {
                try await clones.session.pull(pull, in: linked)
            }
            #expect(try await clones.session.stoppedWork(in: linked) == stopped)
            #expect(await clones.session.stoppedWorkFromFiles(in: linked) == stopped)
            #expect(await clones.session.stoppedWorkFromFiles(in: clones.work) == nil)
        }
    }

    @Test func aFolderThatIsntAWorktreeHasNothingStopped() async throws {
        let folder = try makeTemporaryFolder()
        #expect(RemoteCommands.gitDirectory(ofWorktree: folder) == nil)
        try "not a pointer\n".write(toFile: folder + "/.git", atomically: true, encoding: .utf8)
        #expect(RemoteCommands.gitDirectory(ofWorktree: folder) == nil)
        try "gitdir: ../elsewhere/.git/worktrees/x\n".write(toFile: folder + "/.git", atomically: true, encoding: .utf8)
        #expect(RemoteCommands.gitDirectory(ofWorktree: folder) == folder + "/../elsewhere/.git/worktrees/x")
    }

    @Test func saysHowFarSeveralBranchesAreFromTheirUpstreams() async throws {
        let clones = try await clones()
        try await runGit("branch", "--no-track", "loose", in: clones.work)
        try await runGit("branch", "--track", "agent", "origin/main", in: clones.work)
        try await runGit("push", "--quiet", "origin", "main:short-lived", in: clones.work)
        try await runGit("branch", "--track", "orphaned", "origin/short-lived", in: clones.work)
        try await runGit("push", "--quiet", "origin", "--delete", "short-lived", in: clones.work)
        try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        try await runGit("fetch", "--quiet", in: clones.work)

        let branches = ["refs/heads/main", "refs/heads/agent", "refs/heads/loose", "refs/heads/orphaned", "refs/heads/missing"]
        let counts = try await clones.session.upstreams(of: branches, in: clones.work)
        #expect(counts.upstreams == [
            "refs/heads/main": UpstreamCounts(ahead: 1, behind: 1),
            "refs/heads/agent": UpstreamCounts(ahead: 0, behind: 1),
            "refs/heads/orphaned": UpstreamCounts(isGone: true),
        ])
        // loose has nothing that main doesn't.
        #expect(counts.aheadOfMain.isEmpty)
        #expect(try await clones.session.upstreams(of: [], in: clones.work) == BranchCounts())
    }

    @Test func countsWhatABranchThatWasNeverPushedHasThatMainDoesnt() async throws {
        let clones = try await clones()
        // main is a commit behind its upstream, which the agent's branch
        // starts from, and a commit ahead, which it doesn't have.
        try await pushFromOther(clones)
        try await runGit("fetch", "--quiet", in: clones.work)
        try await commit("Not pushed", in: clones.work)
        try await runGit("switch", "--quiet", "--no-track", "-c", "agent", "origin/main", in: clones.work)
        try await commit("First", in: clones.work)
        try await commit("Second", in: clones.work)
        try await runGit("switch", "--quiet", "main", in: clones.work)
        try await runGit("branch", "--no-track", "loose", "main", in: clones.work)

        let branches = ["refs/heads/main", "refs/heads/agent", "refs/heads/loose"]
        let counts = try await clones.session.upstreams(of: branches, in: clones.work)
        #expect(counts.aheadOfMain == ["refs/heads/agent": MainCounts(main: "main", ahead: 2)])
        #expect(counts.upstreams.keys.sorted() == ["refs/heads/main"])
    }

    @Test func countsAgainstTheRemotesMainWhenMainHasNoUpstream() async throws {
        let clones = try await clones()
        // main was pushed without -u, so only origin/HEAD says where its
        // commits are on the remote, and it's a commit behind them.
        try await runGit("branch", "--unset-upstream", "main", in: clones.work)
        try await pushFromOther(clones)
        try await runGit("fetch", "--quiet", in: clones.work)
        try await runGit("switch", "--quiet", "--no-track", "-c", "agent", "origin/main", in: clones.work)
        try await commit("First", in: clones.work)
        try await commit("Second", in: clones.work)
        try await runGit("switch", "--quiet", "main", in: clones.work)

        let counts = try await clones.session.upstreams(of: ["refs/heads/main", "refs/heads/agent"], in: clones.work)
        #expect(counts.aheadOfMain == ["refs/heads/agent": MainCounts(main: "main", ahead: 2)])
    }

    @Test func withoutAMainBranchNothingIsCountedAgainstIt() async throws {
        let clones = try await clones()
        try await runGit("remote", "set-head", "origin", "--delete", in: clones.work)
        try await runGit("branch", "--move", "main", "trunk", in: clones.work)
        try await runGit("switch", "--quiet", "--no-track", "-c", "agent", in: clones.work)
        try await commit("Mine", in: clones.work)

        let counts = try await clones.session.upstreams(of: ["refs/heads/agent"], in: clones.work)
        #expect(counts == BranchCounts())
    }

    // MARK: Pushing

    @Test func pushesToTheUpstream() async throws {
        let clones = try await clones()
        let mine = try await commit("Mine", in: clones.work)
        try await clones.session.push(.toUpstream, in: clones.work)
        #expect(try await runGit("rev-parse", "main", in: clones.remote) == mine)
    }

    @Test func aFirstPushSetsTheUpstream() async throws {
        let clones = try await clones()
        try await runGit("switch", "--quiet", "-c", "agent", in: clones.work)
        let mine = try await commit("Mine", in: clones.work)
        try await clones.session.push(.firstTime(remote: "origin"), in: clones.work)
        #expect(try await runGit("rev-parse", "agent", in: clones.remote) == mine)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.upstream == "refs/remotes/origin/agent")
        #expect(status.ahead == 0 && status.behind == 0)
    }

    @Test func gitRejectsAPushOverCommitsItHasntFetched() async throws {
        let clones = try await clones()
        let theirs = try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        await #expect(throws: GitError.self) {
            try await clones.session.push(.toUpstream, in: clones.work)
        }
        #expect(try await runGit("rev-parse", "main", in: clones.remote) == theirs)
    }

    /// What Force Push runs for the branch `work` is on.
    func forcePush(_ clones: Clones) async throws -> Push {
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        return try await clones.session.forcePush(of: status, in: clones.work)
    }

    @Test func forcePushOverwritesCommitsTheBranchHasSeen() async throws {
        let clones = try await clones()
        // The branch has this commit, and then it's rewritten.
        try await commit("First try", in: clones.work)
        try await runGit("push", "--quiet", in: clones.work)
        try await runGit("reset", "--quiet", "--hard", "HEAD~1", in: clones.work)
        let mine = try await commit("Second try", in: clones.work)
        try await clones.session.push(try await forcePush(clones), in: clones.work)
        #expect(try await runGit("rev-parse", "main", in: clones.remote) == mine)
    }

    /// The reason for `--force-if-includes`: with a fetch by itself, the remote
    /// branch can have moved to commits nobody here has seen, which a lease alone
    /// would overwrite.
    @Test func forcePushRefusesCommitsThatOnlyAQuietFetchHasSeen() async throws {
        let clones = try await clones()
        let theirs = try await pushFromOther(clones)
        try await commit("Mine", in: clones.work)
        _ = await clones.session.fetchQuietly(from: "origin")
        let push = try await forcePush(clones)
        await #expect(throws: GitError.self) {
            try await clones.session.push(push, in: clones.work)
        }
        #expect(try await runGit("rev-parse", "main", in: clones.remote) == theirs)
    }

    /// `work` on `fix`, which has been pushed with one commit of its own.
    func pushedFix(_ clones: Clones) async throws {
        try await runGit("switch", "--quiet", "-c", "fix", in: clones.work)
        try await commit("Fix", in: clones.work, file: "fix.txt", text: "fix\n")
        try await runGit("push", "--quiet", "--set-upstream", "origin", "HEAD", in: clones.work)
    }

    /// The remote's commit is the branch's own, from before the rebase
    /// (decision 207).
    @Test func aBranchRebasedOntoANewMainNeedsAForcePush() async throws {
        let clones = try await clones()
        try await pushedFix(clones)
        _ = try await pushFromOther(clones)
        try await runGit("fetch", "--quiet", in: clones.work)
        try await runGit("rebase", "--quiet", "origin/main", in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.ahead == 2)
        #expect(status.behind == 1)
        #expect(status.needsForcePush)
        #expect(status.pullBringsBackOldCommits)

        let mine = try await runGit("rev-parse", "HEAD", in: clones.work)
        try await clones.session.push(try await forcePush(clones), in: clones.work)
        #expect(try await runGit("rev-parse", "fix", in: clones.remote) == mine)
        #expect(try await clones.session.branchStatus(in: clones.work)?.needsForcePush == false)
    }

    /// Even after a rebase here, since the push would lose what they did.
    @Test func aBranchSomeoneElsePushedToDoesntNeedAForcePush() async throws {
        let clones = try await clones()
        try await pushedFix(clones)
        try await runGit("fetch", "--quiet", in: clones.other)
        try await runGit("switch", "--quiet", "fix", in: clones.other)
        try await commit("From someone else", in: clones.other, file: "theirs.txt", text: "theirs\n")
        try await runGit("push", "--quiet", "origin", "HEAD", in: clones.other)
        try await runGit("commit", "--quiet", "--amend", "--message=Again", in: clones.work)
        try await runGit("fetch", "--quiet", in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.behind == 2)
        #expect(status.canChooseForcePush)
        #expect(!status.needsForcePush)
    }

    /// Its reflog has everyone's commits, from every pull.
    @Test func mainNeverNeedsAForcePush() async throws {
        let clones = try await clones()
        _ = try await pushFromOther(clones)
        try await runGit("pull", "--quiet", "--ff-only", in: clones.work)
        try await runGit("reset", "--quiet", "--hard", "HEAD~1", in: clones.work)
        try await commit("Mine", in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.canChooseForcePush)
        #expect(!status.needsForcePush)
    }

    /// `work` on a branch it pushed as `agent/fix`, then renamed and amended.
    /// Gives the commit that's on the remote, and the one that replaces it.
    func renamedAndAmended(_ clones: Clones) async throws -> (pushed: String, mine: String) {
        try await runGit("switch", "--quiet", "-c", "agent/fix", in: clones.work)
        let pushed = try await commit("First try", in: clones.work)
        try await runGit("push", "--quiet", "--set-upstream", "origin", "HEAD", in: clones.work)
        try await runGit("branch", "-m", "agent/fix", "fix-login", in: clones.work)
        try await runGit("reset", "--quiet", "--hard", "HEAD~1", in: clones.work)
        return (pushed, try await commit("Second try", in: clones.work))
    }

    /// Puts a commit on the remote's `agent/fix`, from someone else.
    func pushToFixFromOther(_ clones: Clones) async throws -> String {
        try await runGit("fetch", "--quiet", in: clones.other)
        try await runGit("switch", "--quiet", "agent/fix", in: clones.other)
        let theirs = try await commit("From someone else", in: clones.other)
        try await runGit("push", "--quiet", "origin", "HEAD", in: clones.other)
        return theirs
    }

    /// `--force-if-includes` rejects this one, since git looks for the commits
    /// in the reflog of a local `agent/fix` (decision 206).
    @Test func forcePushOfARenamedBranchReplacesItsUpstream() async throws {
        let clones = try await clones()
        let (pushed, mine) = try await renamedAndAmended(clones)
        let replaced = try #require(ObjectID(hex: pushed))
        let push = try await forcePush(clones)
        #expect(push == .forceFormerName("fix-login", remote: "origin", onRemote: "agent/fix", replacing: replaced))
        try await clones.session.push(push, in: clones.work)
        #expect(try await runGit("rev-parse", "agent/fix", in: clones.remote) == mine)
    }

    @Test func forcePushOfARenamedBranchRefusesCommitsThatOnlyAFetchHasSeen() async throws {
        let clones = try await clones()
        _ = try await renamedAndAmended(clones)
        let theirs = try await pushToFixFromOther(clones)
        _ = await clones.session.fetchQuietly(from: "origin")
        await #expect(throws: RepositoryError.notInReflog(branch: "refs/heads/fix-login", upstream: "refs/remotes/origin/agent/fix")) {
            _ = try await forcePush(clones)
        }
        #expect(try await runGit("rev-parse", "agent/fix", in: clones.remote) == theirs)
    }

    /// Whatever happens after the question was asked, git only replaces the
    /// commit it was asked about, even once a fetch has brought in another.
    @Test func forcePushOfARenamedBranchRefusesWhenTheRemoteHasMovedSince() async throws {
        let clones = try await clones()
        _ = try await renamedAndAmended(clones)
        let push = try await forcePush(clones)
        let theirs = try await pushToFixFromOther(clones)
        _ = await clones.session.fetchQuietly(from: "origin")
        await #expect(throws: GitError.self) {
            try await clones.session.push(push, in: clones.work)
        }
        #expect(try await runGit("rev-parse", "agent/fix", in: clones.remote) == theirs)
    }

    /// `work` on `fix`, started from the remote's `develop`, with the last
    /// commit there dropped, which is as much a force push over it as any.
    func startedFromDevelop(_ clones: Clones) async throws -> (develop: String, mine: String) {
        try await runGit("switch", "--quiet", "-c", "develop", in: clones.work)
        let develop = try await commit("On develop", in: clones.work)
        try await runGit("push", "--quiet", "origin", "develop", in: clones.work)
        try await runGit("switch", "--quiet", "-c", "fix", "--track", "origin/develop", in: clones.work)
        try await runGit("reset", "--quiet", "--hard", "HEAD~1", in: clones.work)
        return (develop, try await commit("Mine", in: clones.work))
    }

    /// Whatever git's settings would make of it (decisions 205 and 206).
    @Test(arguments: ["simple", "upstream", "current", "matching"])
    func aBranchStartedFromAnotherOnlyEverPushesToItsOwn(pushDefault: String) async throws {
        let clones = try await clones()
        try await runGit("config", "push.default", pushDefault, in: clones.work)
        let (develop, mine) = try await startedFromDevelop(clones)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.upstream == "refs/remotes/origin/develop")
        // There's nothing of its own on the remote to overwrite yet.
        await #expect(throws: RepositoryError.self) { _ = try await forcePush(clones) }

        try await clones.session.push(try #require(status.push), in: clones.work)
        #expect(try await runGit("rev-parse", "fix", in: clones.remote) == mine)
        #expect(try await runGit("rev-parse", "develop", in: clones.remote) == develop)
        #expect(try await clones.session.branchStatus(in: clones.work)?.upstream == "refs/remotes/origin/fix")
    }

    /// Pushed without becoming the upstream, and then amended, so that only a
    /// force push gets anywhere. Another branch that has moved stays where it is
    /// on the remote, which `push.default=matching` would send along.
    @Test func forcePushOfABranchStartedFromAnotherReplacesItsOwn() async throws {
        let clones = try await clones()
        try await runGit("config", "push.default", "matching", in: clones.work)
        let (develop, _) = try await startedFromDevelop(clones)
        try await runGit("push", "--quiet", "origin", "fix:fix", in: clones.work)
        let main = try await runGit("rev-parse", "main", in: clones.remote)
        try await runGit("branch", "--force", "main", "HEAD", in: clones.work)
        try await runGit("reset", "--quiet", "--hard", "HEAD~1", in: clones.work)
        let mine = try await commit("Again", in: clones.work)

        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.push == nil)
        #expect(status.branchAheadOfPush == "refs/remotes/origin/fix")
        let push = try await forcePush(clones)
        #expect(push == .forceOwnName("fix", remote: "origin", setsUpstream: true))
        try await clones.session.push(push, in: clones.work)
        #expect(try await runGit("rev-parse", "fix", in: clones.remote) == mine)
        #expect(try await runGit("rev-parse", "develop", in: clones.remote) == develop)
        #expect(try await runGit("rev-parse", "main", in: clones.remote) == main)
        #expect(try await clones.session.branchStatus(in: clones.work)?.upstream == "refs/remotes/origin/fix")
    }

    /// The branch it was about, whatever has been checked out since.
    @Test func forcePushGoesOnBeingAboutTheSameBranch() async throws {
        let clones = try await clones()
        _ = try await renamedAndAmended(clones)
        try await runGit("branch", "-m", "fix-login", "agent/fix", in: clones.work)
        let mine = try await runGit("rev-parse", "agent/fix", in: clones.work)
        let push = try await forcePush(clones)
        let main = try await runGit("rev-parse", "main", in: clones.remote)
        try await runGit("switch", "--quiet", "main", in: clones.work)
        try await clones.session.push(push, in: clones.work)
        #expect(try await runGit("rev-parse", "agent/fix", in: clones.remote) == mine)
        #expect(try await runGit("rev-parse", "main", in: clones.remote) == main)
    }

    /// The remote's branch is gone, and a tag of its name is on the same commit.
    @Test func forcePushNeverMovesATag() async throws {
        let clones = try await clones()
        let (pushed, _) = try await renamedAndAmended(clones)
        let push = try await forcePush(clones)
        try await runGit("update-ref", "refs/tags/agent/fix", pushed, in: clones.remote)
        try await runGit("branch", "--quiet", "-D", "agent/fix", in: clones.remote)
        await #expect(throws: GitError.self) {
            try await clones.session.push(push, in: clones.work)
        }
        #expect(try await runGit("rev-parse", "refs/tags/agent/fix", in: clones.remote) == pushed)
    }

    /// A fork that pulls from the original and pushes to its own remote.
    @Test func forcePushGoesWherePushesGo() async throws {
        let clones = try await clones()
        try await runGit("clone", "--quiet", "--bare", "--no-local", clones.remote, clones.folder + "/original.git", in: clones.folder)
        try await runGit("remote", "add", "upstream", clones.folder + "/original.git", in: clones.work)
        try await runGit("fetch", "--quiet", "upstream", in: clones.work)
        try await runGit("config", "remote.pushDefault", "origin", in: clones.work)
        try await runGit("switch", "--quiet", "-c", "fix", "--track", "upstream/main", in: clones.work)
        let original = try await runGit("rev-parse", "main", in: clones.folder + "/original.git")
        try await commit("First try", in: clones.work)
        try await runGit("push", "--quiet", "origin", "HEAD", in: clones.work)
        try await runGit("reset", "--quiet", "--hard", "HEAD~1", in: clones.work)
        let mine = try await commit("Second try", in: clones.work)
        try await clones.session.push(try await forcePush(clones), in: clones.work)
        #expect(try await runGit("rev-parse", "fix", in: clones.remote) == mine)
        #expect(try await runGit("for-each-ref", "--format=%(refname) %(objectname)", "refs/heads/main", "refs/heads/fix", in: clones.folder + "/original.git") == "refs/heads/main " + original)
    }

    /// With one remote that isn't called `origin`, a branch that tracks one here.
    @Test func aBranchStartedFromOneHereGoesToTheOnlyRemote() async throws {
        let clones = try await clones()
        try await runGit("remote", "rename", "origin", "github", in: clones.work)
        try await runGit("switch", "--quiet", "-c", "fix", "--track", "main", in: clones.work)
        let mine = try await commit("Mine", in: clones.work)
        let status = try #require(try await clones.session.branchStatus(in: clones.work))
        #expect(status.push == .firstTime(remote: "github"))
        try await clones.session.push(try #require(status.push), in: clones.work)
        #expect(try await runGit("rev-parse", "fix", in: clones.remote) == mine)
    }

    // MARK: Pushing a tag

    func tags(in folder: String) async throws -> [String] {
        try await runGit("for-each-ref", "--format=%(refname)", "refs/tags", in: folder).split(separator: "\n").map(String.init)
    }

    @Test func pushesOnlyTheTagItsAskedTo() async throws {
        let clones = try await clones()
        let before = try await tags(in: clones.remote)
        let tip = try #require(ObjectID(hex: try await head(of: clones)))
        try await clones.session.create(NewTag(name: "v0.0.1", commit: tip), in: clones.work)
        try await runGit("tag", "v0.0.2", in: clones.work)
        // A branch of the same name would make `git push origin v0.0.1` ambiguous.
        try await runGit("branch", "v0.0.1", in: clones.work)

        try await clones.session.push(.tag("v0.0.1", remote: "origin"), in: clones.work)
        #expect(try await runGit("rev-parse", "refs/tags/v0.0.1", in: clones.remote) == tip.hex)
        #expect(try await tags(in: clones.remote) == (before + ["refs/tags/v0.0.1"]).sorted())
        #expect(try await runGit("for-each-ref", "refs/heads/v0.0.1", in: clones.remote).isEmpty)
    }

    @Test func gitRefusesATagTheRemoteHasOnAnotherCommit() async throws {
        let clones = try await clones()
        let theirs = try await commit("Theirs", in: clones.other)
        try await runGit("tag", "v0.0.1", in: clones.other)
        try await runGit("push", "--quiet", "origin", "refs/tags/v0.0.1", in: clones.other)
        try await runGit("tag", "v0.0.1", in: clones.work)

        let error = await #expect(throws: GitError.self) {
            try await clones.session.push(.tag("v0.0.1", remote: "origin"), in: clones.work)
        }
        #expect(error?.message.contains("already exists") == true)
        #expect(try await runGit("rev-parse", "refs/tags/v0.0.1", in: clones.remote) == theirs)
    }

    @Test func aTagTheRemoteHasOnTheSameCommitIsUpToDate() async throws {
        let clones = try await clones()
        try await runGit("tag", "v0.0.1", in: clones.work)
        try await runGit("push", "--quiet", "origin", "refs/tags/v0.0.1", in: clones.work)
        try await clones.session.push(.tag("v0.0.1", remote: "origin"), in: clones.work)
    }

    // MARK: New branches

    @Test func createsABranchAndSwitchesToIt() async throws {
        let clones = try await clones()
        let before = try await head(of: clones)
        try await clones.session.create(NewBranch(name: "fix-retry"), in: clones.work)
        #expect(try await runGit("symbolic-ref", "HEAD", in: clones.work) == "refs/heads/fix-retry")
        #expect(try await head(of: clones) == before)
    }

    @Test func createsABranchInANewWorktreeBesideThisOne() async throws {
        let clones = try await clones()
        try await clones.session.create(NewBranch(name: "tm/fix", inNewWorktree: true), in: clones.work)
        #expect(try await runGit("symbolic-ref", "HEAD", in: clones.work) == "refs/heads/main")
        let worktree = try #require(try await clones.session.worktrees().first { $0.branch == "refs/heads/tm/fix" })
        #expect(worktree.path == clones.folder + "/tm-fix")
    }

    @Test func gitRefusesABranchThatExists() async throws {
        let clones = try await clones()
        try await runGit("branch", "taken", in: clones.work)
        await #expect(throws: GitError.self) {
            try await clones.session.create(NewBranch(name: "taken"), in: clones.work)
        }
    }
}
