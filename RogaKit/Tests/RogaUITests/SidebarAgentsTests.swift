import Foundation
import GitCore
import SwiftUI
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

    /// The filter leaves a worktree's row when its own name has what's
    /// typed, or its repository's does, by the name the list gives the
    /// repository. In Other that has the owner, so typing an owner keeps
    /// the repository's rows here as it keeps the repository there.
    @Test func theFilterLooksInAWorktreesNameAndInWhatTheListCallsItsRepository() {
        let acme = SidebarFilter(text: "acme")
        #expect(SidebarAgents.keeps(title: "fix-login", repositoryTitle: "acme/api", filter: acme))
        #expect(!SidebarAgents.keeps(title: "fix-login", repositoryTitle: "api", filter: acme))
        #expect(SidebarAgents.keeps(title: "acme-migration", repositoryTitle: "api", filter: acme))
        // With nothing typed, every row stays.
        #expect(SidebarAgents.keeps(title: "fix-login", repositoryTitle: "api", filter: SidebarFilter()))
    }

    /// The menu's button covers a row's mark under the pointer, so the row's
    /// own tooltip says what the mark's would, over its folder.
    @Test func aRowsTooltipHasWhatItsAgentIsDoingOverItsFolder() {
        let later = start.addingTimeInterval(6 * 60)
        #expect(RowHelp.text(folder: "/git/api", agent: summary(.working, at: 0), now: later) == "Claude Code is working, for 6 minutes\n/git/api")
        #expect(RowHelp.text(folder: "/git/api", agent: summary(.finished, at: 0), now: later) == "Claude Code finished\n/git/api")
        #expect(RowHelp.text(folder: "/git/api", agent: nil, now: later) == "/git/api")
    }

    /// How tall the Agents section and the list come out with this much room
    /// for the two, for a section that's `needs` tall with all its rows.
    private func heights(room: CGFloat, needs: CGFloat?) throws -> [CGFloat] {
        let view = AgentsOverList {
            if let needs {
                // What the section is to the layout: as tall as its rows,
                // down to what it's offered, and never less than a row.
                Color(red: 1, green: 0, blue: 0).frame(minHeight: 46, idealHeight: needs, maxHeight: needs)
            }
            Color(red: 0, green: 0, blue: 1)
        }
        .frame(width: 20, height: room)
        let host = NSHostingView(rootView: view)
        // A window that's never shown, which gives the view a size.
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 20, height: room), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let scale = CGFloat(image.pixelsHigh) / room
        var red = 0
        var blue = 0
        for y in 0..<image.pixelsHigh {
            guard let color = image.colorAt(x: image.pixelsWide / 2, y: y)?.usingColorSpace(.sRGB) else { continue }
            if color.redComponent > 0.5 { red += 1 } else if color.blueComponent > 0.5 { blue += 1 }
        }
        return [CGFloat(red) / scale, CGFloat(blue) / scale]
    }

    @Test func theSectionTakesWhatItNeedsUpToHalfTheRoom() throws {
        // A few agents: the section is as tall as its rows.
        #expect(try heights(room: 600, needs: 150) == [150, 450])
        // Many: half the room, where the rest scroll.
        #expect(try heights(room: 600, needs: 900) == [300, 300])
        // Too little room for half to hold a row: a row all the same.
        #expect(try heights(room: 60, needs: 900) == [46, 14])
        // No section: the list has all of it.
        #expect(try heights(room: 600, needs: nil) == [0, 600])
    }

    /// How tall the real section is after a prompt went to an agent in each
    /// of these worktrees, which says whether its label, its rows and the
    /// line under it are there.
    private func sectionHeight(agentsIn worktrees: [String], isCollapsed: Bool = false, filter: String = "") -> CGFloat {
        let monitor = AgentMonitor(supportFolder: URL(filePath: "/nonexistent"), checkInterval: nil)
        for worktree in worktrees {
            monitor.receive(HookEvent(host: .claude, event: "UserPromptSubmit", session: worktree, cwd: "/git/\(worktree)", pid: nil, processStart: nil, tool: nil, time: start.timeIntervalSince1970))
        }
        let section = AgentsSection(
            monitor: monitor,
            list: RepositoryList(listing: repositories),
            selection: nil,
            seenHere: nil,
            filter: SidebarFilter(text: filter),
            repositoryTitle: { $0.name },
            holds: false,
            isCollapsed: .constant(isCollapsed)
        ) { _ in }
        return NSHostingView(rootView: section.frame(width: 240)).fittingSize.height
    }

    /// A line across the sidebar is under the section, and it's the
    /// section's: with no agent to list, the label, the rows and the line
    /// all go, and the list starts under the title row.
    @Test func theLineUnderTheSectionGoesWithIt() {
        // The line, with 8 points over it and 4 under.
        let line: CGFloat = 8 + 1 + 4
        // The label, a row 2 points under it, and the line.
        #expect(sectionHeight(agentsIn: ["login"]) == 26 + 2 + 46 + line)
        #expect(sectionHeight(agentsIn: ["login", "web"]) == 26 + 2 + 46 + 2 + 46 + line)
        // Folded, it keeps the line under its label.
        #expect(sectionHeight(agentsIn: ["login"], isCollapsed: true) == 26 + line)
        // No agent anywhere, or none the filter leaves: nothing at all.
        #expect(sectionHeight(agentsIn: []) == 0)
        #expect(sectionHeight(agentsIn: ["login"], filter: "nothing like it") == 0)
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
