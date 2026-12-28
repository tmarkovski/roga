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

    /// `new`, with a commit to push. It was `old`, and tracks `origin/old`.
    func renamed() -> BranchStatus {
        var status = started(from: "refs/remotes/origin/old", onRemote: "refs/heads/old")
        status.tracksFormerName = true
        return status
    }

    /// `new`, with a commit to push, which was started from its upstream.
    func started(from upstream: String, onRemote: String?) -> BranchStatus {
        BranchStatus(branch: "refs/heads/new", upstream: upstream, ahead: 1, remote: "origin", pushRemote: "origin", upstreamOnRemote: onRemote)
    }

    /// `new` on a remote, as far from the branch as said.
    func copy(on remote: String = "origin", ahead: Int = 1, behind: Int = 0) -> BranchStatus.Copy {
        BranchStatus.Copy(name: "refs/remotes/\(remote)/new", remote: remote, ahead: ahead, behind: behind)
    }

    @Test func aRenamedBranchPushesToItsUpstreamByName() {
        var status = renamed()
        #expect(status.push == .otherBranch("new", remote: "origin", onRemote: "old"))
        #expect(status.push?.arguments == ["push", "origin", "new:old"])
        #expect(!status.tracksAnotherBranch)
        status.behind = 1
        #expect(status.push == nil)
        #expect(status.branchAheadOfPush == "refs/remotes/origin/old")
    }

    @Test func aBranchCalledTheSameOnTheRemotePushesPlainly() {
        #expect(started(from: "refs/remotes/origin/new", onRemote: "refs/heads/new").push == .toUpstream)
        // Its remote isn't configured any more, so only the ref says its name.
        #expect(started(from: "refs/remotes/origin/new", onRemote: nil).push == .toUpstream)
    }

    // MARK: Started from another branch

    /// As `git worktree add -b new ../new origin/main` makes it, or from any
    /// other shared branch, on any remote (decision 205).
    @Test(arguments: [("refs/remotes/origin/main", "refs/heads/main"), ("refs/remotes/origin/develop", "refs/heads/develop"), ("refs/remotes/origin/release/2.0", "refs/heads/release/2.0"), ("refs/remotes/upstream/main", "refs/heads/main")])
    func aBranchStartedFromAnotherPushesUnderItsOwnName(upstream: String, onRemote: String) {
        var status = started(from: upstream, onRemote: onRemote)
        if upstream.contains("/upstream/") { status.remote = "upstream" }
        #expect(status.tracksAnotherBranch)
        #expect(status.push == .firstTime(remote: "origin"))
        #expect(status.push?.arguments == ["push", "--set-upstream", "origin", "HEAD"])
        // That branch isn't where it goes, so being behind it is no reason to wait.
        status.behind = 3
        #expect(status.push == .firstTime(remote: "origin"))
        #expect(status.branchAheadOfPush == nil)
        status.ahead = 0
        #expect(status.push == nil)
    }

    /// As `branch.autoSetupMerge=always` makes one that starts from a branch here.
    @Test func aBranchStartedFromOneHerePushesUnderItsOwnName() {
        var status = started(from: "refs/heads/main", onRemote: nil)
        #expect(status.push == .firstTime(remote: "origin"))
        // A plain push would go to the branch here.
        status.pushRemote = nil
        #expect(status.push == nil)
        #expect(status.branchAheadOfPush == nil)
    }

    /// It was pushed without becoming the upstream, as by `git push origin HEAD`.
    @Test func aBranchStartedFromAnotherGoesByItsOwnRemoteBranchOnceThatsThere() {
        var status = started(from: "refs/remotes/origin/main", onRemote: "refs/heads/main")
        status.copies = [copy()]
        #expect(status.push == .firstTime(remote: "origin"))
        status.copies = [copy(ahead: 0)]
        #expect(status.push == .firstTime(remote: "origin"))
        // Then amended, which git rejects a push of.
        status.copies = [copy(behind: 1)]
        #expect(status.push == nil)
        #expect(status.branchAheadOfPush == "refs/remotes/origin/new")
        // Another remote's isn't where it goes.
        status.copies = [copy(on: "fork", behind: 1)]
        #expect(status.push == .firstTime(remote: "origin"))
    }

    @Test func mainItselfPushesPlainly() {
        #expect(status(ahead: 1).push == .toUpstream)
        var fork = status(ahead: 1)
        fork.upstream = "refs/remotes/upstream/main"
        fork.remote = "upstream"
        fork.upstreamOnRemote = "refs/heads/main"
        #expect(fork.push == .toUpstream)
    }

    // MARK: Force pushing

    let commit = ObjectID(hex: String(repeating: "8f", count: 20))!

    @Test func aForcePushOverwritesTheUpstreamWithTheBranchsName() {
        var status = status(ahead: 1, behind: 2)
        status.upstreamOnRemote = "refs/heads/main"
        #expect(status.pushDestination == PushDestination(remote: "origin", name: "main", copy: "refs/remotes/origin/main", ahead: 1, behind: 2))
        let push = status.forcePush(replacing: commit)
        #expect(push == .forceOwnName("main", remote: "origin", setsUpstream: false))
        #expect(push?.arguments == ["push", "--force-with-lease", "--force-if-includes", "origin", "refs/heads/main:refs/heads/main"])
    }

    @Test func aRenamedBranchForcePushesToItsUpstreamByName() {
        var status = renamed()
        status.behind = 1
        let push = status.forcePush(replacing: commit)
        #expect(push == .forceFormerName("new", remote: "origin", onRemote: "old", replacing: commit))
        #expect(push?.arguments == ["push", "--force-with-lease=refs/heads/old:\(commit.hex)", "origin", "refs/heads/new:refs/heads/old"])
    }

    /// Only its own remote branch, and never the one it was started from
    /// (decision 206).
    @Test(arguments: [("refs/remotes/origin/main", "refs/heads/main"), ("refs/remotes/origin/develop", "refs/heads/develop"), ("refs/heads/main", nil)])
    func aBranchStartedFromAnotherForcePushesOnlyItsOwn(upstream: String, onRemote: String?) {
        var status = started(from: upstream, onRemote: onRemote)
        status.behind = 1
        #expect(status.forcePush(replacing: commit) == nil)
        status.copies = [copy(behind: 1)]
        let push = status.forcePush(replacing: commit)
        #expect(push == .forceOwnName("new", remote: "origin", setsUpstream: true))
        #expect(push?.arguments == ["push", "--force-with-lease", "--force-if-includes", "--set-upstream", "origin", "refs/heads/new:refs/heads/new"])
    }

    /// With `remote.pushDefault`, a branch pulls from one remote and pushes to
    /// another, and goes on doing so.
    @Test func aForcePushGoesToTheRemoteThatPushesGoTo() {
        var status = started(from: "refs/remotes/upstream/new", onRemote: "refs/heads/new")
        status.remote = "upstream"
        #expect(status.forcePush(replacing: commit) == nil)
        status.copies = [copy(behind: 2)]
        #expect(status.pushDestination?.copy == "refs/remotes/origin/new")
        #expect(status.pushDestination?.behind == 2)
        #expect(status.forcePush(replacing: commit) == .forceOwnName("new", remote: "origin", setsUpstream: false))
    }

    @Test func aBranchPushedWithoutAnUpstreamCanBeForcePushed() {
        var status = BranchStatus(branch: "refs/heads/new", remote: "origin", pushRemote: "origin")
        #expect(status.forcePush(replacing: commit) == nil)
        status.copies = [copy(behind: 1)]
        #expect(status.forcePush(replacing: commit) == .forceOwnName("new", remote: "origin", setsUpstream: true))
    }

    // MARK: Choosing to force push

    /// `new`, diverged from its own `origin/new`.
    func diverged(rewritten: Bool) -> BranchStatus {
        var status = started(from: "refs/remotes/origin/new", onRemote: "refs/heads/new")
        status.ahead = 2
        status.behind = 1
        status.hasHadRemoteCommits = rewritten
        return status
    }

    @Test func aDivergedBranchCanChooseToForcePush() {
        let status = diverged(rewritten: false)
        #expect(status.canChooseForcePush)
        #expect(!status.needsForcePush)
        #expect(!status.pullBringsBackOldCommits)
    }

    @Test func aRewrittenBranchNeedsAForcePush() {
        let status = diverged(rewritten: true)
        #expect(status.canChooseForcePush)
        #expect(status.needsForcePush)
        #expect(status.pullBringsBackOldCommits)
    }

    @Test func aBranchThatsOnlyAheadOrOnlyBehindHasNothingToForce() {
        var status = diverged(rewritten: true)
        status.behind = 0
        #expect(!status.canChooseForcePush)
        #expect(!status.needsForcePush)
        status.behind = 1
        status.ahead = 0
        #expect(!status.canChooseForcePush)
        #expect(!status.needsForcePush)
    }

    /// What it pulls is main's, and what it replaces is its own.
    @Test func aRewrittenBranchThatTracksMainStillPullsFromIt() {
        var status = started(from: "refs/remotes/origin/main", onRemote: "refs/heads/main")
        status.behind = 3
        status.hasHadRemoteCommits = true
        #expect(!status.canChooseForcePush)
        status.copies = [copy(ahead: 2, behind: 1)]
        #expect(status.needsForcePush)
        #expect(!status.pullBringsBackOldCommits)
    }

    // MARK: Former names

    func former(_ entries: [(String, String)]) throws -> [String: Set<String>] {
        try FormerNamesParser.parse(entries.flatMap { Array("\($0)\0\($1)\n".utf8) })
    }

    @Test func readsEveryNameABranchHad() throws {
        let names = try former([
            ("refs/heads/fix-login@{0}", "Branch: renamed refs/heads/mid to refs/heads/fix-login"),
            ("refs/heads/x@y@{0}", "Branch: renamed refs/heads/x to refs/heads/x@y"),
            ("refs/heads/fix-login@{2}", "Branch: renamed refs/heads/agent/fix to refs/heads/mid"),
        ])
        #expect(names == ["refs/heads/fix-login": ["refs/heads/mid", "refs/heads/agent/fix"], "refs/heads/x@y": ["refs/heads/x"]])
        #expect(try former([]).isEmpty)
    }

    /// `git branch -c` takes the reflog along, so the renames in it are another
    /// branch's.
    @Test func aCopyOfARenamedBranchHadNoOtherName() throws {
        let names = try former([
            ("refs/heads/copy@{0}", "Branch: copied refs/heads/fix-login to refs/heads/copy"),
            ("refs/heads/copy@{1}", "Branch: renamed refs/heads/agent/fix to refs/heads/fix-login"),
        ])
        #expect(names.isEmpty)
        // One that was renamed since only had the name it was copied under.
        #expect(try former([
            ("refs/heads/new@{0}", "Branch: renamed refs/heads/copy to refs/heads/new"),
            ("refs/heads/new@{1}", "Branch: copied refs/heads/fix-login to refs/heads/copy"),
            ("refs/heads/new@{2}", "Branch: renamed refs/heads/agent/fix to refs/heads/fix-login"),
        ]) == ["refs/heads/new": ["refs/heads/copy"]])
    }

    // MARK: Renaming a branch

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
