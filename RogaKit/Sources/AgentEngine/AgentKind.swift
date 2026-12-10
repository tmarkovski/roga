/// An agent whose command-line tool Roga can run, to write commit messages and
/// to tell Roga what the agent is doing: through hooks that Roga installs, for
/// Claude Code and Codex (decision 41), or through the events of its own
/// server, for OpenCode (decision 164).
public enum AgentKind: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    case claude
    case codex
    case opencode

    public var id: Self { self }

    /// What people call it.
    public var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }

    /// The name in a button's few words, as in Generate with Claude, where the
    /// full name would be long.
    public var shortName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        }
    }

    /// Whether Roga hears what the agent does through hooks it installs in the
    /// agent. OpenCode has no hooks a program can run: its plugins run inside
    /// its server, so Roga reads that server's events instead (decision 164).
    public var installsHooks: Bool {
        switch self {
        case .claude, .codex: true
        case .opencode: false
        }
    }

    /// The agents whose hooks Roga installs, in `allCases` order.
    public static var withHooks: [AgentKind] {
        allCases.filter(\.installsHooks)
    }
}
