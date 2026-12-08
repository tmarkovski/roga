import AgentEngine
import Foundation
import GitRunner
@testable import RepositoryEngine
import Synchronization
import TestSupport
import Testing
@testable import RogaUI

/// Describe with an agent in a jj workspace's message box, against real jj,
/// with a fake agent in place of running one (decision 157).
@Suite(.enabled(if: JJRepository.isAvailable), .timeLimit(.minutes(1)))
struct JJDescribingTests {
    typealias Agent = MessageGeneratorTests.Agent

    /// A window's model of the workspace at `folder`, with the row for the
    /// working copy selected and its files listed.
    func model(in folder: String) async throws -> RepositoryModel {
        let session = try await RepositorySession.open(containing: folder, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: folder, fetchesByItself: { false }, drafts: .none, generators: MessageGenerators())
        await model.appear()
        model.selectRow(0)
        await model.selectedChanges.loading?.value
        return model
    }

    func settled(_ model: RepositoryModel) async {
        await model.branch.running?.value
        await model.check?.value
        await model.load()
        model.selectedChanges.refresh()
        await model.selectedChanges.loading?.value
    }

    func setup() -> GenerationSetup {
        GenerationSetup(
            id: .known(.claude),
            agent: CommitMessageAgent(kind: .claude, executable: "/usr/local/bin/claude", model: "haiku", effort: "low"),
            programs: Programs(searchPath: "/usr/bin"),
            style: "Keep it short.",
            matchesStyle: true,
            label: GenerationSetup.label(AgentKind.claude.name, model: "haiku")
        )
    }

    func describe(_ model: RepositoryModel, with agent: Agent) async {
        let generator = model.composer.generator
        generator.run = agent.run
        generator.generate(with: setup())
        await generator.running?.value
        await settled(model)
    }

    /// The agent reads the whole change, a file jj hasn't recorded yet
    /// included, and its words go on the change, which Undo takes back.
    @Test func anAgentDescribesTheWorkingCopy() async throws {
        let repository = try await JJRepository.makeForEditing()
        try repository.write("not seen yet\n", to: "later.txt", in: repository.main)
        let model = try await model(in: repository.main)
        let generator = model.composer.generator
        #expect(generator.readiness == .ready)
        #expect(!model.composer.hasDescriptionDraft)

        let agent = Agent.claude("Edit f and add two files")
        await describe(model, with: agent)

        let request = try #require(generator.lastRequest)
        #expect(request.changes.kind == .jjChange)
        #expect(request.changes.files.map(\.path) == ["f.txt", "later.txt", "new.txt"])
        #expect(request.draft == nil)
        // git's `HEAD` is the working copy's parent.
        #expect(request.recentSubjects == ["parent", "base"])
        let call = try #require(agent.calls.withLock { $0.first })
        #expect(call.command.arguments.last == "Write the description of the jj change in the diff block.")
        #expect(call.input.contains("Changed: 3 files"))
        #expect(call.input.contains("+not seen yet"))

        #expect(model.branch.failure == nil)
        #expect(generator.phase == .idle)
        #expect(try await repository.log("@", "description") == "Edit f and add two files\n")
        #expect(model.composer.message == "")
        #expect(model.composer.placeholder == "Edit f and add two files")

        let undo = try #require(model.branch.undoFinished)
        #expect(undo.help == "Undo the new description")
        undo.perform()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@", "description") == "")
    }

    /// The agent starts from the box's words, or else from the change's own
    /// description, and the box empties once jj has the agent's.
    @Test func anAgentStartsFromTheBoxOrTheChangesDescription() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("describe", "--message=wip")
        let model = try await model(in: repository.main)
        #expect(model.composer.hasDescriptionDraft)
        await describe(model, with: Agent.claude("Edit f and add new"))
        #expect(model.composer.generator.lastRequest?.trimmedDraft == "wip")
        #expect(try await repository.log("@", "description") == "Edit f and add new\n")

        model.composer.message = "f: more lines"
        await describe(model, with: Agent.claude("Add lines to f"))
        #expect(model.composer.generator.lastRequest?.draft == "f: more lines")
        #expect(try await repository.log("@", "description") == "Add lines to f\n")
        #expect(model.composer.message == "")
    }

    /// A new change started while the agent writes doesn't get the agent's
    /// words: they go on the change it read.
    @Test func theDescriptionGoesOnTheChangeTheAgentRead() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let generator = model.composer.generator
        let agent = Agent.claude("Edit f and add new", waits: true)
        generator.run = agent.run
        generator.generate(with: setup())
        #expect(await AgentTestSupport.eventually { !agent.calls.withLock { $0.isEmpty } })

        try await repository.jj("new")
        agent.answer()
        await generator.running?.value
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@-", "description") == "Edit f and add new\n")
        #expect(try await repository.log("@", "description") == "")
    }

    /// When jj can't run by the time the agent is done, its words go in the
    /// box, as Generate's do in git, and Describe or Commit can use them.
    @Test func theBoxGetsTheDescriptionWhenJJCantRun() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let generator = model.composer.generator
        let agent = Agent.claude("Edit f and add new", waits: true)
        generator.run = agent.run
        generator.generate(with: setup())
        #expect(await AgentTestSupport.eventually { !agent.calls.withLock { $0.isEmpty } })

        model.composer.workspaceIsStale = { true }
        agent.answer()
        await generator.running?.value
        #expect(model.composer.message == "Edit f and add new")
        guard case .written = generator.phase else {
            Issue.record("Expected a written message, got \(generator.phase)")
            return
        }
        #expect(try await repository.log("@", "description") == "")
    }

    /// Stop leaves the change and the box as they were.
    @Test func stopDescribesNothing() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        model.composer.message = "my words"
        let generator = model.composer.generator
        let agent = Agent.claude("Edit f and add new", waits: true)
        generator.run = agent.run
        generator.generate(with: setup())
        guard case .writing(let writing) = generator.phase else {
            Issue.record("Expected the agent to be writing, got \(generator.phase)")
            return
        }
        #expect(writing.describes)
        let running = generator.running
        generator.stop()
        agent.answer()
        await running?.value
        await settled(model)
        #expect(generator.phase == .idle)
        #expect(model.composer.message == "my words")
        #expect(try await repository.log("@", "description") == "")
    }
}
