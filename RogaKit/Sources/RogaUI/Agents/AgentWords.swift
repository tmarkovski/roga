import AgentEngine
import AgentHooks
import AppKit
import IconUI
import SwiftUI

extension AgentKind {
    /// The agent's mark, drawn to match Roga's icons, which stands for the
    /// agent in buttons and status lines where its name used to (decision 161).
    nonisolated var icon: Icon {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .opencode: .opencode
        }
    }
}

extension AgentHost {
    /// The agent's mark, as `AgentKind.icon` has it.
    nonisolated var icon: Icon {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .opencode: .opencode
        }
    }
}

extension NamedAgent {
    /// Claude Code's, Codex's or OpenCode's mark, or nil for a custom agent,
    /// which has only its name.
    var icon: Icon? {
        id.kind?.icon
    }
}

/// Words about an agent with its icon in front, as in ✻ Describe, rather
/// than its name, as in Describe with Claude (decision 161). A custom agent
/// has no icon, so its words name it. Words about two agents at once have
/// both icons, as in ✻ ◎ Working.
///
/// The icons are decorative, so `spoken` names the agents for VoiceOver and
/// tooltips, which is also where someone can learn which icon is which.
struct AgentWords: Equatable {
    /// The agents' icons, or none when the words name them.
    var icons: [Icon]
    /// What follows the icons, or everything, when there are none. It can be
    /// empty, when the icons stand alone.
    var words: String
    /// The words with the agents' names, as in Describe with Claude.
    var spoken: String

    init(icons: [Icon], words: String, spoken: String) {
        self.icons = icons
        self.words = words
        self.spoken = spoken
    }

    init(icon: Icon?, words: String, spoken: String) {
        self.init(icons: icon.map { [$0] } ?? [], words: words, spoken: spoken)
    }

    /// Plain words, for a choice that has nothing to do with which agent.
    init(_ words: String) {
        self.init(icons: [], words: words, spoken: words)
    }

    /// `words` after the agent's icon, or `named`, which says the same with
    /// the agent's name, for an agent that has no icon. VoiceOver reads
    /// `named` either way.
    init(_ agent: NamedAgent, _ words: String, named: String) {
        self.init(icon: agent.icon, words: agent.icon == nil ? named : words, spoken: named)
    }

    /// The first icon, for words about one agent.
    var icon: Icon? {
        icons.first
    }

    /// The words, with the icons in front as part of the text, so that they
    /// take the font and the color around them.
    var text: Text {
        var text = Text(verbatim: "")
        for (index, icon) in icons.enumerated() {
            text = Text("\(text)\(index > 0 ? " " : "")\(icon.image)")
        }
        guard !icons.isEmpty else { return Text(words) }
        return words.isEmpty ? text : Text("\(text) \(words)")
    }

    /// How wide `text` is at `size`, for a row that measures what it holds.
    func width(size: CGFloat, weight: NSFont.Weight = .medium) -> CGFloat {
        guard !icons.isEmpty else { return RowWords.width(words, size: size, weight: weight) }
        let space = RowWords.width(" ", size: size, weight: weight)
        let icons = CGFloat(icons.count) * Self.iconWidth(size: size) + CGFloat(icons.count - 1) * space
        return words.isEmpty ? icons : icons + RowWords.width(" " + words, size: size, weight: weight)
    }

    /// How wide one of Roga's icons is in text at `size`, since its 24-point
    /// grid comes to 1.128 times the font's size.
    static func iconWidth(size: CGFloat) -> CGFloat {
        (size * 1.128).rounded(.up)
    }
}
