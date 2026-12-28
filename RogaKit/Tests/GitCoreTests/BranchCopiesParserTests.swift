import Testing
@testable import GitCore

/// How far the branch checked out is from the other remotes' branches of its
/// name (decision 136).
struct BranchCopiesParserTests {
    func line(_ name: String, _ counts: String) -> [UInt8] {
        Array((name + "\0" + counts + "\n").utf8)
    }

    @Test func readsHowFarTheBranchIsFromEachRemotesBranchOfItsName() throws {
        // ahead-behind prints what the ref has that HEAD doesn't, then what
        // HEAD has that the ref doesn't.
        let output = line("refs/remotes/upstream/main", "2 1") + line("refs/remotes/ado/main", "0 3")
        let copies = try BranchCopiesParser.parse(output, branch: "refs/heads/main", remotes: ["ado", "ng", "upstream"], upstream: nil)
        #expect(copies == [
            BranchStatus.Copy(name: "refs/remotes/ado/main", remote: "ado", ahead: 3, behind: 0),
            BranchStatus.Copy(name: "refs/remotes/upstream/main", remote: "upstream", ahead: 1, behind: 2),
        ])
    }

    /// The pattern's `*` matches slashes, so it finds `origin/tm/main` for
    /// `main` too, and a folder that a removed remote left isn't a remote.
    @Test func leavesOutTheUpstreamOtherNamesAndFoldersThatArentRemotes() throws {
        let output = line("refs/remotes/ng/main", "0 3")
            + line("refs/remotes/ado/main", "0 0")
            + line("refs/remotes/ado/tm/main", "0 0")
            + line("refs/remotes/old/main", "0 0")
        let copies = try BranchCopiesParser.parse(output, branch: "refs/heads/main", remotes: ["ado", "ng"], upstream: "refs/remotes/ng/main")
        #expect(copies.map(\.name) == ["refs/remotes/ado/main"])
    }

    @Test func aRemoteWhoseNameHasASlashCounts() throws {
        let copies = try BranchCopiesParser.parse(line("refs/remotes/team/a/tm/fix", "0 0"), branch: "refs/heads/tm/fix", remotes: ["team/a"], upstream: nil)
        #expect(copies.map(\.remote) == ["team/a"])
    }

    @Test func thePatternLooksUnderEveryRemote() {
        #expect(BranchCopiesParser.pattern(for: "refs/heads/tm/fix") == "refs/remotes/**/tm/fix")
    }

    @Test func refusesAnythingElse() {
        #expect(throws: ParseError.self) {
            try BranchCopiesParser.parse(line("refs/remotes/ado/main", "many"), branch: "refs/heads/main", remotes: ["ado"], upstream: nil)
        }
        #expect(throws: ParseError.self) {
            try BranchCopiesParser.parse(Array("refs/remotes/ado/main\n".utf8), branch: "refs/heads/main", remotes: ["ado"], upstream: nil)
        }
    }
}
