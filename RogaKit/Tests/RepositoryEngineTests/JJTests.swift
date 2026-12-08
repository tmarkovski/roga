import CommitGraph
import CoreServices
import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// Reading what jj prints, without jj (decision 141).
struct JJParsingTests {
    let command = ProgramCommand("/opt/homebrew/bin/jj", ["workspace", "list"])

    @Test func readsJJsVersion() {
        #expect(JJVersion(versionOutput: "jj 0.48.0\n") == JJVersion(major: 0, minor: 48, patch: 0))
        #expect(JJVersion(versionOutput: "jj 0.49.0-6e3a9b1c2d4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b\n") == JJVersion(major: 0, minor: 49, patch: 0))
        #expect(JJVersion(versionOutput: "git version 2.47.1") == nil)
        #expect(JJVersion(major: 0, minor: 47, patch: 9) < JJ.minimumVersion)
    }

    /// What one command recorded is its operation, after the snapshot jj
    /// makes first when the files changed, unless anything else came in
    /// between (decision 154).
    @Test func tellsWhichOperationACommandMade() {
        func operation(_ id: String, after parents: [String], snapshot: Bool = false) -> JJOperation {
            JJOperation(id: id, started: .now, ended: .now, description: "", command: nil, workspace: "default", isSnapshot: snapshot, parents: parents)
        }
        let before = operation("a", after: ["z"])
        #expect(JJOperation.made(after: "a", newest: [before]) == .nothing)
        #expect(JJOperation.made(after: "a", newest: [operation("b", after: ["a"]), before]) == .operation("b"))
        #expect(JJOperation.made(after: "a", newest: [operation("c", after: ["b"]), operation("b", after: ["a"], snapshot: true), before]) == .operation("c"))
        // Only the files, as when jj had nothing to do.
        #expect(JJOperation.made(after: "a", newest: [operation("b", after: ["a"], snapshot: true), before]) == .nothing)
        // Something else ran first, or at once.
        #expect(JJOperation.made(after: "a", newest: [operation("c", after: ["b"]), operation("b", after: ["a"]), before]) == .unclear)
        #expect(JJOperation.made(after: "a", newest: [operation("d", after: ["b", "c"]), operation("c", after: ["a"]), operation("b", after: ["a"])]) == .unclear)
        #expect(JJOperation.made(after: "a", newest: [operation("c", after: ["b"], snapshot: true), operation("b", after: ["a"]), before]) == .unclear)
        #expect(JJOperation.made(after: "a", newest: []) == .unclear)
    }

    /// The tests that run jj skip an older one, which only holds while their
    /// minimum is Roga's.
    @Test func theTestsNeedTheJJRogaNeeds() {
        let minimum = JJ.minimumVersion
        #expect(JJRepository.minimumVersion == [minimum.major, minimum.minor, minimum.patch])
    }

    @Test func readsWorkspaces() throws {
        let text = #"""
            {"name":"agent","root":"/w/agent","empty":false,"target":{"commit_id":"b260d20d130c21b41e41a1c83b0071250a88892e","parents":["a36c29952cf7719cc6bfb9bf523cc7e9be62992e"],"change_id":"skkzvmrvqoolowkmrozowlnuwsxqokww","description":"agent work\n\nWhy.\n","author":{"name":"Sam Lee","email":"sam@example.com","timestamp":"2026-12-06T20:01:10-05:00"},"committer":{"name":"Sam Lee","email":"sam@example.com","timestamp":"2026-12-06T20:01:10-05:00"}}}
            {"name":"default","root":"/w/repo","empty":true,"target":{"commit_id":"7c181638878243a69993ab6e2ee4aef95f386507","parents":["40be5e3494a49d683d904043d6081524e736704a"],"change_id":"zrylmozttynwnxqknlprupkvyoxptokw","description":"","author":{"name":"Sam Lee","email":"sam@example.com","timestamp":"2026-12-06T20:01:10-05:00"},"committer":{"name":"Sam Lee","email":"sam@example.com","timestamp":"2026-12-06T20:01:10-05:00"}}}

            """#
        let workspaces = try JJStateParser.workspaces(text, command: command)
        #expect(workspaces.map(\.name) == ["agent", "default"])
        #expect(workspaces[0].root == "/w/agent")
        #expect(workspaces[0].workingCopy == ObjectID(hex: "b260d20d130c21b41e41a1c83b0071250a88892e"))
        #expect(workspaces[0].change?.text == "skkzvmrvqoolowkmrozowlnuwsxqokww")
        #expect(workspaces[0].parents == [ObjectID(hex: "a36c29952cf7719cc6bfb9bf523cc7e9be62992e")!])
        #expect(workspaces[0].subject == "agent work")
        #expect(!workspaces[0].isEmpty)
        #expect(workspaces[1].subject == "")
        #expect(workspaces[1].isEmpty)
    }

    @Test func readsBookmarksWithTheirRemotes() throws {
        let one = "a36c29952cf7719cc6bfb9bf523cc7e9be62992e"
        let two = "40be5e3494a49d683d904043d6081524e736704a"
        let was = "052b3fab592c035c22a361f2174f0cd8afd63849"
        // A conflicted bookmark's target is where it moved to and from in
        // turn, as jj 0.48 writes it. A tracked copy has jj's counts.
        let text = """
            {"ref":{"name":"clash","target":["\(one)","\(was)","\(two)"]}}
            {"ref":{"name":"gone","target":[null],"tracking_target":null}}
            {"ref":{"name":"gone","remote":"origin","target":["\(one)"],"tracking_target":[null]},"ahead":0,"behind":1}
            {"ref":{"name":"main","target":["\(one)"]}}
            {"ref":{"name":"main","remote":"git","target":["\(one)"],"tracking_target":["\(one)"]},"ahead":0,"behind":0}
            {"ref":{"name":"main","remote":"origin","target":["\(one)"],"tracking_target":["\(one)"]},"ahead":2,"behind":3}
            {"ref":{"name":"main","remote":"upstream","target":["\(two)"]}}
            {"ref":{"name":"other","remote":"origin","target":["\(one)"]}}

            """
        let bookmarks = try JJStateParser.bookmarks(text, command: command)
        #expect(bookmarks.map(\.name) == ["clash", "gone", "main", "other"])
        #expect(bookmarks[0].isConflicted)
        #expect(bookmarks[0].targets == [ObjectID(hex: one)!, ObjectID(hex: two)!])
        #expect(bookmarks[1].targets.isEmpty)
        #expect(bookmarks[1].isDeletedHere)
        let main = bookmarks[2]
        #expect(main.targets == [ObjectID(hex: one)!])
        #expect(main.remotes == [
            .init(name: "origin", targets: [ObjectID(hex: one)!], isTracked: true, ahead: 2, behind: 3),
            .init(name: "upstream", targets: [ObjectID(hex: two)!], isTracked: false),
        ])
        #expect(!main.isConflicted && !main.isDeletedHere)
        #expect(bookmarks[3].targets.isEmpty && !bookmarks[3].isDeletedHere)
    }

    @Test func readsOperations() throws {
        let text = #"""
            {"id":"00b2","parents":["46e5"],"time":{"start":"2026-12-06T20:01:10.38-05:00","end":"2026-12-06T20:01:10.392-05:00"},"description":"new empty commit","hostname":"mac","username":"sam","is_snapshot":false,"workspace_name":"agent","attributes":{"args":"jj new"}}
            {"id":"46e5","parents":[],"time":{"start":"2026-12-06T20:01:10-05:00","end":"2026-12-06T20:01:10.123456789-05:00"},"description":"snapshot working copy","hostname":"mac","username":"sam","is_snapshot":true,"workspace_name":null,"attributes":{}}

            """#
        let operations = try JJStateParser.operations(text, command: command)
        #expect(operations.map(\.id) == ["00b2", "46e5"])
        #expect(operations[0].command == "jj new")
        #expect(operations[0].workspace == "agent")
        #expect(!operations[0].isSnapshot)
        #expect(operations[1].isSnapshot && operations[1].workspace == nil && operations[1].command == nil)
        let start = try #require(ISO8601DateFormatter().date(from: "2026-12-06T20:01:10-05:00"))
        #expect(abs(operations[0].started.timeIntervalSince(start) - 0.38) < 0.0001)
        #expect(abs(operations[1].ended.timeIntervalSince(start) - 0.123456789) < 0.0001)
    }

    @Test func rejectsWhatIsntJSON() {
        #expect(throws: JJError.self) { try JJStateParser.bookmarks("main: a36c2995\n", command: command) }
    }

    @Test func readsJJsUserWithWhereItsSet() throws {
        let text = #"""
            {"name":"user.name","value":"Pat \"Q\" Doe","source":"user","path":"/h/.config/jj/config.toml"}
            {"name":"user.email","value":"pat@work.example","source":"repo","path":"/h/.config/jj/repos/c79d/config.toml"}

            """#
        let identity = try JJStateParser.identity(text, userConfig: "/h/.config/jj/config.toml", command: command)
        #expect(identity.isJJ)
        #expect(identity.jjUser?.shownName == #"Pat "Q" Doe"#)
        #expect(identity.jjUser?.shownEmail == nil)
        #expect(identity.shownName == #"Pat "Q" Doe"#)
        #expect(identity.shownEmail == "pat@work.example")
        #expect(identity.name?.origin == ConfigOrigin(scope: .global, file: "/h/.config/jj/config.toml"))
        #expect(identity.email?.origin == ConfigOrigin(scope: .local, file: "/h/.config/jj/repos/c79d/config.toml"))
        #expect(identity.problem == nil)
        #expect(!identity.signs)

        // jj's environment sets the email, and the name isn't a string.
        let odd = try JJStateParser.identity(#"""
            {"name":"user.email","value":"env@example.com","source":"env","path":null}
            {"name":"user.name","value":42,"source":"user","path":"/h/.config/jj/config.toml"}
            """#, userConfig: nil, command: command)
        #expect(odd.email?.origin == ConfigOrigin(scope: .command))
        #expect(odd.shownName == nil)
        // jj won't push a change without both.
        #expect(odd.problem == .noJJUser)
        #expect(try JJStateParser.identity("", userConfig: nil, command: command).problem == .noJJUser)
    }

    /// How jj signs comes from its own `signing.*`, and what the user config
    /// says on its own comes too, for Use Global (decision 162).
    @Test func readsHowJJSignsAndWhatItsUserConfigSays() throws {
        let user = "/h/.config/jj/config.toml"
        let repo = "/h/.config/jj/repos/c79d/config.toml"
        let text = #"""
            {"name":"user.name","value":"Pat Doe","source":"user","path":"/h/.config/jj/config.toml","overridden":false}
            {"name":"user.email","value":"pat@example.com","source":"user","path":"/h/.config/jj/config.toml","overridden":true}
            {"name":"signing.behavior","value":"own","source":"user","path":"/h/.config/jj/config.toml","overridden":false}
            {"name":"user.email","value":"pat@work.example","source":"repo","path":"/h/.config/jj/repos/c79d/config.toml","overridden":false}
            {"name":"signing.backend","value":"ssh","source":"repo","path":"/h/.config/jj/repos/c79d/config.toml","overridden":false}
            {"name":"signing.key","value":"ssh-ed25519 AAAAC3Nz","source":"repo","path":"/h/.config/jj/repos/c79d/config.toml","overridden":false}
            {"name":"operation.hostname","value":"laptop","source":"env","path":null,"overridden":false}

            """#
        let identity = try JJStateParser.identity(text, userConfig: user, command: command)
        #expect(identity.shownEmail == "pat@work.example")
        #expect(identity.email?.origin == ConfigOrigin(scope: .local, file: repo))
        #expect(identity.signs)
        #expect(identity.format == .ssh)
        #expect(identity.key == "ssh-ed25519 AAAAC3Nz")
        #expect(identity.problem == nil)
        // The user config alone has the email the repository's hides, and
        // no backend, so it doesn't sign.
        let alone = try #require(identity.jjUser)
        #expect(alone.shownEmail == "pat@example.com")
        #expect(alone.email?.origin == ConfigOrigin(scope: .global, file: user))
        #expect(alone.configuredFormat == nil)
        #expect(!alone.signs)
    }

    /// jj signs new changes only with a backend and `own` or `force`. Its
    /// default, `keep`, and `drop` don't, and `none` turns signing off.
    @Test func jjSignsWithABackendAndOwnOrForce() {
        func identity(backend: String?, behavior: String?, key: String? = nil) -> CommitIdentity {
            let origin = ConfigOrigin(scope: .global)
            return CommitIdentity(
                name: .init("Pat", origin: origin),
                email: .init("pat@example.com", origin: origin),
                signingKey: key.map { .init($0, origin: origin) },
                signsCommits: behavior.map { .init($0, origin: origin) },
                signingFormat: backend.map { .init($0, origin: origin) },
                maker: .jj(userConfig: nil)
            )
        }
        #expect(identity(backend: "gpg", behavior: "own").signs)
        #expect(identity(backend: "gpgsm", behavior: "force").format == .x509)
        #expect(!identity(backend: "gpg", behavior: "keep").signs)
        #expect(!identity(backend: "gpg", behavior: "drop").signs)
        #expect(!identity(backend: "none", behavior: "own").signs)
        #expect(!identity(backend: nil, behavior: "own").signs)
        #expect(identity(backend: nil, behavior: nil).configuredFormat == nil)
        // jj has no command that picks an SSH key, so one is needed.
        #expect(identity(backend: "ssh", behavior: "own").problem == .noJJSigningKey)
        #expect(identity(backend: "ssh", behavior: "own", key: "~/.ssh/id.pub").problem == nil)
        #expect(identity(backend: "ssh", behavior: "drop").problem == nil)
    }

    @Test func historyLeavesOutOnlyItsOwnWorkingCopy() {
        let own = ObjectID(hex: "7c181638878243a69993ab6e2ee4aef95f386507")!
        let other = ObjectID(hex: "b260d20d130c21b41e41a1c83b0071250a88892e")!
        let side = ObjectID(hex: "40be5e3494a49d683d904043d6081524e736704a")!
        let state = JJState(
            workspaces: [
                JJWorkspace(name: "default", root: "/w/repo", workingCopy: own, change: nil, parents: [], description: "on top\n", isEmpty: true),
                JJWorkspace(name: "agent", root: "/w/agent", workingCopy: other, change: nil, parents: [], description: "", isEmpty: false),
            ],
            visibleHeads: [own, other, side]
        )
        #expect(state.extraTips(besidesWorkspaceAt: "/w/repo") == [other, side])
        #expect(state.extraTips(besidesWorkspaceAt: "/w/agent") == [own, side])
        #expect(state.extraTips(besidesWorkspaceAt: "/elsewhere") == [own, other, side])
    }

    @Test func anEmptyWorkingCopyFoldsIntoItsParent() {
        let own = ObjectID(hex: "7c181638878243a69993ab6e2ee4aef95f386507")!
        let fresh = ObjectID(hex: "b260d20d130c21b41e41a1c83b0071250a88892e")!
        let described = ObjectID(hex: "a36c29952cf7719cc6bfb9bf523cc7e9be62992e")!
        let parent = ObjectID(hex: "40be5e3494a49d683d904043d6081524e736704a")!
        let underneath = ObjectID(hex: "6e3a9b1c2d4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b")!
        let workspaces = [
            JJWorkspace(name: "default", root: "/w/repo", workingCopy: own, change: nil, parents: [parent], description: "", isEmpty: true),
            JJWorkspace(name: "fresh", root: "/w/fresh", workingCopy: fresh, change: nil, parents: [parent], description: "", isEmpty: true),
            JJWorkspace(name: "planned", root: "/w/planned", workingCopy: described, change: nil, parents: [parent], description: "plan\n", isEmpty: true),
            JJWorkspace(name: "below", root: "/w/below", workingCopy: underneath, change: nil, parents: [parent], description: "", isEmpty: true),
        ]
        // Something's on top of below's working copy, so it isn't a head.
        let state = JJState(workspaces: workspaces, visibleHeads: [own, fresh, described])

        #expect(state.extraTips(besidesWorkspaceAt: "/w/repo") == [parent, described])
        #expect(state.shownCommit(of: workspaces[1]) == parent)
        #expect(state.shownCommit(of: workspaces[2]) == described, "a description is worth a row")
        #expect(state.shownCommit(of: workspaces[3]) == underneath, "a commit on top gives it a row anyway")
        // From fresh's own folder, its working copy is the uncommitted row.
        #expect(state.extraTips(besidesWorkspaceAt: "/w/fresh") == [parent, described])
    }

    @Test func leavesOutJJsRootCommitFromParents() throws {
        let text = #"""
            {"name":"default","root":"/w/repo","empty":true,"target":{"commit_id":"7c181638878243a69993ab6e2ee4aef95f386507","parents":["0000000000000000000000000000000000000000"],"change_id":"zrylmozttynwnxqknlprupkvyoxptokw","description":""}}

            """#
        let workspaces = try JJStateParser.workspaces(text, command: command)
        #expect(workspaces.first?.parents == [])
        #expect(JJState(workspaces: workspaces, visibleHeads: [workspaces[0].workingCopy]).shownCommit(of: workspaces[0]) == nil)
    }

    /// Which parents jj won't rewrite, which a line from before Roga asked
    /// for them doesn't say (decision 148).
    @Test func readsWhichParentsAreImmutable() throws {
        let parent = "a36c29952cf7719cc6bfb9bf523cc7e9be62992e"
        let text = """
            {"name":"agent","root":"/w/agent","empty":true,"target":{"commit_id":"b260d20d130c21b41e41a1c83b0071250a88892e","parents":["\(parent)"],"change_id":"skkzvmrvqoolowkmrozowlnuwsxqokww","description":""},"immutableParents":["\(parent)"]}
            {"name":"default","root":"/w/repo","empty":true,"target":{"commit_id":"7c181638878243a69993ab6e2ee4aef95f386507","parents":["\(parent)"],"change_id":"zrylmozttynwnxqknlprupkvyoxptokw","description":""},"immutableParents":[]}
            {"name":"older","root":"/w/older","empty":true,"target":{"commit_id":"052b3fab592c035c22a361f2174f0cd8afd63849","parents":["\(parent)"],"change_id":"qkwlmozttynwnxqknlprupkvyoxptokw","description":""}}

            """
        let workspaces = try JJStateParser.workspaces(text, command: command)
        #expect(workspaces.map(\.immutableParents) == [[ObjectID(hex: parent)!], [], []])
    }
}

/// The watcher and jj's folder.
struct JJWatchingTests {
    let layout = WatchedLayout(commonDirectory: "/r/.git", watched: [
        WatchedWorktree(path: "/r", folder: "/r", gitFolder: "/r/.git"),
        WatchedWorktree(path: "/w/agent", folder: "/w/agent", gitFolder: "/r/.git/worktrees/agent"),
    ])

    func sorted(_ paths: String...) -> SortedPaths {
        let flags = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsFile)
        return SortedPaths(paths.map { FolderEvent(path: $0, flags: flags) }, in: layout)
    }

    @Test func aNewOperationChangesRefs() {
        let paths = sorted("/r/.jj/repo/op_heads/heads/66afeb5480e9b9bb")
        #expect(paths.changes == RepositoryChanges(number: 0, refs: true))
        #expect(paths.candidates.isEmpty)
    }

    @Test func jjsOtherFilesChangeNothing() {
        let paths = sorted(
            "/r/.jj/working_copy/tree_state",
            "/r/.jj/repo/op_store/operations/00b2",
            "/r/.jj/repo/index/segments/1f",
            "/w/agent/.jj/working_copy/checkout"
        )
        #expect(paths.isEmpty)
    }
}

/// Reading a real colocated repository with jj.
@Suite(.enabled(if: JJRepository.isAvailable))
struct JJReadingTests {
    @Test func findsThatJJSharesTheRepository() async throws {
        let repository = try await JJRepository.make()
        let location = try await RepositoryLocation.find(containing: repository.agent, git: try await TestGit.make())
        #expect(location.jjRepository == repository.main + "/.jj/repo")
        #expect(location.isJJ)
        #expect(RepositoryLocation.isJJWorkspace(repository.main))
        #expect(RepositoryLocation.isJJWorkspace(repository.agent))
        #expect(!RepositoryLocation.isJJWorkspace(repository.root))

        let plain = try await RepositoryLocation.find(containing: try await Fixture.repository("basic"), git: try await TestGit.make())
        #expect(!plain.isJJ)
    }

    @Test func readsWorkspacesHeadsAndBookmarks() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let state = try #require(try await session.jjState(in: repository.main))
        let commit = { (description: String) in ObjectID(hex: repository.commits[description]!)! }

        #expect(state.workspaces.map(\.name).sorted() == ["agent", "default"])
        let own = try #require(state.workspace(at: repository.main))
        #expect(own.name == "default")
        #expect(own.workingCopy == commit("on top"))
        #expect(own.parents == [commit("above right")])
        #expect(own.subject == "on top")
        #expect(own.isEmpty)
        let agent = try #require(state.workspace(at: repository.agent))
        #expect(agent.subject == "agent work")
        #expect(!agent.isEmpty)

        #expect(Set(state.visibleHeads) == [commit("on top"), commit("side idea"), commit("agent work")])

        let main = try #require(state.bookmarks.first { $0.name == "main" })
        #expect(main.targets == [commit("base")])
        #expect(main.remotes.map(\.name) == ["origin"])
        let feature = try #require(state.bookmarks.first { $0.name == "feature" })
        #expect(feature.targets == [commit("above right")])
        #expect(feature.remotes.isEmpty)
        let other = try #require(state.bookmarks.first { $0.name == "other" })
        #expect(other.targets.isEmpty)
        #expect(other.remotes == [.init(name: "origin", targets: [commit("base")], isTracked: false)])

        // Every change has a prefix, whether `jj log` shows it by default or
        // not, and each one names its change in a jj command (decision 159).
        let changes = try await repository.jj("log", "--ignore-working-copy", "--no-graph", "--revisions=all() ~ root()", "--template=commit_id ++ \"\\t\" ++ change_id ++ \"\\n\"")
        let changeIDs = Dictionary(uniqueKeysWithValues: changes.split(separator: "\n").map { line in
            let parts = line.split(separator: "\t")
            return (ObjectID(hex: parts[0])!, String(parts[1]))
        })
        #expect(Set(state.shortestPrefixes.keys) == Set(changeIDs.keys))
        for (id, length) in state.shortestPrefixes {
            let named = try await repository.jj("log", "--ignore-working-copy", "--no-graph", "--revisions=\(changeIDs[id]!.prefix(length))", "--template=commit_id")
            #expect(named == id.hex)
        }
        // Those `jj log` shows by default are counted among themselves first,
        // so theirs are no longer than they are there.
        let defaultLog = try await repository.jj("log", "--ignore-working-copy", "--no-graph", "--revisions=builtin_log()", "--template=commit_id ++ \"\\t\" ++ change_id.shortest().prefix() ++ \"\\n\"")
        for (id, length) in JJStateParser.prefixLengths(defaultLog) {
            #expect(state.shortestPrefixes[id] == length)
        }

        // What jj won't rewrite starts from its immutable heads: here the
        // trunk, and the copy of a bookmark on a remote nothing tracks.
        let immutableHeads = try await repository.jj("log", "--ignore-working-copy", "--no-graph", "--revisions=immutable_heads()", "--template=commit_id ++ \"\\n\"")
        #expect(Set(state.immutableHeads) == Set(JJStateParser.commitIDs(immutableHeads)))
        #expect(state.immutableHeads.contains(commit("base")))

        // Read with them are all the changes jj lets be rewritten, which
        // history's menu offers to edit (decision 149).
        let mutable = try await repository.jj("log", "--ignore-working-copy", "--no-graph", "--revisions=mutable()", "--template=commit_id ++ \"\\n\"")
        #expect(state.mutable == Set(JJStateParser.commitIDs(mutable)))
        #expect(state.mutable.contains(commit("above right")))
        #expect(!state.mutable.contains(commit("base")))
    }

    @Test func historyShowsWhatJJShowsButItsOwnWorkingCopy() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let history = try #require(try await loadHistory(session).last)
        let visible = try await repository.jj("log", "--ignore-working-copy", "--no-graph", "--revisions=all() ~ root()", "--template=commit_id ++ \"\\n\"")
        let expected = Set(visible.split(separator: "\n").map { ObjectID(hex: $0)! })
            .subtracting([ObjectID(hex: repository.commits["on top"]!)!])
        #expect(Set(history.ids) == expected)
        #expect(history.head.map { history.graph.id(at: $0) } == ObjectID(hex: repository.commits["above right"]!))
        #expect(history.jj?.workspaces.count == 2)
    }

    /// History marks what jj won't rewrite as jj does, which draws them as
    /// diamonds, and only those (decision 159).
    @Test func historyMarksWhatJJWontRewrite() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let history = try #require(try await loadHistory(session).last)
        let immutable = try await repository.jj("log", "--ignore-working-copy", "--no-graph", "--revisions=immutable() ~ root()", "--template=commit_id ++ \"\\n\"")
        let expected = Set(JJStateParser.commitIDs(immutable))
        #expect(!expected.isEmpty)
        let marked = Set(history.rows.filter(history.immutable.contains).map(history.graph.id(at:)))
        #expect(marked == expected)
        #expect(marked.contains(ObjectID(hex: repository.commits["base"]!)!))
        #expect(!marked.contains(ObjectID(hex: repository.commits["above right"]!)!))
    }

    /// A commit git made that jj hasn't read yet isn't marked, though it's on
    /// top of the trunk, since jj would let it be rewritten once it reads it.
    @Test func historyLeavesUnmarkedWhatJJHasntRead() async throws {
        let repository = try await JJRepository.make()
        let git = try await SubmoduleRepository.git()
        let base = repository.commits["base"]!
        let id = try await git.text(GitCommand("commit-tree", "-m", "made by git", "-p", base, base + "^{tree}", in: repository.main))
        _ = try await git.run(GitCommand("update-ref", "refs/heads/by-git", id, in: repository.main))
        let session = try await openSession(repository.main)
        let history = try #require(try await loadHistory(session).last)
        let position = try #require(history.graph.position(of: ObjectID(hex: id)!))
        #expect(history.rows.contains(position))
        #expect(!history.immutable.contains(position))
        #expect(history.immutable.contains(try #require(history.graph.position(of: ObjectID(hex: repository.commits["base"]!)!))))
    }

    @Test func eachWorkspaceLeavesOutItsOwnWorkingCopy() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        var last: History?
        for try await history in session.history(in: repository.agent, sort: .topological) { last = history }
        let ids = Set(try #require(last).ids)
        #expect(ids.contains(ObjectID(hex: repository.commits["on top"]!)!))
        #expect(!ids.contains(ObjectID(hex: repository.commits["agent work"]!)!))
    }

    @Test func commitsSayTheirChangeIDsAndConflicts() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let descriptions = ["base", "left", "right", "above right"]
        let commits = try await session.commits(descriptions.map { ObjectID(hex: repository.commits[$0]!)! })
        for (description, commit) in zip(descriptions, commits) {
            let commit = try #require(commit)
            let expected = try await repository.jj(
                "log", "--ignore-working-copy", "--no-graph", "--revisions=" + commit.id.hex, "--template=change_id"
            )
            #expect(commit.changeID?.text == expected, "\(description)")
        }
        #expect(commits.map { $0?.isConflictedChange } == [false, false, true, true])
        #expect(commits[0]?.recordedChangeID == nil, "git made base, so jj derives its change ID")
    }

    @Test func worktreesHaveJJsNames() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        // jj names a workspace on its own, and git names its worktree after its
        // folder.
        try await repository.jj("workspace", "add", "--name=helper", "--revision=main", repository.root + "/helper-folder", in: repository.main)
        let worktrees = try await session.worktrees()
        let names = Dictionary(uniqueKeysWithValues: worktrees.map { (ExecutableSearch.realPath($0.path), $0.jjWorkspace) })
        #expect(names[ExecutableSearch.realPath(repository.main)] == "default")
        #expect(names[ExecutableSearch.realPath(repository.agent)] == "agent")
        #expect(names[ExecutableSearch.realPath(repository.root + "/helper-folder")] == "helper")
        // jj hasn't run in the new workspace yet, so git sees its HEAD on one of
        // jj's refs, which isn't a branch.
        #expect(!worktrees.contains { $0.branch?.hasPrefix("refs/jj/") == true })
    }

    @Test func refsLeaveOutJJsOwn() async throws {
        let repository = try await JJRepository.make()
        let refs = try await openSession(repository.main).refs()
        #expect(!refs.refs.isEmpty)
        #expect(!refs.refs.contains { $0.name.hasPrefix("refs/jj/") })
        let all = try await runGit("for-each-ref", "--format=%(refname)", "refs/jj/", in: repository.main)
        #expect(!all.isEmpty, "jj keeps refs of its own, which the test needs to be leaving out")
    }

    @Test func readingAddsNoOperations() async throws {
        let repository = try await JJRepository.make()
        // A branch git makes is what jj imports, with an operation, when it
        // runs without --ignore-working-copy.
        try await runGit("branch", "made-by-git", "main", in: repository.main)
        try repository.write("changed on disk\n", to: "h.txt", in: repository.agent)
        let before = try repository.operationCount()

        let session = try await openSession(repository.main)
        _ = try await session.jjState(in: repository.main)
        _ = try await session.jjState(in: repository.agent)
        _ = try await loadHistory(session)
        let operations = try #require(try await session.jjOperations(in: repository.main, limit: 5))
        #expect(operations.count == 5)
        #expect(operations.first?.workspace == "agent")

        #expect(try repository.operationCount() == before)
    }

    /// Roga changes a jj workspace through jj, so who changes go out as is
    /// jj's user, which jj doesn't take from git's config (decision 142).
    @Test func theIdentityIsJJsUserRatherThanGits() async throws {
        let repository = try await JJRepository.make()
        let git = try await TestGit.make()
        _ = try await git.run(GitCommand(["config", "user.email", "git@example.com"], in: repository.main))
        let before = try repository.operationCount()

        let identity = try await openSession(repository.agent).identity()
        #expect(identity.isJJ)
        #expect(identity.shownName == "Sam Lee")
        #expect(identity.shownEmail == "sam.lee@example.com")
        #expect(identity.email?.origin.scope == .global)
        #expect(identity.problem == nil)

        // With no user in jj's config, git's email doesn't count.
        let empty = repository.root + "/empty-jj-config.toml"
        try "".write(toFile: empty, atomically: true, encoding: .utf8)
        var environment = TestGit.isolatedEnvironment
        environment["JJ_CONFIG"] = empty
        let noUser = Git(installation: try await TestGit.installation(), log: CommandLog(), environment: environment)
        let missing = try await RepositorySession.open(containing: repository.main, git: noUser).identity()
        guard case .jj(let userConfig, _) = missing.maker else {
            Issue.record("Expected jj's identity, got \(missing.maker)")
            return
        }
        #expect(userConfig == empty)
        #expect(missing.shownEmail == nil)
        #expect(missing.problem == .noJJUser)
        // Reading it adds nothing to jj's operation log.
        #expect(try repository.operationCount() == before)
    }

    /// The identity popover writes jj's config in a jj repository, with a
    /// user config and a folder for repositories' configs of the test's own
    /// (decision 162).
    @Test func changesTheIdentityInJJsConfig() async throws {
        let repository = try await JJRepository.make()
        let userConfig = repository.root + "/jj-user.toml"
        try "[user]\nname = \"Sam Lee\"\nemail = \"sam.lee@example.com\"\n".write(toFile: userConfig, atomically: true, encoding: .utf8)
        var environment = TestGit.isolatedEnvironment
        environment["JJ_CONFIG"] = userConfig
        // jj keeps a repository's config in a folder of its own under here.
        environment["XDG_CONFIG_HOME"] = repository.root + "/xdg"
        let git = Git(installation: try await TestGit.installation(), log: CommandLog(), environment: environment)
        let session = try await RepositorySession.open(containing: repository.agent, git: git)
        let before = try repository.operationCount()

        try await session.changeIdentity([
            .set(.email, "sam@oss.example", in: .repository, tool: .jj),
            .set(.signsCommits, "true", in: .repository, tool: .jj),
            .set(.signingFormat, "openpgp", in: .repository, tool: .jj),
            // A key ID that TOML would read as a number unless it's quoted.
            .set(.signingKey, "0x4ED556E9729E000F", in: .repository, tool: .jj),
            // Removing what isn't set does nothing.
            .unset(.name, in: .repository, tool: .jj),
        ])
        let identity = try await session.identity()
        #expect(identity.shownName == "Sam Lee")
        #expect(identity.shownEmail == "sam@oss.example")
        #expect(identity.email?.origin.scope == .local)
        #expect(identity.signs)
        #expect(identity.format == .openPGP)
        #expect(identity.key == "0x4ED556E9729E000F")
        #expect(identity.jjUser?.shownEmail == "sam.lee@example.com")
        // Writing jj's config adds nothing to its operation log.
        #expect(try repository.operationCount() == before)

        // Off is `drop`, and Use Global removes the repository's email.
        try await session.changeIdentity([
            .set(.signsCommits, "false", in: .repository, tool: .jj),
            .unset(.email, in: .repository, tool: .jj),
        ])
        let after = try await session.identity()
        #expect(!after.signs)
        #expect(after.signsCommits?.value == "drop")
        #expect(after.format == .openPGP)
        #expect(after.shownEmail == "sam.lee@example.com")
        #expect(try String(contentsOfFile: userConfig, encoding: .utf8).contains("sam.lee@example.com"))
    }

    /// The signing programs are jj's own in a jj repository, whatever git's
    /// config names.
    @Test func namesTheProgramsJJSignsWith() async throws {
        let repository = try await JJRepository.make()
        let userConfig = repository.root + "/jj-user.toml"
        try "[signing.backends.ssh]\nprogram = \"/nowhere/op-ssh-sign\"\n".write(toFile: userConfig, atomically: true, encoding: .utf8)
        var environment = TestGit.isolatedEnvironment
        environment["JJ_CONFIG"] = userConfig
        environment["XDG_CONFIG_HOME"] = repository.root + "/xdg"
        let git = Git(installation: try await TestGit.installation(), log: CommandLog(), environment: environment)
        _ = try await git.run(GitCommand(["config", "gpg.ssh.program", "/nowhere/git-signer"], in: repository.main))
        let session = try await RepositorySession.open(containing: repository.main, git: git)

        let found = await session.signingPrograms()
        #expect(found.source == .jj)
        #expect(found.ssh.named == "/nowhere/op-ssh-sign")
        #expect(found.ssh.setting == "signing.backends.ssh.program")
        #expect(found.ssh.hint == "Can't find /nowhere/op-ssh-sign (set by signing.backends.ssh.program)")
        #expect(found.openPGP.named == "gpg")
        let planned = await session.newKeyPlan(.ssh, name: "Sam", email: "sam@example.com")
        #expect(planned == .unavailable("signing.backends.ssh.program is 1Password's op-ssh-sign, which signs only with keys in 1Password, so make the key there."))
    }

    @Test func aRepositoryJJDoesntShareHasNoJJState() async throws {
        let session = try await openSession(try await Fixture.repository("basic"))
        #expect(try await session.jjState(in: session.location.directory) == nil)
        #expect(await session.jjLookup() == nil)
        #expect(try #require(try await loadHistory(session).last).jj == nil)
    }
}
