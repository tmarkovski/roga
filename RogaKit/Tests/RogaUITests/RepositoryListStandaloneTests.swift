import Foundation
import GitCore
import GitRunner
import RepositoryEngine
import TestSupport
import Testing
@testable import RogaUI

/// Repositories that standalone windows show without the sidebar listing
/// them (decision 169).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RepositoryListStandaloneTests {
    let folder: String
    let store: RepositoryStore

    init() throws {
        folder = try makeTemporaryFolder()
        store = RepositoryStore(file: URL(filePath: folder + "/support/repositories.json"))
    }

    func makeList() async throws -> RepositoryList {
        let list = RepositoryList(store: store)
        await list.connect(git: try await TestGit.make())
        return list
    }

    /// Holds the repository a folder is in, as a standalone window does, and
    /// waits for it to open.
    func show(_ folder: String, in list: RepositoryList) async throws -> ListedRepository {
        let selection = try await list.standaloneSelection(containing: folder)
        list.hold(selection.repository)
        let repository = try #require(list.repository(at: selection.repository))
        #expect(await AgentTestSupport.eventually { repository.session != nil })
        return repository
    }

    @Test func opensARepositoryWithoutListingOrSavingIt() async throws {
        let repository = try await Fixture.repository("basic")
        let list = try await makeList()
        let selection = try await list.standaloneSelection(containing: repository + "/src")
        #expect(selection == WorktreeSelection(repository: repository + "/.git", worktree: repository))
        #expect(list.repository(at: selection.repository) == nil)

        let shown = try await show(repository + "/src", in: list)
        #expect(shown.worktrees.map(\.path) == [repository])
        #expect(list.repositories.isEmpty)
        #expect(list.standalone.map(\.path) == [repository + "/.git"])
        #expect(list.allRepositories.map(\.path) == [repository + "/.git"])
        #expect(try await makeList().repositories.isEmpty)
    }

    @Test func closesItOnceNoWindowHoldsIt() async throws {
        let repository = try await Fixture.repository("basic")
        let list = try await makeList()
        let shown = try await show(repository, in: list)
        #expect(await AgentTestSupport.eventually { shown.session?.isWatching == true })
        list.hold(shown.path)
        list.release(shown.path)
        #expect(list.repository(at: shown.path) === shown)
        list.release(shown.path)
        #expect(list.repository(at: shown.path) == nil)
        #expect(list.standalone.isEmpty)
        #expect(await AgentTestSupport.eventually { shown.session?.isWatching == false })
    }

    @Test func sharesTheSessionOfAListedRepository() async throws {
        let repository = try await Fixture.repository("basic")
        let list = try await makeList()
        let selection = try await list.add(folder: repository)
        let listed = try #require(list.repositories.first)
        list.hold(selection.repository)
        #expect(list.standalone.isEmpty)
        #expect(list.repository(at: selection.repository) === listed)
        #expect(await AgentTestSupport.eventually { listed.session?.isWatching == true })
        list.release(selection.repository)
        #expect(list.repositories.first === listed)
        #expect(listed.session?.isWatching == true)
    }

    @Test func addingItMovesItIntoTheSidebarWithItsSession() async throws {
        let repository = try await Fixture.repository("basic")
        let list = try await makeList()
        let shown = try await show(repository, in: list)
        let session = try #require(shown.session)
        let selection = try await list.add(folder: repository + "/src")
        #expect(selection.repository == shown.path)
        #expect(list.repositories.first === shown)
        #expect(list.standalone.isEmpty)
        #expect(shown.session === session)
        // The window letting go leaves it in the sidebar, open.
        #expect(await AgentTestSupport.eventually { shown.session?.isWatching == true })
        list.release(shown.path)
        #expect(list.repositories.first === shown)
        #expect(shown.session?.isWatching == true)
        #expect(try await makeList().repositories.map(\.path) == [repository + "/.git"])
    }

    @Test func removingItFromTheSidebarLeavesItOpenForTheWindow() async throws {
        let repository = try await Fixture.repository("basic")
        let list = try await makeList()
        let selection = try await list.add(folder: repository)
        let listed = try #require(list.repositories.first)
        #expect(await AgentTestSupport.eventually { listed.session?.isWatching == true })
        list.hold(selection.repository)
        list.remove(listed)
        #expect(list.repositories.isEmpty)
        #expect(list.repository(at: selection.repository) === listed)
        #expect(listed.session?.isWatching == true)
        list.release(selection.repository)
        #expect(list.repository(at: selection.repository) == nil)
    }

    /// macOS restores standalone windows before Roga has a git, and each
    /// holds its repository already.
    @Test func opensWhatWindowsHeldBeforeItConnected() async throws {
        let repository = try await Fixture.repository("basic")
        let list = RepositoryList(store: store)
        list.hold(repository + "/.git")
        let shown = try #require(list.repository(at: repository + "/.git"))
        #expect(shown.session == nil)
        await list.connect(git: try await TestGit.make())
        #expect(await AgentTestSupport.eventually { shown.session != nil })
        #expect(shown.worktrees.map(\.path) == [repository])
        #expect(list.repositories.isEmpty)
    }

    @Test func saysWhenTheRepositoryIsGone() async throws {
        let list = try await makeList()
        list.hold(folder + "/gone/.git")
        let shown = try #require(list.repository(at: folder + "/gone/.git"))
        #expect(await AgentTestSupport.eventually {
            if case .missing = shown.state { true } else { false }
        })
    }

    @Test func refusesAFolderOutsideARepository() async throws {
        let list = try await makeList()
        await #expect(throws: (any Error).self) {
            try await list.standaloneSelection(containing: folder)
        }
    }
}
