import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// Where a conflict jj passes up a stack of changes starts, without jj
/// (decision 145).
struct JJConflictStackTests {
    let base = ObjectID(hex: "40be5e3494a49d683d904043d6081524e736704a")!
    let start = ObjectID(hex: "a36c29952cf7719cc6bfb9bf523cc7e9be62992e")!
    let middle = ObjectID(hex: "b260d20d130c21b41e41a1c83b0071250a88892e")!
    let top = ObjectID(hex: "7c181638878243a69993ab6e2ee4aef95f386507")!
    let other = ObjectID(hex: "6e3a9b1c2d4f5a6b7c8d9e0f1a2b3c4d5e6f7a8b")!

    func conflicted(_ commit: ObjectID, on parents: ObjectID...) -> JJConflictedChange {
        JJConflictedChange(commit: commit, change: nil, parents: parents)
    }

    @Test func aConflictStartsWhereNoParentHasOne() {
        // Listed newest first, as jj lists them.
        let stacks = JJConflictStacks([conflicted(top, on: middle), conflicted(middle, on: start), conflicted(start, on: base)])

        #expect(stacks.isStart(start))
        #expect(!stacks.isStart(middle))
        #expect(stacks.start(of: top) == start)
        #expect(stacks.start(of: middle) == start)
        #expect(stacks.start(of: base) == nil)
    }

    @Test func aMergeCarriesItsFirstConflictedParentsConflict() {
        let stacks = JJConflictStacks([
            conflicted(top, on: base, middle, other),
            conflicted(middle, on: base),
            conflicted(other, on: base),
        ])
        #expect(stacks.start(of: top) == middle)
        #expect(stacks.isStart(other))
        // A merge of two changes without conflicts can have one of its own.
        #expect(JJConflictStacks([conflicted(top, on: base, other)]).isStart(top))
    }

    @Test func aWorkingCopysStackLeavesItOutWhenItFolds() {
        let stacks = JJConflictStacks([conflicted(top, on: middle), conflicted(middle, on: start), conflicted(start, on: base)])
        let empty = JJWorkspace(name: "default", root: "/w/repo", workingCopy: top, change: nil, parents: [middle], description: "", isEmpty: true)
        let described = JJWorkspace(name: "agent", root: "/w/agent", workingCopy: top, change: nil, parents: [middle], description: "Map tiles\n", isEmpty: true)
        let clear = JJWorkspace(name: "clear", root: "/w/clear", workingCopy: base, change: nil, parents: [], description: "", isEmpty: false)

        #expect(stacks.stack(under: empty) == [middle, start])
        #expect(stacks.stack(under: described) == [top, middle, start])
        #expect(stacks.stack(under: clear) == [])
    }

    @Test func readsConflictedChangesLeavingOutTheRootCommit() throws {
        let command = ProgramCommand("/opt/homebrew/bin/jj", ["log"])
        let text = """
            \(top.hex)\tzrylmozttynwnxqknlprupkvyoxptokw\t\(middle.hex) \(other.hex)
            \(start.hex)\tskkzvmrvqoolowkmrozowlnuwsxqokww\t0000000000000000000000000000000000000000

            """
        let changes = try JJStateParser.conflicts(text, command: command)
        #expect(changes.map(\.commit) == [top, start])
        #expect(changes[0].parents == [middle, other])
        #expect(changes[1].parents == [])
        #expect(changes[0].change?.text == "zrylmozttynwnxqknlprupkvyoxptokw")
        #expect(throws: JJError.self) { try JJStateParser.conflicts("not\tenough\n", command: command) }
    }

    @Test func knowsJJsConflictFoldersFromFiles() {
        #expect(JJConflictStacks.isConflictTree(".jjconflict-base-0/f.txt"))
        #expect(JJConflictStacks.isConflictTree(".jjconflict-side-1/src/a.swift"))
        #expect(JJConflictStacks.isConflictTree("JJ-CONFLICT-README"))
        #expect(!JJConflictStacks.isConflictTree("src/.jjconflict-side-1"))
        #expect(!JJConflictStacks.isConflictTree("README"))
    }
}

/// Reading and resolving conflict stacks with the real jj (decision 145).
/// `JJRepository.make()` has one: `right` conflicts with `left`, and `above
/// right` and `on top`, the default workspace's working copy, carry it.
@Suite(.enabled(if: JJRepository.isAvailable), .timeLimit(.minutes(1)))
struct JJConflictTests {
    func text(_ path: String, in folder: String) throws -> String? {
        try? String(contentsOfFile: folder + "/" + path, encoding: .utf8)
    }

    func commit(_ description: String, in repository: JJRepository) -> ObjectID {
        ObjectID(hex: repository.commits[description]!)!
    }

    func changeID(_ revision: String, in repository: JJRepository) async throws -> String {
        try await repository.log(revision, "change_id")
    }

    @Test func readsWhereTheConflictStartsAndWhatCarriesIt() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let state = try #require(try await session.jjState(in: repository.main))
        let right = commit("right", in: repository)

        #expect(state.conflicts.isStart(right))
        #expect(state.conflicts.start(of: commit("above right", in: repository)) == right)
        #expect(state.conflicts.start(of: commit("on top", in: repository)) == right)
        #expect(!state.conflicts.contains(commit("left", in: repository)))
        let own = try #require(state.workspace(at: repository.main))
        #expect(state.conflicts.stack(under: own) == ["on top", "above right", "right"].map { commit($0, in: repository) })
    }

    @Test func readsAChangesConflictedFilesAsGitWritesThem() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let right = commit("right", in: repository)

        #expect(try await session.jjConflictedFiles(in: right, worktree: repository.main) == ["f.txt"])
        #expect(try await session.jjConflictedFiles(in: commit("left", in: repository), worktree: repository.main) == [])

        let text = String(decoding: try await session.jjConflictedFile("f.txt", in: right, worktree: repository.main), as: UTF8.self)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines.first == "one")
        #expect(lines.contains { $0.hasPrefix("<<<<<<< ") && $0.hasSuffix("\"left\" (rebase destination)") })
        #expect(lines.contains { $0.hasPrefix(">>>>>>> ") && $0.hasSuffix("\"right\" (rebased revision)") })
        #expect(lines.contains("LEFT") && lines.contains("RIGHT"))
    }

    @Test func gitsListLeavesOutJJsConflictFolders() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)

        // git's HEAD is `above right`, whose tree has jj's folders, and jj
        // leaves them out of the index.
        let changes = try await session.status(in: repository.main)
        #expect(changes.conflicted.map(\.path) == ["f.txt"])
        #expect(changes.staged.isEmpty)
        #expect(changes.fileCount == 1)
    }

    @Test func resolvingSquashesTheFixAndGoesBack() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let right = try await changeID("description(exact:\"right\\n\")", in: repository)
        let onTop = try await changeID("@", in: repository)

        try await session.run(.resolve(right), in: repository.main)
        #expect(try await repository.log("@-", "change_id") == right)
        let file = try #require(try text("f.txt", in: repository.main))
        #expect(file.contains("<<<<<<< ") && file.contains("|||||||") && file.contains(">>>>>>> "))

        try repository.write("one\nLEFT and RIGHT\nthree\n", to: "f.txt", in: repository.main)
        try await session.run(.squashEverything, in: repository.main)
        try await session.run(.edit(onTop), in: repository.main)

        #expect(try await changeID("@", in: repository) == onTop)
        #expect(try await repository.log("@", "description") == "on top\n")
        #expect(try text("f.txt", in: repository.main) == "one\nLEFT and RIGHT\nthree\n")
        let state = try #require(try await session.jjState(in: repository.main))
        #expect(state.conflicts.isEmpty)
    }

    @Test func cancellingGoesBackAndAbandonsTheFix() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let right = try await changeID("description(exact:\"right\\n\")", in: repository)
        let onTop = try await changeID("@", in: repository)

        try await session.run(.resolve(right), in: repository.main)
        let fix = try await changeID("@", in: repository)
        try repository.write("one\nhalf done\nthree\n", to: "f.txt", in: repository.main)
        // Abandoning first works whether or not the fix changed anything,
        // since going back from an empty one would abandon it already.
        try await session.run(.abandon(fix), in: repository.main)
        try await session.run(.edit(onTop), in: repository.main)

        #expect(try await changeID("@", in: repository) == onTop)
        #expect(try await repository.log("all()", #"change_id ++ "\n""#).contains(fix) == false)
        let state = try #require(try await session.jjState(in: repository.main))
        #expect(state.conflicts.start(of: commit("right", in: repository)) == commit("right", in: repository))
    }

    @Test func cancellingAFixThatChangedNothing() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let right = try await changeID("description(exact:\"right\\n\")", in: repository)
        let onTop = try await changeID("@", in: repository)

        try await session.run(.resolve(right), in: repository.main)
        let fix = try await changeID("@", in: repository)
        try await session.run(.abandon(fix), in: repository.main)
        try await session.run(.edit(onTop), in: repository.main)

        #expect(try await changeID("@", in: repository) == onTop)
    }

    @Test func countsTheChangesThatConflictUnderTheWorkingCopy() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        // on top, above right and right.
        #expect(try await session.jjConflictedChanges(in: repository.main) == 3)

        // An empty working copy with no description only carries its
        // parent's conflict, so it doesn't count.
        try await session.run(.new, in: repository.main)
        #expect(try await session.jjConflictedChanges(in: repository.main) == 3)

        // The other workspace is on main, which has none.
        #expect(try await session.jjConflictedChanges(in: repository.agent) == 0)
    }

    @Test func startingAChangeOnParentsReplacesAnEmptyWorkingCopy() async throws {
        let repository = try await JJRepository.make()
        let session = try await openSession(repository.main)
        let left = try await changeID("description(exact:\"left\\n\")", in: repository)

        try await session.run(.newOn([left]), in: repository.main)

        #expect(try await repository.log("@-", "change_id") == left)
        #expect(try await repository.log("@", "description") == "")
    }
}
