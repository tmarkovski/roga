import AgentEngine
import AgentHooks
import AppKit
import Dispatch
import Foundation
import GitCore
import GitRunner
import IconUI
import Observation
import RepositoryEngine

/// What agents are doing, from what their hooks tell Roga, for the marks on the
/// sidebar's rows (decision 41).
///
/// There's one for the whole app. It listens on Roga's socket, feeds the events
/// to `AgentSessions`, and clears what the hooks leave stale in the two ways
/// decision 41 allows: it watches each agent's process and ends its sessions
/// when it exits, and it asks `claude agents --json` about Claude Code's
/// sessions at launch and whenever one has said it's working for a while
/// without a word since. A session that only that answer told Roga about,
/// with no hook event since, is also asked about at every check while it
/// waits, and whenever Claude Code writes down that it started or stopped
/// working, because it may never send one (decision 183). It never guesses
/// from a worktree's files changing.
///
/// While this copy of Roga can't hear the hooks, because another copy has the
/// socket or it couldn't be opened, it asks Claude Code nothing, so no marks
/// show: Settings says why instead.
@MainActor @Observable
public final class AgentMonitor {
    /// Whether Roga hears from agents' hooks.
    enum Listening: Equatable {
        case starting
        case listening
        /// Another copy of Roga with the same bundle ID has the socket, so this
        /// copy can't show marks.
        case anotherCopy
        /// The socket couldn't be opened, for this reason.
        case failed(String)
    }

    /// Roga's folder in Application Support, where the socket is.
    let supportFolder: URL
    private(set) var listening = Listening.starting
    /// Whether Roga reads OpenCode's events, or nil while it doesn't try,
    /// because it hasn't found OpenCode or can't hear the hooks.
    private(set) var openCode: OpenCodeReader.Connection?
    /// Every session Roga knows about. It changes with nearly every event, so
    /// views draw from `summary(forWorktree:in:)`, which changes only when a
    /// mark would.
    private(set) var sessions: [SessionKey: AgentSession] = [:]
    /// The latest event from each agent, for Settings to say when Roga last
    /// heard from it and in which folder the session that sent it is. That's
    /// the session's own folder, as `AgentSessions` keeps it, rather than the
    /// event's, since Codex's tool events name the folder the command runs in.
    private(set) var lastHeard: [AgentHost: AgentProvider.Heard] = [:]
    /// The latest event's time from each agent, which `lastHeard` can be
    /// behind, so that a late event is still told apart.
    @ObservationIgnored private var latestHeard: [AgentHost: Date] = [:]

    /// What the marks need of each session: it changes far less often than the
    /// sessions do, since every tool an agent runs moves its `lastEvent`, and
    /// the sidebar's rows read only this, so that they don't redraw for each one.
    private var marks: [SessionKey: Mark] = [:]
    /// What each session is doing, as a short line (decision 47). It's kept
    /// apart from `marks` because it changes with nearly every tool an agent
    /// starts, and only the rows that show a mark read it, so a new line
    /// redraws those rows and leaves the rest of the sidebar alone.
    private var activities: [SessionKey: String] = [:]
    /// How many subagents each session has running, for the sessions that
    /// have any. Only the branch row's popover reads it (decision 100), so it's
    /// kept apart from `marks` for the same reason as `activities`.
    private var subagents: [SessionKey: Int] = [:]
    /// When someone looked at each worktree, by its folder as git lists it,
    /// in the order they looked. A look counts when it takes a finished
    /// session's dot away. The sidebar goes by the latest look, but the
    /// branch row needs the first look after each session finished, so the
    /// looks of the last `finishedLinger` stay too, after the latest look
    /// before them, which answers for every look older than it. They're kept
    /// in memory only: after a relaunch, what finished before is old news.
    private var looks: [String: [Date]] = [:]
    /// Goes up each time a look becomes `finishedLinger` old, which is when a
    /// finished session it saw goes from the branch row. Nothing else changes
    /// then, so only the branch row reads it, to redraw.
    private var lingersEnded = 0

    @ObservationIgnored private var state = AgentSessions()
    @ObservationIgnored private var agents: AgentProvider?
    @ObservationIgnored private var listener: HookListener?
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// What asks Claude Code what's running each time Roga can keep its
    /// sessions current.
    @ObservationIgnored private var seeding: Task<Void, Never>?
    /// What asks about quiet sessions.
    @ObservationIgnored private var checking: Task<Void, Never>?
    /// Starts and stops reading OpenCode's events as Roga finds it.
    @ObservationIgnored private var openCodeWatching: Task<Void, Never>?
    @ObservationIgnored private var openCodeReading: Task<Void, Never>?
    /// The OpenCode whose events Roga reads.
    @ObservationIgnored private var openCodeExecutable: String?
    @ObservationIgnored private let checkInterval: Duration?
    @ObservationIgnored private var isAskingClaude = false
    /// Whether Roga still has to ask what's running, because it became able to
    /// keep Claude Code's sessions while a question about quiet ones was under
    /// way.
    @ObservationIgnored private var seedingIsDue = false
    /// Whether the loop that asks what's running last saw that Roga could
    /// keep Claude Code's sessions, so that it asks again only once that
    /// stops and comes true anew. Tests wait on it.
    @ObservationIgnored private(set) var couldSeed = false
    /// The quiet sessions that asking Claude Code said nothing about, by the
    /// time of their last event then: it didn't list them, or gave them a
    /// status Roga doesn't read. Asking again wouldn't say more, so Roga waits
    /// for their next event first.
    @ObservationIgnored private var unanswered: [SessionKey: Date] = [:]
    /// What says when Claude Code writes a session's status down, while Roga
    /// knows of sessions that no hook speaks for.
    @ObservationIgnored private var statusWatcher: FolderWatcher?
    /// The sessions no hook speaks for whose status Claude Code wrote down
    /// since Roga last asked.
    @ObservationIgnored private var statusChanged: Set<SessionKey> = []
    @ObservationIgnored private var termination: (any NSObjectProtocol)?
    /// The processes Roga watches, by their IDs.
    @ObservationIgnored private var watchers: [Int32: ProcessWatcher] = [:]
    /// Which worktree each mark is in, worked out once for the list's
    /// worktrees as they are, since every row asks.
    @ObservationIgnored private var placement: Placement?
    @ObservationIgnored private var marksVersion = 0
    /// Folders as they compare, with symbolic links resolved, by how agents
    /// and git spell them.
    @ObservationIgnored private var comparableFolders: [String: String] = [:]
    @ObservationIgnored private var foldersBeingResolved: Set<String> = []
    /// Goes up each time a folder resolves to something other than how it's
    /// spelled, so that the rows place their marks again.
    private var foldersVersion = 0
    /// The clock, which tests set.
    @ObservationIgnored var now: () -> Date = Date.init
    /// How a folder is resolved to compare it with the worktrees' folders,
    /// away from the main actor, which tests count.
    @ObservationIgnored var resolvePath: @Sendable (String) -> String = RepositoryList.comparablePath

    /// How long a Claude Code session can say it's working with no event before
    /// Roga asks whether it is. Long tools are quiet, and so is a session after
    /// someone pressed Esc, which sends nothing.
    static let quietLimit = Duration.seconds(90)

    /// How long, in seconds, the branch row keeps a finished session after
    /// someone first looks at its worktree (decision 100). The worktree on
    /// screen counts as seen at once, so without a limit a reply would stay
    /// there until the agent's next turn, which can be hours later.
    static let finishedLinger: TimeInterval = 120
    /// How long after a look the branch rows redraw to let go of what it saw,
    /// a second past `finishedLinger` so that the clocks can't disagree about
    /// whether the time is up. Tests shorten it.
    @ObservationIgnored var lingerWake = Duration.seconds(finishedLinger + 1)

    public convenience init(supportFolder: URL) {
        self.init(supportFolder: supportFolder, checkInterval: .seconds(30))
    }

    /// - Parameter checkInterval: How often to look for quiet sessions, or nil
    ///   for never, which tests use to ask when they choose. With nil, Roga
    ///   doesn't ask what's running by itself either.
    init(supportFolder: URL, checkInterval: Duration?) {
        self.supportFolder = supportFolder
        self.checkInterval = checkInterval
    }

    // MARK: Starting and stopping

    /// Starts listening for hooks and reading every event in one place, asks
    /// Claude Code what's running once Roga has found it with its hooks
    /// installed, and keeps asking about quiet sessions. Calling it again tries
    /// the socket again if it couldn't be opened, and otherwise does nothing.
    func start(agents: AgentProvider) {
        self.agents = agents
        if listener == nil { listen() }
        if checking == nil, let checkInterval { keepChecking(every: checkInterval) }
        if openCodeWatching == nil { watchOpenCode() }
        if termination == nil {
            // So the socket's file goes when Roga quits, rather than waiting
            // for the next launch to clear it.
            termination = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stop()
                }
            }
        }
    }

    /// Stops listening and watching, and lets go of the socket. `start` starts
    /// it all again.
    func stop() {
        letGo()
        listening = .starting
        openCode = nil
    }

    /// A monitor nobody holds stops, rather than leaving its loops waiting
    /// and its observer with the notification center.
    isolated deinit {
        letGo()
    }

    /// Ends everything `start` began. It touches nothing that views observe,
    /// so that `deinit` can call it too.
    private func letGo() {
        reading?.cancel()
        reading = nil
        seeding?.cancel()
        seeding = nil
        checking?.cancel()
        checking = nil
        openCodeWatching?.cancel()
        openCodeWatching = nil
        openCodeReading?.cancel()
        openCodeReading = nil
        openCodeExecutable = nil
        statusWatcher?.stop()
        statusWatcher = nil
        statusChanged = []
        seedingIsDue = false
        couldSeed = false
        listener?.stop()
        listener = nil
        for watcher in watchers.values { watcher.source.cancel() }
        watchers = [:]
        if let termination { NotificationCenter.default.removeObserver(termination) }
        termination = nil
    }

    /// Whether it stops by itself when Roga quits, which it does from `start`
    /// until `stop`.
    var isWatchingForTermination: Bool { termination != nil }

    private func listen() {
        do {
            let listener = try HookListener(supportFolder: supportFolder)
            self.listener = listener
            listening = .listening
            // Every copy of Roga with this bundle ID shares the launcher, and
            // the one that hears the hooks is the one it should run.
            agents?.pointTheHooksHere()
            let events = listener.events
            reading = Task { [weak self] in
                for await event in events {
                    self?.receive(event)
                }
            }
        } catch HookListenerError.inUse {
            listening = .anotherCopy
        } catch {
            listening = .failed(String(describing: error))
        }
    }

    private func keepChecking(every interval: Duration) {
        // What's running shows the sessions that started while Roga couldn't
        // hear them. Roga asks at launch, once it has found Claude Code and
        // knows its hooks are installed, and again whenever that comes true
        // anew, as after Look Again or Install. It asks once each time, even
        // when the question fails, so that a claude that can't answer isn't
        // run every half a minute.
        seeding = Task { [weak self] in
            for await canSeed in observedValues({ @MainActor [weak self] in self?.canSeed ?? false }) {
                guard let monitor = self else { return }
                if canSeed, !monitor.couldSeed {
                    monitor.couldSeed = true
                    monitor.seedingIsDue = true
                    await monitor.askClaude()
                } else if !canSeed {
                    monitor.couldSeed = false
                    monitor.seedingIsDue = false
                }
            }
        }
        // Both loops hold the monitor only while they ask, and not while they
        // wait, so that a monitor nobody else holds goes away.
        checking = Task { [weak self] in
            while (try? await Task.sleep(for: interval)) != nil {
                guard let monitor = self else { return }
                await monitor.askClaude()
            }
        }
    }

    /// Whether asking Claude Code what's running would show sessions that
    /// Roga can keep current: Roga hears the hooks, and Claude Code runs them.
    /// Without them, no session the answer showed would ever send an event,
    /// and Roga would have to ask about each one again and again.
    private var canSeed: Bool {
        guard listening == .listening, let agents else { return false }
        return agents.installation(.claude) != nil && agents.hookStatus[.claude] == .installed
    }

    // MARK: Events

    /// Applies one hook event. The listener's reader calls it, and so do tests.
    func receive(_ event: HookEvent) {
        if take(event) { publish() }
    }

    /// Applies events that came together, such as OpenCode's, and shows what
    /// they changed once.
    func receive(_ events: [HookEvent]) {
        var changed = false
        for event in events where take(event) {
            changed = true
        }
        if changed { publish() }
    }

    /// Applies an event to `state`, and says whether a session changed.
    private func take(_ event: HookEvent) -> Bool {
        let key = event.session.flatMap { $0.isEmpty ? nil : SessionKey(host: event.host, id: $0) }
        let folderBefore = key.flatMap { state.sessions[$0]?.cwd }
        let changed = state.apply(event)
        // The session's folder, which follows the rules for an event's, or
        // for its end, where it was. An event Roga ignores has only its own.
        let folder = key.flatMap { state.sessions[$0]?.cwd } ?? folderBefore
            ?? (AgentSessions.movesTheFolder(event) ? event.cwd : nil)
        hear(from: event.host, at: Date(timeIntervalSince1970: event.time), in: folder)
        return changed
    }

    /// Notes when an agent was last heard from, unless a later event already
    /// said, since events can arrive out of order.
    ///
    /// Settings says it in whole minutes, so `lastHeard`, which it observes,
    /// changes only with the folder or once what it holds is
    /// `heardRefreshInterval` old. Otherwise every tool an agent runs would
    /// redraw the hooks rows. What it shows can be that much behind.
    private func hear(from host: AgentHost, at date: Date, in folder: String?) {
        if let latest = latestHeard[host], AgentSessions.isLate(date, after: latest) { return }
        latestHeard[host] = date
        if let shown = lastHeard[host], shown.cwd == folder,
           date.timeIntervalSince(shown.date) < Self.heardRefreshInterval {
            return
        }
        lastHeard[host] = AgentProvider.Heard(date: date, cwd: folder)
    }

    /// How old `lastHeard` gets before an event in the same folder moves it.
    static let heardRefreshInterval: TimeInterval = 30

    /// Asks Claude Code about its sessions, when one has shown working for
    /// `quietLimit` with no event, or what's running, as at launch, when
    /// `always` is set. Roga asks nothing while it can't hear the hooks, and
    /// what's running only while Claude Code runs them. Only one question
    /// runs at a time.
    ///
    /// A quiet session that the answer says nothing about isn't asked about
    /// again until its next event, since Claude Code lists only interactive
    /// sessions, and not a `claude -p` that another tool runs, or one with
    /// another `CLAUDE_CONFIG_DIR`. Its process exiting ends it. One with no
    /// process to watch would never end, so it becomes idle, and if it's
    /// working after all, its next event says so.
    ///
    /// A session that Roga knows only from an answer, which no hook event has
    /// come from, is asked about at every check while it waits, while it
    /// works, once it has been quiet as long as any other, and whenever its
    /// status changed, as `claudeWroteStatus` has it. It may have
    /// started before the hooks were installed, and such a session never
    /// loads them, so the answer is all that can end its wait. Once the
    /// answer no longer lists it, or Claude Code can't answer, nothing can
    /// keep it current, and it becomes idle.
    func askClaude(always: Bool = false) async {
        guard !isAskingClaude, listening == .listening, let agents, let claude = agents.installation(.claude), let programs = agents.programs else { return }
        let asked = now()
        let seeds = (always || seedingIsDue) && agents.hookStatus[.claude] == .installed
        // A session that has sent an event since is quiet anew.
        unanswered = unanswered.filter { state.sessions[$0.key]?.lastEvent == $0.value }
        var quiet: [SessionKey: Date] = [:]
        var hookless: [SessionKey] = []
        for key in state.quietWorking(for: Self.quietLimit, now: asked) where key.host == .claude {
            if !state.heardFromHooks(key) {
                hookless.append(key)
            } else if unanswered[key] == nil {
                quiet[key] = state.sessions[key]?.lastEvent
            }
        }
        for session in state.sessions.values where session.key.host == .claude && !state.heardFromHooks(session.key) {
            if case .waiting = session.phase { hookless.append(session.key) }
        }
        hookless += statusChanged.filter { state.sessions[$0] != nil && !state.heardFromHooks($0) }
        statusChanged = []
        guard seeds || !quiet.isEmpty || !hookless.isEmpty else { return }
        if seeds { seedingIsDue = false }
        isAskingClaude = true
        defer {
            isAskingClaude = false
            // The answer may be from before these changed.
            if !statusChanged.isEmpty { Task { [weak self] in await self?.askClaude() } }
        }
        let listed = await ClaudeSessionList.list(executable: claude.executable, programs: programs)
        var changed = false
        var named: Set<SessionKey> = []
        var answered: Set<SessionKey> = []
        for session in listed ?? [] {
            guard let id = session.sessionId, !id.isEmpty else { continue }
            let key = SessionKey(host: .claude, id: id)
            named.insert(key)
            // The hooks speak for this one, and it wasn't asked about. Claude
            // Code can still call it busy just after its Stop.
            if !seeds, state.heardFromHooks(key), quiet[key] == nil { continue }
            guard let observed = Self.observed(session.status) else { continue }
            answered.insert(key)
            if state.observe(key, observed, cwd: session.cwd, pid: session.pid, at: asked) {
                changed = true
            }
        }
        for (key, lastEvent) in quiet where !answered.contains(key) {
            if listed != nil, !named.contains(key), let session = state.sessions[key], session.pid == nil {
                if state.observe(key, .idle, cwd: nil, pid: nil, at: asked) { changed = true }
            } else {
                unanswered[key] = lastEvent
            }
        }
        // A hook that came while Roga asked speaks for the session from now
        // on, and one that ended meanwhile stays ended. One listed with a
        // status Roga doesn't read is asked about again.
        for key in hookless where !named.contains(key) && !state.heardFromHooks(key) && state.sessions[key] != nil {
            if state.observe(key, .idle, cwd: nil, pid: nil, at: asked) { changed = true }
        }
        if changed { publish() }
    }

    /// Watches for Claude Code writing a session's status down, for as long as
    /// Roga knows of a session that no hook speaks for. Such a session started
    /// before the hooks were installed, or while they reached another copy of
    /// Roga, and nothing else says when its next turn starts. Asking every so
    /// often would run `claude` for as long as any of them is open, which can
    /// be days, and most of the time none of them is doing anything.
    private func watchStatuses() {
        let isNeeded = canSeed && state.sessions.values.contains { session in
            session.key.host == .claude && session.pid != nil && !state.heardFromHooks(session.key)
        }
        guard isNeeded != (statusWatcher != nil) else { return }
        guard isNeeded, let programs = agents?.programs else {
            statusWatcher?.stop()
            statusWatcher = nil
            return
        }
        let folder = ClaudeSessionList.sessionsFolder(environment: programs.environment)
        statusWatcher = FolderWatcher(folders: [folder]) { [weak self] events in
            let processes = Set(events.compactMap { ClaudeSessionList.process(ofSessionFile: $0.path) })
            let lostTrack = events.contains(where: \.mustScan)
            guard lostTrack || !processes.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.claudeWroteStatus(of: lostTrack ? nil : processes)
            }
        }
    }

    /// Asks Claude Code about the sessions of these processes, or of any when
    /// it's nil, that no hook speaks for. The rest say it themselves.
    private func claudeWroteStatus(of processes: Set<Int32>?) {
        let changed = state.sessions.values.filter { session in
            guard session.key.host == .claude, let pid = session.pid, !state.heardFromHooks(session.key) else { return false }
            return processes?.contains(pid) ?? true
        }
        guard !changed.isEmpty else { return }
        statusChanged.formUnion(changed.map(\.key))
        Task { [weak self] in await self?.askClaude() }
    }

    // MARK: OpenCode

    /// Reads OpenCode's events while Roga has found OpenCode and hears the
    /// hooks, so that, as with the hooks, one copy of Roga at a time does,
    /// and starts again with the program someone chooses.
    private func watchOpenCode() {
        openCodeWatching = Task { [weak self] in
            for await executable in observedValues({ @MainActor [weak self] in self?.openCodeToRead }) {
                guard let monitor = self else { return }
                monitor.read(openCode: executable)
            }
        }
    }

    /// The OpenCode to read events with, if any.
    private var openCodeToRead: String? {
        guard listening == .listening, let agents, agents.programs != nil else { return nil }
        return agents.installation(.opencode)?.executable
    }

    private func read(openCode executable: String?) {
        guard executable != openCodeExecutable else { return }
        openCodeExecutable = executable
        openCodeReading?.cancel()
        openCodeReading = nil
        guard let executable, let programs = agents?.programs else {
            openCode = nil
            return
        }
        openCode = .starting
        let updates = OpenCodeReader.updates(executable: executable, programs: programs)
        openCodeReading = Task { [weak self] in
            for await update in updates {
                self?.apply(update)
            }
        }
    }

    /// Applies what the reader read. Tests call it too.
    func apply(_ update: OpenCodeReader.Update) {
        switch update {
        case .connection(let connection):
            if connection != openCode { openCode = connection }
        case .events(let events):
            receive(events)
        case .running(let running):
            observe(running)
        }
    }

    /// Applies what OpenCode's server said it runs once Roga started reading
    /// its events: the sessions it runs are working, or waiting when they or
    /// a subagent of theirs wait for an answer. A session Roga thought was
    /// working that the server no longer runs finished while Roga couldn't
    /// hear it, as when the events stopped for a moment, so it's idle.
    private func observe(_ running: OpenCodeReader.Running) {
        var changed = false
        var listed: Set<SessionKey> = []
        for session in running.sessions where session.parent == nil {
            let key = SessionKey(host: .opencode, id: session.id)
            listed.insert(key)
            let waits = running.waiting.contains(session.id)
                || running.sessions.contains { $0.parent == session.id && running.waiting.contains($0.id) }
            if state.observe(key, waits ? .waiting : .busy, cwd: session.folder, pid: running.pid, at: running.asked) {
                changed = true
            }
        }
        for session in state.sessions.values where session.key.host == .opencode && !listed.contains(session.key) {
            switch session.phase {
            case .working, .waiting: break
            case .idle, .finished: continue
            }
            if state.observe(session.key, .idle, cwd: nil, pid: nil, at: running.asked) { changed = true }
        }
        if changed { publish() }
    }

    private static func observed(_ status: String?) -> AgentSessions.Observed? {
        switch status {
        case "busy": .busy
        case "waiting": .waiting
        case "idle": .idle
        default: nil
        }
    }

    /// Makes what changed in `state` show: ends the sessions whose process
    /// is gone, and updates what views read when it differs, since every
    /// assignment to an observed property redraws whatever reads it.
    private func publish() {
        watchProcesses()
        watchStatuses()
        if state.sessions != sessions { sessions = state.sessions }
        let marks = state.sessions.mapValues(Mark.init)
        if marks != self.marks {
            self.marks = marks
            marksVersion &+= 1
        }
        let activities = state.sessions.compactMapValues(\.activity)
        if activities != self.activities { self.activities = activities }
        let subagents = state.sessions.compactMapValues { $0.subagents > 0 ? $0.subagents : nil }
        if subagents != self.subagents { self.subagents = subagents }
    }

    // MARK: Processes

    private struct ProcessWatcher {
        /// When the process started, which tells it apart from a later process
        /// with the same ID.
        var start: Double
        var source: any DispatchSourceProcess
    }

    /// Watches the process of every session that has one, and ends the
    /// sessions whose process is already gone, or whose process ID now
    /// belongs to a process that started at another time.
    private func watchProcesses() {
        var gone: [(pid: Int32, start: Double?)] = []
        for session in state.sessions.values {
            guard let pid = session.pid else { continue }
            let live = watchers[pid]?.start ?? startWatching(pid)
            if live == nil || (session.processStart != nil && session.processStart != live) {
                gone.append((pid, session.processStart))
            }
        }
        for (pid, start) in gone {
            state.processEnded(pid: pid, processStart: start)
        }
        let watched = Set(state.sessions.values.compactMap(\.pid))
        for pid in watchers.keys where !watched.contains(pid) {
            watchers.removeValue(forKey: pid)?.source.cancel()
        }
    }

    /// Starts watching a process, and returns when it started, or nil when
    /// it's gone.
    private func startWatching(_ pid: Int32) -> Double? {
        guard let start = AgentProcess.startTime(of: pid) else { return nil }
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.processExited(pid, start: start)
            }
        }
        source.activate()
        // It may have exited before the source could see it.
        guard AgentProcess.startTime(of: pid) == start else {
            source.cancel()
            return nil
        }
        watchers[pid] = ProcessWatcher(start: start, source: source)
        return start
    }

    private func processExited(_ pid: Int32, start: Double) {
        guard let watcher = watchers[pid], watcher.start == start else { return }
        watchers[pid] = nil
        watcher.source.cancel()
        if state.processEnded(pid: pid, processStart: start) { publish() }
    }

    // MARK: Summaries

    /// What a mark needs of a session.
    private struct Mark: Equatable {
        var key: SessionKey
        var host: AgentHost
        var cwd: String?
        var phase: AgentPhase
        var since: Date

        init(_ session: AgentSession) {
            key = session.key
            host = session.key.host
            cwd = session.cwd
            phase = session.phase
            since = session.phaseSince
        }
    }

    /// Which worktree each mark is in, for one version of the marks, of the
    /// folders resolved, and of the worktrees' folders.
    private struct Placement {
        var marksVersion: Int
        var foldersVersion: Int
        /// The folders of the worktrees that can hold a session, in the
        /// list's order. That's all placing reads of the worktrees, so a
        /// commit or a checkout in one of them leaves the placement as it is.
        var worktrees: [String]
        var byWorktree: [String: [Mark]]
    }

    /// The most urgent state among the sessions working in this worktree, or
    /// nil when no session there needs a mark.
    func summary(forWorktree path: String, in list: RepositoryList) -> AgentSummary? {
        summary(forWorktrees: [path], in: list)
    }

    /// The same across several worktrees, for the row that stands for the
    /// ones a collapsed repository hides.
    func summary(forWorktrees paths: [String], in list: RepositoryList) -> AgentSummary? {
        AgentSummary(paths.flatMap { unseenSessions(inWorktree: $0, in: list) })
    }

    /// What the sessions in a worktree are doing, without those that finished
    /// before someone last looked.
    func unseenSessions(inWorktree path: String, in list: RepositoryList) -> [AgentSummary.Session] {
        guard let placed = placedMarks(in: list)[path] else { return [] }
        let seenAt = looks[path]?.last
        let shown = placed.filter { !Self.isSeen($0, at: seenAt) }
        // Only a row with a mark reads what its sessions are doing, and idle
        // sessions have none.
        let activities = shown.contains { $0.phase != .idle } ? activities : [:]
        return shown.map { (host: $0.host, phase: $0.phase, since: $0.since, activity: activities[$0.key]) }
    }

    /// Whether a worktree has a session whose finish nobody has seen yet,
    /// which a look at the worktree is about to see.
    func hasUnseenFinished(inWorktree path: String, in list: RepositoryList) -> Bool {
        unseenSessions(inWorktree: path, in: list).contains { session in
            if case .finished = session.phase { true } else { false }
        }
    }

    /// Whether a session finished before someone last looked at its worktree,
    /// so that its dot has gone.
    private static func isSeen(_ mark: Mark, at seenAt: Date?) -> Bool {
        guard case .finished = mark.phase, let seenAt else { return false }
        return mark.since <= seenAt
    }

    /// What the sessions that someone has seen finish in a worktree said, for
    /// its row in the sidebar's Agents section, which stays with a check
    /// while the window still shows the worktree (decision 210). It's nil
    /// when none has.
    func seenSummary(forWorktree path: String, in list: RepositoryList) -> AgentSummary? {
        guard let placed = placedMarks(in: list)[path] else { return nil }
        let seenAt = looks[path]?.last
        let activities = activities
        return AgentSummary(placed.filter { Self.isSeen($0, at: seenAt) }.map {
            (host: $0.host, phase: $0.phase, since: $0.since, activity: activities[$0.key])
        })
    }

    /// Every worktree with agents that are doing something or have finished,
    /// in no particular order, for the sidebar's Agents section (decision
    /// 210).
    ///
    /// It reads the marks and when each worktree was looked at, and not what
    /// each session is doing, which changes with nearly every tool an agent
    /// runs. So the section orders its rows again only when a mark would
    /// change, and each row reads its own line.
    func agentPlaces(in list: RepositoryList) -> [AgentPlace] {
        var places: [AgentPlace] = []
        for (path, marks) in placedMarks(in: list) {
            let seenAt = looks[path]?.last
            var unseen: [AgentSummary.Session] = []
            var seen: [AgentSummary.Session] = []
            for mark in marks {
                let session: AgentSummary.Session = (host: mark.host, phase: mark.phase, since: mark.since, activity: nil)
                if Self.isSeen(mark, at: seenAt) { seen.append(session) } else { unseen.append(session) }
            }
            let place = AgentPlace(worktree: path, unseen: AgentSummary(unseen), seen: AgentSummary(seen))
            if place.unseen != nil || place.seen != nil { places.append(place) }
        }
        return places
    }

    /// The sessions in one worktree that are doing something or have finished,
    /// for the branch row of the window that shows it (decision 100), in no
    /// particular order. Unlike a mark, it keeps a finished session after
    /// someone has looked, since the worktree on screen counts as seen at once:
    /// what it finished stays for `finishedLinger` after the first look at
    /// the worktree since it finished, or until its next turn or the end of
    /// its session, if those come sooner.
    ///
    /// It reads the marks and the lines, as a row with a mark does, so that a
    /// new line redraws whatever shows it, and it reads when a look became
    /// old enough, so that the row redraws when a finished session goes.
    func worktreeAgents(_ path: String, in list: RepositoryList) -> [WorktreeAgent] {
        _ = lingersEnded
        let looks = looks[path, default: []]
        let lingerFrom = now().addingTimeInterval(-Self.finishedLinger)
        let placed = placedMarks(in: list)[path, default: []].filter { mark in
            switch mark.phase {
            case .idle: false
            case .working, .waiting: true
            // It goes once someone looked after it finished, long enough ago.
            case .finished: !looks.contains { $0 >= mark.since && $0 <= lingerFrom }
            }
        }
        guard !placed.isEmpty else { return [] }
        let activities = activities
        return placed.map { WorktreeAgent(id: $0.key, host: $0.host, phase: $0.phase, since: $0.since, activity: activities[$0.key]) }
    }

    /// How many subagents a session has running, for the branch row's popover.
    func subagents(of session: SessionKey) -> Int {
        subagents[session] ?? 0
    }

    /// Someone looked at the worktree, so the sessions that finished in it
    /// stop showing their dot.
    ///
    /// Every row with a mark reads what's been seen, and a worktree is looked
    /// at each time it's selected, so this changes it only when a dot there
    /// would go. It can tell once the rows have placed the marks as they are;
    /// until then it notes the look anyway.
    func markSeen(worktree path: String) {
        let earlier = looks[path, default: []]
        if let placement, placement.marksVersion == marksVersion, placement.foldersVersion == foldersVersion {
            let seenAt = earlier.last
            let hasDot = placement.byWorktree[path, default: []].contains { mark in
                if case .finished = mark.phase { seenAt.map { mark.since > $0 } ?? true } else { false }
            }
            guard hasDot else { return }
        }
        let time = now()
        // Of the looks a finished session could still be waiting on, the
        // latest one at least `finishedLinger` old has let go of everything
        // an older look saw, so the older ones can go.
        let lingerFrom = time.addingTimeInterval(-Self.finishedLinger)
        var kept = earlier.filter { $0 > lingerFrom }
        if let old = earlier.filter({ $0 <= lingerFrom }).max() { kept.insert(old, at: 0) }
        kept.append(time)
        looks[path] = kept
        wakeBranchRows()
    }

    /// Redraws the branch rows once the look just noted is `finishedLinger`
    /// old, when what it saw goes from them.
    private func wakeBranchRows() {
        let wake = lingerWake
        Task { [weak self] in
            try? await Task.sleep(for: wake)
            self?.lingersEnded &+= 1
        }
    }

    /// Someone selected the worktree a window shows, and so looked at it.
    func selected(worktree path: String?) {
        if let path { markSeen(worktree: path) }
    }

    /// A window shows the worktree at `path`, and either what agents do
    /// there changed, or the window came to the front or went back. While
    /// the window is in front, what finishes there is seen as it finishes,
    /// and what finished while it was behind is seen once it comes to the
    /// front.
    func showing(worktree path: String?, appearsActive: Bool, in list: RepositoryList) {
        guard appearsActive, let path, summary(forWorktree: path, in: list)?.state == .finished else { return }
        markSeen(worktree: path)
    }

    /// The marks by the worktree each is in. Each call reads `marks`, the
    /// folders resolved and the list's worktrees, so that a view that asks
    /// redraws when any of them changes.
    private func placedMarks(in list: RepositoryList) -> [String: [Mark]] {
        let marks = marks
        let foldersVersion = foldersVersion
        let worktrees = list.allRepositories.flatMap { repository in
            repository.worktrees.lazy.filter { !$0.isBare && !$0.isPrunable }.map(\.path)
        }
        if let placement, placement.marksVersion == marksVersion, placement.foldersVersion == foldersVersion, placement.worktrees == worktrees {
            return placement.byWorktree
        }
        // A session is in the deepest worktree that holds its folder, as
        // `RepositoryList.worktree(containing:)` finds it, with the folders
        // as they compare: the worktrees' only once some mark needs them.
        var places: [(folder: String, value: String)]?
        var byWorktree: [String: [Mark]] = [:]
        var placed: [String: String?] = [:]
        for mark in marks.values {
            guard let cwd = mark.cwd else { continue }
            let worktree: String?
            if let known = placed[cwd] {
                worktree = known
            } else {
                let candidates = places ?? worktrees.map { (folder: comparable($0), value: $0) }
                places = candidates
                worktree = RepositoryList.deepest(holding: comparable(cwd), in: candidates)
                placed[cwd] = worktree
            }
            if let worktree { byWorktree[worktree, default: []].append(mark) }
        }
        placement = Placement(marksVersion: marksVersion, foldersVersion: foldersVersion, worktrees: worktrees, byWorktree: byWorktree)
        forgetFolders(keeping: worktrees + marks.values.compactMap(\.cwd))
        return byWorktree
    }

    // MARK: Folders

    /// A folder as it compares with the worktrees' folders: with symbolic
    /// links resolved once Roga has resolved it, and until then only
    /// standardized, which for nearly every folder is the same.
    ///
    /// Resolving a path asks the file system about each folder in it, which
    /// takes a while on a slow volume and forever on a stalled one, and rows
    /// ask for their marks as they draw, on the main actor. So each spelling
    /// is resolved once, away from the main actor, and the marks are placed
    /// again when that changes where one goes.
    private func comparable(_ folder: String) -> String {
        if let known = comparableFolders[folder] { return known }
        let spelled = RepositoryList.standardizedPath(folder)
        if foldersBeingResolved.insert(folder).inserted {
            let resolve = resolvePath
            Task { [weak self] in
                let resolved = await Self.resolve(folder, with: resolve)
                self?.finishResolving(folder, as: resolved, spelled: spelled)
            }
        }
        return spelled
    }

    @concurrent
    private static func resolve(_ folder: String, with resolve: @Sendable (String) -> String) async -> String {
        resolve(folder)
    }

    private func finishResolving(_ folder: String, as resolved: String, spelled: String) {
        foldersBeingResolved.remove(folder)
        comparableFolders[folder] = resolved
        if resolved != spelled { foldersVersion &+= 1 }
    }

    /// Keeps the folders resolved from growing without end as agents move
    /// around, by forgetting those that nothing places any more, once there
    /// are many.
    private func forgetFolders(keeping used: [String]) {
        guard comparableFolders.count > 256 else { return }
        let used = Set(used)
        comparableFolders = comparableFolders.filter { used.contains($0.key) }
    }
}

/// A worktree with agents, as the sidebar's Agents section lists it (decision
/// 210).
struct AgentPlace: Equatable {
    /// The worktree's folder, as git lists it.
    var worktree: String
    /// What its agents are doing, without those that finished before someone
    /// last looked, as its mark in the list has it. It's nil when that's all
    /// of them.
    var unseen: AgentSummary?
    /// What the sessions someone has seen finish there said, or nil when
    /// none has.
    var seen: AgentSummary?
}

/// What a sidebar row's mark stands for: the most urgent state among the
/// agent sessions in its worktrees (decision 41).
struct AgentSummary: Equatable {
    /// One session, as the summary reads it.
    typealias Session = (host: AgentHost, phase: AgentPhase, since: Date, activity: String?)

    enum State: Equatable {
        /// An agent can't go on until the person does something.
        case waiting(WaitReason)
        case working
        /// An agent's turn ended since someone last looked.
        case finished
    }

    var state: State
    /// When the longest-running session in that state got there.
    var since: Date
    /// The agents in that state, each once, in `AgentHost.allCases` order.
    var hosts: [AgentHost]
    /// How many sessions are in that state.
    var sessions: Int
    /// What the session is doing, as a short line such as "Run the test
    /// suite", when only one session is in that state and its agent said
    /// (decision 47). One line can't speak for several sessions.
    var activity: String?

    init(state: State, since: Date, hosts: [AgentHost], sessions: Int, activity: String? = nil) {
        self.state = state
        self.since = since
        self.hosts = hosts
        self.sessions = sessions
        self.activity = sessions == 1 ? activity : nil
    }

    /// The summary of some sessions, by their agents' phases, or nil when none
    /// of them needs a mark: waiting beats working, and working beats
    /// finished, because that's the order in which they need the person.
    /// Idle sessions have no mark.
    init?(_ sessions: [Session]) {
        let waiting = sessions.filter { if case .waiting = $0.phase { true } else { false } }
        let working = sessions.filter { $0.phase == .working }
        let finished = sessions.filter { if case .finished = $0.phase { true } else { false } }
        let chosen: [Session]
        if !waiting.isEmpty {
            chosen = waiting
        } else if !working.isEmpty {
            chosen = working
        } else if !finished.isEmpty {
            chosen = finished
        } else {
            return nil
        }
        // The one that has been at it longest says how long, and when they
        // wait for different things, what for.
        let longest = chosen.min { $0.since < $1.since }!
        switch longest.phase {
        case .waiting(let reason): state = .waiting(reason)
        case .working: state = .working
        default: state = .finished
        }
        since = longest.since
        let present = Set(chosen.map(\.host))
        hosts = AgentHost.allCases.filter(present.contains)
        self.sessions = chosen.count
        activity = chosen.count == 1 ? longest.activity : nil
    }

    /// What the mark means, for its tooltip and for VoiceOver, such as
    /// "Claude Code is working" or "2 agents are working". With one session
    /// whose agent said what it's doing, the line follows, as in "Claude Code
    /// is working: Run the test suite", "Codex is waiting for you to allow:
    /// git push" or "Claude Code finished: Added the line to the tooltip".
    var description: String {
        let agent = sessions == 1 ? hosts.first?.name ?? "An agent" : "\(sessions) agents"
        if let activity {
            switch state {
            case .working: return "\(agent) is working: \(activity)"
            case .waiting(.permission): return "\(agent) is waiting for you to allow: \(activity)"
            case .waiting(.question): return "\(agent) is waiting for you: \(activity)"
            case .finished: return "\(agent) finished: \(activity)"
            }
        }
        switch state {
        case .working:
            return sessions == 1 ? "\(agent) is working" : "\(agent) are working"
        case .waiting(let reason):
            guard sessions == 1 else { return "\(agent) are waiting for you" }
            switch reason {
            case .permission: return "\(agent) is waiting for you to allow a tool"
            case .question: return "\(agent) is waiting for your answer"
            }
        case .finished:
            return "\(agent) finished"
        }
    }

    /// The tooltip, which says for how long from a minute on, as in "Claude
    /// Code is working, for 6 minutes" or "Claude Code is working: Run the
    /// test suite, for 6 minutes".
    func help(now: Date) -> String {
        guard state != .finished else { return description }
        let minutes = Self.minutes(from: since, to: now)
        guard minutes > 0 else { return description }
        return "\(description), for \(Self.longDuration(minutes: minutes))"
    }

    /// The second line of the worktree menu's row, in two parts, the words
    /// and how long, as in "✻ Working" and "6 min", so that the menu can cut
    /// the words short and keep the time whole. It leaves the time out under
    /// a minute, and for what's finished.
    ///
    /// The agent's icon says who (decision 161), and with one session whose
    /// agent said what it's doing, the line follows the icon, as in "✻ Run
    /// the test suite" and "6 min", or "◎ Approval required: git push". The
    /// icon keeps a bare "git push" from reading as something Roga is doing,
    /// next to its own lines such as "Rebasing main" (decision 47). A
    /// finished session's reply stays in the tooltip, since the menu's line is
    /// short and its folder comes after. Several sessions are counted, as in
    /// "2 agents working", unless they're Claude Code and Codex, which have
    /// both icons, as in "✻ ◎ Working".
    func menuParts(now: Date) -> (words: AgentWords, time: String?) {
        let agent = sessions == 1 ? hosts.first?.name ?? "Agent" : "\(sessions) agents"
        let spoken: String
        switch (state, activity) {
        case (.working, let activity?): spoken = "\(agent): \(activity)"
        case (.waiting(.permission), let activity?): spoken = "\(agent) needs approval: \(activity)"
        case (.waiting(.question), let activity?): spoken = "\(agent): \(activity)"
        case (.working, nil): spoken = "\(agent) working"
        case (.waiting, nil): spoken = "\(agent) waiting for you"
        case (.finished, _): spoken = "\(agent) finished"
        }
        let words = iconWords(spoken: spoken, finishedSays: nil)
        guard state != .finished else { return (words, nil) }
        let minutes = Self.minutes(from: since, to: now)
        return (words, minutes > 0 ? Self.shortDuration(minutes: minutes) : nil)
    }

    /// What a worktree's row in the sidebar's Agents section says on its
    /// second line and at the end of its first (decisions 48 and 210), in the
    /// same two parts as `menuParts(now:)`, after the agent's icon (decision
    /// 161). The row's mark already says an agent is speaking, so with one
    /// session the words are the agent's own, as in "✻ Run the test suite"
    /// and "6 min", "◎ Approval required: git push" or "✻ Wants a plan
    /// approved". A finished session's are the first line of its reply. With
    /// nothing said, the icon is followed by what the agent is doing, as in
    /// "✻ Working". Several sessions are counted, as in "2 agents working",
    /// unless they're Claude Code and Codex, which have both icons.
    func rowParts(now: Date) -> (words: AgentWords, time: String?) {
        let agent = sessions == 1 ? hosts.first?.name ?? "An agent" : "\(sessions) agents"
        let spoken: String
        switch (state, activity) {
        case (.working, let activity?), (.waiting(.question), let activity?): spoken = "\(agent): \(activity)"
        case (.waiting(.permission), let activity?): spoken = "\(agent) needs approval: \(activity)"
        case (.finished, let activity?): spoken = "\(agent) finished: \(activity)"
        case (.working, nil): spoken = sessions == 1 ? "\(agent) is working" : "\(agent) working"
        case (.waiting(.permission), nil) where sessions == 1: spoken = "\(agent) needs approval"
        case (.waiting(.question), nil) where sessions == 1: spoken = "\(agent) is waiting for you"
        case (.waiting, nil): spoken = "\(agent) are waiting for you"
        case (.finished, nil): spoken = "\(agent) finished"
        }
        let words = iconWords(spoken: spoken, finishedSays: activity)
        guard state != .finished else { return (words, nil) }
        let minutes = Self.minutes(from: since, to: now)
        return (words, minutes > 0 ? Self.shortDuration(minutes: minutes) : nil)
    }

    /// The agents' icons, for one session, or for two that are Claude Code
    /// and Codex, or nil when the words count the sessions instead.
    var icons: [Icon]? {
        if sessions == 1, let host = hosts.first { return [host.icon] }
        if sessions == 2, hosts.count == 2 { return hosts.map(\.icon) }
        return nil
    }

    /// What the agents are doing after their icons: what the agent said, or
    /// what it's doing in a word or two. `finishedSays` is what a finished
    /// session's line says in place of Finished. Without icons, the words
    /// are `spoken`, which counts the sessions.
    private func iconWords(spoken: String, finishedSays: String?) -> AgentWords {
        guard let icons else { return AgentWords(spoken) }
        let words: String
        switch (state, activity) {
        case (.working, let activity?), (.waiting(.question), let activity?): words = activity
        case (.waiting(.permission), let activity?): words = "Approval required: \(activity)"
        case (.working, nil): words = "Working"
        case (.waiting(.permission), nil): words = "Approval required"
        case (.waiting(.question), nil): words = "Waiting for you"
        case (.finished, _): words = finishedSays ?? "Finished"
        }
        return AgentWords(icons: icons, words: words, spoken: spoken)
    }

    static func minutes(from start: Date, to end: Date) -> Int {
        max(0, Int(end.timeIntervalSince(start) / 60))
    }

    /// "6 min", or "1 hr 5 min" from an hour on.
    static func shortDuration(minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(rest) min"
    }

    /// "6 minutes", or "1 hour and 5 minutes" from an hour on.
    private static func longDuration(minutes: Int) -> String {
        func count(_ number: Int, _ unit: String) -> String { number == 1 ? "1 \(unit)" : "\(number) \(unit)s" }
        guard minutes >= 60 else { return count(minutes, "minute") }
        let rest = minutes % 60
        return rest == 0 ? count(minutes / 60, "hour") : "\(count(minutes / 60, "hour")) and \(count(rest, "minute"))"
    }
}

extension AgentHost {
    /// What people call the agent.
    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }
}
