import Foundation
import GitCore
import RepositoryEngine
import Testing
@testable import RogaUI

/// What the line under the branch's name says about its upstream, and what its
/// popover says about how far the branch is from the main branch on the
/// remote (decisions 120 and 133).
extension BranchModelTests {
    /// A model of the work clone once it has looked, and worked out how far
    /// its branch is from `origin/main`.
    func measuredModel(_ clones: Clones) async throws -> RepositoryModel {
        let model = model(clones, fetches: false)
        await model.appear()
        await model.check?.value
        await model.branch.measuring?.value
        return model
    }

    @Test func theMainBranchSaysItsUpstreamUnderItsName() async throws {
        let clones = try await clones()
        let model = try await measuredModel(clones)
        #expect(model.branch.mainDistance == nil)
        #expect(!model.branch.comparesWithMain)
        #expect(model.branch.upstreamLine() == "up to date with origin")
        #expect(model.branch.mainDetail() == nil)
    }

    /// The Fetch button's tooltip and the popover say when Roga last fetched,
    /// and whether it could, so the line under the name, which is always in
    /// view, says neither.
    @Test func theLineNeverSaysWhenOrWhetherRogaFetched() async throws {
        let clones = try await clones()
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        await model.check?.value
        #expect(model.branch.fetchRecord.lastFetched != nil)
        #expect(model.branch.upstreamLine() == "up to date with origin")
        #expect(model.branch.summary() == "origin/main · up to date · fetched just now")

        try await git("remote", "set-url", "origin", clones.folder + "/gone.git", in: clones.work)
        model.branch.fetch()
        await model.branch.running?.value
        #expect(model.branch.fetchRecord.failure != nil)
        #expect(model.branch.upstreamLine() == "up to date with origin")
    }

    /// A branch that has another name on the remote names the whole upstream.
    @Test func aRenamedBranchsLineNamesItsWholeUpstream() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        try await git("push", "--quiet", "--set-upstream", "origin", "HEAD", in: clones.work)
        try await git("branch", "-m", "fix-login", in: clones.work)
        try await commit("Two", in: clones.work, file: "two.txt", text: "2\n")
        let model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "1 ahead of origin/agent/fix")
    }

    /// With more than one remote, the line says which one the branch tracks.
    @Test func aBranchSaysItsOwnUpstreamUnderItsName() async throws {
        let clones = try await clones()
        try await git("remote", "add", "fork", clones.remote, in: clones.work)
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        try await git("push", "--quiet", "--set-upstream", "fork", "HEAD", in: clones.work)
        try await commit("Two", in: clones.work, file: "two.txt", text: "2\n")
        let model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "1 ahead of fork")
        #expect(model.branch.mainDetail()?.value == "2 ahead, 0 behind origin/main")
    }

    /// After the upstream, the line names every other remote that has a
    /// branch of its name and how far it is from each, and remotes it's as
    /// far from share their counts (decision 136).
    @Test func theLineSaysHowFarTheBranchIsFromEachRemote() async throws {
        let clones = try await clones()
        // A second remote at the same address, which has main too.
        try await git("remote", "add", "backup", clones.remote, in: clones.work)
        try await git("fetch", "--quiet", "backup", in: clones.work)
        var model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "up to date with origin and backup")
        #expect(model.branch.upstreamLinePieces().last == .remote(name: "backup", slot: 1, isTracked: false))

        try await commit("Mine", in: clones.work, file: "mine.txt", text: "1\n")
        model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "1 ahead of origin and backup")

        // That updates backup/main, but not origin/main until a fetch.
        try await git("push", "--quiet", "backup", "HEAD:main", in: clones.work)
        model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "1 ahead of origin, up to date with backup")
    }

    @Test func aBranchWithoutAnUpstreamSaysHowFarItIsFromTheRemotesThatHaveIt() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        try await git("push", "--quiet", "origin", "HEAD", in: clones.work)
        try await commit("Two", in: clones.work, file: "two.txt", text: "2\n")
        let model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "no upstream, 1 ahead of origin")
    }

    @Test func theLineSaysAheadFirstThenBehindThenTheUpstream() async throws {
        let clones = try await clones()
        try await commit("Mine", in: clones.work, file: "mine.txt", text: "1\n")
        try await pushFromOther(clones, file: "theirs.txt", text: "1\n")
        try await pushFromOther(clones, file: "theirs.txt", text: "2\n")
        try await git("fetch", "--quiet", in: clones.work)
        let model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "1 ahead, 2 behind origin")
    }

    @Test func thePopoverSaysHowFarABranchIsFromTheRemotesMain() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        try await commit("Two", in: clones.work, file: "two.txt", text: "2\n")
        for index in 0..<3 {
            try await pushFromOther(clones, file: "main\(index).txt", text: "\(index)\n")
        }
        try await git("fetch", "--quiet", in: clones.work)
        let model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "not pushed yet")
        let detail = try #require(model.branch.mainDetail())
        #expect(detail.value == "2 ahead, 3 behind origin/main")
        #expect(detail.detail == "origin/main has 3 commits this branch doesn't")
        #expect(!detail.conflicts)
    }

    @Test func aBranchWithEveryCommitOnMainSaysHowFarAhead() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        try await git("push", "--quiet", "--set-upstream", "origin", "HEAD", in: clones.work)
        let model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "up to date with origin")
        #expect(model.branch.mainDetail()?.detail == "Has every commit on origin/main")
        #expect(model.branch.upstreamDetail()?.value == "origin/agent/fix")
        #expect(model.branch.upstreamDetail()?.detail?.hasPrefix("Up to date") == true)
    }

    @Test func onlyThePopoverSaysAMergeWouldConflict() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("Mine", in: clones.work, file: "src/app.txt", text: "one\nmine\n")
        try await pushFromOther(clones, file: "src/app.txt", text: "one\ntheirs\n")
        try await git("fetch", "--quiet", in: clones.work)
        let model = try await measuredModel(clones)
        #expect(model.branch.upstreamLine() == "not pushed yet")
        let detail = try #require(model.branch.mainDetail())
        #expect(detail.value == "1 ahead, 1 behind origin/main")
        #expect(detail.detail == "Merging it would conflict in app.txt")
        #expect(detail.conflicts)
    }

    @Test func itsWorkedOutAgainWhenMainMoves() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        let model = try await measuredModel(clones)
        #expect(model.branch.mainDistance?.behind == 0)
        try await pushFromOther(clones, file: "main.txt", text: "main\n")
        try await git("fetch", "--quiet", in: clones.work)
        await model.branch.refresh()
        await model.branch.measuring?.value
        #expect(model.branch.mainDistance?.behind == 1)
    }

    @Test func aDistanceIsntSaidForAnotherBranchAfterACheckout() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        let model = try await measuredModel(clones)
        #expect(model.branch.mainDistance != nil)
        try await git("switch", "--quiet", "main", in: clones.work)
        await model.branch.refresh()
        #expect(model.branch.mainDistance == nil)
    }

    @Test func rebaseOntoMainAsksAboutTheRemotesMain() async throws {
        let clones = try await clones()
        try await git("switch", "--quiet", "--create", "agent/fix", in: clones.work)
        try await commit("One", in: clones.work, file: "one.txt", text: "1\n")
        try await pushFromOther(clones, file: "main.txt", text: "main\n")
        try await git("fetch", "--quiet", in: clones.work)
        let model = try await measuredModel(clones)
        model.branch.rebaseOntoMain()
        await model.branch.preparingIntegration?.value
        let pending = try #require(model.branch.pendingIntegration)
        #expect(pending.integration.ref == "refs/remotes/origin/main")
        #expect(pending.integration.way == .rebase)
    }
}
