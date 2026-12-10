import AgentEngine
import Foundation
import GitRunner
import Testing
@testable import RogaUI

/// Finding the agents, writing the plugin, and what Generate would run, with
/// fake `claude` and `codex` programs in a `PATH` of their own, a temporary
/// support folder and Codex folder, and defaults of the test's own.
@Suite(.timeLimit(.minutes(1)))
struct AgentProviderTests {
    let bin: String
    let support: String
    let codexHome: String
    let log: String
    let defaults: UserDefaults
    let defaultsName: String

    init() throws {
        let folder = try AgentTestSupport.folder()
        bin = folder + "/bin"
        support = folder + "/support"
        codexHome = folder + "/codex"
        log = folder + "/runs.log"
        try FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: codexHome, withIntermediateDirectories: true)
        (defaults, defaultsName) = AgentTestSupport.defaults()
    }

    private func clean() {
        AgentTestSupport.remove(defaults, named: defaultsName)
    }

    /// A provider with both fake agents, started and done looking, that keeps
    /// its settings in the test's defaults, or in `defaults` when that's
    /// given.
    private func started(helperPath: String? = nil, claudeBody: String = "", defaults: UserDefaults? = nil) async throws -> AgentProvider {
        try AgentTestSupport.claude(in: bin, log: log, body: claudeBody)
        try AgentTestSupport.codex(in: bin, log: log)
        let provider = AgentTestSupport.provider(support: support, helperPath: helperPath, defaults: defaults ?? self.defaults, codexHome: codexHome)
        provider.start(git: try await AgentTestSupport.git(searchPath: bin))
        #expect(await AgentTestSupport.eventually { !provider.isLooking && provider.hookStatus.count == 2 })
        return provider
    }

    @Test func findsBothAgentsInThePath() async throws {
        defer { clean() }
        let provider = try await started()
        #expect(provider.installation(.claude)?.executable == bin + "/claude")
        #expect(provider.installation(.claude)?.version == AgentVersion(major: 2, minor: 1, patch: 290))
        #expect(provider.installation(.codex)?.executable == bin + "/codex")
        #expect(provider.foundAgents == [.claude, .codex])
        #expect(provider.defaultChoice == nil)
        #expect(provider.defaultAgent == .known(.claude))
        #expect(provider.hookStatus == [.claude: .notInstalled, .codex: .notInstalled])
        #expect(provider.programs != nil)
        // Both were asked about their plugins, Codex in its own folder.
        let asked = AgentTestSupport.runs(in: log)
        #expect(asked.filter { $0 == ["plugin", "list", "--json"] }.count == 1)
        #expect(asked.filter { $0 == ["plugin", "list", "--json", "--marketplace", "roga"] }.count == 1)
    }

    @Test func anAgentThatIsntThereIsNotFound() async throws {
        defer { clean() }
        try AgentTestSupport.claude(in: bin, log: log)
        let provider = AgentTestSupport.provider(support: support, defaults: defaults, codexHome: codexHome)
        #expect(provider.isLooking)
        provider.start(git: try await AgentTestSupport.git(searchPath: bin))
        #expect(await AgentTestSupport.eventually { !provider.isLooking })
        #expect(provider.lookups[.codex] == .notFound)
        #expect(provider.installation(.codex) == nil)
        #expect(provider.installCommands(.codex) == nil)
        #expect(provider.foundAgents == [.claude])
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.claude] != nil })
        #expect(provider.hookStatus[.codex] == nil)
    }

    @Test func writesThePluginOnlyWhenThereIsAHelper() async throws {
        defer { clean() }
        let helper = try AgentTestSupport.script("exit 0", named: "roga", in: bin)
        let provider = try await started(helperPath: helper)
        let manager = FileManager.default
        // Only the copy of Roga that hears the hooks writes them.
        #expect(!manager.fileExists(atPath: support + "/bin/roga-hook"))
        provider.pointTheHooksHere()
        #expect(await AgentTestSupport.eventually { manager.isExecutableFile(atPath: support + "/bin/roga-hook") })
        #expect(manager.fileExists(atPath: support + "/plugins/.claude-plugin/marketplace.json"))
        #expect(manager.fileExists(atPath: support + "/plugins/roga-hooks/hooks/hooks.json"))
        #expect(manager.fileExists(atPath: support + "/plugins/roga-hooks/hooks/codex.json"))
        let launcher = try String(contentsOfFile: support + "/bin/roga-hook", encoding: .utf8)
        #expect(launcher.contains(helper))
    }

    @Test func writesThePluginOnceGitIsReadyWhenItAlreadyHearsTheHooks() async throws {
        defer { clean() }
        let helper = try AgentTestSupport.script("exit 0", named: "roga", in: bin)
        try AgentTestSupport.claude(in: bin, log: log)
        let provider = AgentTestSupport.provider(support: support, helperPath: helper, defaults: defaults, codexHome: codexHome)
        provider.pointTheHooksHere()
        #expect(!FileManager.default.fileExists(atPath: support + "/bin/roga-hook"))
        provider.start(git: try await AgentTestSupport.git(searchPath: bin))
        #expect(await AgentTestSupport.eventually { FileManager.default.isExecutableFile(atPath: support + "/bin/roga-hook") })
    }

    @Test func writesNothingWithoutAHelper() async throws {
        defer { clean() }
        let provider = try await started()
        provider.pointTheHooksHere()
        try await Task.sleep(for: .milliseconds(100))
        #expect(provider.helperPath == nil)
        #expect(!FileManager.default.fileExists(atPath: support + "/plugins"))
        #expect(!FileManager.default.fileExists(atPath: support + "/bin"))
        #expect(provider.pluginFilesError == nil)
    }

    @Test func onlyTheCopyThatHearsTheHooksPointsTheLauncherAtItself() async throws {
        defer { clean() }
        // Two copies of Roga with the same bundle ID, such as a build from
        // Xcode and the copy in Applications, share the support folder.
        try AgentTestSupport.claude(in: bin, log: log)
        let folder = (bin as NSString).deletingLastPathComponent
        let heardByA = folder + "/heard-by-a"
        let helperA = try AgentTestSupport.script("/bin/cat > /dev/null; echo \"$@\" >> '\(heardByA)'", named: "roga", in: try AgentTestSupport.folder())
        let helperB = try AgentTestSupport.script("/bin/cat > /dev/null", named: "roga", in: try AgentTestSupport.folder())
        let git = try await AgentTestSupport.git(searchPath: bin)
        let supportURL = URL(filePath: support, directoryHint: .isDirectory)
        let launcher = support + "/bin/roga-hook"

        let a = AgentTestSupport.provider(support: support, helperPath: helperA, defaults: defaults, codexHome: codexHome)
        let monitorA = AgentMonitor(supportFolder: supportURL, checkInterval: nil)
        a.start(git: git)
        monitorA.start(agents: a)
        defer { monitorA.stop() }
        #expect(monitorA.listening == .listening)
        #expect(await AgentTestSupport.eventually { (try? String(contentsOfFile: launcher, encoding: .utf8))?.contains(helperA) == true })

        // The second copy can't take the socket, so it leaves the launcher
        // pointing at the copy that can.
        let (defaultsB, defaultsBName) = AgentTestSupport.defaults()
        defer { AgentTestSupport.remove(defaultsB, named: defaultsBName) }
        let b = AgentTestSupport.provider(support: support, helperPath: helperB, defaults: defaultsB, codexHome: codexHome)
        let monitorB = AgentMonitor(supportFolder: supportURL, checkInterval: nil)
        b.start(git: git)
        monitorB.start(agents: b)
        defer { monitorB.stop() }
        #expect(monitorB.listening == .anotherCopy)
        #expect(await AgentTestSupport.eventually { !b.isLooking })
        try await Task.sleep(for: .milliseconds(100))
        #expect(try String(contentsOfFile: launcher, encoding: .utf8).contains(helperA))
        // A hook still reaches the copy that listens.
        let programs = Programs(searchPath: bin)
        let result = try await programs.run(ProgramCommand(launcher, ["hook", "--host", "claude", "--event", "Stop"]), input: Array("{}".utf8))
        #expect(result.succeeded)
        #expect(FileManager.default.fileExists(atPath: heardByA))

        // Once the first copy quits, Try Again in the second takes the
        // socket, and the launcher with it.
        monitorA.stop()
        #expect(await AgentTestSupport.eventually {
            monitorB.start(agents: b)
            return monitorB.listening == .listening
        })
        #expect(await AgentTestSupport.eventually { (try? String(contentsOfFile: launcher, encoding: .utf8))?.contains(helperB) == true })
    }

    @Test func theDefaultAgentRunsForEveryAction() async throws {
        defer { clean() }
        let provider = try await started()
        provider.setDefaultAgent(.known(.codex))
        #expect(defaults.string(forKey: AgentPreferences.defaultAgentKey) == "codex")
        #expect(provider.defaultAgent == .known(.codex))
        #expect(provider.generation()?.id == .known(.codex))
        // Generate With can still run the other agent it found.
        #expect(provider.generation(with: .known(.claude))?.id == .known(.claude))
    }

    @Test func turningAgentsOffLeavesNothingToRun() async throws {
        defer { clean() }
        let provider = try await started()
        provider.setUsesAgents(false)
        #expect(defaults.object(forKey: AgentPreferences.usesAgentsKey) as? Bool == false)
        #expect(provider.availableAgents.isEmpty)
        #expect(provider.defaultAgent == nil)
        #expect(provider.generation() == nil)
        #expect(provider.generation(with: .known(.claude)) == nil)
        provider.setUsesAgents(true)
        #expect(provider.defaultAgent == .known(.claude))
    }

    @Test func doesntLookForAgentsWhileTheyreOff() async throws {
        defer { clean() }
        try AgentTestSupport.claude(in: bin, log: log)
        defaults.set(false, forKey: AgentPreferences.usesAgentsKey)
        let provider = AgentTestSupport.provider(support: support, defaults: defaults, codexHome: codexHome)
        provider.start(git: try await AgentTestSupport.git(searchPath: bin))
        try await Task.sleep(for: .milliseconds(200))
        #expect(provider.lookups.isEmpty)
        // Turning them on looks.
        provider.setUsesAgents(true)
        #expect(await AgentTestSupport.eventually { !provider.isLooking })
        #expect(provider.foundAgents == [.claude])
    }

    @Test func aDefaultThatIsntFoundGivesWayToTheFirstThatIs() async throws {
        defer { clean() }
        try AgentTestSupport.claude(in: bin, log: log)
        defaults.set("codex", forKey: AgentPreferences.defaultAgentKey)
        let provider = AgentTestSupport.provider(support: support, defaults: defaults, codexHome: codexHome)
        provider.start(git: try await AgentTestSupport.git(searchPath: bin))
        #expect(await AgentTestSupport.eventually { !provider.isLooking })
        #expect(provider.foundAgents == [.claude])
        // What was chosen stays, for when Codex is back.
        #expect(provider.defaultChoice == .known(.codex))
        #expect(provider.defaultAgent == .known(.claude))
        #expect(provider.generation()?.id == .known(.claude))
    }

    @Test func customAgentsCanBeTheDefaultUntilTheyreDeleted() async throws {
        defer { clean() }
        let provider = try await started()
        let ollama = provider.addCustomAgent(name: "Ollama", command: "ollama run qwen2.5-coder:7b")
        #expect(provider.availableAgents == [.known(.claude), .known(.codex), .custom(ollama.id)])
        #expect(AgentPreferences.customAgents(in: defaults) == [ollama])
        provider.setDefaultAgent(.custom(ollama.id))
        let setup = try #require(provider.generation())
        #expect(setup.agent == CommitMessageAgent(name: "Ollama", command: "ollama run qwen2.5-coder:7b"))
        #expect(setup.label == "Ollama")

        var renamed = ollama
        renamed.name = "Qwen"
        provider.updateCustomAgent(renamed)
        #expect(provider.named(.custom(ollama.id))?.name == "Qwen")

        provider.deleteCustomAgent(ollama.id)
        #expect(provider.customAgents.isEmpty)
        #expect(defaults.object(forKey: AgentPreferences.defaultAgentKey) == nil)
        #expect(provider.defaultAgent == .known(.claude))
    }

    /// On a loaded runner, the defaults once read back the custom agents as
    /// they were before the provider's last writes, and the provider took
    /// that over what it held, which undid a rename and then a delete. Here
    /// the defaults keep reading back the agent as it was added, and no
    /// default agent, from just after it was added.
    @Test func keepsWhatItWroteWhenTheDefaultsReadBackSomethingOlder() async throws {
        defer { clean() }
        let lagging = try #require(AgentTestSupport.Lagging(suiteName: defaultsName))
        let provider = try await started(defaults: lagging)
        let ollama = provider.addCustomAgent(name: "Ollama", command: "ollama run qwen2.5-coder:7b")
        lagging.fallBehind(on: [AgentPreferences.customAgentsKey, AgentPreferences.defaultAgentKey])
        #expect(AgentPreferences.customAgents(in: lagging) == [ollama])

        provider.setDefaultAgent(.custom(ollama.id))
        var renamed = ollama
        renamed.name = "Qwen"
        provider.updateCustomAgent(renamed)
        #expect(provider.named(.custom(ollama.id))?.name == "Qwen")
        #expect(provider.defaultAgent == .custom(ollama.id))
        // A change to another setting reads the defaults again.
        lagging.set("o5-mini", forKey: AgentPreferences.modelKey(.codex))
        #expect(provider.named(.custom(ollama.id))?.name == "Qwen")
        #expect(provider.defaultAgent == .custom(ollama.id))

        provider.deleteCustomAgent(ollama.id)
        lagging.set("o5", forKey: AgentPreferences.modelKey(.codex))
        #expect(provider.customAgents.isEmpty)
        #expect(provider.defaultAgent == .known(.claude))
        // What's stored is what the provider wrote.
        #expect(AgentPreferences.customAgents(in: defaults).isEmpty)
        #expect(defaults.object(forKey: AgentPreferences.defaultAgentKey) == nil)
    }

    /// Settings and the sidebar switch agents on and off, and Settings
    /// chooses each agent's program and model, by writing the defaults
    /// themselves.
    @Test func followsChangesToTheDefaultsByItself() async throws {
        defer { clean() }
        let provider = try await started()
        defaults.set(false, forKey: AgentPreferences.usesAgentsKey)
        #expect(await AgentTestSupport.eventually { provider.defaultAgent == nil })
        defaults.set(true, forKey: AgentPreferences.usesAgentsKey)
        defaults.set("o5-mini", forKey: AgentPreferences.modelKey(.codex))
        #expect(await AgentTestSupport.eventually { provider.defaultAgent == .known(.claude) })
        #expect(provider.generation(with: .known(.codex))?.agent.model == "o5-mini")
    }

    @Test func aGenerationRunsWhatsChosen() async throws {
        defer { clean() }
        let provider = try await started()
        let setup = try #require(provider.generation())
        #expect(setup.id == .known(.claude))
        #expect(setup.label == "Claude Code · Haiku")
        #expect(setup.style == CommitMessagePrompt.defaultStyle)
        #expect(setup.matchesStyle)
        #expect(!setup.showsPath)
        #expect(setup.agent == CommitMessageAgent(kind: .claude, executable: bin + "/claude", model: "haiku", effort: "low", timeLimit: .seconds(60)))

        let command = setup.command(worktree: "/work/api", hasDraft: false)
        #expect(command.executable == bin + "/claude")
        #expect(command.directory == "/work/api")
        #expect(command.environment == ["ROGA_GENERATING": "1"])
        #expect(command.arguments.prefix(8) == ["-p", "--safe-mode", "--setting-sources", "user", "--model", "haiku", "--effort", "low"])
        #expect(command == CommitMessageCommand.command(for: setup.agent, worktree: "/work/api", style: CommitMessagePrompt.defaultStyle, hasDraft: false))
        #expect(setup.terminal(worktree: "/work/api", hasDraft: false) == [.comment("Staged diff supplied via standard input"), .program(command, showsPath: false)])
    }

    @Test func aGenerationWithTheAgentsOwnDefaults() async throws {
        defer { clean() }
        let provider = try await started()
        defaults.set("", forKey: AgentPreferences.modelKey(.claude))
        defaults.set("high", forKey: AgentPreferences.effortKey(.claude))
        defaults.set("Write in French.", forKey: AgentPreferences.instructionsKey)
        defaults.set(false, forKey: AgentPreferences.matchesStyleKey)
        provider.reloadSettings()

        let setup = try #require(provider.generation(with: .known(.claude)))
        #expect(setup.label == "Claude Code")
        #expect(setup.style == "Write in French.")
        #expect(!setup.matchesStyle)
        let command = setup.command(worktree: "/work/api", hasDraft: true)
        #expect(!command.arguments.contains("--model"))
        #expect(command.arguments.prefix(6) == ["-p", "--safe-mode", "--setting-sources", "user", "--effort", "high"])
        // The time limit is fixed (decision 89).
        #expect(command.timeout == .seconds(60))
        let prompt = try #require(command.arguments.firstIndex(of: "--system-prompt"))
        #expect(command.arguments[prompt + 1].hasSuffix("Write in French."))
        #expect(command.arguments[prompt + 2] == "--")
        #expect(command.arguments.last == CommitMessagePrompt.task(hasDraft: true))

        let codex = try #require(provider.generation(with: .known(.codex)))
        #expect(codex.label == "Codex")
        defaults.set("gpt-6-astra", forKey: AgentPreferences.modelKey(.codex))
        provider.reloadSettings()
        #expect(provider.generation(with: .known(.codex))?.label == "Codex · gpt-6-astra")
    }

    @Test func readsCodexsDefaultModelFromItsFolder() async throws {
        defer { clean() }
        try """
            # Chosen in the Codex app.
            model = "gpt-6-astra"
            model_reasoning_effort = "medium"

            [profiles.work]
            model = "something-else"
            """.write(toFile: codexHome + "/config.toml", atomically: true, encoding: .utf8)
        let provider = try await started()
        #expect(provider.codexDefaultModel == "gpt-6-astra")
        #expect(provider.installer?.codexHome == codexHome)
        #expect(provider.codexMCPServers.isEmpty)
    }

    @Test func aGenerationWithCodexTurnsOffItsMCPServers() async throws {
        defer { clean() }
        try """
            model = "gpt-6-astra"

            [mcp_servers.node_repl]
            command = "node"
            startup_timeout_sec = 120

            [mcp_servers.docs]
            url = "https://example.com/mcp"
            """.write(toFile: codexHome + "/config.toml", atomically: true, encoding: .utf8)
        let provider = try await started()
        #expect(provider.codexMCPServers == ["node_repl", "docs"])
        let setup = try #require(provider.generation(with: .known(.codex)))
        #expect(setup.agent.mcpServers == ["node_repl", "docs"])
        #expect(setup.agent.codexConfigurationFile == codexHome + "/config.toml")
        let arguments = setup.command(worktree: "/work/api", hasDraft: false).arguments
        #expect(arguments.contains("mcp_servers.node_repl.enabled=false"))
        #expect(arguments.contains("mcp_servers.docs.enabled=false"))
        // Claude Code turns its own off with --safe-mode.
        let claude = try #require(provider.generation(with: .known(.claude)))
        #expect(claude.agent.mcpServers.isEmpty && claude.agent.codexConfigurationFile == nil)
    }

    @Test func readsOnlyTheTopLevelModel() {
        #expect(AgentProvider.codexDefaultModel(inConfiguration: "model = 'o5' # the default\n") == "o5")
        #expect(AgentProvider.codexDefaultModel(inConfiguration: "model_provider = \"x\"\nmodel=\"o5\"") == "o5")
        #expect(AgentProvider.codexDefaultModel(inConfiguration: "[profiles.a]\nmodel = \"o5\"") == nil)
        #expect(AgentProvider.codexDefaultModel(inConfiguration: "model = \"\"") == nil)
        #expect(AgentProvider.codexDefaultModel(inConfiguration: "") == nil)
    }

    @Test func choosingAProgramLooksAgainByItself() async throws {
        defer { clean() }
        let provider = try await started()
        defaults.set("/nonexistent/claude", forKey: AgentPreferences.programKey(.claude))
        provider.reloadSettings()
        #expect(await AgentTestSupport.eventually { provider.lookups[.claude] != nil })
        #expect(provider.lookups[.claude] == .configuredMissing("/nonexistent/claude"))
        #expect(provider.foundAgents == [.codex])
        // Codex wasn't looked for again.
        #expect(provider.installation(.codex) != nil)
    }

    @Test func installRunsTheCommandsItShowsAndChecksAgain() async throws {
        defer { clean() }
        // Claude Code lists Roga's plugin once it has been installed.
        let installed = (bin as NSString).deletingLastPathComponent + "/installed"
        let provider = try await started(claudeBody: """
            if [ "$1" = "plugin" ] && [ "$2" = "install" ]; then : > '\(installed)'; fi
            if [ "$1" = "plugin" ] && [ "$2" = "list" ] && [ -f '\(installed)' ]; then
                echo '[{"id":"\(HookPlugin.pluginID)","enabled":true,"readFromFolder":"\(support)/plugins/\(HookPlugin.pluginName)"}]'
                exit 0
            fi
            """)
        #expect(provider.hookStatus[.claude] == .notInstalled)
        let commands = try #require(provider.installCommands(.claude))
        #expect(commands.map(\.arguments).first == ["plugin", "marketplace", "add", support + "/plugins"])
        try "".write(toFile: log, atomically: true, encoding: .utf8)

        #expect(await provider.installHooks([.claude]))
        #expect(provider.hookWork[.claude] == nil)
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.claude] == .installed })
        let runs = AgentTestSupport.runs(in: log)
        #expect(Array(runs.prefix(commands.count)) == commands.map(\.arguments))
        #expect(runs.dropFirst(commands.count).contains(["plugin", "list", "--json"]))
    }

    @Test func aFailedInstallSaysWhatTheAgentSaid() async throws {
        defer { clean() }
        let provider = try await started(claudeBody: """
            if [ "$1" = "plugin" ] && [ "$2" = "install" ]; then echo 'Plugin "roga-hooks" not found in marketplace' >&2; exit 1; fi
            """)
        #expect(!(await provider.installHooks([.claude, .codex])))
        #expect(provider.hookWork[.claude] == .failed(.install, "Plugin \"roga-hooks\" not found in marketplace"))
        // Codex went on without it.
        #expect(provider.hookWork[.codex] == nil)
    }

    /// A provider with the fake Claude Code and a fake Codex that lists Roga's
    /// plugin, trusted, while `listed` holds, and fails the command `failing`
    /// with `words`. When `recording` is given, the fake Codex records its
    /// runs in the log too, and then runs it.
    private func startedWithCodex(listed: String, failing: String, words: String, recording: String? = nil) async throws -> AgentProvider {
        let folder = (bin as NSString).deletingLastPathComponent
        try AgentTestSupport.claude(in: bin, log: log)
        try AgentTestSupport.script("""
            if [ "$1" = "--version" ]; then echo 'codex-cli 0.166.0'; exit 0; fi
            \(recording.map { AgentTestSupport.recording(to: log) + "\n" + $0 } ?? "")
            if [ "$1" = "plugin" ] && [ "$2" = "list" ]; then
                if \(listed); then
                    echo '{"installed":[{"pluginId":"\(HookPlugin.pluginID)","installed":true,"enabled":true}]}'
                else
                    echo '{"installed":[]}'
                fi
                exit 0
            fi
            if [ "$1 $2" = '\(failing)' ]; then echo '\(words)' >&2; exit 1; fi
            exit 0
            """, named: "codex", in: bin)
        try "[hooks.state.\"\(HookPlugin.pluginID):\(HookPlugin.codexHooksPath):stop:0:0\"]\ntrusted = true\n"
            .write(toFile: codexHome + "/config.toml", atomically: true, encoding: .utf8)
        let helper = try AgentTestSupport.script("exit 0", named: "roga", in: folder)
        let provider = AgentTestSupport.provider(support: support, helperPath: helper, defaults: defaults, codexHome: codexHome)
        provider.start(git: try await AgentTestSupport.git(searchPath: bin))
        #expect(await AgentTestSupport.eventually { !provider.isLooking && provider.hookStatus.count == 2 })
        return provider
    }

    @Test func aFailureOutlivesTheStatusReadRightAfterIt() async throws {
        defer { clean() }
        // The plugin is there, but adding it again fails, so the status
        // right after reads installed, which no longer offers Install.
        let provider = try await startedWithCodex(listed: "true", failing: "plugin add", words: "Error: plugin cache is locked")
        #expect(provider.hookStatus[.codex] == .installed)
        #expect(!(await provider.installHooks([.codex])))
        #expect(provider.hookWork[.codex] == .failed(.install, "Error: plugin cache is locked"))
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.codex] == .installed })
        #expect(provider.hookWork[.codex] == .failed(.install, "Error: plugin cache is locked"))
        // A later look at the status sends it away.
        provider.refreshHookStatus()
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.codex] == .installed })
        #expect(provider.hookWork[.codex] == nil)
    }

    @Test func aFailedRemoveGoesOnceTheHooksAreGone() async throws {
        defer { clean() }
        let gone = (bin as NSString).deletingLastPathComponent + "/gone"
        let provider = try await startedWithCodex(listed: "[ ! -f '\(gone)' ]", failing: "plugin remove", words: "Error: permission denied")
        #expect(!(await provider.removeHooks(.codex)))
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.codex] == .installed })
        // Still installed, so Remove is still offered, and the failure stays.
        provider.refreshHookStatus()
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.codex] == .installed })
        #expect(provider.hookWork[.codex] == .failed(.remove, "Error: permission denied"))
        // Someone removed the plugin in Terminal.
        try "".write(toFile: gone, atomically: true, encoding: .utf8)
        provider.refreshHookStatus()
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.codex] == .notInstalled })
        #expect(provider.hookWork[.codex] == nil)
    }

    @Test func lookingAgainForgetsWhatFailed() async throws {
        defer { clean() }
        let provider = try await startedWithCodex(listed: "false", failing: "plugin add", words: "Error: plugin cache is locked")
        #expect(!(await provider.installHooks([.codex])))
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.codex] == .notInstalled })
        provider.refreshHookStatus()
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.codex] == .notInstalled })
        // Not installed still offers Install, so the failure stays until
        // someone looks again.
        #expect(provider.hookWork[.codex] == .failed(.install, "Error: plugin cache is locked"))
        provider.lookAgain()
        #expect(provider.hookWork[.codex] == nil)
    }

    @Test func eachStatusOffersWhatTheHooksButtonDoes() {
        #expect(AgentProvider.offeredAction(.notInstalled, for: .claude) == .install)
        #expect(AgentProvider.offeredAction(.unknown("no"), for: .codex) == .install)
        for status: HookStatus in [.installed, .needsTrust, .disabled] {
            #expect(AgentProvider.offeredAction(status, for: .claude) == .remove)
        }
        // Claude Code takes another copy's hooks over; Codex removes them first.
        #expect(AgentProvider.offeredAction(.anotherCopy(folder: "/x"), for: .claude) == .install)
        #expect(AgentProvider.offeredAction(.anotherCopy(folder: "/x"), for: .codex) == .remove)
    }

    @Test func removeRunsItsCommandsAndChecksAgain() async throws {
        defer { clean() }
        // Codex lists Roga's plugin, trusted, until it's removed.
        let removed = (bin as NSString).deletingLastPathComponent + "/removed"
        let provider = try await startedWithCodex(listed: "[ ! -f '\(removed)' ]", failing: "none", words: "", recording: """
            if [ "$1" = "plugin" ] && [ "$2" = "remove" ]; then : > '\(removed)'; fi
            """)
        #expect(provider.hookStatus[.codex] == .installed)
        let commands = try #require(provider.removeCommands(.codex))
        try "".write(toFile: log, atomically: true, encoding: .utf8)
        #expect(await provider.removeHooks(.codex))
        #expect(await AgentTestSupport.eventually { provider.hookStatus[.codex] == .notInstalled })
        let runs = AgentTestSupport.runs(in: log).filter { $0.first == "plugin" }
        #expect(Array(runs.prefix(commands.count)) == commands.map(\.arguments))
        #expect(runs.dropFirst(commands.count).contains(["plugin", "list", "--json", "--marketplace", "roga"]))
    }

    @Test func aProgramTheNameWouldntFindShowsItsPath() async throws {
        defer { clean() }
        let provider = try await started()
        #expect(!provider.showsPath(bin + "/claude"))
        let elsewhere = try AgentTestSupport.folder()
        let other = try AgentTestSupport.script("exit 0", named: "claude", in: elsewhere)
        #expect(provider.showsPath(other))
    }

    @Test func theAppsOwnFoldersAreNamedAfterItsBundle() {
        #expect(AgentProvider.standardSupportFolder.lastPathComponent == (Bundle.main.bundleIdentifier ?? "sh.roga.app"))
    }

    // MARK: jj workspaces (decision 166)

    /// A fake Claude Code body that turns the workspaces plugin on and off
    /// in the folder it runs in, the way Claude Code writes it in
    /// `.claude/settings.local.json`. A `fail-on` file in a repository makes
    /// turning it on there fail.
    private var workspacesBody: String {
        """
        if [ "$1" = "plugin" ] && [ "$3" = "\(HookPlugin.workspacesPluginID)" ]; then
            if [ -f fail-on ]; then echo 'Plugin "roga-jj-workspaces" not found in marketplace "roga"' >&2; exit 1; fi
            if [ "$2" = "install" ]; then /bin/mkdir -p .claude; echo '{"enabledPlugins":{"\(HookPlugin.workspacesPluginID)":true}}' > .claude/settings.local.json; fi
            if [ "$2" = "uninstall" ]; then /bin/rm -f .claude/settings.local.json; fi
            exit 0
        fi
        """
    }

    /// A provider with the fake agents, a fake jj, and a helper, done looking
    /// for jj too.
    private func startedWithJJ(switchOn: Bool = false) async throws -> AgentProvider {
        try AgentTestSupport.script("""
            if [ "$1" = "--version" ]; then echo 'jj 0.48.0'; exit 0; fi
            exit 1
            """, named: "jj", in: bin)
        if switchOn { defaults.set(true, forKey: AgentPreferences.makesJJWorkspacesKey) }
        let provider = try await started(helperPath: "/Applications/Roga.app/Contents/Helpers/roga", claudeBody: workspacesBody)
        #expect(await AgentTestSupport.eventually { provider.jjFound == true })
        return provider
    }

    /// Two folders that stand for repositories jj shares.
    private func repositories() throws -> (String, String) {
        (try AgentTestSupport.folder(), try AgentTestSupport.folder())
    }

    private func workspacesRuns() -> [[String]] {
        AgentTestSupport.runs(in: log).filter { $0.contains(HookPlugin.workspacesPluginID) || $0.starts(with: ["plugin", "marketplace"]) }
    }

    @Test func theSwitchTurnsThePluginOnAndOffInEachJJRepository() async throws {
        defer { clean() }
        let provider = try await startedWithJJ()
        let (one, two) = try repositories()
        provider.setJJRepositories([one, two])
        #expect(provider.workspacesBlock == nil)
        #expect(!provider.makesJJWorkspaces)
        // Off, nothing is turned on by itself.
        try await Task.sleep(for: .milliseconds(300))
        #expect(workspacesRuns().isEmpty)

        provider.setMakesJJWorkspaces(true)
        await provider.workspacesTask?.value
        #expect(provider.workspacesWork == nil)
        #expect(AgentPreferences.makesJJWorkspaces(in: defaults))
        #expect(await AgentTestSupport.eventually { provider.workspacesOn == [one, two] })
        let on = ["plugin", "install", HookPlugin.workspacesPluginID, "--scope", "local"]
        #expect(workspacesRuns() == [["plugin", "marketplace", "add", support + "/plugins"], on, on])
        #expect(defaults.stringArray(forKey: AgentPreferences.jjWorkspacesKey) == [one, two])

        // Claude Code's status hooks aren't installed, so turning it off
        // takes the marketplace away too.
        try "".write(toFile: log, atomically: true, encoding: .utf8)
        provider.setMakesJJWorkspaces(false)
        await provider.workspacesTask?.value
        #expect(provider.workspacesWork == nil)
        #expect(await AgentTestSupport.eventually { provider.workspacesOn.isEmpty })
        let off = ["plugin", "uninstall", HookPlugin.workspacesPluginID, "--scope", "local"]
        #expect(workspacesRuns() == [off, off, ["plugin", "marketplace", "remove", "roga"]])
        #expect(defaults.object(forKey: AgentPreferences.jjWorkspacesKey) == nil)
    }

    @Test func turningItOffReachesRepositoriesThatArentOpenAnyMore() async throws {
        defer { clean() }
        let provider = try await startedWithJJ()
        let (one, two) = try repositories()
        provider.setJJRepositories([one, two])
        provider.setMakesJJWorkspaces(true)
        await provider.workspacesTask?.value
        #expect(await AgentTestSupport.eventually { provider.workspacesOn == [one, two] })

        provider.setJJRepositories([one])
        provider.setMakesJJWorkspaces(false)
        await provider.workspacesTask?.value
        #expect(await HookInstaller.workspacesAreOn(in: [one, two]).isEmpty)
    }

    @Test func whileItsOnARepositoryGetsThePluginOnceAsItOpens() async throws {
        defer { clean() }
        let provider = try await startedWithJJ(switchOn: true)
        let (one, two) = try repositories()
        provider.setJJRepositories([one])
        #expect(await AgentTestSupport.eventually { provider.workspacesOn == [one] })

        // Someone turned it off by hand there, and it stays off as another
        // repository opens and gets it.
        try FileManager.default.removeItem(atPath: one + "/.claude/settings.local.json")
        provider.setJJRepositories([one, two])
        #expect(await AgentTestSupport.eventually { provider.workspacesOn == [two] })
        try await Task.sleep(for: .milliseconds(300))
        #expect(provider.workspacesOn == [two])

        // Turning the switch on again asks for every open one.
        provider.setMakesJJWorkspaces(false)
        provider.setMakesJJWorkspaces(true)
        await provider.workspacesTask?.value
        #expect(await AgentTestSupport.eventually { provider.workspacesOn == [one, two] })
    }

    @Test func statusHooksLeaveTheJJWorkspacesAlone() async throws {
        defer { clean() }
        let provider = try await startedWithJJ(switchOn: true)
        let (one, _) = try repositories()
        provider.setJJRepositories([one])
        #expect(await AgentTestSupport.eventually { provider.workspacesOn == [one] })
        await provider.workspacesTask?.value

        // Install no longer turns anything on in a repository, and Remove
        // keeps the marketplace the workspaces plugin comes from.
        #expect(try #require(provider.installCommands(.claude)).allSatisfy { $0.directory == nil })
        #expect(try #require(provider.removeCommands(.claude)).map(\.arguments) == [["plugin", "uninstall", HookPlugin.pluginID, "--scope", "user"]])
        try "".write(toFile: log, atomically: true, encoding: .utf8)
        #expect(await provider.removeHooks(.claude))
        #expect(workspacesRuns().isEmpty)
        #expect(provider.workspacesOn == [one])

        // With the switch off, Remove takes the marketplace too.
        provider.setMakesJJWorkspaces(false)
        await provider.workspacesTask?.value
        #expect(try #require(provider.removeCommands(.claude)).last?.arguments == ["plugin", "marketplace", "remove", "roga"])
    }

    @Test func aFailureSaysWhereAndInClaudeCodesWords() async throws {
        defer { clean() }
        let provider = try await startedWithJJ()
        let (one, _) = try repositories()
        try "".write(toFile: one + "/fail-on", atomically: true, encoding: .utf8)
        provider.setJJRepositories([one])
        provider.setMakesJJWorkspaces(true)
        await provider.workspacesTask?.value
        let words = #"Plugin "roga-jj-workspaces" not found in marketplace "roga""#
        #expect(provider.workspacesWork == .failed(turningOn: true, folder: one, words: words))
        let name = (one as NSString).lastPathComponent
        #expect(AgentSummaries.workspacesFailure(provider.workspacesWork) == "Couldn't turn jj workspaces on in \(name): \(words).")

        // Try Again does it again, and works once the cause has gone.
        try FileManager.default.removeItem(atPath: one + "/fail-on")
        provider.applyJJWorkspaces()
        await provider.workspacesTask?.value
        #expect(provider.workspacesWork == nil)
        #expect(await AgentTestSupport.eventually { provider.workspacesOn == [one] })
    }

    @Test func theSwitchSaysWhatItNeeds() throws {
        defer { clean() }
        // Providers that never start, so that nothing they look for comes
        // back and replaces what the test sets.
        let helper = "/Applications/Roga.app/Contents/Helpers/roga"
        let provider = AgentTestSupport.provider(support: support, helperPath: helper, defaults: defaults, codexHome: codexHome)
        let claude = AgentInstallation(kind: .claude, executable: bin + "/claude", version: AgentVersion(major: 2, minor: 1, patch: 290))
        // While Roga still looks, it says nothing.
        #expect(provider.workspacesBlock == nil)

        provider.setStateForTests(lookups: [.claude: .found(claude)], jjFound: true)
        #expect(provider.workspacesBlock == nil)
        #expect(AgentSummaries.workspacesHelp(provider.workspacesBlock) == SettingsItem.makesJJWorkspaces.help)

        provider.setStateForTests(jjFound: false)
        #expect(provider.workspacesBlock == .noJJ)
        #expect(AgentSummaries.workspacesHelp(provider.workspacesBlock) == "Requires jj.")

        provider.setStateForTests(lookups: [.claude: .notFound], jjFound: true)
        #expect(provider.workspacesBlock == .noClaudeCode)
        #expect(AgentSummaries.workspacesHelp(provider.workspacesBlock) == "Requires Claude Code.")

        // A build without the helper that the worktree hooks run.
        let noHelper = AgentTestSupport.provider(support: support, defaults: defaults, codexHome: codexHome)
        noHelper.setStateForTests(lookups: [.claude: .found(claude)], jjFound: true)
        #expect(noHelper.workspacesBlock == .noHelper)
    }
}
