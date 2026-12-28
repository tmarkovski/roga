import Testing
@testable import GitCore

struct RefDetailsParserTests {
    let commit = "da9ff97390adfc8a4a4b4c0f0a1481c9084145d5"
    let other = "a29ac133f920c06cbb0d2c96475d9067ace72ca7"

    func line(_ fields: String...) -> [UInt8] {
        Array((fields.joined(separator: "\0") + "\n").utf8)
    }

    @Test func readsBranchesWithAndWithoutAnUpstream() throws {
        let id = try #require(ObjectID(hex: commit))
        let output = line("refs/heads/main", commit, "1700000000", "refs/remotes/origin/main", "ahead 4", "")
            + line("refs/heads/behind", commit, "1700000000", "refs/remotes/origin/behind", "behind 2", "1 3")
            + line("refs/heads/both", commit, "1700000000", "refs/remotes/origin/both", "ahead 1, behind 12", "1 3")
            + line("refs/heads/even", commit, "1700000000", "refs/remotes/origin/even", "", "0 0")
            + line("refs/heads/gone", commit, "1700000000", "refs/remotes/origin/gone", "gone", "2 5")
            + line("refs/heads/none", commit, "", "", "", "3 0")
        let entries = try BranchListParser.parse(output)

        #expect(entries.map(\.upstream) == [
            "refs/remotes/origin/main", "refs/remotes/origin/behind", "refs/remotes/origin/both", "refs/remotes/origin/even", nil, nil,
        ])
        // A gone upstream keeps its name, for the tooltip.
        #expect(entries.map(\.goneUpstream) == [nil, nil, nil, nil, "refs/remotes/origin/gone", nil])
        #expect(entries.map(\.upstreamCounts) == [
            .init(ahead: 4, behind: 0), .init(ahead: 0, behind: 2), .init(ahead: 1, behind: 12), .init(ahead: 0, behind: 0), nil, nil,
        ])
        #expect(entries.map(\.baseCounts) == [
            nil, .init(ahead: 1, behind: 3), .init(ahead: 1, behind: 3), .init(ahead: 0, behind: 0), .init(ahead: 2, behind: 5), .init(ahead: 3, behind: 0),
        ])
        #expect(entries[0].tip == id)
        #expect(entries[0].date == 1_700_000_000)
        #expect(entries[5].date == nil)
    }

    @Test func refusesABranchItCantRead() {
        #expect(throws: ParseError.self) { try BranchListParser.parse(line("refs/heads/a", commit)) }
        #expect(throws: ParseError.self) { try BranchListParser.parse(line("refs/heads/a", "nope", "", "", "", "")) }
        #expect(throws: ParseError.self) { try BranchListParser.parse(line("refs/heads/a", commit, "", "refs/remotes/o/a", "sideways 2", "")) }
        #expect(throws: ParseError.self) { try BranchListParser.parse(line("refs/heads/a", commit, "", "", "", "many")) }
    }

    @Test func asksForTheCountsOnlyWhenThereIsSomethingToCompareWith() throws {
        let id = try #require(ObjectID(hex: commit))
        let otherID = try #require(ObjectID(hex: other))
        #expect(BranchListParser.format(comparingWith: id).hasSuffix("%00%(ahead-behind:\(commit))"))
        #expect(BranchListParser.format(comparingWith: id, alsoAheadOf: [otherID]).hasSuffix("%00%(ahead-behind:\(commit))%00%(ahead-behind:\(other))"))
        #expect(BranchListParser.format(comparingWith: nil).hasSuffix("%00"))
        #expect(BranchListParser.format(comparingWith: nil, alsoAheadOf: [otherID]).hasSuffix("%(upstream:track,nobracket)%00"))
    }

    @Test func isAheadByTheFewestAndBehindTheBase() throws {
        // The base has a commit it hasn't pushed, and its upstream one the base
        // hasn't pulled. agent was made from the upstream and local from the
        // base, and each has two commits of its own.
        let output = line("refs/heads/agent", commit, "1700000000", "", "", "3 1", "2 0")
            + line("refs/heads/local", commit, "1700000000", "", "", "2 0", "3 1")
        let entries = try BranchListParser.parse(output, others: 1)
        #expect(entries.map(\.baseCounts) == [.init(ahead: 2, behind: 1), .init(ahead: 2, behind: 0)])
        #expect(throws: ParseError.self) { try BranchListParser.parse(line("refs/heads/a", commit, "", "", "", "1 0"), others: 1) }
        #expect(throws: ParseError.self) { try BranchListParser.parse(line("refs/heads/a", commit, "", "", "", "1 0", ""), others: 1) }
    }

    @Test func readsRemoteBranchesAndEveryKindOfTag() throws {
        let id = try #require(ObjectID(hex: commit))
        let target = try #require(ObjectID(hex: other))
        let output = line("refs/remotes/origin/HEAD", commit, "commit", "", "", "1700000000", "refs/remotes/origin/main")
            + line("refs/remotes/origin/main", commit, "commit", "", "", "1700000000", "")
            + line("refs/tags/light", commit, "commit", "", "", "1700000001", "")
            + line("refs/tags/annotated", commit, "tag", "commit", other, "1700000002", "")
            + line("refs/tags/on-a-tree", commit, "tag", "tree", other, "", "")
            + line("refs/tags/on-a-tag", commit, "tag", "tag", other, "1700000003", "")
        let result = try RemoteAndTagListParser.parse(output)

        // origin/HEAD isn't a branch of its own.
        #expect(result.remoteBranches == [RemoteBranchDetails(name: "refs/remotes/origin/main", tip: id, date: 1_700_000_000)])
        #expect(result.tags == [
            TagDetails(name: "refs/tags/light", commit: id, date: 1_700_000_001),
            TagDetails(name: "refs/tags/annotated", commit: target, date: 1_700_000_002),
            TagDetails(name: "refs/tags/on-a-tree"),
            TagDetails(name: "refs/tags/on-a-tag", date: 1_700_000_003),
        ])
    }

    @Test func readsHowFarEachRemoteBranchIsFromTheMainBranch() throws {
        let id = try #require(ObjectID(hex: commit))
        let otherID = try #require(ObjectID(hex: other))
        let format = RemoteAndTagListParser.remoteBranchFormat(comparingWith: id, alsoAheadOf: [otherID])
        #expect(format.hasSuffix("%(symref)%00%(ahead-behind:\(commit))%00%(ahead-behind:\(other))"))
        #expect(RemoteAndTagListParser.remoteBranchFormat(comparingWith: nil) == RemoteAndTagListParser.format)

        let output = line("refs/remotes/origin/HEAD", commit, "commit", "", "", "1700000000", "refs/remotes/origin/main", "", "")
            + line("refs/remotes/origin/main", commit, "commit", "", "", "1700000000", "", "1 0", "0 2")
            + line("refs/remotes/origin/done", commit, "commit", "", "", "1700000000", "", "0 4", "0 6")
        let result = try RemoteAndTagListParser.parse(output, counts: 2)
        #expect(result.remoteBranches.map(\.name) == ["refs/remotes/origin/main", "refs/remotes/origin/done"])
        // Ahead by the fewest, as for a local branch, and behind the main branch.
        #expect(result.mainCounts == [
            "refs/remotes/origin/main": .init(ahead: 0, behind: 0),
            "refs/remotes/origin/done": .init(ahead: 0, behind: 4),
        ])
        #expect(throws: ParseError.self) { try RemoteAndTagListParser.parse(output, counts: 1) }
    }

    @Test func readsTheFirstURLOfEachRemote() throws {
        let output = "remote.origin.url\nhttps://github.com/a/b.git\0remote.origin.url\nhttps://mirror.example.com/a/b.git\0remote.my.fork.url\ngit@example.com:me/b.git\0"
        #expect(try RemoteListParser.parse(Array(output.utf8)) == [
            "origin": "https://github.com/a/b.git",
            "my.fork": "git@example.com:me/b.git",
        ])
        #expect(try RemoteListParser.parse([]) == [:])
        #expect(throws: ParseError.self) { try RemoteListParser.parse(Array("nonsense\0".utf8)) }
    }

    @Test func readsTheRulesForWhatEveryRemoteFetches() throws {
        let output = "remote.origin.fetch\n+refs/heads/*:refs/remotes/origin/*\0remote.origin.fetch\n^refs/heads/wip/*\0remote.my.fork.fetch\n+refs/heads/*:refs/remotes/my.fork/*\0"
        #expect(try FetchRefspecListParser.parse(Array(output.utf8)) == [
            FetchRefspec("+refs/heads/*:refs/remotes/origin/*"),
            FetchRefspec("+refs/heads/*:refs/remotes/my.fork/*"),
        ].compactMap(\.self))
        #expect(try FetchRefspecListParser.parse([]).isEmpty)
        #expect(throws: ParseError.self) { try FetchRefspecListParser.parse(Array("remote.origin.url\nhttps://github.com/a/b.git\0".utf8)) }
    }

    @Test(arguments: [
        ("https://github.com/torvalds/linux.git", "github.com/torvalds/linux.git"),
        ("https://ana:secret-token@github.com/a/b.git", "github.com/a/b.git"),
        ("https://x-access-token:a@b@github.com/a/b.git", "github.com/a/b.git"),
        ("ssh://git@example.com:2222/a/b.git", "example.com:2222/a/b.git"),
        ("git@github.com:a/b.git", "github.com/a/b.git"),
        ("github.com:a/b.git", "github.com/a/b.git"),
        ("git@github.com:/a/b.git", "github.com/a/b.git"),
        ("file:///srv/git/b.git", "/srv/git/b.git"),
        ("/srv/git/b.git", "/srv/git/b.git"),
        ("../sibling", "../sibling"),
        ("./odd:name", "./odd:name"),
    ])
    func showsARemotesAddressWithoutItsCredentials(url: String, shown: String) {
        #expect(RemoteAddress.shown(url) == shown)
    }

    @Test(arguments: [
        ("https://github.com/torvalds/linux.git", "github.com"),
        ("git@github.com:a/b.git", "github.com"),
        ("ssh://git@ssh.github.com:443/a/b.git", "github.com"),
        ("https://www.GitHub.com/a/b", "github.com"),
        ("https://northwind@dev.azure.com/northwind/api/_git/api", "dev.azure.com"),
        ("git@ssh.dev.azure.com:v3/northwind/api/api", "dev.azure.com"),
        ("northwind@vs-ssh.visualstudio.com:v3/northwind/api/api", "visualstudio.com"),
        ("https://northwind.visualstudio.com/api/_git/api", "northwind.visualstudio.com"),
        ("ssh://git@altssh.gitlab.com:443/a/b.git", "gitlab.com"),
        ("git@git.example.com:a/b.git", "git.example.com"),
        // Leaving out `www.` mustn't leave only the top-level domain.
        ("https://www.com/a.git", "www.com"),
        ("/Users/me/git/parser.git", "parser.git"),
        ("/Users/me/git/parser/.git", "parser"),
        ("/Users/me/git/parser/", "parser"),
        ("../sibling", "sibling"),
        ("file:///srv/git/b.git", "b.git"),
        ("..", ".."),
        (".", "."),
    ])
    func saysWhereARemoteIsInAWord(url: String, place: String) {
        #expect(RemoteAddress.place(url) == place)
    }

    @Test func leavesTheCredentialsOutOfAURLSomeoneEdits() {
        #expect(RemoteAddress.editable("https://ana:secret-token@github.com/a/b.git") == "https://github.com/a/b.git")
        #expect(RemoteAddress.editable("https://x-access-token:a@b@github.com/a/b.git") == "https://github.com/a/b.git")
        #expect(RemoteAddress.editable("HTTPS://northwind@dev.azure.com/northwind/api/_git/api") == "HTTPS://dev.azure.com/northwind/api/_git/api")
        // An `@` in the path isn't a user name.
        #expect(RemoteAddress.editable("https://example.com/@team/b.git") == "https://example.com/@team/b.git")
        // ssh needs its user to sign in as.
        #expect(RemoteAddress.editable("git@github.com:a/b.git") == "git@github.com:a/b.git")
        #expect(RemoteAddress.editable("ssh://git@example.com:2222/a/b.git") == "ssh://git@example.com:2222/a/b.git")
        #expect(RemoteAddress.editable("/srv/git/b.git") == "/srv/git/b.git")

        #expect(RemoteAddress.credentials(in: "https://ana:secret-token@github.com/a/b.git") == .userNameAndPassword)
        #expect(RemoteAddress.credentials(in: "https://northwind@dev.azure.com/northwind/api/_git/api") == .userName)
        #expect(RemoteAddress.credentials(in: "https://github.com/a/b.git") == nil)
        #expect(RemoteAddress.credentials(in: "git@github.com:a/b.git") == nil)
    }

    @Test func aRemoteEditRunsOnlyWhatChanged() {
        let origin = RemoteSetup(name: "origin", url: "https://ana:token@github.com/a/b.git", pushURL: "git@github.com:a/b.git")
        let start = RemoteEdit(origin)
        #expect(start.url == "https://github.com/a/b.git")
        #expect(start.pushURL == "git@github.com:a/b.git")
        // The token stays, since nothing's been typed.
        #expect(start.commands.isEmpty)
        #expect(!start.canBeSaved(among: ["origin"]))

        var renamed = start
        renamed.name = "upstream"
        #expect(renamed.commands == [["remote", "rename", "origin", "upstream"]])
        #expect(renamed.urlCommands.isEmpty)
        #expect(renamed.canBeSaved(among: ["origin", "fork"]))
        renamed.name = "fork"
        #expect(renamed.problem(among: ["origin", "fork"]) == .nameTaken)
        // Its own name isn't taken.
        #expect(start.problem(among: ["origin"]) == nil)

        var moved = renamed
        moved.name = "upstream"
        moved.url = "https://github.com/a/c.git"
        moved.pushURL = "git@github.com:a/c.git"
        #expect(moved.commands == [
            ["remote", "rename", "origin", "upstream"],
            ["remote", "set-url", "upstream", "https://github.com/a/c.git"],
            ["remote", "set-url", "--push", "upstream", "git@github.com:a/c.git"],
        ])

        // An emptied push URL goes, and so does one that's the pull URL.
        var pushesToPull = start
        pushesToPull.pushURL = ""
        #expect(pushesToPull.commands == [["config", "--unset-all", "remote.origin.pushurl"]])
        pushesToPull.pushURL = pushesToPull.url
        #expect(pushesToPull.commands == [["config", "--unset-all", "remote.origin.pushurl"]])

        // Without one, there's nothing to take away.
        var plain = RemoteEdit(RemoteSetup(name: "origin", url: "/srv/b.git"))
        #expect(plain.pushURL == "")
        plain.pushURL = "/srv/b.git"
        #expect(plain.commands.isEmpty)
        plain.pushURL = "/srv/push.git"
        #expect(plain.commands == [["remote", "set-url", "--push", "origin", "/srv/push.git"]])
        plain.url = ""
        #expect(!plain.canBeSaved(among: ["origin"]))
    }

    @Test func putsBranchesUnderTheLongestRemoteNameTheyStartWith() throws {
        let id = try #require(ObjectID(hex: commit))
        func branch(_ name: String) -> RemoteBranchDetails {
            RemoteBranchDetails(name: "refs/remotes/" + name, tip: id)
        }
        let remotes = RemoteDetails.grouping(
            [branch("origin/main"), branch("origin/agent/fix"), branch("team/one/main"), branch("team/two"), branch("removed/old")],
            addresses: ["origin": "a", "team/one": "b", "team": "c", "empty": "d"]
        )
        #expect(remotes.map(\.name) == ["empty", "origin", "removed", "team", "team/one"])
        #expect(remotes.map(\.address) == ["d", "a", nil, "c", "b"])
        #expect(remotes.map { $0.branches.map(\.shortName) } == [[], ["main", "agent/fix"], ["old"], ["two"], ["main"]])
    }

    @Test func readsStashesFromTheLatestToTheOldest() throws {
        let id = try #require(ObjectID(hex: commit))
        let older = try #require(ObjectID(hex: other))
        let stashes = try StashListParser.parse(line(commit, "1700000002", "WIP on main: 5405371 Fix it") + line(other, "1700000001", "On main: try this"))
        #expect(stashes == [
            StashDetails(position: 0, commit: id, date: 1_700_000_002, message: "WIP on main: 5405371 Fix it"),
            StashDetails(position: 1, commit: older, date: 1_700_000_001, message: "On main: try this"),
        ])
        #expect(stashes.map(\.name) == ["stash@{0}", "stash@{1}"])
        #expect(try StashListParser.parse([]).isEmpty)
        #expect(throws: ParseError.self) { try StashListParser.parse(line("nope", "1", "x")) }
    }

    /// A stash's row names its branch on the second line, so its title leaves out
    /// the branch git puts at the start of its message (decision 81).
    @Test func takesTheBranchOutOfAStashsMessage() throws {
        let id = try #require(ObjectID(hex: commit))
        func parts(_ message: String) -> [String?] {
            let stash = StashDetails(position: 0, commit: id, message: message)
            return [stash.branch, stash.title]
        }
        #expect(parts("On main: try this") == ["main", "try this"])
        #expect(parts("On agent/fix-login: LoginView.swift and Notes.md") == ["agent/fix-login", "LoginView.swift and Notes.md"])
        #expect(parts("WIP on main: 5405371 Fix it") == ["main", "WIP on 5405371 Fix it"])
        // A detached `HEAD` has no branch to name.
        #expect(parts("On (no branch): try this") == [nil, "try this"])
        #expect(parts("On main: ") == ["main", ""])
        // A message someone stored without git's start is left alone, and so is
        // one whose start can't be a branch's name.
        #expect(parts("autostash") == [nil, "autostash"])
        #expect(parts("On a branch: no") == [nil, "On a branch: no"])
    }

    @Test func findsTheMainBranch() throws {
        let id = try #require(ObjectID(hex: commit))
        func ref(_ name: String, target: String? = nil) -> Ref { Ref(name: name, target: id, symbolicTarget: target) }
        let originHead = ref("refs/remotes/origin/HEAD", target: "refs/remotes/origin/trunk")
        let originTrunk = ref("refs/remotes/origin/trunk")

        // The local branch of the name origin's HEAD gives.
        #expect(RefList(refs: [ref("refs/heads/main"), ref("refs/heads/trunk"), originHead, originTrunk]).mainBranch?.name == "refs/heads/trunk")
        // Without one, origin's own.
        #expect(RefList(refs: [ref("refs/heads/main"), originHead, originTrunk]).mainBranch?.name == "refs/remotes/origin/trunk")
        // Origin before any other remote.
        let upstreamHead = ref("refs/remotes/another/HEAD", target: "refs/remotes/another/dev")
        #expect(RefList(refs: [upstreamHead, ref("refs/remotes/another/dev"), originHead, originTrunk]).mainBranch?.name == "refs/remotes/origin/trunk")
        // Another remote, when it's the only one that says.
        #expect(RefList(refs: [upstreamHead, ref("refs/remotes/another/dev")]).mainBranch?.name == "refs/remotes/another/dev")
        // Without a remote's HEAD.
        #expect(RefList(refs: [ref("refs/heads/master"), ref("refs/heads/main")]).mainBranch?.name == "refs/heads/main")
        #expect(RefList(refs: [ref("refs/heads/master")]).mainBranch?.name == "refs/heads/master")
        #expect(RefList(refs: [ref("refs/heads/develop")]).mainBranch == nil)
    }

    @Test func findsTheMainBranchOnARemote() throws {
        let id = try #require(ObjectID(hex: commit))
        func names(_ remote: String, _ refs: Ref...) -> [String] { RefList(refs: refs).mainBranches(on: remote).map(\.name) }
        func ref(_ name: String, target: String? = nil, upstream: String? = nil) -> Ref { Ref(name: name, target: id, symbolicTarget: target, upstream: upstream) }
        let originHead = ref("refs/remotes/origin/HEAD", target: "refs/remotes/origin/main")
        let originMain = ref("refs/remotes/origin/main")
        let upstreamMain = ref("refs/remotes/upstream/main")

        // A fork, and what it was forked from. Each only has its own.
        let main = ref("refs/heads/main", upstream: "refs/remotes/origin/main")
        #expect(names("origin", main, originHead, originMain, upstreamMain, ref("refs/remotes/origin/fix")) == ["refs/remotes/origin/main"])
        #expect(names("upstream", main, originHead, originMain, upstreamMain) == ["refs/remotes/upstream/main"])
        // A remote can have moved on to another one than the name here.
        let upstreamHead = ref("refs/remotes/upstream/HEAD", target: "refs/remotes/upstream/dev")
        #expect(names("upstream", main, originHead, originMain, upstreamHead, upstreamMain, ref("refs/remotes/upstream/dev")) == [
            "refs/remotes/upstream/main", "refs/remotes/upstream/dev",
        ])
        // Without one here, and on a remote with a slash in its name.
        let forkHead = ref("refs/remotes/team/fork/HEAD", target: "refs/remotes/team/fork/trunk")
        let forkTrunk = ref("refs/remotes/team/fork/trunk")
        #expect(names("team/fork", forkHead, forkTrunk, originMain) == ["refs/remotes/team/fork/trunk"])
        #expect(names("origin", forkHead, forkTrunk, ref("refs/remotes/origin/trunk"), originMain) == ["refs/remotes/origin/trunk"])
        // Its upstream has another name, and no remote says which is its main one.
        #expect(names("origin", ref("refs/heads/main", upstream: "refs/remotes/origin/trunk"), ref("refs/remotes/origin/trunk")) == ["refs/remotes/origin/trunk"])
        #expect(names("origin", ref("refs/heads/main", upstream: "refs/remotes/upstream/main"), upstreamMain).isEmpty)
        #expect(names("origin", ref("refs/heads/main", upstream: "refs/heads/trunk"), ref("refs/heads/trunk")).isEmpty)
        #expect(names("origin", ref("refs/heads/develop"), ref("refs/remotes/origin/develop")).isEmpty)
    }

    @Test(arguments: [
        ("git@github.com:torvalds/linux.git", "torvalds"),
        ("https://github.com/Acme/api.git", "Acme"),
        ("https://user:secret@github.com/acme/api", "acme"),
        ("ssh://git@github.com/acme/api.git", "acme"),
        ("ssh://git@host:2222/acme/api.git", "acme"),
        ("gh:acme/api", "acme"),
        ("https://gitlab.com/group/subgroup/project.git", "group"),
    ])
    func ownerOfARemote(url: String, owner: String) {
        #expect(RemoteAddress.owner(url) == owner)
    }

    @Test(arguments: [
        "/Users/me/git/api.git",
        "../api.git",
        "some/relative/path",
        "file:///Users/me/git/api.git",
        "host:api.git",
        "https://example.com/api.git",
        "https://example.com",
        "",
    ])
    func remotesWithoutAnOwner(url: String) {
        #expect(RemoteAddress.owner(url) == nil)
    }

    @Test func remotesThatAreTheSameRepository() {
        let ways = [
            "git@github.com:Acme/API.git",
            "https://github.com/acme/api",
            "https://me:token@github.com/acme/api.git/",
            "ssh://git@github.com/acme/api.git",
            " https://github.com/acme/api/ ",
        ]
        #expect(Set(ways.map(RemoteAddress.comparable)) == ["github.com/acme/api"])
        #expect(RemoteAddress.comparable("https://github.com/acme/api-old") != RemoteAddress.comparable("https://github.com/acme/api"))
        #expect(RemoteAddress.comparable("/Users/me/git/api/") == "/users/me/git/api")
    }

    @Test func ownersOfARepository() {
        // Without an `origin`, they go by the names of their remotes.
        #expect(RemoteAddress.owners([
            "work": "https://github.com/acme/api.git",
            "client": "https://me@dev.azure.com/northwind/api/_git/api",
        ]) == ["northwind", "acme"])
        // `origin` comes before a name that sorts earlier.
        #expect(RemoteAddress.owners([
            "backup": "git@gitlab.com:safe/api.git",
            "origin": "git@github.com:me/api.git",
        ]) == ["me", "safe"])
        // One owner on two hosts, however they spell it, is one owner.
        #expect(RemoteAddress.owners([
            "origin": "git@github.com:Acme/api.git",
            "mirror": "git@gitlab.com:acme/api.git",
        ]) == ["Acme"])
        // A remote without an owner doesn't hide one that has one.
        #expect(RemoteAddress.owners(["origin": "/Volumes/backup/api.git", "work": "git@github.com:acme/api.git"]) == ["acme"])
        #expect(RemoteAddress.owners(["origin": "/Volumes/backup/api.git"]) == [])
        #expect(RemoteAddress.owners([:]) == [])
    }
}
