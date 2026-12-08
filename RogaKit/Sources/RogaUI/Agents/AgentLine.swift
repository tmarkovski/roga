import AgentHooks
import Foundation
import IconUI

/// One session in the worktree a window shows, as the branch row and its
/// popover show it (decision 100).
struct WorktreeAgent: Equatable, Identifiable {
    var id: SessionKey
    var host: AgentHost
    var phase: AgentPhase
    /// When it started working, started waiting, or finished.
    var since: Date
    /// What it's doing, as the helper's line says it (decision 47), or once it
    /// finished, the first line of its reply.
    var activity: String?
}

/// What the branch row says about the agents in the worktree on screen
/// (decision 100): who and what they're doing, on one line after a mark or
/// with a light running through it (decision 138), and in the popover behind
/// it, a section for each session.
///
/// It speaks for the most urgent of them, as a sidebar row's mark does, and
/// keeps a finished session for two minutes after someone has looked, since
/// the worktree on screen counts as seen at once. So a finished one's line
/// has no blue dot, which means that nobody has looked yet, and no mark
/// either: the light that ran through its words has stopped, which says it.
struct AgentLine: Equatable {
    /// What starts the line, or a section of its popover.
    enum Mark: Equatable {
        /// The sidebar's mark: the amber circle, or in the popover, the
        /// windows at work.
        case agent(AgentSummary.State)
        /// A gray check, for a turn that ended, in the popover only.
        case finished
        /// A red cross in a circle, for a turn that ended with an error.
        case failed
    }

    /// The sessions, most urgent first, as the popover lists them: the ones
    /// waiting for you, then the ones at work, then the ones that finished,
    /// and among each the one that has been at it longest first.
    let agents: [WorktreeAgent]
    /// The most urgent state among them, which the mark and the words are
    /// about.
    let summary: AgentSummary

    /// The line for some sessions, or nil when none is working, waiting or
    /// finished, which leaves the row as it was.
    init?(_ agents: [WorktreeAgent]) {
        let shown = agents.filter { $0.phase != .idle }
        guard let summary = AgentSummary(shown.map { (host: $0.host, phase: $0.phase, since: $0.since, activity: $0.activity) }) else { return nil }
        self.summary = summary
        self.agents = shown.sorted { a, b in
            let (rankA, rankB) = (Self.rank(a.phase), Self.rank(b.phase))
            if rankA != rankB { return rankA < rankB }
            if a.since != b.since { return a.since < b.since }
            return a.id.id < b.id.id
        }
    }

    private static func rank(_ phase: AgentPhase) -> Int {
        switch phase {
        case .waiting: 0
        case .working: 1
        case .finished: 2
        case .idle: 3
        }
    }

    /// Whether an agent waits for you, which puts the words in amber.
    var isWaiting: Bool {
        if case .waiting = summary.state { true } else { false }
    }

    /// Whether the words shimmer, which they do while the line speaks for
    /// agents at work. The worktree's tab plays the windows a few points
    /// above, so a light in the words says it here rather than a second mark.
    var shimmers: Bool {
        summary.state == .working
    }

    /// Whether the line is about one session whose turn ended with an error.
    /// Claude Code's `StopFailure` leaves no line to show, so the line says
    /// that it stopped instead.
    var hasFailed: Bool {
        summary.state == .finished && summary.sessions == 1 && agents.first?.phase == .finished(failed: true)
    }

    /// The mark before the words, or nil while they shimmer instead and once
    /// they've stopped, which is enough to say that the agent finished. A
    /// turn that ended with an error still gets its red cross.
    var mark: Mark? {
        switch summary.state {
        case .working: nil
        case .finished: hasFailed ? .failed : nil
        case let state: .agent(state)
        }
    }

    /// The agent's name, or how many there are.
    private var agentName: String {
        summary.sessions == 1 ? summary.hosts.first?.name ?? "An agent" : "\(summary.sessions) agents"
    }

    /// What the branch row's line says (decision 138), in its parts.
    struct Row: Equatable {
        /// Who, as the agents' icons (decision 161), and with nothing said,
        /// what they're doing, as in `✻ Working`. A request to allow
        /// something says so, as in `◎ Approval required:`.
        var lead: AgentWords
        /// What leads in a narrow column, once the words have given way: the
        /// icons alone, or how many agents.
        var short: AgentWords
        /// What the agent said, which the light runs through while it works.
        var words: String?
        /// What another session in the worktree is doing, after a dot, as in
        /// `✻ Working`.
        var doing: AgentWords?
    }

    /// What the branch row's line says (decision 138): who, then what they're
    /// doing, as in `✻` and `Run the test suite`, or `◎ Approval required:`
    /// and `git push`. The agent's icon says who (decision 161), and the
    /// mark, the light in the words and their color say the rest, so the
    /// icon stands alone before the words, except that a request to allow
    /// something says so. Two agents in the same state have both icons, as in
    /// `✻ ◎ Working:`, and more are counted, as in `3 agents are working`. An
    /// agent that hasn't said anything has its state after its icon, as in
    /// `✻ Working`.
    ///
    /// `short` is what leads in a narrow column, once the words have given way:
    /// the icon alone, or `2 agents`. When another session in the worktree is
    /// doing something else, the line says so after a dot, as in `git push ·
    /// ✻ Working`. How long is in the tooltip and the popover.
    func row() -> Row {
        let lead = agents.first
        let single = summary.sessions == 1
        let icons: [Icon]?
        let named: String
        if single, let host = lead?.host {
            (icons, named) = ([host.icon], host.name)
        } else if summary.sessions == 2, summary.hosts.count == 2 {
            (icons, named) = (summary.hosts.map(\.icon), summary.hosts.map(\.name).joined(separator: " and "))
        } else {
            (icons, named) = (nil, single ? "An agent" : "\(summary.sessions) agents")
        }
        let words: String
        switch summary.state {
        case .working: words = "Working"
        case .waiting(.permission): words = "Approval required"
        case .waiting(.question): words = "Waiting for you"
        case .finished: words = hasFailed ? "Stopped with an error" : "Finished"
        }
        let spoken = Self.spoken(named, summary.state, single: single, hasFailed: hasFailed)
        let state = icons.map { AgentWords(icons: $0, words: words, spoken: spoken) } ?? AgentWords(spoken)
        let short = icons.map { AgentWords(icons: $0, words: "", spoken: named) } ?? AgentWords(single ? named : "\(summary.sessions) agents")

        // The most urgent of the others, which the line doesn't speak for.
        let others = agents.count - summary.sessions
        let doing = others > 0 ? Self.doing(agents[summary.sessions]) : nil

        guard let activity = lead?.activity else {
            return Row(lead: state, short: short, words: nil, doing: doing)
        }
        // The words alone would read as something it's doing, not something
        // to allow.
        let asksToAllow = summary.state == .waiting(.permission)
        let who: AgentWords
        if let icons, !asksToAllow {
            who = AgentWords(icons: icons, words: single ? "" : words + ":", spoken: single ? named + ":" : spoken + ":")
        } else {
            who = AgentWords(icons: state.icons, words: state.words + ":", spoken: state.spoken + ":")
        }
        // A count, unlike the icons, needs the colon before the words.
        return Row(lead: who, short: icons == nil ? AgentWords(short.words + ":") : short, words: activity, doing: doing)
    }

    /// What the line says with the agents' names, for VoiceOver, as in
    /// `Claude Code is working` or `Claude Code and Codex need approval`.
    private static func spoken(_ who: String, _ state: AgentSummary.State, single: Bool, hasFailed: Bool) -> String {
        switch state {
        case .working: single ? "\(who) is working" : "\(who) are working"
        case .waiting(.permission): single ? "\(who) needs approval" : "\(who) need approval"
        case .waiting(.question): single ? "\(who) is waiting for you" : "\(who) are waiting for you"
        case .finished: hasFailed ? "\(who) stopped with an error" : "\(who) finished"
        }
    }

    /// What another session is doing, after its agent's icon, as in
    /// `✻ Working`.
    private static func doing(_ agent: WorktreeAgent) -> AgentWords {
        AgentWords(icons: [agent.host.icon], words: state(of: agent.phase), spoken: agent.host.name + " " + stateWords(of: agent.phase))
    }

    /// What one session is doing, after its agent's name, as in "is working".
    private static func stateWords(of phase: AgentPhase) -> String {
        switch phase {
        case .working, .idle: "is working"
        case .waiting(.permission): "needs approval"
        case .waiting(.question): "is waiting for you"
        case .finished(failed: false): "finished"
        case .finished(failed: true): "stopped with an error"
        }
    }

    /// The tooltip, which is the mark's from decision 47, as in "Claude Code
    /// is working: Run the test suite, for 6 minutes", and what VoiceOver
    /// reads.
    func help(now: Date) -> String {
        hasFailed ? "\(agentName) stopped with an error" : summary.help(now: now)
    }

    // MARK: The popover's sections

    /// The mark of one session in the popover.
    static func mark(of phase: AgentPhase) -> Mark {
        switch phase {
        case .waiting(let reason): .agent(.waiting(reason))
        case .finished(let failed): failed ? .failed : .finished
        case .working, .idle: .agent(.working)
        }
    }

    /// What one session is doing, in a word or two, for its section.
    static func state(of phase: AgentPhase) -> String {
        switch phase {
        case .working, .idle: "Working"
        case .waiting(.permission): "Approval required"
        case .waiting(.question): "Waiting for you"
        case .finished(failed: false): "Finished"
        case .finished(failed: true): "Stopped with an error"
        }
    }

    /// How long one session has been working or waiting, from a minute on,
    /// as in "6 min". A finished one says nothing.
    static func time(of agent: WorktreeAgent, now: Date) -> String? {
        if case .finished = agent.phase { return nil }
        let minutes = AgentSummary.minutes(from: agent.since, to: now)
        return minutes > 0 ? AgentSummary.shortDuration(minutes: minutes) : nil
    }

    /// One session's whole line, under its name: what it's doing or wants
    /// allowed, or the first line of its reply.
    static func detail(of agent: WorktreeAgent) -> String? {
        if agent.phase == .finished(failed: true) { return agent.activity ?? "The agent's turn failed." }
        return agent.activity
    }

    /// The moments the popover's times change, which are those of every
    /// session that's working or waiting.
    var minutes: WholeMinutes {
        WholeMinutes(since: agents.compactMap { agent in
            if case .finished = agent.phase { nil } else { agent.since }
        })
    }
}
