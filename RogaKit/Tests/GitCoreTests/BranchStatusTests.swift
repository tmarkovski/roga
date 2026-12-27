import Testing
@testable import GitCore

struct BranchStatusTests {
    func status(ahead: Int = 0, behind: Int = 0, pullRebase: String? = nil) -> BranchStatus {
        BranchStatus(branch: "refs/heads/main", upstream: "refs/remotes/origin/main", ahead: ahead, behind: behind, remote: "origin", pushRemote: "origin", pullRebase: pullRebase)
    }

    @Test func pullsOnlyWhenTheresSomethingToPull() {
        #expect(status().pull == nil)
        #expect(status(ahead: 2).pull == nil)
    }

    @Test func fastForwardsABranchThatsOnlyBehind() {
        #expect(status(behind: 3).pull == .fastForward)
        #expect(status(behind: 3, pullRebase: "true").pull == .fastForward)
    }

    @Test func aDivergedBranchPullsAsConfiguredOrAsks() {
        #expect(status(ahead: 1, behind: 3, pullRebase: "true").pull == .configured)
        #expect(status(ahead: 1, behind: 3, pullRebase: "false").pull == .configured)
        #expect(status(ahead: 1, behind: 3).pull == nil)
    }

    @Test func pushesOnlyWhatGitWouldAccept() {
        #expect(status().push == nil)
        #expect(status(ahead: 2).push == .toUpstream)
        #expect(status(ahead: 2, behind: 1).push == nil)
        #expect(status(behind: 1).push == nil)
    }

    @Test func aBranchWithoutAnUpstreamPushesToItsRemote() {
        let status = BranchStatus(branch: "refs/heads/agent", pushRemote: "fork")
        #expect(status.push == .firstTime(remote: "fork"))
        #expect(status.push?.arguments == ["push", "--set-upstream", "fork", "HEAD"])
        #expect(BranchStatus(branch: "refs/heads/agent").push == nil)
    }

    /// By its full name, so that a branch called the same can't go instead, and
    /// with no `--tags`, so that no other tag goes along with it.
    @Test func aTagIsPushedOnItsOwnByItsFullName() {
        #expect(Push.tag("v0.0.1", remote: "origin").arguments == ["push", "origin", "refs/tags/v0.0.1"])
    }

    @Test func aTagGoesWhereTheCurrentBranchPushes() {
        #expect(Push.remote(forTagWith: "fork", among: ["fork", "origin"]) == "fork")
    }

    @Test func withHeadDetachedATagGoesToOriginOrTheOnlyRemote() {
        #expect(Push.remote(forTagWith: nil, among: ["fork", "origin"]) == "origin")
        #expect(Push.remote(forTagWith: nil, among: ["fork"]) == "fork")
        #expect(Push.remote(forTagWith: nil, among: ["fork", "upstream"]) == nil)
        #expect(Push.remote(forTagWith: nil, among: []) == nil)
    }

    @Test func aNewWorktreeGoesNextToThisOne() {
        #expect(NewBranch(name: "fix-retry").arguments == ["switch", "-c", "fix-retry"])
        #expect(NewBranch(name: "tm/fix", inNewWorktree: true).arguments == ["worktree", "add", "-b", "tm/fix", "../tm-fix"])
    }

    func line(_ fields: String...) -> [UInt8] {
        Array(fields.joined(separator: "\0").utf8) + [UInt8(ascii: "\n")]
    }

    @Test func readsABranch() throws {
        let output = line("refs/heads/main", "refs/remotes/origin/main", "ahead 1, behind 3", "origin", "origin", "refs/heads/main")
        let entry = try #require(try BranchStatusParser.parse(output, branch: "refs/heads/main"))
        #expect(entry.upstream == "refs/remotes/origin/main")
        #expect(entry.counts == BranchListParser.Counts(ahead: 1, behind: 3))
        #expect(entry.trackedRemote == "origin")
        #expect(entry.upstreamOnRemote == "refs/heads/main")
        #expect(!entry.upstreamIsGone)
    }

    @Test func readsABranchWhoseUpstreamIsGone() throws {
        let output = line("refs/heads/main", "refs/remotes/origin/main", "gone", "origin", "origin", "refs/heads/main")
        let entry = try #require(try BranchStatusParser.parse(output, branch: "refs/heads/main"))
        #expect(entry.upstream == nil)
        #expect(entry.upstreamOnRemote == nil)
        #expect(entry.upstreamIsGone)
    }

    @Test func readsABranchWithoutAnUpstream() throws {
        let output = line("refs/heads/agent", "", "", "", "origin", "")
        let entry = try #require(try BranchStatusParser.parse(output, branch: "refs/heads/agent"))
        #expect(entry.upstream == nil)
        #expect(entry.trackedRemote == nil)
        #expect(entry.pushRemote == "origin")
    }

    @Test func findsNothingForABranchWithoutCommits() throws {
        #expect(try BranchStatusParser.parse([], branch: "refs/heads/main") == nil)
    }

    // MARK: Renaming

    /// A branch that was `old` and tracks `origin/old`, with a commit to push.
    func renamed(upstream: String = "refs/remotes/origin/old", onRemote: String = "refs/heads/old") -> BranchStatus {
        BranchStatus(branch: "refs/heads/new", upstream: upstream, ahead: 1, remote: "origin", pushRemote: "origin", upstreamOnRemote: onRemote)
    }

    @Test func aRenamedBranchPushesToItsUpstreamByName() {
        let status = renamed()
        #expect(status.push == .toUpstream)
        let push = status.push(main: "refs/remotes/origin/main")
        #expect(push == .otherBranch("new", remote: "origin", onRemote: "old"))
        #expect(push?.arguments == ["push", "origin", "new:old"])
    }

    @Test func aBranchCalledTheSameOnTheRemotePushesPlainly() {
        let status = renamed(upstream: "refs/remotes/origin/new", onRemote: "refs/heads/new")
        #expect(status.push(main: "refs/remotes/origin/main") == .toUpstream)
    }

    /// As `git worktree add -b new ../new origin/main` makes it (decision 205).
    @Test func aBranchTrackingMainPushesUnderItsOwnName() {
        var status = renamed(upstream: "refs/remotes/origin/main", onRemote: "refs/heads/main")
        let push = status.push(main: "refs/remotes/origin/main")
        #expect(push == .firstTime(remote: "origin"))
        #expect(push?.arguments == ["push", "--set-upstream", "origin", "HEAD"])
        // Main isn't where it goes, so being behind it is no reason to wait.
        status.behind = 3
        #expect(status.push(main: "refs/remotes/origin/main") == .firstTime(remote: "origin"))
        status.ahead = 0
        #expect(status.push(main: "refs/remotes/origin/main") == nil)
    }

    /// In a fork, `origin/HEAD` says which branch is main, and new branches
    /// start from the original's.
    @Test func aBranchTrackingAnotherRemotesMainPushesUnderItsOwnName() {
        var status = renamed(upstream: "refs/remotes/upstream/main", onRemote: "refs/heads/main")
        status.remote = "upstream"
        #expect(status.push(main: "refs/remotes/origin/main") == .firstTime(remote: "origin"))
    }

    /// As `branch.autoSetupMerge=always` makes one that starts from it.
    @Test func aBranchTrackingMainHerePushesUnderItsOwnName() {
        var status = renamed(upstream: "refs/heads/main")
        status.upstreamOnRemote = nil
        #expect(status.push(main: "refs/remotes/origin/main") == .firstTime(remote: "origin"))
        status.pushRemote = nil
        #expect(status.push(main: "refs/remotes/origin/main") == .toUpstream)
    }

    @Test func mainItselfPushesPlainly() {
        #expect(status(ahead: 1).push(main: "refs/remotes/origin/main") == .toUpstream)
        var fork = status(ahead: 1)
        fork.upstream = "refs/remotes/upstream/main"
        fork.remote = "upstream"
        fork.upstreamOnRemote = "refs/heads/main"
        #expect(fork.push(main: "refs/remotes/origin/main") == .toUpstream)
    }

    @Test func aRenamedBranchPushesPlainlyWhileMainIsUnknown() {
        #expect(renamed().push(main: nil) == .toUpstream)
    }

    @Test func aRenamedBranchBehindItsUpstreamHasNothingToPush() {
        var status = renamed()
        status.behind = 1
        #expect(status.push(main: "refs/remotes/origin/main") == nil)
    }

    // MARK: Force pushing

    @Test func aForcePushOverwritesAnUpstreamWithTheBranchsName() {
        #expect(status(ahead: 1, behind: 1).forcePushTarget(main: "refs/remotes/origin/main") == .sameName)
        // The names say enough, so there's no need to know which one is main.
        #expect(status(ahead: 1, behind: 1).forcePushTarget(main: nil) == .sameName)
    }

    @Test func aRenamedBranchForcePushesToItsUpstreamByName() throws {
        var status = renamed()
        status.behind = 1
        #expect(status.forcePushTarget(main: "refs/remotes/origin/main") == .otherName("old", remote: "origin"))
        // A name with a slash is all the branch's, not a remote's.
        status = renamed(upstream: "refs/remotes/origin/agent/fix", onRemote: "refs/heads/agent/fix")
        #expect(status.forcePushTarget(main: "refs/remotes/origin/main") == .otherName("agent/fix", remote: "origin"))

        let hash = String(repeating: "8f", count: 20)
        let push = Push.forceOtherName("new", remote: "origin", onRemote: "agent/fix", replacing: try #require(ObjectID(hex: hash)))
        #expect(push.arguments == ["push", "--force-with-lease=agent/fix:\(hash)", "origin", "new:agent/fix"])
    }

    /// A plain force push overwrites main for these when `push.default` is
    /// `upstream` (decision 206).
    @Test func aBranchTrackingMainNeverForcePushes() {
        let main = "refs/remotes/origin/main"
        #expect(renamed(upstream: main, onRemote: "refs/heads/main").forcePushTarget(main: main) == nil)
        #expect(renamed(upstream: "refs/remotes/upstream/main", onRemote: "refs/heads/main").forcePushTarget(main: main) == nil)
        var here = renamed(upstream: "refs/heads/main")
        here.upstreamOnRemote = nil
        #expect(here.forcePushTarget(main: main) == nil)
    }

    @Test func aRenamedBranchDoesntForcePushWhileMainIsUnknown() {
        #expect(renamed().forcePushTarget(main: nil) == nil)
    }

    @Test func thereIsNothingToForcePushToWithoutAnUpstreamOnARemote() {
        var status = renamed()
        status.upstreamOnRemote = nil
        #expect(status.forcePushTarget(main: "refs/remotes/origin/main") == nil)
        status.upstream = nil
        #expect(status.forcePushTarget(main: "refs/remotes/origin/main") == nil)
    }

    @Test func renamingRunsBranchMove() {
        let rename = BranchRename(branch: "agent/fix", name: "fix-login")
        #expect(rename.arguments == ["branch", "-m", "agent/fix", "fix-login"])
        #expect(!rename.keepsName)
        #expect(rename.problem == nil)
        #expect(BranchRename(branch: "fix", name: "fix").keepsName)
        #expect(BranchRename(branch: "fix", name: "-d").problem == .startsWithHyphen)
    }

    // MARK: Ahead of the main branch

    @Test func asksHowFarEachBranchIsFromEachBase() throws {
        let main = try #require(ObjectID(hexDigits: Array(String(repeating: "a", count: 40).utf8)))
        let upstream = try #require(ObjectID(hexDigits: Array(String(repeating: "b", count: 40).utf8)))
        #expect(AheadOfMainParser.format(comparingWith: [main, upstream]) == "%(refname)%00%(ahead-behind:\(main.hex))%00%(ahead-behind:\(upstream.hex))")
        #expect(AheadOfMainParser.format(comparingWith: [main]) == "%(refname)%00%(ahead-behind:\(main.hex))")
    }

    @Test func countsTheFewestCommitsABaseDoesntHave() throws {
        let output = line("refs/heads/agent", "3 0", "2 1") + line("refs/heads/merged", "0 4", "0 6") + line("refs/heads/loose", "5 0", "5 2")
        #expect(try AheadOfMainParser.parse(output, bases: 2) == ["refs/heads/agent": 2, "refs/heads/loose": 5])
        #expect(try AheadOfMainParser.parse(line("refs/heads/agent", "3 0"), bases: 1) == ["refs/heads/agent": 3])
    }

    @Test func aLineWithTheWrongNumberOfCountsIsAnError() {
        #expect(throws: ParseError.self) { try AheadOfMainParser.parse(line("refs/heads/agent", "3 0"), bases: 2) }
        #expect(throws: ParseError.self) { try AheadOfMainParser.parse(line("refs/heads/agent", "three"), bases: 1) }
    }
}
