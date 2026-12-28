import Testing
@testable import GitCore

struct FetchRefspecTests {
    @Test(arguments: [
        ("+refs/heads/*:refs/remotes/origin/*", "refs/remotes/origin/tm/fix", "refs/heads/tm/fix"),
        ("refs/heads/main:refs/remotes/origin/main", "refs/remotes/origin/main", "refs/heads/main"),
        ("+refs/pull/*/head:refs/remotes/origin/pr/*", "refs/remotes/origin/pr/7", "refs/pull/7/head"),
        ("+refs/heads/team/*:refs/remotes/origin/*", "refs/remotes/origin/fix", "refs/heads/team/fix"),
        ("+refs/heads/*:refs/remotes/origin/*-copy", "refs/remotes/origin/fix-copy", "refs/heads/fix"),
    ])
    func saysWhatACopyIsOf(rule: String, copy: String, source: String) {
        #expect(FetchRefspec(rule)?.source(ofCopy: copy) == source)
    }

    @Test(arguments: [
        ("+refs/heads/*:refs/remotes/origin/*", "refs/remotes/fork/fix"),
        ("refs/heads/main:refs/remotes/origin/main", "refs/remotes/origin/main-2"),
        ("+refs/heads/*:refs/remotes/origin/*-copy", "refs/remotes/origin/fix"),
        // The start and the end can't share the slash.
        ("+refs/heads/*:refs/remotes/origin/*/copy", "refs/remotes/origin/copy"),
    ])
    func hasNothingToSayAboutOtherCopies(rule: String, copy: String) throws {
        #expect(try #require(FetchRefspec(rule)).source(ofCopy: copy) == nil)
    }

    @Test(arguments: ["refs/heads/main", "refs/heads/main:", "^refs/heads/wip/*"])
    func aRuleThatMakesNoCopiesIsntOne(rule: String) {
        #expect(FetchRefspec(rule) == nil)
    }

    @Test func aCopyIsOfABranchWhenEveryRuleThatMakesItSaysSo() {
        func rules(_ texts: String...) -> [FetchRefspec] { texts.compactMap(FetchRefspec.init) }
        let usual = "+refs/heads/*:refs/remotes/origin/*"
        let pulls = "+refs/pull/*/head:refs/remotes/origin/pr/*"
        #expect(FetchRefspec.copies("fix", to: "refs/remotes/origin/fix", by: rules(usual, pulls)))
        // It's either the branch pr/7 or a pull request, and nothing says which.
        #expect(!FetchRefspec.copies("pr/7", to: "refs/remotes/origin/pr/7", by: rules(usual, pulls)))
        #expect(!FetchRefspec.copies("fix", to: "refs/remotes/origin/fix", by: rules("+refs/heads/team/*:refs/remotes/origin/*")))
        // One left behind by a rule that's gone.
        #expect(!FetchRefspec.copies("old", to: "refs/remotes/origin/old", by: rules("+refs/heads/main:refs/remotes/origin/main")))
    }
}
