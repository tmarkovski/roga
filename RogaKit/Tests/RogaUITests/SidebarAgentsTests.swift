import Foundation
import GitCore
import Testing
@testable import AgentHooks
@testable import RogaUI

/// The rows of the sidebar's Agents section (decision 210): which worktrees
/// have one, in what order, and what stays while the pointer is over the
/// sidebar.
@MainActor
@Suite struct SidebarAgentsTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    /// A repository at `/git/<name>` with linked worktrees at `/git/<each>`.
    private func repository(_ name: String, linked: [String] = []) -> ListedRepository {
        let main = Worktree(path: "/git/\(name)", branch: "refs/heads/main", isMain: true)
        return ListedRepository(path: "/git/\(name)/.git", worktrees: [main] + linked.map { Worktree(path: "/git/\($0)", branch: "refs/heads/\($0)") })
    }

    private func summary(_ state: AgentSummary.State, at seconds: Double) -> AgentSummary {
        AgentSummary(state: state, since: start.addingTimeInterval(seconds), hosts: [.claude], sessions: 1)
    }

    private func place(_ worktree: String, _ state: AgentSummary.State, at seconds: Double) -> AgentPlace {
        AgentPlace(worktree: "/git/\(worktree)", unseen: summary(state, at: seconds), seen: nil)
    }

    private func seen(_ worktree: String, at seconds: Double) -> AgentPlace {
        AgentPlace(worktree: "/git/\(worktree)", unseen: nil, seen: summary(.finished, at: seconds))
    }

    private var repositories: [ListedRepository] {
        [repository("api", linked: ["login", "payments", "search"]), repository("web")]
    }

    private func rows(_ places: [AgentPlace], selection: String? = nil, seenHere: String? = nil) -> [SidebarAgent] {
        SidebarAgents.rows(places, in: repositories, selection: selection.map { "/git/\($0)" }, seenHere: seenHere.map { "/git/\($0)" })
    }

    private func names(_ rows: [SidebarAgent]) -> [String] {
        rows.map { row in
            let name = String(row.worktree.dropFirst("/git/".count))
            return row.isGone ? name + " (gone)" : row.isSeen ? name + " (seen)" : name
        }
    }

    @Test func whatWaitsComesFirstThenWhatFinishedThenWhatsAtWork() {
        let rows = rows([
            place("api", .working, at: 0),
            place("login", .finished, at: 50),
            place("payments", .waiting(.permission), at: 90),
            place("search", .waiting(.question), at: 30),
            place("web", .finished, at: 10),
        ])
        // Within each, the one that has been that way longest is first.
        #expect(names(rows) == ["search", "payments", "web", "login", "api"])
        #expect(rows.map(\.repository) == ["/git/api/.git", "/git/api/.git", "/git/web/.git", "/git/api/.git", "/git/api/.git"])
        #expect(rows[0].selection == WorktreeSelection(repository: "/git/api/.git", worktree: "/git/search"))
    }

    @Test func agentsThatStartedTogetherAreInOrderByFolder() {
        let rows = rows([place("web", .working, at: 0), place("login", .working, at: 0), place("api", .working, at: 0)])
        #expect(names(rows) == ["api", "login", "web"])
    }

    @Test func aWorktreeTheSidebarDoesntListHasNoRow() {
        // A standalone window's repository isn't in the sidebar.
        #expect(names(rows([place("elsewhere", .working, at: 0), place("web", .working, at: 5)])) == ["web"])
        #expect(rows([]).isEmpty)
    }

    @Test func aFinishSomeoneSawStaysOnlyInTheWindowThatSawItWhileItShowsTheWorktree() {
        let places = [seen("login", at: 20), place("web", .working, at: 0)]
        // Another window, or this one before it saw anything.
        #expect(names(rows(places, selection: "login")) == ["web"])
        // The window that saw it finish keeps its row, where a finished one goes.
        #expect(names(rows(places, selection: "login", seenHere: "login")) == ["login (seen)", "web"])
        // Until it shows another worktree.
        #expect(names(rows(places, selection: "web", seenHere: "login")) == ["web"])
        #expect(names(rows(places, selection: nil, seenHere: "login")) == ["web"])
    }

    @Test func whatsUnseenWinsOverWhatWasSeen() {
        let both = AgentPlace(worktree: "/git/login", unseen: summary(.working, at: 40), seen: summary(.finished, at: 20))
        let rows = rows([both], selection: "login", seenHere: "login")
        #expect(names(rows) == ["login"])
        #expect(rows[0].state == .working)
    }

    @Test func whileThePointerIsOverTheSidebarTheRowsKeepTheirPlaces() {
        let held = rows([place("api", .working, at: 0), place("login", .working, at: 10), place("payments", .finished, at: 5)])
        #expect(names(held) == ["payments", "api", "login"])
        // Since then: login waits for someone, which would put it first,
        // payments was seen elsewhere, and an agent started in web.
        let current = rows([place("api", .working, at: 0), place("login", .waiting(.permission), at: 60), place("web", .working, at: 70)])
        #expect(names(current) == ["login", "api", "web"])

        let shown = SidebarAgents.shown(held: held, current: current)
        // Nothing moved or left, and nothing came.
        #expect(names(shown) == ["payments (gone)", "api", "login"])
        // But each row says what's true now.
        #expect(shown[2].state == .waiting(.permission))
        // Once the pointer leaves, the section catches up.
        #expect(SidebarAgents.shown(held: nil, current: current) == current)
    }

    @Test func theFoldedLabelCountsWhatWaitsAndWhatFinished() {
        let counts = AgentsSection.Counts(rows([
            place("api", .working, at: 0),
            place("login", .finished, at: 50),
            place("payments", .waiting(.permission), at: 90),
            place("search", .waiting(.question), at: 30),
        ]))
        #expect(counts.waiting == 2)
        #expect(counts.finished == 1)
        #expect(counts.working == 1)
        #expect(counts.spoken == "2 waiting, 1 finished")

        // Only agents at work: the label says so without a number.
        let working = AgentsSection.Counts(rows([place("api", .working, at: 0), place("web", .working, at: 0)]))
        #expect(working.spoken == "2 working")
        // A row that stays with a check has nothing left to act on.
        let seenOnly = AgentsSection.Counts(rows([seen("login", at: 20)], selection: "login", seenHere: "login"))
        #expect(seenOnly.finished == 0)
        #expect(seenOnly.spoken == nil)
    }
}
