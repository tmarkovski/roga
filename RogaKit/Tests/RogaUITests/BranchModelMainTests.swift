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
        #expect(model.branch.upstreamLine().upstream == "origin/main")
        #expect(model.branch.upstreamLine().words == "up to date")
        #expect(model.branch.mainDetail() == nil)
    }

    /// The Fetch button and the tooltip say when Roga last fetched, so the
    /// line under the name, which is always in view, doesn't.
    @Test func theLineDoesntSayWhenRogaFetched() async throws {
        let clones = try await clones()
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        await model.check?.value
        #expect(model.branch.fetchRecord.lastFetched != nil)
        #expect(model.branch.upstreamLine().words == "up to date")
        #expect(model.branch.summary() == "origin/main · up to date · fetched just now")
    }

    @Test func theLineSaysHowOldItsCountsAreAfterAFailedFetch() async throws {
        let clones = try await clones()
        let model = model(clones)
        await model.appear()
        await model.branch.quietFetch?.value
        let fetched = try #require(model.branch.fetchRecord.lastFetched)
        try await git("remote", "set-url", "origin", clones.folder + "/gone.git", in: clones.work)
        model.branch.fetch()
        await model.branch.running?.value
        let line = model.branch.upstreamLine(now: fetched.addingTimeInterval(2 * 3600))
        #expect(line.upstream == "origin/main")
        #expect(line.words == "up to date · as of 2 h ago")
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
        #expect(model.branch.upstreamLine().upstream == "fork/agent/fix")
        #expect(model.branch.upstreamLine().words == "1 ahead")
        #expect(model.branch.mainDetail()?.value == "2 ahead, 0 behind origin/main")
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
        #expect(model.branch.upstreamLine().upstream == nil)
        #expect(model.branch.upstreamLine().words == "Not pushed yet")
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
        #expect(model.branch.upstreamLine().upstream == "origin/agent/fix")
        #expect(model.branch.upstreamLine().words == "up to date")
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
        #expect(model.branch.upstreamLine().words == "Not pushed yet")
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
