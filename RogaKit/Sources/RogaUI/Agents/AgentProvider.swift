import AgentEngine
import AgentHooks
import Foundation
import GitRunner
import Observation
import RepositoryEngine

/// Finds the agents' command-line tools, installs Roga's hooks in them, and
/// says how to run them to write a commit message (decision 41), along with
/// the agents someone added as commands, and whether Roga uses agents at all
/// (decision 89).
///
/// There's one for the whole app, like `GitProvider`, because the agents
/// belong to the Mac rather than to a repository. It starts once git is
/// ready, since it runs the agents with the same environment and the same
/// login shell's `PATH` as git, and it follows what people choose in
/// Settings through UserDefaults.
@MainActor @Observable
public final class AgentProvider {
    /// What the hooks' button offers for an agent, and what a failure was
    /// trying to do.
    enum HookAction: Hashable {
        case install
        case remove
    }

    /// What Install or Remove is doing for an agent, while it does it, or how
    /// it failed.
    enum HookWork: Equatable {
        case installing
        case removing
        /// What failed, and how, in the agent's own words.
        case failed(HookAction, String)

        /// How it failed, in the agent's own words, when it did.
        var failure: String? {
            if case .failed(_, let words) = self { words } else { nil }
        }
    }

    /// Turning the jj workspaces plugin on or off, while it runs, or how it
    /// last failed (decision 166).
    enum WorkspacesWork: Equatable {
        case turningOn
        case turningOff
        /// Which way it was turning, the main folder of the repository it
        /// failed in, or nil when adding or removing the marketplace failed,
        /// and what Claude Code said.
        case failed(turningOn: Bool, folder: String?, words: String)

        var isWorking: Bool {
            self == .turningOn || self == .turningOff
        }
    }

    /// When an agent's hooks last reached Roga, and from which folder.
    struct Heard: Equatable {
        var date: Date
        var cwd: String?
    }

    /// Roga's folder in Application Support, where the plugin, the launcher
    /// and the hooks' socket live.
    let supportFolder: URL
    /// The `roga` helper inside the running app, which the launcher runs, or
    /// nil when this build has none.
    let helperPath: String?

    /// The programs that run the agents, once git is ready.
    private(set) var programs: Programs?
    /// What installs and checks Roga's hooks, once git is ready.
    private(set) var installer: HookInstaller?
    /// What looking for each agent came to. An agent is absent while Roga is
    /// still looking for it.
    private(set) var lookups: [AgentKind: AgentLookup] = [:]
    /// Every copy of each agent that Roga found, which setup and Settings
    /// list. An agent is absent until Roga has looked for it once, and what
    /// it found stays while it looks again.
    private(set) var surveys: [AgentKind: AgentSurvey] = [:]
    /// What's chosen for each agent, kept current as UserDefaults changes.
    private(set) var settings: [AgentKind: AgentSettings]
    /// The model Codex uses by default, from the top of its `config.toml`,
    /// which pickers show as "Default · <model>". Roga only reads that file.
    private(set) var codexDefaultModel: String?
    /// The MCP servers in Codex's `config.toml`, which Generate turns off,
    /// as Roga last read them.
    private(set) var codexMCPServers: [String] = []
    /// Whether each found agent runs Roga's hooks. An agent is absent while
    /// Roga checks, and while it isn't found.
    private(set) var hookStatus: [AgentKind: HookStatus] = [:]
    /// Install or Remove under way for an agent, or how it last failed.
    ///
    /// A failure belongs to the app rather than to the dialog or the Settings
    /// sheet that ran the commands, so every window's Settings shows it under
    /// the agent's hooks for as long as it applies. It goes once the agent's
    /// status no longer offers the action that failed, as when someone put it
    /// right in Terminal: a failed install once the hooks read installed, and
    /// a failed remove once they read not installed. It goes too when Look
    /// Again starts afresh. The status read right after the failure never
    /// sends it away, so that it can be read whatever that status says.
    private(set) var hookWork: [AgentKind: HookWork] = [:]
    /// Why the plugin's files couldn't be written when this copy of Roga
    /// took the hooks' socket, if they couldn't, which leaves Install with
    /// nothing to install.
    private(set) var pluginFilesError: String?
    /// Whether this copy of Roga holds the hooks' socket, which makes it the
    /// copy that writes the launcher.
    @ObservationIgnored private var pointsTheHooksHere = false
    /// Whether Roga uses agents: while it doesn't, it doesn't look for them,
    /// and has none to run (decision 89).
    private(set) var usesAgents: Bool
    /// The default agent as stored, whether or not Roga can run it.
    ///
    /// Like `customAgents`, it's read from the defaults once, as the provider
    /// starts. From then on the provider is what changes it, and it writes
    /// each change to the defaults without reading it back (decision 123).
    private(set) var defaultChoice: AgentID?
    /// The agents someone added as commands, in the order they were added.
    private(set) var customAgents: [CustomAgent]
    /// The main folders of the open repositories that jj shares, which the
    /// repository list keeps current. Claude Code's worktrees in them become
    /// jj workspaces while `makesJJWorkspaces` is on (decisions 160 and 166).
    private(set) var jjRepositories: [String] = []
    /// The ones of `jjRepositories` where the workspaces plugin is on, as
    /// their `.claude/settings.local.json` last said.
    private(set) var workspacesOn: Set<String> = []
    /// Whether Roga found a jj it runs, or nil while it looks.
    private(set) var jjFound: Bool?
    /// Whether Claude Code's worktrees become jj workspaces in the
    /// repositories jj shares, which Settings' switch turns on or off
    /// (decision 166). Like the default agent, it's read once, as the
    /// provider starts, and only the provider writes it.
    private(set) var makesJJWorkspaces: Bool
    /// Turning the workspaces plugin on or off, or how that last failed.
    private(set) var workspacesWork: WorkspacesWork?
    /// The latest turning on or off of the workspaces plugin. Each waits for
    /// the one before it, so that two never run at once.
    @ObservationIgnored private(set) var workspacesTask: Task<Void, Never>?

    @ObservationIgnored private let defaults: UserDefaults
    /// Looking for the jj Roga runs, which the launcher hands to the worktree
    /// hooks. It's nil without one, and then the workspaces plugin is never
    /// turned on.
    @ObservationIgnored private var jjLookup: Task<String?, Never>?
    /// Codex's folder, for tests, or nil for `CODEX_HOME` or `~/.codex`.
    @ObservationIgnored private let codexHome: String?
    /// Where to look after `PATH`, for tests, or nil for each agent's own
    /// well-known places.
    @ObservationIgnored private let wellKnown: [AgentKind: [String]]?
    @ObservationIgnored private var git: Git?
    /// Which look and which status check is the latest for each agent, so an
    /// older one that finishes later doesn't replace what it found.
    @ObservationIgnored private var lookGeneration: [AgentKind: Int] = [:]
    @ObservationIgnored private var statusGeneration: [AgentKind: Int] = [:]
    @ObservationIgnored private var defaultsObserver: (any NSObjectProtocol)?
    /// Which programs `showsPath` said need their path, since views ask as
    /// they draw. A look starts it again.
    @ObservationIgnored private var pathIsShown: [String: Bool] = [:]
    /// The commands Install shows for each agent in a preview. A preview has
    /// no installer, so that Install and the status checks never run a real
    /// agent from Xcode's canvas, and these stand in for its commands.
    @ObservationIgnored private var shownInstallCommands: [AgentKind: [ProgramCommand]] = [:]

    /// - Parameters:
    ///   - supportFolder: Roga's folder in Application Support, which is
    ///     `standardSupportFolder` in the app.
    ///   - helperPath: The helper inside the app, `bundledHelperPath`, or nil
    ///     when there's none, in which case Roga doesn't write the plugin.
    public convenience init(supportFolder: URL, helperPath: String?, defaults: UserDefaults = .standard) {
        self.init(supportFolder: supportFolder, helperPath: helperPath, defaults: defaults, codexHome: nil, wellKnown: nil)
    }

    /// The same, with Codex's folder and the places to look after `PATH`
    /// chosen, so tests never find or touch the real agents.
    init(supportFolder: URL, helperPath: String?, defaults: UserDefaults, codexHome: String?, wellKnown: [AgentKind: [String]]?) {
        self.supportFolder = supportFolder
        self.helperPath = helperPath
        self.defaults = defaults
        self.codexHome = codexHome
        self.wellKnown = wellKnown
        AgentPreferences.migrate(defaults)
        settings = Self.readSettings(from: defaults)
        usesAgents = AgentPreferences.usesAgents(in: defaults)
        defaultChoice = AgentPreferences.defaultAgent(in: defaults)
        customAgents = AgentPreferences.customAgents(in: defaults)
        makesJJWorkspaces = AgentPreferences.makesJJWorkspaces(in: defaults)
        defaultsObserver = DefaultsChanges.observe { [weak self] in
            self?.reloadSettings()
        }
    }

    isolated deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    /// Roga's folder in Application Support, named after this copy's bundle
    /// ID the way `HookSocket` names it, so that a copy for trying things out
    /// hears only from its own hooks.
    public static var standardSupportFolder: URL {
        HookSocket.supportFolder(bundleIdentifier: Bundle.main.bundleIdentifier ?? HookSocket.defaultBundleIdentifier)
    }

    /// The helper inside the running app, or nil when this build doesn't have
    /// one, such as a development build from before the helper's target.
    public static var bundledHelperPath: String? {
        let path = Bundle.main.bundleURL.appending(path: "Contents/Helpers/roga").path(percentEncoded: false)
        return ExecutableSearch.isExecutableFile(path) ? path : nil
    }

    // MARK: Starting and looking

    /// Starts once git is ready: writes the plugin's files and the launcher
    /// if this copy of Roga hears the hooks and there's a helper to point the
    /// launcher at, finds both agents while Roga uses them, then asks each
    /// one found whether it runs Roga's hooks. Calling it again does nothing.
    func start(git: Git) {
        guard self.git == nil else { return }
        self.git = git
        let programs = Programs(sharingWith: git)
        self.programs = programs
        let installer = HookInstaller(programs: programs, supportFolder: supportFolder, codexHome: codexHome)
        self.installer = installer
        let writesFiles = pointsTheHooksHere
        let helperPath = helperPath
        let jjLookup = Task { () -> String? in
            guard case .found(let jj) = await JJ.find(searchPath: git.installation.searchPath, programs: programs) else { return nil }
            return jj.executable
        }
        self.jjLookup = jjLookup
        Task {
            jjFound = await jjLookup.value != nil
        }
        Task {
            if writesFiles, let helperPath {
                pluginFilesError = await Self.writeFiles(installer, helperPath: helperPath, git: git.installation.executable, jj: await jjLookup.value)
            }
            if usesAgents { look(for: AgentKind.allCases) }
        }
    }

    /// Turns agents on or off for the whole app (decision 89). Turning them
    /// on looks for them, if Roga hasn't yet.
    func setUsesAgents(_ isOn: Bool) {
        defaults.set(isOn, forKey: AgentPreferences.usesAgentsKey)
        usesAgents = isOn
        if isOn { lookIfNotYet() }
    }

    /// Looks for the agents unless Roga has already, as setup does when it
    /// asks about them with agents turned off.
    func lookIfNotYet() {
        let unlooked = AgentKind.allCases.filter { lookGeneration[$0] == nil }
        if !unlooked.isEmpty { look(for: unlooked) }
    }

    /// Points the launcher, and so the hooks, at this copy's helper, because
    /// this copy of Roga holds the hooks' socket. The agent monitor calls it
    /// each time it takes the socket: at launch, or when Try Again takes it
    /// over from a copy that has quit.
    ///
    /// Every copy with the same bundle ID shares the support folder and its
    /// launcher, as a build from Xcode does with the copy in Applications,
    /// or a copy opened from a disk image. If each wrote the launcher as it
    /// started, a copy that couldn't take the socket would point the hooks at
    /// its own helper, and once that copy went away, the launcher would run
    /// nothing, and the copy that listens would hear nothing more.
    func pointTheHooksHere() {
        pointsTheHooksHere = true
        // Before git is ready, `start` writes them.
        guard let installer, let helperPath, let git else { return }
        let jjLookup = jjLookup
        Task {
            pluginFilesError = await Self.writeFiles(installer, helperPath: helperPath, git: git.installation.executable, jj: await jjLookup?.value)
        }
    }

    /// Whether Roga is still looking for any agent, which it is too before
    /// git is ready.
    var isLooking: Bool {
        AgentKind.allCases.contains { lookups[$0] == nil }
    }

    /// Looks for the agents again, and then checks their hooks again, as
    /// Look Again in Settings does after someone installs or updates one.
    /// It starts afresh, so how Install or Remove last failed goes too.
    func lookAgain() {
        for (kind, work) in hookWork where work.failure != nil {
            hookWork[kind] = nil
        }
        look(for: AgentKind.allCases)
    }

    /// The copy of an agent that Roga runs, once it has found one it can use.
    func installation(_ kind: AgentKind) -> AgentInstallation? {
        if case .found(let installation)? = lookups[kind] { installation } else { nil }
    }

    private func look(for kinds: [AgentKind]) {
        guard let git, let programs else { return }
        for kind in kinds {
            let generation = (lookGeneration[kind] ?? 0) + 1
            lookGeneration[kind] = generation
            statusGeneration[kind, default: 0] += 1
            lookups[kind] = nil
            hookStatus[kind] = nil
            // Someone may have installed or moved a program since.
            pathIsShown = [:]
            let program = settings[kind]?.program
            let searchPath = git.installation.searchPath
            let wellKnown = wellKnown.map { $0[kind] ?? [] }
            let codexConfiguration = kind == .codex ? installer.map(Self.codexConfigurationFile) : nil
            Task {
                // Every copy is asked for its version, so that the menus can
                // list them, and the one Roga runs comes out of that list
                // unless someone chose a program that isn't on it.
                let survey = await AgentInstallation.survey(kind, searchPath: searchPath, programs: programs, wellKnown: wellKnown)
                var lookup = Self.lookup(kind, program: program, in: survey)
                if lookup == nil {
                    lookup = await AgentInstallation.locate(kind, configuredPath: program, searchPath: searchPath, programs: programs, wellKnown: wellKnown)
                }
                var text: String?
                if let codexConfiguration { text = await Self.read(codexConfiguration) }
                guard lookGeneration[kind] == generation else { return }
                surveys[kind] = survey
                lookups[kind] = lookup
                if kind == .codex {
                    codexDefaultModel = text.flatMap(Self.codexDefaultModel(inConfiguration:))
                    let servers = text.map(CodexConfiguration.mcpServers(in:)) ?? []
                    if servers != codexMCPServers { codexMCPServers = servers }
                }
                refreshHookStatus(kind)
            }
        }
    }

    // MARK: What's chosen

    /// The agents Roga found and can run, in `AgentKind.allCases` order.
    var foundAgents: [AgentKind] {
        AgentKind.allCases.filter { installation($0) != nil }
    }

    /// Every agent Roga can run while it uses agents: the ones it found, then
    /// the custom ones.
    var availableAgents: [AgentID] {
        guard usesAgents else { return [] }
        return foundAgents.map(AgentID.known) + customAgents.map { .custom($0.id) }
    }

    /// The agent Generate, Resolve and Fix run, or nil while Roga uses no
    /// agents or has none to run: the one chosen while Roga can run it, and
    /// otherwise the first it can.
    var defaultAgent: AgentID? {
        let available = availableAgents
        if let defaultChoice, available.contains(defaultChoice) { return defaultChoice }
        return available.first
    }

    /// Makes `id` the default agent from now on.
    func setDefaultAgent(_ id: AgentID) {
        defaults.set(id.stored, forKey: AgentPreferences.defaultAgentKey)
        defaultChoice = id
    }

    /// What an agent is called, or nil for a custom agent that's gone.
    func named(_ id: AgentID) -> NamedAgent? {
        switch id {
        case .known(let kind): return NamedAgent(kind)
        case .custom(let customID):
            guard let custom = customAgents.first(where: { $0.id == customID }) else { return nil }
            return NamedAgent(id: id, name: custom.shownName, shortName: custom.shownName)
        }
    }

    /// The custom agent with this ID, while it's there.
    func customAgent(_ id: UUID) -> CustomAgent? {
        customAgents.first { $0.id == id }
    }

    /// Adds an agent that runs a command, and returns it.
    @discardableResult
    func addCustomAgent(name: String, command: String) -> CustomAgent {
        let custom = CustomAgent(name: name.trimmingCharacters(in: .whitespacesAndNewlines), command: command.trimmingCharacters(in: .whitespacesAndNewlines))
        customAgents.append(custom)
        AgentPreferences.setCustomAgents(customAgents, in: defaults)
        return custom
    }

    /// Stores a custom agent's new name or command.
    func updateCustomAgent(_ custom: CustomAgent) {
        guard let index = customAgents.firstIndex(where: { $0.id == custom.id }), customAgents[index] != custom else { return }
        customAgents[index] = custom
        AgentPreferences.setCustomAgents(customAgents, in: defaults)
    }

    /// Deletes a custom agent. While it was the default, the first agent Roga
    /// can run is the default instead.
    func deleteCustomAgent(_ id: UUID) {
        customAgents.removeAll { $0.id == id }
        AgentPreferences.setCustomAgents(customAgents, in: defaults)
        if defaultChoice == .custom(id) {
            defaults.removeObject(forKey: AgentPreferences.defaultAgentKey)
            defaultChoice = nil
        }
    }

    /// How to run an agent, whether or not it's the default, so that Settings
    /// can test it: Claude Code or Codex once Roga has found it, with what's
    /// chosen for it, or a custom agent's command.
    func commitMessageAgent(_ id: AgentID) -> CommitMessageAgent? {
        switch id {
        case .known(let kind): commitMessageAgent(kind)
        case .custom(let customID): customAgent(customID)?.agent
        }
    }

    /// How to run Claude Code or Codex once Roga has found it, with what's
    /// chosen for it.
    func commitMessageAgent(_ kind: AgentKind) -> CommitMessageAgent? {
        guard let installation = installation(kind) else { return nil }
        let settings = settings[kind] ?? AgentSettings.read(kind, from: defaults)
        return CommitMessageAgent(
            kind: kind,
            executable: installation.executable,
            model: settings.model.isEmpty ? nil : settings.model,
            effort: settings.effort.isEmpty ? nil : settings.effort,
            mcpServers: kind == .codex ? codexMCPServers : [],
            codexConfigurationFile: kind == .codex ? installer.map(Self.codexConfigurationFile) : nil
        )
    }

    /// Everything a run of Generate, Resolve or Fix needs, with `id` or the
    /// default agent, or nil when that agent can't be run, or while Roga uses
    /// no agents.
    func generation(with id: AgentID? = nil) -> GenerationSetup? {
        guard usesAgents, let id = id ?? defaultAgent, availableAgents.contains(id),
              let agent = commitMessageAgent(id), let programs
        else { return nil }
        return GenerationSetup(
            id: id,
            agent: agent,
            programs: programs,
            style: AgentPreferences.instructions(in: defaults),
            matchesStyle: AgentPreferences.matchesStyle(in: defaults),
            label: GenerationSetup.label(agent.name, model: agent.model ?? ""),
            showsPath: agent.executable.map(showsPath) ?? false
        )
    }

    /// Whether a command block has to show a program by its path, because its
    /// name alone, typed in a terminal, would run another copy or nothing, as
    /// for the Codex inside the ChatGPT app.
    func showsPath(_ executable: String) -> Bool {
        if let known = pathIsShown[executable] { return known }
        guard let git else { return true }
        let name = (executable as NSString).lastPathComponent
        let first = ExecutableSearch.candidates(named: [name], searchPath: git.installation.searchPath, wellKnown: []).first
        let shows = first.map(ExecutableSearch.realPath) != ExecutableSearch.realPath(executable)
        pathIsShown[executable] = shows
        return shows
    }

    /// Reads what's chosen again. A program that changed means looking for
    /// that agent again, so Settings doesn't have to ask.
    ///
    /// It doesn't read the default agent or the custom agents again. Nothing
    /// else in Roga writes them, and the defaults only say when something in
    /// this process changed them, so a read could only give back what the
    /// provider holds already. Under load, a read once gave back something
    /// older instead, from before the provider's last writes, and taking it
    /// undid a rename and a delete (decision 123).
    func reloadSettings() {
        let uses = AgentPreferences.usesAgents(in: defaults)
        if uses != usesAgents {
            usesAgents = uses
            if uses { lookIfNotYet() }
        }
        let read = Self.readSettings(from: defaults)
        guard read != settings else { return }
        let changedPrograms = AgentKind.allCases.filter { read[$0]?.program != settings[$0]?.program }
        settings = read
        for kind in changedPrograms {
            // A copy Roga already asked for its version needs no new look,
            // so choosing one from a menu shows at once.
            if let survey = surveys[kind], let lookup = Self.lookup(kind, program: read[kind]?.program, in: survey) {
                lookGeneration[kind, default: 0] += 1
                pathIsShown = [:]
                lookups[kind] = lookup
                refreshHookStatus(kind)
            } else {
                look(for: [kind])
            }
        }
    }

    /// What looking for an agent comes to, from the copies Roga already
    /// asked: the one Roga would pick when nobody chose a program, and the
    /// chosen one when it's among them. It's nil for a chosen program that
    /// isn't, which has to be asked for its version.
    nonisolated static func lookup(_ kind: AgentKind, program: String?, in survey: AgentSurvey) -> AgentLookup? {
        guard let program else { return survey.lookup }
        guard let copy = survey.copies.first(where: { $0.executable == program }) else { return nil }
        if let skipped = copy.skipped { return .configuredUnusable(skipped) }
        guard let version = copy.version else { return nil }
        return .found(AgentInstallation(kind: kind, executable: program, version: version))
    }

    private static func readSettings(from defaults: UserDefaults) -> [AgentKind: AgentSettings] {
        Dictionary(uniqueKeysWithValues: AgentKind.allCases.map { ($0, AgentSettings.read($0, from: defaults)) })
    }

    // MARK: Hooks

    /// The exact commands Install runs for an agent (decision 29), or nil
    /// while Roga hasn't found it.
    func installCommands(_ kind: AgentKind) -> [ProgramCommand]? {
        if let commands = shownInstallCommands[kind] { return commands }
        guard let installer, let installation = installation(kind) else { return nil }
        return installer.installCommands(kind, executable: installation.executable)
    }

    /// The exact commands Remove runs for an agent, or nil while Roga hasn't
    /// found it. Claude Code keeps the `roga` marketplace while the jj
    /// workspaces switch is on, because that plugin comes from it too
    /// (decision 166).
    func removeCommands(_ kind: AgentKind) -> [ProgramCommand]? {
        guard let installer, let installation = installation(kind) else { return nil }
        return installer.removeCommands(kind, executable: installation.executable, keepingMarketplace: keepsMarketplace(kind))
    }

    /// Installs Roga's hooks in each agent in turn, going on to the next when
    /// one fails, and then checks each one's hooks again.
    ///
    /// - Returns: Whether every install worked. One that didn't leaves
    ///   `hookWork` failed, in the agent's own words.
    @discardableResult
    func installHooks(_ kinds: [AgentKind]) async -> Bool {
        await work(.install, on: kinds) { installer, kind, executable in
            try await installer.install(kind, executable: executable)
        }
    }

    /// Removes Roga's hooks from an agent, and then checks its hooks again.
    /// The jj workspaces switch keeps what it turned on (decision 166).
    @discardableResult
    func removeHooks(_ kind: AgentKind) async -> Bool {
        let keepsMarketplace = keepsMarketplace(kind)
        return await work(.remove, on: [kind]) { installer, kind, executable in
            try await installer.remove(kind, executable: executable, keepingMarketplace: keepsMarketplace)
        }
    }

    /// Whether removing an agent's hooks leaves the `roga` marketplace, which
    /// Claude Code's does while the jj workspaces switch is on.
    private func keepsMarketplace(_ kind: AgentKind) -> Bool {
        kind == .claude && makesJJWorkspaces
    }

    // MARK: jj workspaces

    /// Why the jj workspaces switch can't be used: it needs Claude Code, jj,
    /// and the helper that the worktree hooks run.
    enum WorkspacesBlock: Equatable {
        case noClaudeCode
        case noJJ
        case noHelper
    }

    /// Why the jj workspaces switch can't be used now, or nil when it can,
    /// which it is too while Roga still looks for Claude Code or jj.
    var workspacesBlock: WorkspacesBlock? {
        if lookups[.claude] != nil, installation(.claude) == nil { return .noClaudeCode }
        if jjFound == false { return .noJJ }
        if helperPath == nil { return .noHelper }
        return nil
    }

    /// The repositories where turning the switch on turns the workspaces
    /// plugin on: those that jj shares where it isn't on yet, while Roga has
    /// a jj to run.
    var workspacesToTurnOn: [String] {
        guard jjFound == true else { return [] }
        return jjRepositories.filter { !workspacesOn.contains($0) }
    }

    /// Takes the open repositories that jj shares, by their main folders,
    /// from the repository list, then reads where the workspaces plugin is on.
    func setJJRepositories(_ folders: [String]) {
        guard folders != jjRepositories else { return }
        jjRepositories = folders
        readWorkspaces()
    }

    /// Turns the jj workspaces switch on or off (decision 166), and then
    /// turns the workspaces plugin on in each open repository that jj
    /// shares, or off in each where Roga turned it on.
    func setMakesJJWorkspaces(_ isOn: Bool) {
        defaults.set(isOn, forKey: AgentPreferences.makesJJWorkspacesKey)
        makesJJWorkspaces = isOn
        applyJJWorkspaces()
    }

    /// Does what the switch says, as it does when it's flipped, and as Try
    /// Again does after a failure. It waits for what the switch did before,
    /// and goes by the switch as it is when its turn comes, so that flipping
    /// it on and off quickly doesn't install and then uninstall.
    func applyJJWorkspaces() {
        afterWorkspacesWork { [self] in
            if makesJJWorkspaces {
                await turnOnJJWorkspaces()
            } else {
                await turnOffJJWorkspaces()
            }
        }
    }

    /// Runs `work` once the work on the workspaces plugin before it is done.
    private func afterWorkspacesWork(_ work: @escaping @MainActor () async -> Void) {
        let previous = workspacesTask
        workspacesTask = Task {
            await previous?.value
            await work()
        }
    }

    /// Turns the workspaces plugin on in each open repository that jj shares,
    /// and notes them all as ones Roga turned it on in, including any where
    /// someone had turned it off by hand, since the switch asks for all of
    /// them.
    private func turnOnJJWorkspaces() async {
        workspacesWork = nil
        guard workspacesBlock == nil, let installer, let executable = installation(.claude)?.executable else { return }
        remember(jjRepositories)
        let folders = workspacesToTurnOn
        guard !folders.isEmpty else { return }
        await runWorkspaces(turningOn: true) {
            try await installer.turnOnWorkspaces(in: folders, executable: executable)
        }
    }

    /// Turns the workspaces plugin off in every repository Roga turned it on
    /// in that still has it, open or not, and in each open one that has it.
    /// Removes the `roga` marketplace too while Claude Code doesn't have
    /// Roga's status hooks, so that nothing of Roga's stays in it. Workspaces
    /// the plugin made stay where they are.
    private func turnOffJJWorkspaces() async {
        workspacesWork = nil
        guard let installer, let executable = installation(.claude)?.executable else { return }
        let remembered = defaults.stringArray(forKey: AgentPreferences.jjWorkspacesKey) ?? []
        let candidates = jjRepositories + remembered.filter { !jjRepositories.contains($0) }
        let on = await HookInstaller.workspacesAreOn(in: candidates)
        let folders = candidates.filter { on.contains($0) }
        let removesMarketplace = hookStatus[.claude] == .notInstalled
        if !folders.isEmpty || removesMarketplace {
            let worked = await runWorkspaces(turningOn: false) {
                try await installer.turnOffWorkspaces(in: folders, executable: executable, removingMarketplace: removesMarketplace)
            }
            // What failed stays noted, so that Try Again finds it.
            guard worked else { return }
        }
        defaults.removeObject(forKey: AgentPreferences.jjWorkspacesKey)
    }

    /// Runs commands that turn the workspaces plugin on or off, saying so in
    /// `workspacesWork` while they run and how they failed if they did, then
    /// reads where it's on again.
    @discardableResult
    private func runWorkspaces(turningOn: Bool, _ run: () async throws -> Void) async -> Bool {
        workspacesWork = turningOn ? .turningOn : .turningOff
        var worked = true
        do {
            try await run()
            workspacesWork = nil
        } catch let error as HookInstallError {
            workspacesWork = .failed(turningOn: turningOn, folder: error.command.directory, words: error.message)
            worked = false
        } catch {
            workspacesWork = .failed(turningOn: turningOn, folder: nil, words: "Claude Code didn't finish.")
            worked = false
        }
        readWorkspaces()
        return worked
    }

    /// Reads where the workspaces plugin is on, then, while the switch is
    /// on, turns it on in any repository that jj shares and that Roga hasn't
    /// turned it on in before. That's how a repository added later, or one
    /// that starts using jj, gets it. Roga never turns it on twice in the
    /// same repository by itself, so where someone turned it off by hand, it
    /// stays off until the switch is turned off and on again.
    private func readWorkspaces() {
        let folders = jjRepositories
        let jjLookup = jjLookup
        Task {
            jjFound = await jjLookup?.value != nil
            let on = await HookInstaller.workspacesAreOn(in: folders)
            guard folders == jjRepositories else { return }
            workspacesOn = on
            turnOnWorkspacesInNewRepositories()
        }
    }

    private func turnOnWorkspacesInNewRepositories() {
        guard usesAgents, makesJJWorkspaces, workspacesBlock == nil, workspacesWork?.isWorking != true,
              let installer, let executable = installation(.claude)?.executable
        else { return }
        let remembered = Set(defaults.stringArray(forKey: AgentPreferences.jjWorkspacesKey) ?? [])
        let new = workspacesToTurnOn.filter { !remembered.contains($0) }
        guard !new.isEmpty else { return }
        remember(new)
        afterWorkspacesWork { [self] in
            // The switch may have gone off while this waited.
            guard makesJJWorkspaces else { return }
            await runWorkspaces(turningOn: true) {
                try await installer.turnOnWorkspaces(in: new, executable: executable)
            }
        }
    }

    /// Notes the repositories where Roga turned the workspaces plugin on.
    private func remember(_ folders: [String]) {
        guard !folders.isEmpty else { return }
        let remembered = defaults.stringArray(forKey: AgentPreferences.jjWorkspacesKey) ?? []
        defaults.set(remembered + folders.filter { !remembered.contains($0) }, forKey: AgentPreferences.jjWorkspacesKey)
    }

    private func work(
        _ action: HookAction,
        on kinds: [AgentKind],
        _ run: @Sendable (HookInstaller, AgentKind, String) async throws -> Void
    ) async -> Bool {
        guard let installer else { return false }
        var succeeded = true
        for kind in kinds {
            guard let executable = installation(kind)?.executable else {
                hookWork[kind] = .failed(action, "Can't find \(kind.name).")
                succeeded = false
                continue
            }
            hookWork[kind] = action == .install ? .installing : .removing
            do {
                try await run(installer, kind, executable)
                hookWork[kind] = nil
            } catch let error as HookInstallError {
                hookWork[kind] = .failed(action, error.message)
                succeeded = false
            } catch {
                hookWork[kind] = .failed(action, action == .remove ? "Hook removal failed." : "Hook installation failed.")
                succeeded = false
            }
            // Each agent is asked as soon as its own commands are done, and
            // not after the others', so that it doesn't go on reading as it
            // did before while they run. A part of the commands may have
            // worked, so the status that comes next can read installed after
            // an install failed. The failure stays all the same, until a
            // later status shows it no longer applies.
            refreshHookStatus(kind, keepingFailure: true)
        }
        return succeeded
    }

    /// Asks each found agent again whether it runs Roga's hooks.
    func refreshHookStatus() {
        for kind in AgentKind.withHooks { refreshHookStatus(kind) }
    }

    /// - Parameter keepingFailure: Whether the status read keeps how Install
    ///   or Remove failed even if it no longer offers that action, as it does
    ///   right after the failure.
    private func refreshHookStatus(_ kind: AgentKind, keepingFailure: Bool = false) {
        statusGeneration[kind, default: 0] += 1
        let generation = statusGeneration[kind] ?? 0
        // OpenCode has no hooks of Roga's to ask about (decision 164).
        guard kind.installsHooks else { return }
        // Before git is ready there's nothing to ask with, and no status to
        // clear, since only asking sets one. A preview's statuses stay.
        guard let installer else { return }
        guard let installation = installation(kind) else {
            hookStatus[kind] = nil
            return
        }
        hookStatus[kind] = nil
        Task {
            let status = await installer.status(kind, executable: installation.executable)
            guard statusGeneration[kind] == generation else { return }
            hookStatus[kind] = status
            if !keepingFailure, case .failed(let action, _)? = hookWork[kind], Self.offeredAction(status, for: kind) != action {
                hookWork[kind] = nil
            }
            // Once Roga has found Claude Code, the switch can turn the
            // workspaces plugin on in repositories that opened before.
            if kind == .claude { readWorkspaces() }
        }
    }

    /// What the hooks' button offers in an agent with this status: Install
    /// where this copy's hooks aren't there, and Remove where they are, even
    /// if they don't run. Claude Code takes over another copy's hooks when it
    /// installs this one's, while Codex refuses until they're removed.
    static func offeredAction(_ status: HookStatus, for kind: AgentKind) -> HookAction {
        switch status {
        case .notInstalled, .unknown: .install
        case .installed, .needsTrust, .disabled: .remove
        case .anotherCopy: kind == .claude ? .install : .remove
        }
    }

    // MARK: Files

    /// Writes the plugin and the launcher, away from the main actor, and says
    /// why it couldn't.
    @concurrent
    private static func writeFiles(_ installer: HookInstaller, helperPath: String, git: String, jj: String?) async -> String? {
        do {
            try installer.writeFiles(helperPath: helperPath, git: git, jj: jj)
            return nil
        } catch {
            return "Couldn't write the hooks' files in \(installer.pluginsFolder.path(percentEncoded: false)): \(error.localizedDescription)"
        }
    }

    /// Codex's `config.toml`, in the folder the installer uses for Codex.
    private static func codexConfigurationFile(_ installer: HookInstaller) -> String {
        installer.codexHome + "/config.toml"
    }

    /// A small text file's contents, read away from the main actor, or nil
    /// when it can't be read.
    @concurrent
    private static func read(_ path: String) async -> String? {
        try? String(contentsOfFile: path, encoding: .utf8)
    }

    /// The model in a Codex `config.toml`: its top-level `model = "…"`, before
    /// the first table. Roga doesn't parse TOML any further than that.

    nonisolated static func codexDefaultModel(inConfiguration text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") { return nil }
            guard trimmed.hasPrefix("model"), let equals = trimmed.firstIndex(of: "=") else { continue }
            guard trimmed[..<equals].trimmingCharacters(in: .whitespaces) == "model" else { continue }
            var value = trimmed[trimmed.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if let comment = value.range(of: " #") { value = String(value[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces) }
            guard value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote else { return nil }
            let model = String(value.dropFirst().dropLast())
            return model.isEmpty ? nil : model
        }
        return nil
    }

    // MARK: Tests

    /// Puts the provider in a state, for tests and previews of what views show
    /// in it, without finding or running anything.
    ///
    /// - Parameter installCommands: The commands Install shows for each
    ///   agent, which previews pass since they have no installer.
    func setStateForTests(
        lookups: [AgentKind: AgentLookup]? = nil,
        surveys: [AgentKind: AgentSurvey]? = nil,
        hookStatus: [AgentKind: HookStatus]? = nil,
        hookWork: [AgentKind: HookWork]? = nil,
        codexDefaultModel: String?? = nil,
        codexMCPServers: [String]? = nil,
        programs: Programs?? = nil,
        installCommands: [AgentKind: [ProgramCommand]]? = nil,
        jjFound: Bool?? = nil,
        makesJJWorkspaces: Bool? = nil,
        workspacesWork: WorkspacesWork?? = nil
    ) {
        if let jjFound { self.jjFound = jjFound }
        if let makesJJWorkspaces { self.makesJJWorkspaces = makesJJWorkspaces }
        if let workspacesWork { self.workspacesWork = workspacesWork }
        if let installCommands { shownInstallCommands = installCommands }
        if let codexMCPServers { self.codexMCPServers = codexMCPServers }
        if let lookups { self.lookups = lookups }
        if let surveys { self.surveys = surveys }
        if let hookStatus { self.hookStatus = hookStatus }
        if let hookWork { self.hookWork = hookWork }
        if let codexDefaultModel { self.codexDefaultModel = codexDefaultModel }
        if let programs { self.programs = programs }
    }
}

/// Everything one run of Generate, Resolve or Fix needs (decisions 41 and 89).
struct GenerationSetup: Sendable {
    var id: AgentID
    var agent: CommitMessageAgent
    var programs: Programs
    /// The instructions for the message's style, which are Roga's own unless
    /// someone edited them.
    var style: String
    /// Whether to send the repository's recent subjects.
    var matchesStyle: Bool
    /// The agent and its model, as in "Claude Code · haiku", or the agent's
    /// name alone when the model is its own default.
    var label: String
    /// Whether command blocks show the program by its path, because its name
    /// wouldn't find it.
    var showsPath = false

    /// Which agent runs and what it's called, for what the run shows after.
    var named: NamedAgent {
        NamedAgent(id: id, name: agent.name, shortName: agent.shortName)
    }

    /// Generate's command, as a command block shows it: a line that says where
    /// the staged changes go, since the command reads them from standard input,
    /// and then the command. A custom agent reads its instructions there too.
    func terminal(worktree: String, hasDraft: Bool) -> [TerminalLine] {
        terminal(for: .generate(hasDraft: hasDraft), worktree: worktree)
    }

    /// The exact command the run starts, for the popover and the Commit page
    /// to show (decision 29).
    func command(worktree: String, hasDraft: Bool, kind: CommitMessageInput.Kind = .staged) -> ProgramCommand {
        CommitMessageCommand.command(for: agent, worktree: worktree, style: style, hasDraft: hasDraft, kind: kind)
    }

    static func label(_ name: String, model: String) -> String {
        model.isEmpty ? name : "\(name) · \(AgentKind.modelName(model))"
    }
}
