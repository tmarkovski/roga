import AgentEngine
import DiffUI
import Foundation
import GitCore
import GitRunner
@testable import HistoryUI
@testable import RepositoryEngine
import TestSupport
import Testing
@testable import RogaUI

/// A jj conflict stack in the window, and resolving it where it starts
/// (decision 145). `JJRepository.make()` has one: `right` conflicts with
/// `left`, and `above right` and `on top`, the default workspace's working
/// copy, carry it.
@Suite(.enabled(if: JJRepository.isAvailable), .timeLimit(.minutes(1)))
struct JJConflictResolvingTests {
    /// A window's model of the workspace at `folder`, with history loaded,
    /// every row's text read, and nothing remembered about resolving.
    func model(in folder: String) async throws -> RepositoryModel {
        let session = try await RepositorySession.open(containing: folder, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: folder, fetchesByItself: { false }, drafts: .none, resolves: .none)
        await model.appear()
        _ = await model.loadText(for: 0..<model.rowCount)
        model.selectRow(0)
        await model.selectedChanges.loading?.value
        return model
    }

    /// Waits for what the branch row runs, then reads history and the files
    /// again, as the window would once it noticed.
    func settled(_ model: RepositoryModel) async {
        await model.startingResolve?.value
        await model.branch.running?.value
        await model.check?.value
        await model.load()
        _ = await model.loadText(for: 0..<model.rowCount)
        model.selectedChanges.refresh()
        await model.selectedChanges.loading?.value
    }

    func row(of description: String, in model: RepositoryModel, repository: JJRepository) throws -> Int {
        let id = try #require(ObjectID(hex: repository.commits[description] ?? ""))
        return try #require((0..<model.rowCount).first { model.commit(atRow: $0) == id })
    }

    func commit(_ description: String, in repository: JJRepository) throws -> ObjectID {
        try #require(ObjectID(hex: repository.commits[description] ?? ""))
    }

    @Test func historyMarksWhereTheConflictStartsAndWhatCarriesIt() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let right = try row(of: "right", in: model, repository: repository)
        let aboveRight = try row(of: "above right", in: model, repository: repository)
        let rightChange = try #require(model.shownChange(of: try commit("right", in: repository)))

        #expect(model.rowContent(right).conflict == .start(canResolve: true))
        #expect(model.rowContent(aboveRight).conflict == .carried(from: rightChange.letters, stress: rightChange.stressed))
        // The working copy, `on top`, carries it too.
        #expect(model.rowContent(0).conflict == .carried(from: rightChange.letters, stress: rightChange.stressed))
        #expect(model.rowContent(try row(of: "left", in: model, repository: repository)).conflict == nil)
        #expect(model.rowContent(try row(of: "base", in: model, repository: repository)).conflict == nil)

        // The red line runs from the working copy down to where it starts.
        #expect(model.rowContent(0).stackLine == StackLine(joinsAbove: false, joinsBelow: true))
        #expect(model.rowContent(aboveRight).stackLine == StackLine(joinsAbove: true, joinsBelow: true))
        #expect(model.rowContent(right).stackLine == StackLine(joinsAbove: true, joinsBelow: false))
        #expect(model.rowContent(right + 1).stackLine == nil)
    }

    @Test func theBranchRowAndSidebarCountTheChanges() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let rightChange = try #require(model.shownChange(of: try commit("right", in: repository)))

        #expect(model.jjConflictLine == .conflict(start: rightChange, changes: 3, canResolve: true))
        #expect(model.branch.unfinished?.state == "3 changes conflict")
        #expect(model.branch.unfinished?.hasConflicts == true)
        // `feature` is on `above right`, which jj won't push.
        #expect(model.jjPushChoices.isEmpty)

        // The other workspace is on main, which has no conflict.
        let agent = try await self.model(in: repository.agent)
        #expect(agent.jjConflictLine == nil)
        #expect(agent.branch.unfinished == nil)
    }

    @Test func resolvingSquashesTheFixAndGoesBack() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let onTop = try await repository.log("@", "change_id")
        let right = try commit("right", in: repository)

        model.resolveConflict(startingIn: right)
        await settled(model)
        // Read after the fix exists, since its change ID is random and can
        // make jj's shortest prefix of the right one longer.
        let rightChange = try #require(model.shownChange(of: right))
        #expect(model.branch.failure == nil)
        #expect(model.resolving?.back == .edit(onTop))
        #expect(model.jjConflictLine == .resolving(start: rightChange))
        #expect(model.rowContent(0).subject == "Resolving \(rightChange.letters)")
        #expect(model.rowContent(0).conflict == nil)
        #expect(model.jjFix == JJFix(start: rightChange, carriedBy: 2))
        // No second resolve while one is going.
        #expect(model.rowContent(try row(of: "right", in: model, repository: repository)).conflict == .start(canResolve: false))
        let file = try String(contentsOfFile: repository.main + "/f.txt", encoding: .utf8)
        #expect(file.contains("<<<<<<< ") && file.contains(">>>>>>> "))

        try repository.write("one\nLEFT and RIGHT\nthree\n", to: "f.txt", in: repository.main)
        model.squashFix()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@", "change_id") == onTop)
        #expect(model.resolving == nil)
        #expect(model.rememberedResolving == nil)
        #expect(model.jjConflictLine == nil)
        #expect(model.branch.unfinished == nil)
        #expect(model.rowContent(0).conflict == nil)
        #expect(try String(contentsOfFile: repository.main + "/f.txt", encoding: .utf8) == "one\nLEFT and RIGHT\nthree\n")
    }

    /// The working copy is an empty change on `right`, so its `f.txt` is the
    /// same conflict, and `jj new` leaves it as it is, with jj's own markers,
    /// which the diff panel can't read (decision 153).
    @Test func resolvingWritesGitsMarkersAndShowsTheConflict() async throws {
        let repository = try await JJRepository.make()
        try await repository.jj("new", "description(exact:\"right\\n\")")
        let model = try await model(in: repository.main)
        let right = try row(of: "right", in: model, repository: repository)
        let carried = try String(contentsOfFile: repository.main + "/f.txt", encoding: .utf8)
        #expect(carried.contains("<<<<<<< conflict 1 of 1"))
        model.selectRow(right)

        model.resolveConflict(atRow: right)
        await settled(model)
        #expect(model.branch.failure == nil)
        let file = try String(contentsOfFile: repository.main + "/f.txt", encoding: .utf8)
        #expect(file.hasPrefix("one\n<<<<<<< ") && !file.contains("conflict 1 of 1") && !file.contains("%%%%%%%"))
        // jj reads them as the same conflict, so the fix has no changes.
        _ = try await repository.jj("status")
        #expect(try await repository.log("@", "empty") == "true")
        #expect(try await repository.log("@", "conflict") == "true")

        #expect(model.selectedRows == [0])
        #expect(model.selectedChanges.isSelected)
        #expect(model.selectedFile.group == .conflicted)
        #expect(model.selectedFile.file?.path == "f.txt")
        #expect(model.selectedFile.shown?.conflicts?.left == 1)
    }

    @Test func resolvingFromAnEmptyWorkingCopyComesBackToANewOne() async throws {
        let repository = try await JJRepository.make()
        try await repository.jj("new")
        let model = try await model(in: repository.main)
        let aboveRight = try await repository.log("description(exact:\"above right\\n\")", "change_id")
        let onTop = try await repository.log("description(exact:\"on top\\n\")", "change_id")
        // The empty working copy carries the conflict too, but holds nothing
        // to fix, so it isn't counted.
        #expect(model.conflictNote(for: try commit("right", in: repository))?.carriedBy == 2)

        model.resolveConflict(startingIn: try commit("right", in: repository))
        await settled(model)
        #expect(model.resolving?.back == .new([onTop]))

        try repository.write("one\nfixed\nthree\n", to: "f.txt", in: repository.main)
        model.squashFix()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@-", "change_id") == onTop)
        #expect(try await repository.log("@", "description") == "")
        #expect(try await repository.log("@--", "change_id") == aboveRight)
        #expect(model.jjConflictLine == nil)
    }

    @Test func cancellingAsksThenGoesBackAndAbandonsTheFix() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let onTop = try await repository.log("@", "change_id")

        model.resolveConflict(startingIn: try commit("right", in: repository))
        await settled(model)
        let fix = try #require(model.resolving?.fix)
        try repository.write("one\nhalf done\nthree\n", to: "f.txt", in: repository.main)

        model.cancelResolving()
        await model.branch.running?.value
        let pending = try #require(model.jjEdits.pending)
        #expect(pending.words.question?.title.hasPrefix("Stop resolving") == true)
        #expect(try await repository.log("@", "change_id") == fix)

        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@", "change_id") == onTop)
        #expect(try await repository.log("all()", #"change_id ++ "\n""#).contains(fix) == false)
        #expect(model.resolving == nil)
        // The conflict is still there to resolve.
        #expect(model.jjConflictLine?.isConflict == true)
    }

    @Test func resolvingAsksFirstWhileAnAgentWorksThere() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let onTop = try await repository.log("@", "change_id")
        model.agentState = { .working }

        model.resolveConflict(startingIn: try commit("right", in: repository))
        await model.startingResolve?.value
        await model.branch.running?.value
        let pending = try #require(model.jjEdits.pending)
        #expect(pending.words.question?.title == "Resolve while an agent is working here?")
        #expect(try await repository.log("@", "change_id") == onTop)

        model.jjEdits.cancel()
        await settled(model)
        #expect(try await repository.log("@", "change_id") == onTop)
        #expect(model.resolving == nil)
    }

    // MARK: Asking an agent (decision 153)

    func setup() -> GenerationSetup {
        GenerationSetup(
            id: .known(.claude),
            agent: CommitMessageAgent(kind: .claude, executable: "/usr/local/bin/claude"),
            programs: Programs(searchPath: "/usr/bin"),
            style: "",
            matchesStyle: false,
            label: "Claude Code"
        )
    }

    /// An agent that answers with Claude Code's JSON around `reply`, after `delay`.
    func agent(_ reply: String, delay: Duration = .zero) -> @Sendable (ProgramCommand, [UInt8]) async throws -> ProgramResult {
        { _, _ in
            try await Task.sleep(for: delay)
            let json = #"{"type":"result","is_error":false,"result":\#(String(reflecting: reply))}"#
            return ProgramResult(status: .exited(0), output: Array(json.utf8), errorOutput: "", duration: .seconds(9))
        }
    }

    /// Selects `f.txt` under the working copy's conflicts, as clicking it does.
    func selectConflictedFile(_ model: RepositoryModel) async throws {
        model.selectRow(0)
        await model.selectedChanges.loading?.value
        let file = try #require(model.selectedChanges.loaded?.conflicted.first { $0.path == "f.txt" })
        model.selectedChanges.select(file, in: .conflicted)
        await model.selectedFile.loading?.value
    }

    func settledAgent(_ model: RepositoryModel) async {
        for _ in 0..<200 where model.selectedChanges.agentWork["f.txt"]?.isWorking == true {
            try? await Task.sleep(for: .milliseconds(10))
        }
        await model.selectedChanges.resolving?.value
        await model.selectedFile.loading?.value
    }

    @Test func anAgentResolvesAFixsConflictsForYouToSquash() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let right = try commit("right", in: repository)
        let reply = "<why>Each side changed line two.</why>\n<conflict n=\"1\">\nLEFT and RIGHT\n</conflict>"

        // The working copy carries the conflict, which isn't where it gets
        // resolved, so nothing goes to an agent there.
        try await selectConflictedFile(model)
        #expect(!model.selectedChanges.canAskAgentAboutConflicts)
        model.selectedChanges.runAgent = agent(reply)
        model.selectedChanges.askAgent(setup())
        #expect(model.selectedChanges.agentWork.isEmpty)

        model.resolveConflict(startingIn: right)
        await settled(model)
        let rightChange = try #require(model.shownChange(of: right))
        #expect(model.selectedChanges.canAskAgentAboutConflicts)
        #expect(model.selectedChanges.jjFixTarget() == rightChange.letters)
        try await selectConflictedFile(model)
        #expect(model.selectedFile.shown?.conflicts?.left == 1)

        model.selectedChanges.askAgent(setup())
        #expect(model.selectedChanges.agentAtWork == "Claude Code")
        await settledAgent(model)
        #expect(try String(contentsOfFile: repository.main + "/f.txt", encoding: .utf8) == "one\nLEFT and RIGHT\nthree\n")
        #expect(model.selectedChanges.agentWork["f.txt"]?.phase == .done(explanation: "Each side changed line two.", resolved: 1, duration: .seconds(9)))
        #expect(model.jjFix?.agentAtWork == nil)

        model.squashFix()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.resolving == nil)
        #expect(model.jjConflictLine == nil)
        #expect(model.selectedChanges.agentWork.isEmpty)
        #expect(try await repository.log("description(exact:\"right\\n\")", "conflict") == "false")
        #expect(try String(contentsOfFile: repository.main + "/f.txt", encoding: .utf8) == "one\nLEFT and RIGHT\nthree\n")
    }

    @Test func squashWaitsForTheAgentAndCancelStopsIt() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let onTop = try await repository.log("@", "change_id")

        model.resolveConflict(startingIn: try commit("right", in: repository))
        await settled(model)
        let fix = try #require(model.resolving?.fix)
        try await selectConflictedFile(model)
        model.selectedChanges.runAgent = agent("<conflict n=\"1\">\nx\n</conflict>", delay: .seconds(30))
        model.selectedChanges.askAgent(setup())
        #expect(model.jjFix?.agentAtWork == "Claude Code")
        #expect(model.jjFix?.squashHelp == "Claude Code is still resolving conflicts in the fix. Squash once it's done, or stop it.")

        model.squashFix()
        await model.branch.running?.value
        #expect(model.resolving?.fix == fix)
        #expect(try await repository.log("@", "change_id") == fix)

        // Cancel asks first, and the agent keeps going until it's answered.
        model.cancelResolving()
        await model.branch.running?.value
        #expect(model.jjEdits.pending != nil)
        #expect(model.selectedChanges.agentAtWork == "Claude Code")

        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.selectedChanges.agentWork.isEmpty)
        #expect(model.resolving == nil)
        #expect(try await repository.log("@", "change_id") == onTop)
        #expect(try String(contentsOfFile: repository.main + "/f.txt", encoding: .utf8) != "one\nx\nthree\n")
    }

    @Test func aConflictedChangeListsItsConflictsAndShowsThemReadOnly() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let left = try #require(model.shownChange(of: try commit("left", in: repository)))
        let right = try #require(model.shownChange(of: try commit("right", in: repository)))

        model.select(commit: try commit("above right", in: repository))
        await model.selectedCommit.loading?.value
        await model.selectedCommit.selectedFile.loading?.value
        guard case .loaded(let groups) = model.selectedCommit.files else {
            Issue.record("The files didn't load")
            return
        }
        #expect(groups.map(\.group) == [.conflicted, nil])
        #expect(groups[0].files.map(\.path) == ["f.txt"])
        // Its row shows no counts, rather than calling it binary.
        #expect(groups[0].files[0].lines == DiffFile.LineCounts(added: 0, removed: 0))
        #expect(groups[1].files.map(\.path) == ["g.txt"])
        #expect(!groups.flatMap(\.files).contains { JJConflictStacks.isConflictTree($0.path) })

        // The first conflict shows, named by jj's labels.
        let shown = try #require(model.selectedCommit.selectedFile.shown)
        #expect(shown.file.path == "f.txt")
        let conflicts = try #require(shown.conflicts)
        #expect(conflicts.total == 1)
        // jj names the rebased side after the change that carries it.
        let aboveRight = try #require(model.shownChange(of: try commit("above right", in: repository)))
        #expect(conflicts.sides.ours.name == left.letters)
        #expect(conflicts.sides.theirs.name == aboveRight.letters)
        #expect(conflicts.sides.theirs.detail == "Change being rebased · above right")
        let base = try #require(model.shownChange(of: try commit("base", in: repository)))
        #expect(conflicts.sides.base == "\(base.letters) · base")

        let note = try #require(model.conflictNote(for: try commit("above right", in: repository)))
        #expect(!note.startsHere)
        #expect(note.text.contains(right.letters))
        let start = try #require(model.conflictNote(for: try commit("right", in: repository)))
        #expect(start.startsHere && start.canResolve)
        #expect(start.carriedBy == 2)
    }
}

/// What Roga says about a jj conflict, without jj (decision 145).
struct JJConflictWordsTests {
    @Test func readsJJsLabels() throws {
        let destination = try #require(ConflictNaming.jjLabel(#"ypkrswqy 65f14849 "Main changes (c)" (rebase destination)"#))
        #expect(destination == ConflictNaming.JJLabel(change: "ypkrswqy", commit: "65f14849", description: "Main changes (c)", role: "rebase destination"))
        let bare = try #require(ConflictNaming.jjLabel(#"tyzzlpxr d7e776bf "Change c""#))
        #expect(bare.description == "Change c" && bare.role == nil)
        #expect(ConflictNaming.jjLabel("HEAD") == nil)
        #expect(ConflictNaming.jjLabel("a17f9d3 (Add a retry button)") == nil)
    }

    @Test func namesASideByItsBookmarkOrItsChange() throws {
        let main = try #require(ObjectID(hex: "65f14849" + String(repeating: "0", count: 32)))
        let naming = ConflictNaming(refs: [Ref(name: "refs/remotes/origin/main", target: main)])
        let sides = try #require(naming.jjSides(
            oursLabel: #"ypkrswqy 65f14849 "Main changes" (rebase destination)"#,
            theirsLabel: #"tyzzlpxr d7e776bf "" (rebased revision)"#,
            baseLabel: #"kmuunxys a1b7c563 "Start" (parents of rebased revision)"#
        ))
        #expect(sides.ours.name == "main@origin")
        #expect(sides.ours.detail == "ypkrswqy · Main changes")
        #expect(sides.ours.keepTitle == "Keep main@origin's")
        #expect(sides.theirs.name == "tyzzlpxr")
        #expect(sides.theirs.detail == "Change being rebased · No description")
        #expect(sides.base == "kmuunxys · Start")
        // git's labels aren't jj's.
        #expect(naming.jjSides(oursLabel: "HEAD", theirsLabel: "origin/main") == nil)
    }

    @Test func countsChangesRatherThanFiles() throws {
        #expect(UnfinishedWork(jjConflictedChanges: 0) == nil)
        let one = try #require(UnfinishedWork(jjConflictedChanges: 1))
        #expect(one.title == "1 change conflicts")
        #expect(one.rowParts.words == "1 change conflicts" && one.rowParts.end == nil)
        #expect(one.hasConflicts && one.work == nil)
        #expect(UnfinishedWork(jjConflictedChanges: 3)?.state == "3 changes conflict")
    }

    @Test func sayWhatAFixDoes() throws {
        let start = ShownChangeID(try #require(ChangeID("ypkrswqyzzzz")), shortest: 2)
        #expect(JJFix(start: start, carriedBy: 0).text == "Fix the conflicts in the files above, then squash the fix into ypkrswqy.")
        #expect(JJFix(start: start, carriedBy: 2).text.hasSuffix("jj rebases the 2 changes on top, which clears the conflict from them too."))
        #expect(JJConflictLine.conflict(start: start, changes: 1, canResolve: true).count == "1 change")
        #expect(JJConflictLine.resolving(start: start).count == nil)
        #expect(JJFix(start: start, carriedBy: 0).squashHelp == "jj squash, then back to where the working copy was")
    }

    @Test func sayWhatComesAfterAnAgentsAnswer() {
        #expect(SelectedChanges.AgentWork.nextStep(squashingInto: "ypkrswqy") == "Review the changes, then squash the fix into ypkrswqy.")
        #expect(SelectedChanges.AgentWork.nextStep(squashingInto: nil) == "Review the changes before marking the file resolved.")
    }
}
