import Testing
@testable import GitCore

/// The order a repository's remotes take colors in (decision 134).
struct RemoteOrderTests {
    let commit = ObjectID(hex: "da9ff97390adfc8a4a4b4c0f0a1481c9084145d5")!

    @Test func originComesFirstAndTheRestFromAToZ() {
        let order = RemoteOrder(["upstream", "backup", "origin", "backup"])
        #expect(order.names == ["origin", "backup", "upstream"])
        #expect(order.slot(of: "origin") == 0)
        #expect(order.slot(of: "upstream") == 2)
        #expect(order.slot(of: "fork") == nil)
        // Without origin, the first from A to Z has origin's color.
        #expect(RemoteOrder(["upstream", "backup"]).names == ["backup", "upstream"])
    }

    @Test func aRemoteBranchIsOnTheLongestRemoteItsNameStartsWith() {
        let order = RemoteOrder(["origin", "team", "team/fork"])
        #expect(order.remote(ofRemoteBranch: "refs/remotes/origin/tm/fix") == "origin")
        #expect(order.remote(ofRemoteBranch: "refs/remotes/team/fork/fix") == "team/fork")
        #expect(order.remote(ofRemoteBranch: "refs/remotes/team/fix") == "team")
        #expect(order.slot(ofRemoteBranch: "refs/remotes/team/fork/fix") == 2)
        // A local branch isn't on a remote.
        #expect(order.remote(ofRemoteBranch: "refs/heads/origin/fix") == nil)
        #expect(order.slot(ofRemoteBranch: "refs/remotes/gone/fix") == nil)
    }

    /// A remote that was removed but has branches left takes a color too, as
    /// the refs panel lists it.
    @Test func aRemoteWithBranchesLeftTakesAColor() {
        let refs = [
            Ref(name: "refs/heads/main", target: commit, upstream: "refs/remotes/origin/main"),
            Ref(name: "refs/remotes/origin/main", target: commit),
            Ref(name: "refs/remotes/old/main", target: commit),
            Ref(name: "refs/tags/v1", target: commit),
        ]
        let order = RemoteOrder(configured: ["origin", "fork"], refs: refs)
        #expect(order.names == ["origin", "fork", "old"])
        #expect(RemoteOrder(configured: [], refs: refs).names == ["origin", "old"])
    }

    /// Past the last color, remotes go round again, and a remote that shares
    /// its color with another has to name itself.
    @Test func saysWhenRemotesShareAColor() {
        let five = RemoteOrder(["origin", "a", "b", "c", "d"])
        #expect(!(0..<5).contains { five.sharesColor($0, among: 5) })
        let seven = RemoteOrder(["origin", "a", "b", "c", "d", "e", "f"])
        // origin and e share the first color, and a and f the second.
        #expect(seven.sharesColor(0, among: 5))
        #expect(seven.sharesColor(1, among: 5))
        #expect(!seven.sharesColor(2, among: 5))
        #expect(seven.sharesColor(5, among: 5))
        #expect(seven.sharesColor(6, among: 5))
    }
}
