import Foundation
import GitCore
import TestSupport
import Testing
@testable import RepositoryEngine

/// A jj workspace's branches follow the remotes' copies jj tracks, not git's
/// upstream setting (decision 150).
struct JJTrackingTests {
    let here = ObjectID(hex: String(repeating: "a", count: 40))!
    let there = ObjectID(hex: String(repeating: "b", count: 40))!

    func bookmark(_ name: String, _ remotes: JJBookmark.Remote...) -> JJBookmark {
        JJBookmark(name: name, targets: [here], remotes: remotes)
    }

    func tracked(_ remote: String, ahead: Int = 0, behind: Int = 0) -> JJBookmark.Remote {
        .init(name: remote, targets: [there], isTracked: true, ahead: ahead, behind: behind)
    }

    func untracked(_ remote: String) -> JJBookmark.Remote {
        .init(name: remote, targets: [there], isTracked: false)
    }

    @Test func aBranchsUpstreamIsTheCopyJJTracks() {
        let refs = RefList(refs: [
            Ref(name: "refs/heads/fork", target: here, upstream: "refs/remotes/fork/fork"),
            Ref(name: "refs/heads/local", target: here),
            Ref(name: "refs/heads/main", target: here, upstream: "refs/remotes/origin/main"),
            Ref(name: "refs/heads/pushed", target: here),
            Ref(name: "refs/heads/two", target: here),
            Ref(name: "refs/remotes/origin/main", target: there),
        ])
        let followed = refs.followingJJ([
            // git's setting names a copy that jj tracks too.
            bookmark("fork", tracked("origin"), tracked("fork")),
            // git's setting names a copy that jj doesn't track.
            bookmark("main", untracked("origin")),
            // jj pushed it, which sets nothing in git.
            bookmark("pushed", tracked("origin")),
            // Without git's setting, origin's copy comes first.
            bookmark("two", tracked("backup"), tracked("origin")),
        ])
        #expect(followed.refs.map(\.upstream) == [
            "refs/remotes/fork/fork",
            nil,
            nil,
            "refs/remotes/origin/pushed",
            "refs/remotes/origin/two",
            nil,
        ])
    }

    @Test func aBranchCountsAgainstItsTrackedCopyAsJJDoes() throws {
        let fromMain = BranchComparison(other: "main", ahead: 2, behind: 1)
        func branch(_ name: String, upstream: String? = nil, gone: String? = nil) -> BranchDetails {
            BranchDetails(
                name: "refs/heads/" + name,
                tip: here,
                comparison: upstream == nil ? fromMain : BranchComparison(other: "origin/" + name, ahead: 9, behind: 9),
                upstream: upstream,
                goneUpstream: gone,
                main: fromMain
            )
        }
        var details = RefDetails(branches: [
            branch("ahead"),
            branch("deleted", gone: "refs/remotes/origin/deleted"),
            branch("gone"),
            branch("untracked", upstream: "refs/remotes/origin/untracked"),
        ])
        details.followJJ([
            bookmark("ahead", tracked("origin", ahead: 1, behind: 2)),
            // A copy git's setting says is gone, which jj doesn't track.
            bookmark("deleted"),
            // A copy jj tracks that the remote doesn't have.
            bookmark("gone", .init(name: "origin", targets: [], isTracked: true, ahead: 4, behind: 0)),
            bookmark("untracked", untracked("origin")),
        ])
        #expect(details.followsJJ)
        let ahead = details.branches[0]
        #expect(ahead.upstream == "refs/remotes/origin/ahead" && ahead.goneUpstream == nil)
        #expect(ahead.comparison == BranchComparison(other: "ahead@origin", ahead: 1, behind: 2))
        let deleted = details.branches[1]
        #expect(deleted.upstream == nil && deleted.goneUpstream == nil && deleted.comparison == fromMain)
        let gone = details.branches[2]
        #expect(gone.upstream == nil && gone.goneUpstream == "refs/remotes/origin/gone" && gone.comparison == fromMain)
        let untracked = details.branches[3]
        #expect(untracked.upstream == nil && untracked.goneUpstream == nil && untracked.comparison == fromMain)
        // What the lists say about main stays as it was.
        #expect(details.branches.allSatisfy { $0.main == fromMain })
        // The copies jj tracks and the remotes have.
        #expect(details.jjTracked == ["refs/remotes/origin/ahead"])
    }
}

/// The same, read from a repository through the real jj.
@Suite(.enabled(if: JJRepository.isAvailable), .timeLimit(.minutes(1)))
struct JJTrackingSessionTests {
    @Test func aBookmarkCountsAgainstTheCopyJJTracksRatherThanGitsUpstream() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        // git pushed main with an upstream, and jj git init tracks nothing.
        var details = try await session.refDetails(in: repository.main)
        #expect(details.followsJJ)
        var main = try #require(details.branches.first { $0.name == "refs/heads/main" })
        #expect(main.upstream == nil && main.goneUpstream == nil)

        // Tracking main and moving it one past its copy, and tracking other,
        // which makes a bookmark that git has no upstream for.
        try await repository.jj("bookmark", "track", "main", "--remote=origin")
        try await repository.jj("bookmark", "set", "main", "--revision=description(exact:\"left\\n\")")
        try await repository.jj("bookmark", "track", "other", "--remote=origin")
        details = try await session.refDetails(in: repository.main)
        main = try #require(details.branches.first { $0.name == "refs/heads/main" })
        #expect(main.upstream == "refs/remotes/origin/main")
        #expect(main.comparison == BranchComparison(other: "main@origin", ahead: 1, behind: 0))
        let other = try #require(details.branches.first { $0.name == "refs/heads/other" })
        #expect(other.upstream == "refs/remotes/origin/other")
        #expect(other.comparison == BranchComparison(other: "other@origin", ahead: 0, behind: 0))
        let feature = try #require(details.branches.first { $0.name == "refs/heads/feature" })
        #expect(feature.upstream == nil && feature.goneUpstream == nil)

        // History's badges go by the same.
        let history = try #require(try await loadHistory(session).last)
        let upstreams = Dictionary(uniqueKeysWithValues: history.refs.refs.filter { $0.kind == .branch }.map { ($0.name, $0.upstream) })
        #expect(upstreams["refs/heads/main"] == "refs/remotes/origin/main")
        #expect(upstreams["refs/heads/other"] == "refs/remotes/origin/other")
        #expect(upstreams["refs/heads/feature"] == .some(nil))
    }
}
