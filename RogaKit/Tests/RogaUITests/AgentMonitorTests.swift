import AgentEngine
import Foundation
import GitCore
import GitRunner
import Observation
import RepositoryEngine
import Synchronization
import Testing
@testable import AgentHooks
@testable import RogaUI

/// Hook events in, marks out: which state wins, what's been seen, which worktree
/// a session is in, and how stale sessions are cleared, by a process exiting and
/// by asking a fake `claude agents --json`.
@Suite(.timeLimit(.minutes(1)), .removesTemporaryFolders)
struct AgentMonitorTests {
    /// A repository at /git/api with a linked worktree of its own and one that
    /// Claude Code made inside the main checkout, and another repository whose
    /// folder starts the same way.
    let list = RepositoryList(listing: [
        ListedRepository(path: "/git/api/.git", worktrees: [
            Worktree(path: "/git/api", branch: "refs/heads/main", isMain: true),
            Worktree(path: "/git/api-login", branch: "refs/heads/login"),
            Worktree(path: "/git/api/.claude/worktrees/fix", branch: "refs/heads/fix"),
        ]),
        ListedRepository(path: "/git/api-old/.git", worktrees: [
            Worktree(path: "/git/api-old", branch: "refs/heads/main", isMain: true),
        ]),
    ])
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func monitor() -> AgentMonitor {
        let monitor = AgentMonitor(supportFolder: URL(filePath: "/nonexistent"), checkInterval: nil)
        monitor.now = { [start] in start.addingTimeInterval(600) }
        return monitor
    }

    private func event(_ name: String, _ session: String, host: AgentHost = .claude, in cwd: String? = nil, at seconds: Double, tool: String? = nil, pid: Int32? = nil, processStart: Double? = nil, activity: String? = nil) -> HookEvent {
        HookEvent(host: host, event: name, session: session, cwd: cwd, pid: pid, processStart: processStart, tool: tool, activity: activity, time: start.timeIntervalSince1970 + seconds)
    }

    // MARK: Which state wins

    @Test func aSessionThatsWorkingShowsTheRing() {
        let monitor = monitor()
        monitor.receive(event("SessionStart", "a", in: "/git/api", at: 0))
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 10))
        let summary = monitor.summary(forWorktree: "/git/api", in: list)
        #expect(summary == AgentSummary(state: .working, since: start.addingTimeInterval(10), hosts: [.claude], sessions: 1))
        #expect(summary?.description == "Claude Code is working")
        // The second event is in the same folder and too soon to move it.
        #expect(monitor.lastHeard[.claude] == AgentProvider.Heard(date: start, cwd: "/git/api"))
    }

    @Test func waitingBeatsWorkingAndWorkingBeatsFinished() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.receive(event("Stop", "a", in: "/git/api", at: 5))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .finished)
        monitor.receive(event("UserPromptSubmit", "b", host: .codex, in: "/git/api", at: 10))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
        monitor.receive(event("UserPromptSubmit", "c", in: "/git/api", at: 20))
        monitor.receive(event("PermissionRequest", "c", in: "/git/api", at: 30))
        let summary = monitor.summary(forWorktree: "/git/api", in: list)
        #expect(summary?.state == .waiting(.permission))
        #expect(summary?.description == "Claude Code is waiting for you to allow a tool")
        monitor.receive(event("SessionEnd", "c", in: "/git/api", at: 40))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.description == "Codex is working")
    }

    @Test func severalSessionsCountAndTheLongestSaysHowLong() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", host: .codex, in: "/git/api", at: 100))
        monitor.receive(event("UserPromptSubmit", "b", in: "/git/api/src", at: 40))
        let summary = monitor.summary(forWorktree: "/git/api", in: list)
        #expect(summary == AgentSummary(state: .working, since: start.addingTimeInterval(40), hosts: [.claude, .codex], sessions: 2))
        #expect(summary?.description == "2 agents are working")
        #expect(summary?.menuDetail(now: start.addingTimeInterval(400)) == "[claude] [codex] Working · 6 min")
    }

    @Test func aQuestionIsWaitingForAnAnswer() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.receive(event("PreToolUse", "a", in: "/git/api", at: 1, tool: "AskUserQuestion"))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.description == "Claude Code is waiting for your answer")
    }

    @Test func anIdleSessionHasNoMark() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", host: .codex, in: "/git/api", at: 0))
        monitor.receive(event("Interrupt", "a", host: .codex, in: "/git/api", at: 1))
        #expect(monitor.sessions.count == 1)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
    }

    // MARK: The Agents section

    @Test func everyWorktreeWithAgentsHasAPlace() {
        let monitor = monitor()
        #expect(monitor.agentPlaces(in: list).isEmpty)
        // A session that has done nothing yet has no mark, and no place.
        monitor.receive(event("SessionStart", "idle", in: "/git/api-old", at: 0))
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 10))
        monitor.receive(event("PreToolUse", "a", in: "/git/api", at: 15, tool: "Bash", activity: "Run the test suite"))
        monitor.receive(event("UserPromptSubmit", "b", in: "/git/api-login/src", at: 20))
        monitor.receive(event("Stop", "b", in: "/git/api-login/src", at: 60))
        let places = monitor.agentPlaces(in: list).sorted { $0.worktree < $1.worktree }
        #expect(places.map(\.worktree) == ["/git/api", "/git/api-login"])
        #expect(places.map(\.unseen?.state) == [.working, .finished])
        #expect(places.map(\.unseen?.since) == [start.addingTimeInterval(10), start.addingTimeInterval(60)])
        #expect(places.map(\.seen) == [nil, nil])
        // A place leaves out what its agents are doing, which changes with
        // every tool. Each row reads that for itself.
        #expect(places[0].unseen?.activity == nil)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.activity == "Run the test suite")
    }

    @Test func aFinishSomeoneSawMovesToThePlacesSeenSide() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        #expect(!monitor.hasUnseenFinished(inWorktree: "/git/api", in: list))
        monitor.receive(event("Stop", "a", in: "/git/api", at: 60, activity: "The tests pass"))
        #expect(monitor.hasUnseenFinished(inWorktree: "/git/api", in: list))
        #expect(monitor.seenSummary(forWorktree: "/git/api", in: list) == nil)

        monitor.markSeen(worktree: "/git/api")
        #expect(!monitor.hasUnseenFinished(inWorktree: "/git/api", in: list))
        // The row that stays with a check still says what the agent said.
        let seen = monitor.seenSummary(forWorktree: "/git/api", in: list)
        #expect(seen?.state == .finished)
        #expect(seen?.activity == "The tests pass")
        var place = monitor.agentPlaces(in: list).first
        #expect(place?.unseen == nil)
        #expect(place?.seen?.state == .finished)

        // Another session at work there is on the other side.
        monitor.receive(event("UserPromptSubmit", "b", host: .codex, in: "/git/api", at: 700))
        place = monitor.agentPlaces(in: list).first
        #expect(place?.unseen?.state == .working)
        #expect(place?.seen?.state == .finished)
        // And once the first one works again, nothing there has been seen.
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 710))
        #expect(monitor.agentPlaces(in: list).first?.seen == nil)
        #expect(monitor.seenSummary(forWorktree: "/git/api", in: list) == nil)
    }

    // MARK: Seen

    @Test func whatFinishedShowsUntilSomeoneLooks() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.receive(event("Stop", "a", in: "/git/api", at: 60))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.description == "Claude Code finished")
        monitor.markSeen(worktree: "/git/api")
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        // Looking doesn't hide what's still going on, or what finishes next.
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 700))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
        monitor.receive(event("Stop", "a", in: "/git/api", at: 760))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .finished)
    }

    @Test func lookingAtOneWorktreeLeavesTheOthers() {
        let monitor = monitor()
        monitor.receive(event("Stop", "a", in: "/git/api", at: 10))
        monitor.receive(event("Stop", "b", in: "/git/api-login", at: 10))
        monitor.markSeen(worktree: "/git/api")
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        #expect(monitor.summary(forWorktree: "/git/api-login", in: list)?.state == .finished)
    }

    @Test func lookingWhereNoDotWouldGoRedrawsNothing() {
        // Every row with a mark reads what's been seen, and a worktree is
        // looked at each time it's selected.
        nonisolated final class Changes: @unchecked Sendable { var count = 0 }
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.receive(event("Stop", "b", in: "/git/api-login", at: 0))
        monitor.markSeen(worktree: "/git/api-login")
        let changes = Changes()
        withObservationTracking {
            _ = monitor.summary(forWorktree: "/git/api", in: list)
            _ = monitor.summary(forWorktree: "/git/api-login", in: list)
        } onChange: {
            changes.count += 1
        }
        monitor.markSeen(worktree: "/git/api")
        monitor.markSeen(worktree: "/git/api-login")
        monitor.markSeen(worktree: "/git/api-old")
        #expect(changes.count == 0)

        // Once something has finished there, looking takes its dot away.
        monitor.receive(event("Stop", "a", in: "/git/api", at: 10))
        let looked = Changes()
        withObservationTracking {
            _ = monitor.summary(forWorktree: "/git/api", in: list)
        } onChange: {
            looked.count += 1
        }
        monitor.markSeen(worktree: "/git/api")
        #expect(looked.count == 1)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
    }

    // MARK: What a window shows

    @Test func selectingAWorktreeSeesWhatFinishedThere() {
        let monitor = monitor()
        monitor.receive(event("Stop", "a", in: "/git/api", at: 10))
        monitor.receive(event("Stop", "b", in: "/git/api-login", at: 10))
        monitor.selected(worktree: nil)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .finished)
        monitor.selected(worktree: "/git/api")
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        #expect(monitor.summary(forWorktree: "/git/api-login", in: list)?.state == .finished)
    }

    @Test func whatFinishesInTheShownWorktreeIsSeenWhileTheWindowIsInFront() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        // Working isn't something to see.
        monitor.showing(worktree: "/git/api", appearsActive: true, in: list)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
        monitor.receive(event("Stop", "a", in: "/git/api", at: 60))
        monitor.showing(worktree: "/git/api", appearsActive: true, in: list)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
    }

    @Test func whatFinishedBehindIsSeenWhenTheWindowComesToTheFront() {
        let monitor = monitor()
        monitor.receive(event("Stop", "a", in: "/git/api", at: 60))
        monitor.showing(worktree: "/git/api", appearsActive: false, in: list)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .finished)
        // Another window, in front, shows another worktree.
        monitor.showing(worktree: "/git/api-login", appearsActive: true, in: list)
        monitor.showing(worktree: nil, appearsActive: true, in: list)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .finished)
        // The window comes to the front.
        monitor.showing(worktree: "/git/api", appearsActive: true, in: list)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
    }

    // MARK: Which worktree

    @Test func theDeepestWorktreeHoldsTheSession() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api/.claude/worktrees/fix/Sources", at: 0))
        #expect(monitor.summary(forWorktree: "/git/api/.claude/worktrees/fix", in: list)?.state == .working)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
    }

    @Test func aFolderThatOnlyStartsTheSameIsntInside() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api-old/src", at: 0))
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        #expect(monitor.summary(forWorktree: "/git/api-old", in: list)?.state == .working)
    }

    @Test func aSessionOutsideTheSidebarHasNoMark() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/Users/someone/scratch", at: 0))
        monitor.receive(event("UserPromptSubmit", "b", at: 0))
        #expect(monitor.sessions.count == 2)
        for worktree in list.repositories.flatMap(\.worktrees) {
            #expect(monitor.summary(forWorktree: worktree.path, in: list) == nil)
        }
    }

    @Test func theRowForHiddenWorktreesShowsTheMostUrgent() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api-login", at: 0))
        // Codex's PermissionRequest names the command's folder rather than the
        // session's, so the session's comes from its prompt.
        monitor.receive(event("UserPromptSubmit", "b", host: .codex, in: "/git/api/.claude/worktrees/fix", at: 4))
        monitor.receive(event("PermissionRequest", "b", host: .codex, in: "/tmp", at: 5))
        monitor.receive(event("UserPromptSubmit", "c", in: "/git/api", at: 0))
        monitor.receive(event("PermissionRequest", "c", in: "/git/api", at: 1))
        let hidden = monitor.summary(forWorktrees: ["/git/api-login", "/git/api/.claude/worktrees/fix"], in: list)
        #expect(hidden == AgentSummary(state: .waiting(.permission), since: start.addingTimeInterval(5), hosts: [.codex], sessions: 1))
        #expect(monitor.summary(forWorktrees: [], in: list) == nil)
    }

    /// Counts the folders a monitor resolves, and notes any it resolved on
    /// the main thread, where a stalled volume would hang the app.
    private nonisolated final class Resolutions: Sendable {
        private let state = Mutex<(folders: [String], onMainThread: Int)>(([], 0))
        var folders: [String] { state.withLock { $0.folders } }
        var onMainThread: Int { state.withLock { $0.onMainThread } }

        func resolve(_ path: String) -> String {
            let isMain = Thread.isMainThread
            state.withLock { state in
                state.folders.append(path)
                if isMain { state.onMainThread += 1 }
            }
            return RepositoryList.comparablePath(path)
        }
    }

    @Test func placingMarksResolvesEachFolderOnceAwayFromTheMainThread() async {
        // Resolving a folder asks the file system about each folder in its
        // path, and every row asks where the marks are as it draws.
        let resolutions = Resolutions()
        let monitor = monitor()
        monitor.resolvePath = { resolutions.resolve($0) }
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.receive(event("UserPromptSubmit", "b", in: "/git/api/src", at: 0))
        monitor.receive(event("UserPromptSubmit", "c", in: "/git/api/src", at: 0))
        // Until a folder is resolved, it compares as it's spelled, which is
        // the same for these.
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.sessions == 3)
        // The list has four worktrees, one of them where a session is, and
        // the other sessions are in one more folder.
        #expect(await AgentTestSupport.eventually { resolutions.folders.count == 5 })
        _ = monitor.summary(forWorktree: "/git/api-login", in: list)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.sessions == 3)

        // A mark changing places the sessions again, without resolving their
        // folders again.
        monitor.receive(event("Stop", "a", in: "/git/api", at: 10))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.sessions == 2)

        // A commit or a checkout in a worktree changes nothing placing reads.
        var changed = list.repositories[0].worktrees
        changed[1].head = ObjectID(hex: String(repeating: "a", count: 40))
        changed[2].branch = "refs/heads/other"
        let committed = RepositoryList(listing: [ListedRepository(path: "/git/api/.git", worktrees: changed)] + list.repositories.dropFirst())
        #expect(monitor.summary(forWorktree: "/git/api", in: committed)?.sessions == 2)

        // Only a worktree that's new is resolved.
        let grown = RepositoryList(listing: list.repositories + [
            ListedRepository(path: "/git/web/.git", worktrees: [Worktree(path: "/git/web", branch: "refs/heads/main", isMain: true)]),
        ])
        #expect(monitor.summary(forWorktree: "/git/api", in: grown)?.sessions == 2)
        #expect(await AgentTestSupport.eventually { resolutions.folders.count == 6 })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(resolutions.folders.count == 6)
        #expect(Set(resolutions.folders).count == 6)
        #expect(resolutions.onMainThread == 0)
    }

    @Test func aFolderThatTakesLongToResolveDoesntHoldUpTheRows() async {
        // As on a network volume that has stopped answering.
        nonisolated final class Stuck: Sendable {
            let release = DispatchSemaphore(value: 0)
            let isStuck = Mutex(true)
        }
        let stuck = Stuck()
        let monitor = monitor()
        monitor.resolvePath = { path in
            if path == "/git/api/src" {
                _ = stuck.release.wait(timeout: .now() + 10)
                stuck.isStuck.withLock { $0 = false }
            }
            return RepositoryList.comparablePath(path)
        }
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api/src", at: 0))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
        #expect(stuck.isStuck.withLock { $0 })
        stuck.release.signal()
        #expect(await AgentTestSupport.eventually { !stuck.isStuck.withLock { $0 } })
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
    }

    @Test func aFolderSpelledThroughALinkFindsItsWorktreeOnceResolved() async throws {
        nonisolated final class Changes: @unchecked Sendable { var count = 0 }
        let folder = try AgentTestSupport.folder()
        try FileManager.default.createDirectory(atPath: folder + "/api/src", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: folder + "/shortcut", withDestinationPath: folder + "/api")
        let list = RepositoryList(listing: [
            ListedRepository(path: folder + "/api/.git", worktrees: [Worktree(path: folder + "/api", branch: "refs/heads/main", isMain: true)]),
        ])
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: folder + "/shortcut/src", at: 0))
        // The row that asks first is told again once the folder is resolved.
        let changes = Changes()
        withObservationTracking {
            _ = monitor.summary(forWorktree: folder + "/api", in: list)
        } onChange: {
            changes.count += 1
        }
        #expect(await AgentTestSupport.eventually { changes.count > 0 })
        #expect(monitor.summary(forWorktree: folder + "/api", in: list)?.state == .working)
    }

    @Test func aWorktreeAddedLaterGetsItsSessions() {
        let monitor = monitor()
        let repository = ListedRepository(path: "/git/web/.git", worktrees: [Worktree(path: "/git/web", isMain: true)])
        let list = RepositoryList(listing: [repository])
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/web-docs", at: 0))
        #expect(monitor.summary(forWorktree: "/git/web-docs", in: list) == nil)
        let grown = RepositoryList(listing: [ListedRepository(path: "/git/web/.git", worktrees: [Worktree(path: "/git/web", isMain: true), Worktree(path: "/git/web-docs")])])
        #expect(monitor.summary(forWorktree: "/git/web-docs", in: grown)?.state == .working)
    }

    // MARK: Words

    @Test func theWorktreeMenuSaysHowLongFromAMinuteOn() {
        let working = AgentSummary(state: .working, since: start, hosts: [.claude], sessions: 1)
        #expect(working.menuDetail(now: start.addingTimeInterval(59)) == "[claude] Working")
        #expect(working.menuDetail(now: start.addingTimeInterval(6 * 60 + 5)) == "[claude] Working · 6 min")
        #expect(working.menuDetail(now: start.addingTimeInterval(65 * 60)) == "[claude] Working · 1 hr 5 min")
        #expect(working.help(now: start.addingTimeInterval(30)) == "Claude Code is working")
        #expect(working.help(now: start.addingTimeInterval(6 * 60)) == "Claude Code is working, for 6 minutes")
        #expect(working.help(now: start.addingTimeInterval(60)) == "Claude Code is working, for 1 minute")
        let waiting = AgentSummary(state: .waiting(.question), since: start, hosts: [.codex], sessions: 1)
        #expect(waiting.menuDetail(now: start.addingTimeInterval(120)) == "[codex] Waiting for you · 2 min")
        let several = AgentSummary(state: .waiting(.permission), since: start, hosts: [.claude, .codex], sessions: 2)
        #expect(several.description == "2 agents are waiting for you")
        let finished = AgentSummary(state: .finished, since: start, hosts: [.codex], sessions: 1)
        #expect(finished.menuDetail(now: start.addingTimeInterval(3600)) == "[codex] Finished")
        #expect(finished.help(now: start.addingTimeInterval(3600)) == "Codex finished")
        #expect(AgentSummary(state: .finished, since: start, hosts: [.claude], sessions: 3).description == "3 agents finished")
    }

    @Test func oneSessionSaysWhatItsDoing() throws {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.receive(event("PreToolUse", "a", in: "/git/api", at: 5, tool: "Bash", activity: "Run the test suite"))
        let working = try #require(monitor.summary(forWorktree: "/git/api", in: list))
        #expect(working == AgentSummary(state: .working, since: start, hosts: [.claude], sessions: 1, activity: "Run the test suite"))
        #expect(working.description == "Claude Code is working: Run the test suite")
        #expect(working.help(now: start.addingTimeInterval(30)) == "Claude Code is working: Run the test suite")
        #expect(working.help(now: start.addingTimeInterval(6 * 60)) == "Claude Code is working: Run the test suite, for 6 minutes")
        #expect(working.menuDetail(now: start.addingTimeInterval(6 * 60)) == "[claude] Run the test suite · 6 min")
        #expect(working.menuDetail(now: start.addingTimeInterval(30)) == "[claude] Run the test suite")

        // Codex's tool events don't say where the session is, so its prompt does.
        monitor.receive(event("UserPromptSubmit", "b", host: .codex, in: "/git/api-login", at: 0))
        monitor.receive(event("PermissionRequest", "b", host: .codex, in: "/git/api-login", at: 10, tool: "Bash", activity: "git push"))
        let waiting = try #require(monitor.summary(forWorktree: "/git/api-login", in: list))
        #expect(waiting.description == "Codex is waiting for you to allow: git push")
        #expect(waiting.help(now: start.addingTimeInterval(130)) == "Codex is waiting for you to allow: git push, for 2 minutes")
        #expect(waiting.menuDetail(now: start.addingTimeInterval(130)) == "[codex] Approval required: git push · 2 min")

        monitor.receive(event("PreToolUse", "a", in: "/git/api", at: 20, tool: "AskUserQuestion", activity: "Asked a question"))
        let question = try #require(monitor.summary(forWorktree: "/git/api", in: list))
        #expect(question.description == "Claude Code is waiting for you: Asked a question")
        #expect(question.menuDetail(now: start.addingTimeInterval(140)) == "[claude] Asked a question · 2 min")

        // The reply's first line shows in the tooltip, never with how long,
        // and the menu keeps its short line, after the agent's icon.
        monitor.receive(event("Stop", "a", in: "/git/api", at: 30, activity: "Added the activity line to the tooltip"))
        let finished = try #require(monitor.summary(forWorktree: "/git/api", in: list))
        #expect(finished.help(now: start.addingTimeInterval(3600)) == "Claude Code finished: Added the activity line to the tooltip")
        #expect(finished.menuDetail(now: start.addingTimeInterval(3600)) == "[claude] Finished")
    }

    @Test func severalSessionsKeepTheirCount() throws {
        let monitor = monitor()
        monitor.receive(event("PreToolUse", "a", in: "/git/api", at: 0, tool: "Bash", activity: "Run the test suite"))
        monitor.receive(event("UserPromptSubmit", "b", host: .codex, in: "/git/api", at: 0))
        monitor.receive(event("PreToolUse", "b", host: .codex, in: "/git/api", at: 5, tool: "Bash", activity: "swift build"))
        let both = try #require(monitor.summary(forWorktree: "/git/api", in: list))
        #expect(both.activity == nil)
        #expect(both.description == "2 agents are working")
        #expect(both.menuDetail(now: start.addingTimeInterval(400)) == "[claude] [codex] Working · 6 min")
        // One of them waiting is the only session behind the mark, so its
        // line shows.
        monitor.receive(event("PermissionRequest", "b", host: .codex, in: "/git/api", at: 10, tool: "Bash", activity: "git push"))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.description == "Codex is waiting for you to allow: git push")
        // The row for hidden worktrees counts across them in the same way.
        monitor.receive(event("Stop", "c", in: "/git/api-login", at: 10, activity: "Done"))
        monitor.receive(event("Stop", "d", in: "/git/api/.claude/worktrees/fix", at: 10, activity: "Also done"))
        let hidden = try #require(monitor.summary(forWorktrees: ["/git/api-login", "/git/api/.claude/worktrees/fix"], in: list))
        #expect(hidden.description == "2 agents finished")
    }

    // MARK: The sidebar's second line

    @Test func theSidebarsLineIsTheAgentsOwnWords() {
        // The agent's icon starts the line, in place of its name (decision 161).
        let working = AgentSummary(state: .working, since: start, hosts: [.claude], sessions: 1, activity: "Run the test suite")
        #expect(working.rowShown(now: start.addingTimeInterval(30)) == ("[claude] Run the test suite", nil))
        #expect(working.rowShown(now: start.addingTimeInterval(6 * 60 + 5)) == ("[claude] Run the test suite", "6 min"))
        #expect(working.rowShown(now: start.addingTimeInterval(65 * 60)) == ("[claude] Run the test suite", "1 hr 5 min"))
        let allow = AgentSummary(state: .waiting(.permission), since: start, hosts: [.codex], sessions: 1, activity: "git push")
        #expect(allow.rowShown(now: start.addingTimeInterval(130)) == ("[codex] Approval required: git push", "2 min"))
        let question = AgentSummary(state: .waiting(.question), since: start, hosts: [.claude], sessions: 1, activity: "Wants a plan approved")
        #expect(question.rowShown(now: start.addingTimeInterval(130)) == ("[claude] Wants a plan approved", "2 min"))
        // A finished session's reply, never with how long.
        let finished = AgentSummary(state: .finished, since: start, hosts: [.claude], sessions: 1, activity: "Added retries to the webhook client")
        #expect(finished.rowShown(now: start.addingTimeInterval(3600)) == ("[claude] Added retries to the webhook client", nil))
    }

    @Test func theSidebarsLineSaysWhatAgentsThatHaventSaidAnythingAreDoing() {
        let working = AgentSummary(state: .working, since: start, hosts: [.claude], sessions: 1)
        #expect(working.rowShown(now: start.addingTimeInterval(120)) == ("[claude] Working", "2 min"))
        #expect(working.rowParts(now: start).words.spoken == "Claude Code is working")
        let allow = AgentSummary(state: .waiting(.permission), since: start, hosts: [.codex], sessions: 1)
        #expect(allow.rowShown(now: start) == ("[codex] Approval required", nil))
        let question = AgentSummary(state: .waiting(.question), since: start, hosts: [.codex], sessions: 1)
        #expect(question.rowShown(now: start) == ("[codex] Waiting for you", nil))
        let finished = AgentSummary(state: .finished, since: start, hosts: [.codex], sessions: 1)
        #expect(finished.rowShown(now: start.addingTimeInterval(3600)) == ("[codex] Finished", nil))
        // Several sessions can't share one line, so Claude Code and Codex
        // have both icons, and more are counted.
        let severalWorking = AgentSummary(state: .working, since: start, hosts: [.claude, .codex], sessions: 2, activity: "Ignored")
        #expect(severalWorking.rowShown(now: start.addingTimeInterval(400)) == ("[claude] [codex] Working", "6 min"))
        let severalWaiting = AgentSummary(state: .waiting(.permission), since: start, hosts: [.claude, .codex], sessions: 2)
        #expect(severalWaiting.rowShown(now: start) == ("[claude] [codex] Approval required", nil))
        let sameAgent = AgentSummary(state: .waiting(.question), since: start, hosts: [.claude], sessions: 2)
        #expect(sameAgent.rowShown(now: start) == ("2 agents are waiting for you", nil))
        let severalFinished = AgentSummary(state: .finished, since: start, hosts: [.claude], sessions: 3)
        #expect(severalFinished.rowShown(now: start) == ("3 agents finished", nil))
    }

    /// What an agent is doing is in the Agents section (decision 210), so a
    /// row in the list has a second line only for what Roga has to say.
    @Test func aRowsSecondLineSaysWhatStoppedAndACloneBeforeThat() throws {
        let rebase = try #require(UnfinishedWork(work: .rebase(branch: "refs/heads/main"), conflicts: 2))
        let cloning = CloneLine(progress: CloneProgress(step: "receiving objects", percent: 40))
        #expect(RowLine(unfinished: nil) == nil)
        #expect(RowLine(unfinished: rebase) == .unfinished(rebase))
        #expect(RowLine(unfinished: rebase, cloning: cloning) == .cloning(cloning))
    }

    @Test func stoppedWorkKeepsHowFarAlongItIsAtTheLinesEnd() throws {
        let rebase = try #require(UnfinishedWork(work: .rebase(branch: "refs/heads/release/2.3"), conflicts: 2))
        #expect(rebase.rowParts == ("Rebasing release/2.3", "2 files conflict"))
        let merge = try #require(UnfinishedWork(work: .merge, conflicts: 0))
        #expect(merge.rowParts == ("Merging", "ready to commit"))
        // A stash that popped with conflicts has nothing underway to name.
        let conflicts = try #require(UnfinishedWork(work: nil, conflicts: 1))
        #expect(conflicts.rowParts == ("1 file conflicts", nil))
    }

    @Test func aNewLineRedrawsOnlyTheRowsWithAMark() {
        nonisolated final class Changes: @unchecked Sendable { var count = 0 }
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.receive(event("PreToolUse", "a", in: "/git/api", at: 1, tool: "Read", activity: "Reading a.swift"))
        monitor.receive(event("SessionStart", "b", in: "/git/api-login", at: 1))
        let unmarked = Changes()
        withObservationTracking {
            _ = monitor.summary(forWorktree: "/git/api-login", in: list)
            _ = monitor.summary(forWorktree: "/git/api-old", in: list)
        } onChange: {
            unmarked.count += 1
        }
        let marked = Changes()
        withObservationTracking {
            _ = monitor.summary(forWorktree: "/git/api", in: list)
        } onChange: {
            marked.count += 1
        }
        monitor.receive(event("PostToolUse", "a", in: "/git/api", at: 2, tool: "Read"))
        #expect(marked.count == 0)
        monitor.receive(event("PreToolUse", "a", in: "/git/api", at: 3, tool: "Edit", activity: "Editing a.swift"))
        #expect(marked.count == 1)
        #expect(unmarked.count == 0)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.activity == "Editing a.swift")
    }

    /// The worktree on screen counts as seen at once, so its branch row would
    /// never show what an agent finished if it went by the marks.
    @Test func theBranchRowKeepsWhatFinishedAfterSomeoneLooks() {
        let monitor = monitor()
        monitor.receive(event("SessionStart", "idle", in: "/git/api", at: 0))
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 10))
        monitor.receive(event("Stop", "a", in: "/git/api", at: 20, activity: "Added the tooltip"))
        monitor.receive(event("UserPromptSubmit", "b", host: .codex, in: "/git/api-login", at: 30))
        monitor.markSeen(worktree: "/git/api")
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        let agents = monitor.worktreeAgents("/git/api", in: list)
        #expect(agents == [WorktreeAgent(
            id: SessionKey(host: .claude, id: "a"), host: .claude, phase: .finished(failed: false),
            since: start.addingTimeInterval(20), activity: "Added the tooltip"
        )])
        #expect(monitor.worktreeAgents("/git/api-login", in: list).map(\.host) == [.codex])
        // Its next turn takes the reply away.
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 40))
        #expect(monitor.worktreeAgents("/git/api", in: list).first?.phase == .working)
        #expect(monitor.worktreeAgents("/git/api", in: list).first?.activity == nil)
        monitor.receive(event("SessionEnd", "a", in: "/git/api", at: 50))
        #expect(monitor.worktreeAgents("/git/api", in: list).isEmpty)
    }

    /// For the worktree on screen, the first look is when the agent finishes.
    @Test func theBranchRowLetsGoOfWhatFinishedTwoMinutesAfterALook() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 540))
        monitor.receive(event("Stop", "a", in: "/git/api", at: 600, activity: "Added the tooltip"))
        monitor.showing(worktree: "/git/api", appearsActive: true, in: list)
        monitor.now = { [start] in start.addingTimeInterval(600 + 119) }
        #expect(monitor.worktreeAgents("/git/api", in: list).map(\.phase) == [.finished(failed: false)])
        monitor.now = { [start] in start.addingTimeInterval(600 + 120) }
        #expect(monitor.worktreeAgents("/git/api", in: list).isEmpty)
        // Its next turn shows again.
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 800))
        #expect(monitor.worktreeAgents("/git/api", in: list).map(\.phase) == [.working])
    }

    @Test func whatFinishedBehindStaysTwoMinutesFromTheLook() {
        let monitor = monitor()
        monitor.receive(event("Stop", "a", in: "/git/api", at: 60))
        monitor.showing(worktree: "/git/api", appearsActive: false, in: list)
        // Nobody has looked, so it stays however long ago it finished.
        monitor.now = { [start] in start.addingTimeInterval(3600) }
        #expect(monitor.worktreeAgents("/git/api", in: list).count == 1)
        // The window comes to the front.
        monitor.showing(worktree: "/git/api", appearsActive: true, in: list)
        monitor.now = { [start] in start.addingTimeInterval(3600 + 119) }
        #expect(monitor.worktreeAgents("/git/api", in: list).count == 1)
        monitor.now = { [start] in start.addingTimeInterval(3600 + 120) }
        #expect(monitor.worktreeAgents("/git/api", in: list).isEmpty)
    }

    /// Each look that sees another session finish is later than the last, and
    /// a session that went already doesn't come back for it, even once the
    /// looks that saw it have been let go of.
    @Test func whatWentFromTheBranchRowStaysGone() {
        let monitor = monitor()
        let ids = { Set(monitor.worktreeAgents("/git/api", in: list).map(\.id.id)) }
        monitor.now = { [start] in start.addingTimeInterval(10) }
        monitor.receive(event("Stop", "a", in: "/git/api", at: 10))
        monitor.showing(worktree: "/git/api", appearsActive: true, in: list)

        monitor.now = { [start] in start.addingTimeInterval(300) }
        #expect(ids().isEmpty)
        monitor.receive(event("Stop", "b", host: .codex, in: "/git/api", at: 300))
        monitor.showing(worktree: "/git/api", appearsActive: true, in: list)
        #expect(ids() == ["b"])

        monitor.now = { [start] in start.addingTimeInterval(600) }
        monitor.receive(event("Stop", "c", in: "/git/api", at: 600))
        monitor.showing(worktree: "/git/api", appearsActive: true, in: list)
        #expect(ids() == ["c"])
        monitor.now = { [start] in start.addingTimeInterval(720) }
        #expect(ids().isEmpty)
    }

    /// Nothing else changes when the two minutes run out, so the monitor
    /// says so itself.
    @Test func theBranchRowRedrawsWhenTheTwoMinutesRunOut() async {
        let monitor = monitor()
        monitor.lingerWake = .milliseconds(50)
        monitor.receive(event("Stop", "a", in: "/git/api", at: 600))
        monitor.showing(worktree: "/git/api", appearsActive: true, in: list)
        let changes = Mutex(0)
        withObservationTracking {
            _ = monitor.worktreeAgents("/git/api", in: list)
        } onChange: {
            changes.withLock { $0 += 1 }
        }
        #expect(await AgentTestSupport.eventually { changes.withLock { $0 } == 1 })
    }

    @Test func thePopoverCountsASessionsSubagents() {
        let monitor = monitor()
        let key = SessionKey(host: .claude, id: "a")
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        #expect(monitor.subagents(of: key) == 0)
        monitor.receive(event("SubagentStart", "a", in: "/git/api", at: 1))
        monitor.receive(event("SubagentStart", "a", in: "/git/api", at: 2))
        #expect(monitor.subagents(of: key) == 2)
        monitor.receive(event("SubagentStop", "a", in: "/git/api", at: 3))
        #expect(monitor.subagents(of: key) == 1)
    }

    @Test func aLineSpeaksOnlyForOneSession() {
        #expect(AgentSummary(state: .working, since: start, hosts: [.claude], sessions: 2, activity: "Run the tests").activity == nil)
        let summary = AgentSummary([
            (host: .claude, phase: .working, since: start, activity: "Run the tests"),
            (host: .codex, phase: .finished(failed: false), since: start, activity: "Done"),
        ])
        #expect(summary?.activity == "Run the tests")
        let none = AgentSummary([(host: .codex, phase: .working, since: start, activity: nil)])
        #expect(none?.description == "Codex is working")
        #expect(none?.menuDetail(now: start) == "[codex] Working")
    }

    /// Next to Roga's own lines in the worktree menu, such as "Rebasing main",
    /// a bare "git push" could read as something Roga is doing, so the
    /// agent's icon comes first.
    @Test func theWorktreeMenuShowsTheAgentsIcon() {
        func line(_ state: AgentSummary.State, _ hosts: [AgentHost], _ activity: String? = nil, sessions: Int = 1, minutes: Double) -> String {
            AgentSummary(state: state, since: start, hosts: hosts, sessions: sessions, activity: activity)
                .menuDetail(now: start.addingTimeInterval(minutes * 60 + 5))
        }
        #expect(line(.working, [.claude], "Run the test suite", minutes: 6) == "[claude] Run the test suite · 6 min")
        #expect(line(.waiting(.permission), [.codex], "git push", minutes: 2) == "[codex] Approval required: git push · 2 min")
        #expect(line(.waiting(.question), [.claude], "Wants a plan approved", minutes: 2) == "[claude] Wants a plan approved · 2 min")
        #expect(line(.working, [.claude], minutes: 6) == "[claude] Working · 6 min")
        #expect(line(.waiting(.permission), [.codex], minutes: 2) == "[codex] Approval required · 2 min")
        #expect(line(.waiting(.question), [.codex], minutes: 2) == "[codex] Waiting for you · 2 min")
        #expect(line(.finished, [.claude], "Added the line to the menu", minutes: 60) == "[claude] Finished")
        #expect(line(.finished, [.codex], minutes: 60) == "[codex] Finished")
        // Claude Code and Codex together have both icons, and other
        // sessions keep their count, since one icon can't speak for all of
        // them.
        #expect(line(.working, [.claude, .codex], sessions: 2, minutes: 6) == "[claude] [codex] Working · 6 min")
        #expect(line(.waiting(.permission), [.claude], sessions: 2, minutes: 2) == "2 agents waiting for you · 2 min")
        #expect(line(.finished, [.claude, .codex], sessions: 3, minutes: 60) == "3 agents finished")
    }

    // MARK: Processes

    @Test func aSessionEndsWhenItsProcessExits() async throws {
        let folder = try AgentTestSupport.folder()
        let pidFile = folder + "/pid"
        let programs = Programs(searchPath: "/usr/bin:/bin")
        // The child lives until the test stops it, rather than for a set time,
        // so a busy machine can't end it before the test has read its start.
        let child = Task {
            try await programs.run(ProgramCommand("/bin/sh", ["-c", "echo $$ > '\(pidFile)'; exec /bin/sleep 60"]))
        }
        #expect(await AgentTestSupport.eventually { FileManager.default.contents(atPath: pidFile).map { !$0.isEmpty } ?? false })
        let text = try String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = try #require(Int32(text))
        let processStart = try #require(AgentProcess.startTime(of: pid))

        let monitor = monitor()
        defer { monitor.stop() }
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0, pid: pid, processStart: processStart))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
        #expect(kill(pid, SIGTERM) == 0)
        _ = await child.result
        #expect(await AgentTestSupport.eventually { monitor.sessions.isEmpty })
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)

        // A session whose process is already gone when Roga hears of it ends
        // at once.
        monitor.receive(event("UserPromptSubmit", "b", in: "/git/api", at: 5, pid: pid, processStart: processStart))
        #expect(monitor.sessions.isEmpty)
    }

    @Test func aProcessIDThatNowBelongsToAnotherProcessEndsTheSession() throws {
        let monitor = monitor()
        defer { monitor.stop() }
        let me = ProcessInfo.processInfo.processIdentifier
        let myStart = try #require(AgentProcess.startTime(of: me))
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0, pid: me, processStart: myStart - 1000))
        #expect(monitor.sessions.isEmpty)
        // The test's own process is alive, so its session stays.
        monitor.receive(event("UserPromptSubmit", "b", in: "/git/api", at: 0, pid: me, processStart: myStart))
        #expect(monitor.sessions.count == 1)
    }

    // MARK: Last heard

    @Test func lastHeardNamesTheSessionsFolderRatherThanACommands() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", host: .codex, in: "/git/api", at: 0))
        // Since Codex 0.166, its tool events name the folder the command runs
        // in, which isn't where the session is.
        // The events are further apart than `heardRefreshInterval`, so that
        // each one moves it.
        monitor.receive(event("PreToolUse", "a", host: .codex, in: "/private/tmp/build", at: 40))
        #expect(monitor.lastHeard[.codex] == AgentProvider.Heard(date: start.addingTimeInterval(40), cwd: "/git/api"))
        // An event that arrives late doesn't move it back.
        monitor.receive(event("PostToolUse", "a", host: .codex, in: "/private/tmp/build", at: 3))
        #expect(monitor.lastHeard[.codex] == AgentProvider.Heard(date: start.addingTimeInterval(40), cwd: "/git/api"))
        // A session's end still says where it was.
        monitor.receive(event("SessionEnd", "a", host: .codex, at: 80))
        #expect(monitor.lastHeard[.codex] == AgentProvider.Heard(date: start.addingTimeInterval(80), cwd: "/git/api"))
        // Nor does a session Roga hasn't heard where it is, which isn't
        // where the last one was.
        monitor.receive(event("PreToolUse", "b", host: .codex, in: "/private/tmp/build", at: 85))
        #expect(monitor.lastHeard[.codex] == AgentProvider.Heard(date: start.addingTimeInterval(85), cwd: nil))
        #expect(monitor.lastHeard[.claude] == nil)
    }

    @Test func lastHeardChangesWithTheFolderOrOnceItsHalfAMinuteOld() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        // Each tool the agent runs in the same folder within half a minute
        // leaves it alone, so Settings doesn't redraw for each one.
        let changes = Mutex(0)
        func watch() {
            withObservationTracking { _ = monitor.lastHeard } onChange: { changes.withLock { $0 += 1 } }
        }
        watch()
        for second in stride(from: 1.0, to: 29.0, by: 0.5) {
            monitor.receive(event(second.truncatingRemainder(dividingBy: 1) == 0 ? "PreToolUse" : "PostToolUse", "a", in: "/git/api", at: second, tool: "Bash"))
        }
        #expect(changes.withLock { $0 } == 0)
        #expect(monitor.lastHeard[.claude] == AgentProvider.Heard(date: start, cwd: "/git/api"))
        // What it shows is behind, but a late event is still told apart from
        // the latest one: this one from another folder, sent before the last
        // tool, doesn't move it there.
        monitor.receive(event("UserPromptSubmit", "late", in: "/git/api-login", at: 15))
        #expect(changes.withLock { $0 } == 0)
        #expect(monitor.lastHeard[.claude] == AgentProvider.Heard(date: start, cwd: "/git/api"))
        // Half a minute after what it shows, the next event moves it.
        monitor.receive(event("PreToolUse", "a", in: "/git/api", at: 30, tool: "Bash"))
        #expect(changes.withLock { $0 } == 1)
        #expect(monitor.lastHeard[.claude] == AgentProvider.Heard(date: start.addingTimeInterval(30), cwd: "/git/api"))
        // Another folder moves it at once.
        watch()
        monitor.receive(event("UserPromptSubmit", "b", in: "/git/api-login", at: 31))
        #expect(changes.withLock { $0 } == 2)
        #expect(monitor.lastHeard[.claude] == AgentProvider.Heard(date: start.addingTimeInterval(31), cwd: "/git/api-login"))
    }

    // MARK: Asking Claude Code

    /// A provider that has found a fake Claude Code, which lists the sessions
    /// in `sessions` and records every run in `log`, with its hooks in the
    /// state `hooks`. `body` runs before the fake answers, as in
    /// `AgentTestSupport.claude`. The folder holds Roga's support folder,
    /// `support`.
    private func provider(listing sessions: String, delay: Double = 0, hooks: HookStatus? = .installed, body: String = "") throws -> (AgentProvider, log: String, folder: String) {
        let folder = try AgentTestSupport.folder()
        let log = folder + "/runs.log"
        let listing = folder + "/sessions.json"
        try sessions.write(toFile: listing, atomically: true, encoding: .utf8)
        let claude = try AgentTestSupport.claude(in: folder, log: log, sessions: listing, delay: delay, body: body)
        let (defaults, _) = AgentTestSupport.defaults()
        let provider = AgentTestSupport.provider(support: folder + "/support", defaults: defaults, codexHome: folder + "/codex")
        let installation = AgentInstallation(kind: .claude, executable: claude, version: AgentVersion(major: 2, minor: 1, patch: 290))
        provider.setStateForTests(
            lookups: [.claude: .found(installation), .codex: .notFound],
            hookStatus: hooks.map { [.claude: $0] } ?? [:],
            // Its own folder for Claude Code's files, rather than the real one.
            programs: Programs(searchPath: folder, environment: ["CLAUDE_CONFIG_DIR": folder + "/claude-config"])
        )
        return (provider, log, folder)
    }

    /// A monitor that listens in the support folder inside `folder`, since
    /// it asks Claude Code nothing while it can't hear the hooks.
    private func listeningMonitor(in folder: String, checkInterval: Duration? = nil) -> AgentMonitor {
        let monitor = AgentMonitor(supportFolder: URL(filePath: folder + "/support", directoryHint: .isDirectory), checkInterval: checkInterval)
        monitor.now = { [start] in start.addingTimeInterval(600) }
        return monitor
    }

    private func askedForSessions(_ log: String) -> Int {
        AgentTestSupport.runs(in: log).filter { $0 == ["agents", "--json"] }.count
    }

    @Test func aQuietWorkingSessionAsksClaudeCode() async throws {
        let (provider, log, folder) = try provider(listing: #"[{"sessionId":"a","status":"idle","cwd":"/git/api","kind":"interactive"}]"#)
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        // Pressing Esc sends nothing, so the session goes on showing working.
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.now = { [start] in start.addingTimeInterval(60) }
        await monitor.askClaude()
        #expect(askedForSessions(log) == 0)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)

        monitor.now = { [start] in start.addingTimeInterval(91) }
        await monitor.askClaude()
        #expect(askedForSessions(log) == 1)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        #expect(monitor.sessions[SessionKey(host: .claude, id: "a")]?.phase == .idle)
    }

    @Test func aQuietCodexSessionDoesntAskClaudeCode() async throws {
        let (provider, log, folder) = try provider(listing: "[]")
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        monitor.receive(event("UserPromptSubmit", "a", host: .codex, in: "/git/api", at: 0))
        monitor.now = { [start] in start.addingTimeInterval(91) }
        await monitor.askClaude()
        #expect(askedForSessions(log) == 0)
    }

    @Test func aQuietSessionClaudeCodeDoesntListIsAskedAboutOnce() async throws {
        // Such as a claude -p that another tool runs: it's working, and its
        // process exiting ends it.
        let (provider, log, folder) = try provider(listing: "[]")
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        let me = ProcessInfo.processInfo.processIdentifier
        let myStart = try #require(AgentProcess.startTime(of: me))
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0, pid: me, processStart: myStart))
        for seconds in [91.0, 121, 151, 181] {
            monitor.now = { [start] in start.addingTimeInterval(seconds) }
            await monitor.askClaude()
        }
        #expect(askedForSessions(log) == 1)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)

        // Its next event starts another quiet stretch, which Roga asks about.
        monitor.receive(event("PostToolUse", "a", in: "/git/api", at: 200, pid: me, processStart: myStart))
        monitor.now = { [start] in start.addingTimeInterval(291) }
        await monitor.askClaude()
        #expect(askedForSessions(log) == 2)
    }

    @Test func aQuietSessionWithNoProcessThatClaudeCodeDoesntListGoesIdle() async throws {
        let (provider, log, folder) = try provider(listing: "[]")
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.now = { [start] in start.addingTimeInterval(91) }
        await monitor.askClaude()
        #expect(askedForSessions(log) == 1)
        #expect(monitor.sessions[SessionKey(host: .claude, id: "a")]?.phase == .idle)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)

        // When it was working after all, its next event says so.
        monitor.receive(event("PreToolUse", "a", in: "/git/api", at: 100))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
    }

    @Test func aStatusRogaDoesntKnowIsAskedAboutOnce() async throws {
        let (provider, log, folder) = try provider(listing: #"[{"sessionId":"a","status":"compacting","cwd":"/git/api"}]"#)
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        for seconds in [91.0, 121, 151] {
            monitor.now = { [start] in start.addingTimeInterval(seconds) }
            await monitor.askClaude()
        }
        #expect(askedForSessions(log) == 1)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
    }

    @Test func askingAtLaunchFindsSessionsRogaMissed() async throws {
        let (provider, log, folder) = try provider(listing: """
            [{"sessionId":"a","status":"busy","cwd":"/git/api-login","kind":"interactive"},
             {"sessionId":"b","status":"waiting","waitingFor":"permission","cwd":"/git/api"},
             {"sessionId":"c","status":"idle","cwd":"/git/api-old"},
             {"status":"busy","cwd":"/git/api-old"}]
            """)
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        await monitor.askClaude(always: true)
        #expect(askedForSessions(log) == 1)
        #expect(monitor.summary(forWorktree: "/git/api-login", in: list)?.state == .working)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .waiting(.permission))
        #expect(monitor.summary(forWorktree: "/git/api-old", in: list) == nil)
        #expect(monitor.sessions.count == 3)
    }

    @Test func askingAtLaunchWaitsForClaudeCodesHooks() async throws {
        // Without them, nothing would end a wait that the answer showed.
        let waiting = #"[{"sessionId":"b","status":"waiting","waitingFor":"permission","cwd":"/git/api"}]"#
        let (provider, log, folder) = try provider(listing: waiting, hooks: .notInstalled)
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        await monitor.askClaude(always: true)
        provider.setStateForTests(hookStatus: [.claude: .disabled])
        await monitor.askClaude(always: true)
        #expect(askedForSessions(log) == 0)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)

        provider.setStateForTests(hookStatus: [.claude: .installed])
        await monitor.askClaude(always: true)
        #expect(askedForSessions(log) == 1)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .waiting(.permission))
    }

    /// What `claude agents --json` says about one session, "old", in
    /// /git/api, whose process is the tests' own, so that it stays alive.
    private func listing(_ status: String) -> String {
        let me = ProcessInfo.processInfo.processIdentifier
        return #"[{"pid":\#(me),"sessionId":"old","status":"\#(status)","cwd":"/git/api","kind":"interactive"}]"#
    }

    @Test func aWaitThatOnlyClaudeCodeShowedEndsWhenItSaysSo() async throws {
        // The session was running before the hooks were installed, so it
        // never loads them, and no hook event will end its wait.
        let (provider, log, folder) = try provider(listing: listing("waiting"), hooks: .notInstalled)
        let sessions = folder + "/sessions.json"
        let monitor = listeningMonitor(in: folder, checkInterval: .milliseconds(50))
        monitor.start(agents: provider)
        defer { monitor.stop() }
        // Install… in Settings: the hooks read installed, and Roga asks
        // what's running.
        provider.setStateForTests(hookStatus: [.claude: .installed])
        #expect(await AgentTestSupport.eventually { monitor.summary(forWorktree: "/git/api", in: list)?.state == .waiting(.permission) })
        // The person allows the tool, and the turn ends.
        try listing("idle").write(toFile: sessions, atomically: true, encoding: .utf8)
        #expect(await AgentTestSupport.eventually { monitor.summary(forWorktree: "/git/api", in: list) == nil })

        // Busy when asked, and waiting once it has been quiet a while: the
        // wait that the quiet check shows ends when Claude Code says busy.
        try listing("busy").write(toFile: sessions, atomically: true, encoding: .utf8)
        await monitor.askClaude(always: true)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
        try listing("waiting").write(toFile: sessions, atomically: true, encoding: .utf8)
        monitor.now = { [start] in start.addingTimeInterval(600 + 91) }
        #expect(await AgentTestSupport.eventually { monitor.summary(forWorktree: "/git/api", in: list)?.state == .waiting(.permission) })
        try listing("busy").write(toFile: sessions, atomically: true, encoding: .utf8)
        #expect(await AgentTestSupport.eventually { monitor.summary(forWorktree: "/git/api", in: list)?.state == .working })

        // Once Claude Code no longer lists it, nothing can keep it current.
        try "[]".write(toFile: sessions, atomically: true, encoding: .utf8)
        monitor.now = { [start] in start.addingTimeInterval(600 + 91 + 91) }
        #expect(await AgentTestSupport.eventually { monitor.summary(forWorktree: "/git/api", in: list) == nil })
        #expect(askedForSessions(log) > 4)
    }

    /// Where Claude Code writes the status of the session in `listing`.
    private func statusFile(in folder: String) throws -> String {
        let sessions = folder + "/claude-config/sessions"
        try FileManager.default.createDirectory(atPath: sessions, withIntermediateDirectories: true)
        return sessions + "/\(ProcessInfo.processInfo.processIdentifier).json"
    }

    /// A session from before the hooks were installed says nothing as its next
    /// turn starts or ends, with or without changes in the worktree. Claude
    /// Code writes its status down, and Roga asks then, and not in between.
    @Test func aSessionWithoutHooksShowsItsNextTurn() async throws {
        let (provider, log, folder) = try provider(listing: listing("idle"))
        let sessions = folder + "/sessions.json"
        let status = try statusFile(in: folder)
        try "{}".write(toFile: status, atomically: false, encoding: .utf8)
        // It never checks by itself, so only the file can make it ask.
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        await monitor.askClaude(always: true)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        #expect(askedForSessions(log) == 1)

        // Another session's file, or one that isn't a session's, says nothing
        // about it.
        try "{}".write(toFile: folder + "/claude-config/sessions/1.json", atomically: false, encoding: .utf8)
        try "{}".write(toFile: folder + "/claude-config/sessions/notes.txt", atomically: false, encoding: .utf8)
        try await Task.sleep(for: .milliseconds(500))
        #expect(askedForSessions(log) == 1)

        for (next, state) in [("busy", AgentSummary.State.working), ("waiting", .waiting(.permission)), ("busy", .working), ("idle", nil)] {
            try listing(next).write(toFile: sessions, atomically: true, encoding: .utf8)
            try next.write(toFile: status, atomically: false, encoding: .utf8)
            #expect(await AgentTestSupport.eventually { monitor.summary(forWorktree: "/git/api", in: list)?.state == state })
        }

        // Once a hook speaks for it, its file doesn't matter.
        monitor.receive(event("UserPromptSubmit", "old", in: "/git/api", at: 700, pid: ProcessInfo.processInfo.processIdentifier))
        let asked = askedForSessions(log)
        try "idle".write(toFile: status, atomically: false, encoding: .utf8)
        try await Task.sleep(for: .milliseconds(500))
        #expect(askedForSessions(log) == asked)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
    }

    /// Asking about one session leaves the ones their hooks speak for alone.
    @Test func anAnswerAboutOneSessionLeavesTheOthersToTheirHooks() async throws {
        let both = #"[{"sessionId":"quiet","status":"idle","cwd":"/git/api"},{"sessionId":"done","status":"busy","cwd":"/git/api-login"}]"#
        let (provider, _, folder) = try provider(listing: both)
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        monitor.receive(event("UserPromptSubmit", "quiet", in: "/git/api", at: 0))
        monitor.receive(event("UserPromptSubmit", "done", in: "/git/api-login", at: 0))
        monitor.receive(event("Stop", "done", in: "/git/api-login", at: 90))
        monitor.now = { [start] in start.addingTimeInterval(91) }
        await monitor.askClaude()
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        #expect(monitor.summary(forWorktree: "/git/api-login", in: list)?.state == .finished)
    }

    @Test func aWaitAHookShowedIsLeftToTheHooks() async throws {
        let (provider, log, folder) = try provider(listing: listing("idle"))
        let monitor = listeningMonitor(in: folder, checkInterval: .milliseconds(50))
        monitor.start(agents: provider)
        defer { monitor.stop() }
        #expect(await AgentTestSupport.eventually { monitor.sessions[SessionKey(host: .claude, id: "old")] != nil })
        // Its hooks speak for it, so they'll say when the wait is over.
        monitor.receive(event("PermissionRequest", "old", in: "/git/api", at: 601))
        try await Task.sleep(for: .milliseconds(300))
        #expect(askedForSessions(log) == 1)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .waiting(.permission))
    }

    @Test func nothingIsAskedWhileRogaCantHearTheHooks() async throws {
        let waiting = #"[{"sessionId":"b","status":"waiting","waitingFor":"permission","cwd":"/git/api"}]"#
        let (provider, log, folder) = try provider(listing: waiting)
        // Another copy of Roga with the same bundle ID has the socket.
        let other = try HookListener(supportFolder: URL(filePath: folder + "/support", directoryHint: .isDirectory))
        defer { other.stop() }
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        #expect(monitor.listening == .anotherCopy)
        await monitor.askClaude(always: true)
        #expect(askedForSessions(log) == 0)
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)

        // Nor when the socket couldn't be opened at all.
        let failed = AgentMonitor(supportFolder: URL(filePath: "/nonexistent"), checkInterval: nil)
        failed.start(agents: provider)
        defer { failed.stop() }
        #expect(failed.listening != .listening && failed.listening != .anotherCopy)
        await failed.askClaude(always: true)
        #expect(askedForSessions(log) == 0)
    }

    @Test func theFirstQuestionWaitsUntilClaudeCodeIsFound() async throws {
        let (provider, log, folder) = try provider(listing: #"[{"sessionId":"a","status":"busy","cwd":"/git/api"}]"#)
        let found = provider.lookups
        provider.setStateForTests(lookups: [:])
        let monitor = listeningMonitor(in: folder, checkInterval: .milliseconds(50))
        monitor.start(agents: provider)
        defer { monitor.stop() }
        try await Task.sleep(for: .milliseconds(200))
        #expect(askedForSessions(log) == 0)

        provider.setStateForTests(lookups: found)
        #expect(await AgentTestSupport.eventually { askedForSessions(log) == 1 })
        #expect(await AgentTestSupport.eventually { monitor.summary(forWorktree: "/git/api", in: list)?.state == .working })
        // After that, it asks only about quiet sessions.
        try await Task.sleep(for: .milliseconds(300))
        #expect(askedForSessions(log) == 1)
    }

    @Test func aFirstQuestionThatFailsWaitsUntilClaudeCodeIsFoundAgain() async throws {
        let (provider, log, folder) = try provider(listing: "[]", body: #"if [ "$1" = "agents" ]; then exit 1; fi"#)
        let monitor = listeningMonitor(in: folder, checkInterval: .milliseconds(50))
        monitor.start(agents: provider)
        defer { monitor.stop() }
        #expect(await AgentTestSupport.eventually { askedForSessions(log) == 1 })
        try await Task.sleep(for: .milliseconds(300))
        #expect(askedForSessions(log) == 1)

        // Look Again, which looks for Claude Code and checks its hooks again,
        // asks once more, once the monitor has seen Claude Code go.
        let found = provider.lookups
        provider.setStateForTests(lookups: [:], hookStatus: [:])
        #expect(await AgentTestSupport.eventually { !monitor.couldSeed })
        provider.setStateForTests(lookups: found, hookStatus: [.claude: .installed])
        #expect(await AgentTestSupport.eventually { askedForSessions(log) == 2 })
        try await Task.sleep(for: .milliseconds(300))
        #expect(askedForSessions(log) == 2)
    }

    @Test func onlyOneQuestionAtATime() async throws {
        let (provider, log, folder) = try provider(listing: "[]", delay: 0.3)
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        async let first: Void = monitor.askClaude(always: true)
        async let second: Void = monitor.askClaude(always: true)
        _ = await (first, second)
        #expect(askedForSessions(log) == 1)
    }

    @Test func withoutClaudeCodeThereIsNoOneToAsk() async throws {
        let (defaults, _) = AgentTestSupport.defaults()
        let folder = try AgentTestSupport.folder()
        let provider = AgentTestSupport.provider(support: folder + "/support", defaults: defaults, codexHome: folder)
        provider.setStateForTests(lookups: [.claude: .notFound, .codex: .notFound], programs: Programs(searchPath: folder))
        let monitor = listeningMonitor(in: folder)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        #expect(monitor.listening == .listening)
        monitor.receive(event("UserPromptSubmit", "a", in: "/git/api", at: 0))
        monitor.now = { [start] in start.addingTimeInterval(91) }
        await monitor.askClaude(always: true)
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
    }

    // MARK: Listening

    @Test func hearsEventsOnItsSocket() async throws {
        let folder = try AgentTestSupport.folder()
        let (defaults, _) = AgentTestSupport.defaults()
        let provider = AgentTestSupport.provider(support: folder, defaults: defaults, codexHome: folder)
        let monitor = AgentMonitor(supportFolder: URL(filePath: folder, directoryHint: .isDirectory), checkInterval: nil)
        monitor.start(agents: provider)
        defer { monitor.stop() }
        #expect(monitor.listening == .listening)

        let sent = event("UserPromptSubmit", "a", in: "/git/api", at: 0)
        let socket = HookSocket.path(supportFolder: URL(filePath: folder, directoryHint: .isDirectory))
        #expect(HookHelper.send(sent, toSocketAt: socket))
        #expect(await AgentTestSupport.eventually { monitor.sessions.count == 1 })
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)

        // A second copy of Roga with the same bundle ID can't listen too.
        let other = AgentMonitor(supportFolder: URL(filePath: folder, directoryHint: .isDirectory), checkInterval: nil)
        other.start(agents: provider)
        #expect(other.listening == .anotherCopy)
        other.stop()
    }

    @Test func aStoppedMonitorLetsGoAndCanStartAgain() async throws {
        let folder = try AgentTestSupport.folder()
        let (defaults, _) = AgentTestSupport.defaults()
        let provider = AgentTestSupport.provider(support: folder, defaults: defaults, codexHome: folder)
        let support = URL(filePath: folder, directoryHint: .isDirectory)
        let monitor = AgentMonitor(supportFolder: support, checkInterval: .seconds(600))
        monitor.start(agents: provider)
        #expect(monitor.listening == .listening)
        #expect(monitor.isWatchingForTermination)

        monitor.stop()
        #expect(monitor.listening == .starting)
        #expect(!monitor.isWatchingForTermination)
        // Its socket is free for another copy of Roga. A process that other
        // tests start can hold the lock's file for a moment as it starts, so
        // each start tries again until it listens, as Try Again does.
        let other = AgentMonitor(supportFolder: support, checkInterval: nil)
        #expect(await AgentTestSupport.eventually {
            other.start(agents: provider)
            return other.listening == .listening
        })
        other.stop()

        defer { monitor.stop() }
        #expect(await AgentTestSupport.eventually {
            monitor.start(agents: provider)
            return monitor.listening == .listening
        })
        #expect(monitor.isWatchingForTermination)
        let socket = HookSocket.path(supportFolder: support)
        #expect(HookHelper.send(event("UserPromptSubmit", "a", in: "/git/api", at: 0), toSocketAt: socket))
        #expect(await AgentTestSupport.eventually { monitor.sessions.count == 1 })
    }

    @Test func aMonitorThatNobodyHoldsGoesAwayBetweenChecks() async throws {
        // Claude Code is found with its hooks, so the monitor asks what's
        // running as it starts, and then waits to check quiet sessions.
        let (provider, log, folder) = try provider(listing: "[]")
        var monitor: AgentMonitor? = listeningMonitor(in: folder, checkInterval: .seconds(600))
        monitor?.start(agents: provider)
        weak var gone = monitor
        #expect(await AgentTestSupport.eventually { askedForSessions(log) == 1 })
        monitor = nil
        #expect(await AgentTestSupport.eventually { gone == nil })

        // It let go of its socket, so another monitor can listen there. The
        // weak reference reads nil a moment before the monitor's deinit has
        // run on the main actor, and a process that other tests start holds
        // the lock's file for a moment as it starts, so the next monitor
        // tries again, as Try Again in Settings does.
        let next = listeningMonitor(in: folder)
        defer { next.stop() }
        #expect(await AgentTestSupport.eventually {
            next.start(agents: provider)
            return next.listening == .listening
        })
    }

    // MARK: OpenCode

    private func running(_ sessions: [OpenCodeReader.Running.Session], waiting: Set<String> = [], at seconds: Double) -> OpenCodeReader.Update {
        .running(OpenCodeReader.Running(asked: start.addingTimeInterval(seconds), sessions: sessions, waiting: waiting, pid: nil))
    }

    @Test func openCodesEventsMarkItsSessionsAsHooksDo() {
        let monitor = monitor()
        monitor.apply(.connection(.reading))
        #expect(monitor.openCode == .reading)
        monitor.apply(.events([
            event("SessionStart", "ses_a", host: .opencode, in: "/git/api", at: 0),
            event("UserPromptSubmit", "ses_a", host: .opencode, in: "/git/api", at: 10),
        ]))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.description == "OpenCode is working")
        monitor.apply(.events([event("Stop", "ses_a", host: .opencode, in: "/git/api", at: 20)]))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .finished)
        #expect(monitor.lastHeard[.opencode]?.cwd == "/git/api")
    }

    @Test func whatOpenCodesServerRunsShowsTheSessionsRogaMissed() {
        let monitor = monitor()
        monitor.apply(running([
            .init(id: "ses_a", folder: "/git/api", parent: nil),
            .init(id: "ses_b", folder: "/git/api-login", parent: nil),
            // A subagent's request is its parent's to answer.
            .init(id: "ses_c", folder: "/git/api-login", parent: "ses_b"),
        ], waiting: ["ses_c"], at: 5))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .working)
        #expect(monitor.summary(forWorktree: "/git/api-login", in: list)?.state == .waiting(.permission))
        // The subagent has no session of its own.
        #expect(monitor.sessions.count == 2)
    }

    @Test func aSessionOpenCodesServerNoLongerRunsFinishedWhileRogaCouldntHear() {
        let monitor = monitor()
        monitor.receive(event("UserPromptSubmit", "ses_a", host: .opencode, in: "/git/api", at: 0))
        monitor.receive(event("UserPromptSubmit", "claude", in: "/git/api-login", at: 0))
        monitor.apply(running([], at: 30))
        #expect(monitor.summary(forWorktree: "/git/api", in: list) == nil)
        // Claude Code's sessions are none of its business.
        #expect(monitor.summary(forWorktree: "/git/api-login", in: list)?.state == .working)
    }

    @Test func aLaterEventKnowsBetterThanWhatTheServerSaid() {
        let monitor = monitor()
        monitor.receive(event("Stop", "ses_a", host: .opencode, in: "/git/api", at: 20))
        monitor.apply(running([.init(id: "ses_a", folder: "/git/api", parent: nil)], at: 10))
        #expect(monitor.summary(forWorktree: "/git/api", in: list)?.state == .finished)
    }

    @Test func openCodesEventsAreReadOnlyOnceOpenCodeIsFound() {
        let monitor = monitor()
        #expect(monitor.openCode == nil)
        monitor.stop()
        #expect(monitor.openCode == nil)
    }
}

/// Reading `opencode api GET /api/event`, a line at a time.
@Suite
struct OpenCodeReaderTests {
    @Test func theServerRunsWhileItsStatusIsAnAddress() {
        #expect(OpenCodeReader.isRunning(statusOutput: "http://127.0.0.1:49374\n"))
        #expect(!OpenCodeReader.isRunning(statusOutput: "stopped\n"))
        #expect(!OpenCodeReader.isRunning(statusOutput: ""))
    }

    @Test func linesComeWholeHoweverTheBytesArrive() {
        var lines = LineSplitter(limit: 100)
        #expect(lines.lines(in: Array("data: {\"a\"".utf8)).isEmpty)
        #expect(lines.lines(in: Array(":1}\r\n\n: heartbeat\n".utf8)) == [#"data: {"a":1}"#, "", ": heartbeat"])
        #expect(lines.lines(in: Array("da".utf8)).isEmpty)
        #expect(lines.lines(in: Array("ta: x\n".utf8)) == ["data: x"])
    }

    @Test func aLineTooLongIsPassedOverWhole() {
        var lines = LineSplitter(limit: 10)
        #expect(lines.lines(in: Array("data: 0123456789".utf8)).isEmpty)
        #expect(lines.lines(in: Array("abcdef\nnext\n".utf8)) == ["next"])
        #expect(lines.lines(in: Array("short\n".utf8)) == ["short"])
    }

    /// `opencode api` fails when the server it reads from stops, which is
    /// OpenCode being closed rather than something going wrong.
    @Test func aStreamThatFailsAsTheServerStopsSaysItStopped() async throws {
        let folder = try AgentTestSupport.folder()
        let opencode = try AgentTestSupport.script("""
            if [ "$1" = "service" ]; then
                if [ -f '\(folder)/stopped' ]; then echo stopped; else echo http://127.0.0.1:1; fi
                exit 0
            fi
            if [ "$3" = "/api/event" ]; then
                echo 'data: {"id":"evt_0","type":"server.connected","data":{}}'
                echo
                /usr/bin/touch '\(folder)/stopped'
                exit 1
            fi
            echo '{"data":{}}'
            """, named: "opencode", in: folder)
        let reading = Task {
            var connections: [OpenCodeReader.Connection] = []
            for await update in OpenCodeReader.updates(executable: opencode, programs: Programs(searchPath: folder)) {
                guard case .connection(let connection) = update else { continue }
                connections.append(connection)
                if connection == .serverStopped { break }
            }
            return connections
        }
        let timeout = Task {
            try await Task.sleep(for: .seconds(20))
            reading.cancel()
        }
        let connections = await reading.value
        timeout.cancel()
        #expect(connections == [.reading, .serverStopped])
    }
}
