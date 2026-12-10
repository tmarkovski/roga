import AgentEngine
import Foundation
import GitRunner
import IconUI

/// What setup's screens say, from what Roga found and what was answered,
/// kept apart from the views so that tests can check every case.
enum SetupWords {
    /// Names joined the way a sentence lists them: "A", "A and B", "A, B and
    /// C". Joined by hand rather than with a list format, which would follow
    /// the Mac's language while the rest of Roga is in English.
    static func and(_ names: [String]) -> String {
        names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "") : names.first ?? ""
    }

    // MARK: Looking

    /// One thing Roga looks at, on the Looking screen.
    struct Look: Equatable, Identifiable {
        enum State: Equatable {
            /// Not started, because it waits for something before it.
            case waiting
            case looking
            case found
            /// Looked, and there's nothing Roga can use, in amber.
            case missing
        }

        var name: String
        /// The agent's icon before its name (decision 165).
        var icon: Icon?
        var state: State
        var detail: String

        var id: String { name }
    }

    /// What the login shell's `PATH` row says.
    static func pathLook(_ searchPath: (path: String, fromLoginShell: Bool)?, shell: String) -> Look {
        guard let searchPath else { return Look(name: "Shell PATH", state: .looking, detail: "Reading from \(shellName(shell))…") }
        let detail = searchPath.fromLoginShell
            ? "From your \(shellName(shell)) login shell"
            : "Couldn't read the login shell's PATH. Using Roga's PATH."
        return Look(name: "Shell PATH", state: .found, detail: detail)
    }

    /// A shell's name, from its path, as in zsh.
    static func shellName(_ shell: String) -> String {
        (shell as NSString).lastPathComponent
    }

    /// What git's row says.
    static func gitLook(state: GitProvider.State, survey: GitSurvey?, isLooking: Bool, hasPath: Bool) -> Look {
        guard hasPath else { return Look(name: "Git", state: .waiting, detail: "") }
        guard !isLooking, let survey else { return Look(name: "Git", state: .looking, detail: "Looking…") }
        let found = count(survey.copies.count, "found")
        switch state {
        case .ready(let git):
            let source = ProgramSource.of(git.installation.executable, developerToolsFolder: survey.developerToolsFolder)
            return Look(name: "Git", state: .found, detail: "\(found) · \(git.installation.version) \(source.phrase)")
        case .failed, .locating:
            let detail = survey.copies.isEmpty ? "None found" : "\(found), none compatible"
            return Look(name: "Git", state: .missing, detail: detail)
        }
    }

    /// What an agent's row says. An agent Roga didn't find isn't a problem,
    /// so it reads as found out rather than as missing.
    static func agentLook(_ kind: AgentKind, lookup: AgentLookup?, survey: AgentSurvey?, hasGit: Bool, gitFailed: Bool) -> Look {
        guard hasGit else {
            return Look(name: kind.name, icon: kind.icon, state: .waiting, detail: gitFailed ? "Waiting for Git" : "")
        }
        guard let lookup else { return Look(name: kind.name, icon: kind.icon, state: .looking, detail: "Looking…") }
        let found = count(survey?.copies.count ?? 1, "found")
        switch lookup {
        case .found(let installation):
            return Look(name: kind.name, icon: kind.icon, state: .found, detail: "\(found) · \(installation.version)")
        case .notFound:
            return Look(name: kind.name, icon: kind.icon, state: .found, detail: "Not found")
        case .unusable, .configuredUnusable, .configuredMissing:
            return Look(name: kind.name, icon: kind.icon, state: .missing, detail: "\(found), none compatible")
        }
    }

    /// What Roga found for signing commits and adding keys to GitHub
    /// (decision 108): the program for each format, and gh.
    struct SigningTools: Equatable {
        struct Tool: Equatable {
            var isFound: Bool
            var version: String?
        }

        var ssh: Tool
        var gnuPG: Tool
        /// Whether `gpgsm`, which signs with X.509, came with GnuPG.
        var hasGPGSM: Bool
        var gitHubCLI: Tool
    }

    /// The rows for signing tools, after the agents'. Like an agent, a tool
    /// Roga didn't find isn't a problem, so it reads as found out, and each
    /// row says what Roga would use it for. The popover and Settings look
    /// again each time, so this is only what's so now.
    static func signingLooks(_ tools: SigningTools?, hasGit: Bool, gitFailed: Bool) -> [Look] {
        let names = ["SSH", "GnuPG", "GitHub CLI"]
        guard hasGit else {
            return names.map { Look(name: $0, state: .waiting, detail: gitFailed ? "Waiting for Git" : "") }
        }
        guard let tools else { return names.map { Look(name: $0, state: .looking, detail: "Looking…") } }
        func look(_ name: String, _ tool: SigningTools.Tool, use: String, missing: String) -> Look {
            guard tool.isFound else { return Look(name: name, state: .found, detail: "Not found · \(missing)") }
            return Look(name: name, state: .found, detail: [tool.version, use].compactMap { $0 }.joined(separator: " · "))
        }
        return [
            look("SSH", tools.ssh, use: "for signing commits with SSH", missing: "can't sign with SSH"),
            look(
                "GnuPG",
                tools.gnuPG,
                use: tools.hasGPGSM ? "for signing with OpenPGP and X.509" : "for signing commits with OpenPGP",
                missing: "only needed to sign with OpenPGP"
            ),
            look("GitHub CLI", tools.gitHubCLI, use: "for adding signing keys to GitHub", missing: "optional, for adding keys to GitHub"),
        ]
    }

    private static func count(_ number: Int, _ word: String) -> String {
        "\(number) \(word)"
    }

    // MARK: Git

    /// The heading names the version and leaves where the Git is from to its
    /// row, so that it's one line whichever Git it is.
    static func gitHeading(_ installation: GitInstallation) -> String {
        "Git \(installation.version) is ready"
    }

    static let gitSub = "Roga uses your Mac's Git installation and settings. Git \(minimumGit) or later is required."

    /// The oldest git Roga runs, as people say it: 2.45.
    static var minimumGit: String {
        "\(GitVersion.minimumSupported.major).\(GitVersion.minimumSupported.minor)"
    }

    /// Under git's row: how many gits there are and which one Roga
    /// recommends, and what the terminal runs when Roga can't use it.
    static func gitNote(_ survey: GitSurvey, home: String = NSHomeDirectory()) -> [String] {
        guard let recommended = survey.recommended else { return [] }
        var lines: [String] = []
        if survey.copies.count == 1 {
            lines.append("Found one Git installation.")
        } else {
            let which = ProgramSource.isInPath(recommended.executable, searchPath: survey.searchPath)
                ? "the first compatible version in your PATH"
                : "a compatible version outside your PATH"
            lines.append("Found \(survey.copies.count) Git installations. Selected \(which).")
        }
        if let first = survey.copies.first(where: { $0.executable == survey.firstInPath }), !first.isUsable {
            let source = ProgramSource.of(first.executable, developerToolsFolder: survey.developerToolsFolder, home: home)
            if let version = first.version {
                lines.append("Your terminal uses Git \(version.major).\(version.minor) \(source.phrase), which is too old.")
            } else {
                lines.append("Couldn't read the version of the Git installation your terminal uses \(source.phrase).")
            }
        }
        return lines
    }

    /// What the screen says when Roga can't use any git it found.
    struct NoGit: Equatable {
        var heading: String
        var sub: String
        /// What the dark button does, before the command it runs, or nil
        /// when there's nothing to install.
        var say: String?
        var note: String
        /// Whether the dark button installs the Command Line Tools. When it
        /// doesn't, Look Again is the dark one.
        var offersTools: Bool
    }

    static func noGit(found: Int, developerToolsMissing: Bool) -> NoGit {
        let foundWords = switch found {
        case 0: "Couldn't find Git."
        case 1: "The Git installation on this Mac is incompatible."
        default: "None of the detected Git installations are compatible."
        }
        if developerToolsMissing {
            return NoGit(
                heading: "Roga needs Git \(minimumGit) or newer",
                sub: "\(foundWords) Install Apple's Command Line Tools to get Git.",
                say: "opens Apple's installer using this command:",
                note: "Homebrew Git is also supported. Install Git or select an existing installation, then Rescan.",
                offersTools: true
            )
        }
        return NoGit(
            heading: "Roga needs Git \(minimumGit) or newer",
            sub: foundWords,
            say: nil,
            note: "Install a compatible Git version with Homebrew or select an existing installation, then Rescan.",
            offersTools: false
        )
    }

    // MARK: Agents

    static let agentsSub = "Generate commit messages, resolve conflicts and fix Git errors with a coding agent, and see what your agents are doing in the sidebar."
    static let noAgentsHeading = "No coding agents found"
    static let noAgentsSub = "No Claude Code, Codex or OpenCode installations were detected in PATH or standard installation locations. Agents are optional and can be configured later in Settings › Agents."

    /// The question, which names the agents Roga found: they're used
    /// together or not at all (decision 89).
    static func agentsHeading(found: [AgentKind]) -> String {
        guard !found.isEmpty else { return noAgentsHeading }
        return "Use \(and(found.map(\.name))) in Roga?"
    }

    /// The agent Generate, Resolve and Fix would run: the default Settings
    /// keeps, while Roga found it, and otherwise the first Roga found.
    static func defaultAgent(found: [AgentKind], agents: AgentProvider) -> AgentKind? {
        if case .known(let kind)? = agents.defaultChoice, found.contains(kind) { return kind }
        return found.first
    }

    /// Under the agents' rows, which one is the default and where it changes.
    static func defaultNote(_ kind: AgentKind?) -> String {
        guard let kind else { return "You can change this later in Settings › Agents." }
        return "\(kind.name) is the default. You can change this later in Settings › Agents."
    }

    /// Under the agents' rows: how many copies of each Roga found, when any
    /// has more than one, since that's what the menus are for.
    static func copiesHint(_ counts: [(kind: AgentKind, copies: Int)]) -> String? {
        guard counts.contains(where: { $0.copies > 1 }) else { return nil }
        let words = counts.map { count in
            "\(count.kind.name) (\(count.copies))"
        }
        let menu = counts.count > 1 ? "each agent's menu" : "the agent's menu"
        return "Found \(and(words)). Choose a version from \(menu)."
    }

    // MARK: Hooks

    static let hooksHeading = "Agent status"
    static let hooksSub = "Install hooks to show working, waiting and finished states beside each worktree in the sidebar."
    static let hooksInstalled = "The roga-hooks plugin is installed. Manage hooks in Settings › Agents."
    static let noHelper = "Couldn't find the helper needed to install hooks."
    /// What the Hooks screen says about OpenCode, which needs none.
    static let openCodeRow = HookRow(status: "No hooks needed", mark: .ok, notes: [openCodeStatus])
    static let openCodeStatus = "Roga reads OpenCode's sessions from its server."

    /// What an agent's row on the Hooks screen says.
    struct HookRow: Equatable {
        enum Mark: Equatable {
            case none
            case spinner
            case ok
            case warn
        }

        var status: String
        var mark = Mark.none
        /// Gray lines under the name.
        var notes: [String] = []
        /// What failed, in the agent's own words, in red.
        var problems: [String] = []
        /// Whether the row offers Check Again, for something only the
        /// person can put right, in the agent.
        var checksAgain = false

        /// All of it in words, for VoiceOver.
        var spoken: String {
            ([status + "."] + notes + problems).joined(separator: " ")
        }
    }

    static func hookRow(_ kind: AgentKind, status: HookStatus?, work: AgentProvider.HookWork?) -> HookRow {
        var row: HookRow
        switch status {
        case nil:
            row = HookRow(status: "Checking…", mark: .spinner)
        case .notInstalled?:
            row = HookRow(status: "Not installed")
            if kind == .codex { row.notes = ["Codex will ask you to approve the hooks before running them."] }
        case .installed?:
            let works = switch kind {
            case .claude: "Active in new sessions."
            case .codex: "Codex trusts Roga's hooks."
            case .opencode: Self.openCodeStatus
            }
            row = HookRow(status: "Installed", mark: .ok, notes: [works])
        case .needsTrust?:
            row = HookRow(
                status: "Approval required",
                mark: .warn,
                notes: ["Codex won't run a new hook until you trust it. Run /hooks in Codex, or use Review hooks in the Codex app."],
                checksAgain: true
            )
        case .disabled?:
            row = HookRow(
                status: "Disabled in \(kind.name)",
                mark: .warn,
                notes: ["Enable the installed plugin in \(kind.name), then check again."],
                checksAgain: true
            )
        case .anotherCopy(let folder)?:
            let fix = switch kind {
            case .claude: "Install Hooks to use this copy instead."
            case .codex, .opencode: "Remove hooks from that copy of Roga first; Codex supports one installation."
            }
            row = HookRow(
                status: "Installed by another copy of Roga",
                mark: .warn,
                notes: ["\(kind.name) is using hooks installed by the copy of Roga at \(AgentSummaries.abbreviated(folder)). \(fix)"],
                checksAgain: kind == .codex
            )
        case .unknown(let words)?:
            row = HookRow(status: "Status unavailable", mark: .warn, notes: [AgentSummaries.sentence(words)], checksAgain: true)
        }
        switch work {
        case .installing?:
            row = HookRow(status: "Installing…", mark: .spinner)
        case .removing?:
            row = HookRow(status: "Removing…", mark: .spinner)
        case .failed(_, let words)?:
            row.problems = [words]
        case nil:
            break
        }
        return row
    }

    /// Where the Hooks screen is, which decides what it says and its buttons.
    enum HooksPhase: Equatable {
        /// Roga is still asking the agents whether they have its hooks.
        case checking
        /// There's something to install, in these agents.
        case pending([AgentKind])
        case installing
        /// Nothing left to install, or nothing Roga can install.
        case done
    }

    /// - Parameters:
    ///   - usable: The agents in use, in order.
    ///   - canInstall: Whether this copy of Roga has the helper its hooks run.
    static func hooksPhase(
        usable: [AgentKind],
        status: [AgentKind: HookStatus],
        work: [AgentKind: AgentProvider.HookWork],
        canInstall: Bool
    ) -> HooksPhase {
        if usable.contains(where: { work[$0] == .installing }) { return .installing }
        if usable.contains(where: { status[$0] == nil }) { return .checking }
        let toInstall = usable.filter { kind in
            status[kind].map { AgentProvider.offeredAction($0, for: kind) == .install } ?? false
        }
        return toInstall.isEmpty || !canInstall ? .done : .pending(toInstall)
    }

    // MARK: Ready

    /// A line of What you chose on the Ready screen.
    struct Chosen: Equatable {
        enum Mark: Equatable {
            case ok
            case warn
            /// Not used, or not installed, which is fine too.
            case off
        }

        var mark: Mark
        var value: String
        /// A gray line under the value, or a path.
        var detail: String?
        var detailIsPath = false

        /// All of it in words, for VoiceOver.
        var spoken: String {
            [value, detail].compactMap(\.self).joined(separator: ". ")
        }
    }

    static func chosenGit(_ installation: GitInstallation?, developerToolsFolder: String?, home: String = NSHomeDirectory()) -> Chosen {
        guard let installation else {
            return Chosen(mark: .warn, value: "No compatible installation", detail: "Requires Git \(minimumGit) or later.")
        }
        let source = ProgramSource.of(installation.executable, developerToolsFolder: developerToolsFolder, home: home)
        return Chosen(
            mark: .ok,
            value: "Git \(installation.version) \(source.phrase)",
            detail: ProgramSource.abbreviated(installation.executable, home: home),
            detailIsPath: true
        )
    }

    /// - Parameters:
    ///   - found: The agents Roga found, each with the version it would run.
    ///   - usable: The ones in use, which is all of them or none.
    ///   - defaultAgent: The one Generate, Resolve and Fix run.
    static func chosenAgents(found: [(kind: AgentKind, version: String)], usable: [AgentKind], defaultAgent: AgentKind?) -> Chosen {
        guard !found.isEmpty else {
            return Chosen(mark: .off, value: "None found", detail: "Claude Code, Codex and OpenCode aren't installed.")
        }
        guard !usable.isEmpty else {
            return Chosen(mark: .off, value: "Not used", detail: "Agent commands and the Generate button are hidden.")
        }
        let names = found.filter { usable.contains($0.kind) }.map { "\($0.kind.name) \($0.version)" }
        return Chosen(mark: .ok, value: and(names), detail: defaultAgent.map { "\($0.name) is the default." })
    }

    /// What the hooks came to in the agents in use: where they're installed,
    /// where they wait to be trusted, and where they aren't.
    static func chosenHooks(usable: [AgentKind], status: [AgentKind: HookStatus]) -> Chosen {
        var installed: [String] = []
        var waiting: [String] = []
        var missing: [String] = []
        for kind in usable where kind.installsHooks {
            switch status[kind] {
            case .installed?: installed.append(kind.name)
            case .needsTrust?: waiting.append(kind.name)
            default: missing.append(kind.name)
            }
        }
        guard !installed.isEmpty || !waiting.isEmpty else {
            return Chosen(mark: .off, value: "Not installed", detail: "Agent status updates are disabled.")
        }
        var details: [String] = []
        if !waiting.isEmpty {
            details.append(installed.isEmpty && waiting.count == 1
                ? "Hook approval required."
                : "Hook approval required in \(and(waiting)).")
        }
        if !missing.isEmpty { details.append("Not installed in \(and(missing)).") }
        return Chosen(
            mark: waiting.isEmpty ? .ok : .warn,
            value: "Installed in \(and(installed + waiting))",
            detail: details.isEmpty ? nil : details.joined(separator: " ")
        )
    }
}
