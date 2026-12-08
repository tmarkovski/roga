import Foundation
import IconUI
import Testing
@testable import AgentEngine
@testable import AgentHooks
@testable import RogaUI

/// An agent's icon in place of its name, in buttons and status lines
/// (decision 161).
struct AgentWordsTests {
    private let ollama = NamedAgent(id: .custom(UUID()), name: "Ollama", shortName: "Ollama")

    @Test func claudeCodeAndCodexHaveTheirOwnIcons() {
        #expect(AgentKind.claude.icon == .claude)
        #expect(AgentKind.codex.icon == .codex)
        #expect(AgentHost.claude.icon == .claude)
        #expect(AgentHost.codex.icon == .codex)
        #expect(NamedAgent.claude.icon == .claude)
        #expect(ollama.icon == nil)
    }

    /// The icon stands for the name, and VoiceOver still hears the name.
    @Test func theIconTakesTheNamesPlace() {
        let words = AgentWords(.claude, "Describe", named: "Describe with Claude")
        #expect(words.shown == "[claude] Describe")
        #expect(words.spoken == "Describe with Claude")
    }

    /// A custom agent has no icon, so its words name it.
    @Test func aCustomAgentIsNamed() {
        let words = AgentWords(ollama, "Describe", named: "Describe with Ollama")
        #expect(words.shown == "Describe with Ollama")
        #expect(words.spoken == "Describe with Ollama")
    }

    /// An icon with words is about as wide as a space and the icon's grid
    /// more than the words, and one alone is only as wide as the grid.
    @Test func theIconTakesRoomBesideTheWords() {
        let plain = AgentWords("Describe").width(size: 12)
        let withIcon = AgentWords(icon: .claude, words: "Describe", spoken: "").width(size: 12)
        #expect(withIcon > plain + AgentWords.iconWidth(size: 12))
        #expect(AgentWords(icon: .claude, words: "", spoken: "").width(size: 12) == AgentWords.iconWidth(size: 12))
        let two = AgentWords(icons: [.claude, .codex], words: "", spoken: "").width(size: 12)
        #expect(two > 2 * AgentWords.iconWidth(size: 12))
    }
}

extension AgentWords {
    /// What it shows, with each icon as its name in brackets, as in
    /// `[claude] Describe`.
    var shown: String {
        (icons.map { "[\($0.rawValue)]" } + (words.isEmpty ? [] : [words])).joined(separator: " ")
    }
}

extension AgentLine.Row {
    /// What the branch row shows: the lead, what leads in a narrow column, and
    /// the words, with what another session is doing after a dot, as the row
    /// draws them.
    var shown: (lead: String, short: String, words: String?) {
        let doing = doing.map { "· " + $0.shown }
        let after = [words, doing].compactMap(\.self).joined(separator: " ")
        return (lead.shown, short.shown, after.isEmpty ? nil : after)
    }
}

extension AgentSummary {
    /// The worktree menu's second line as one piece of text, as in
    /// `[claude] Working · 6 min`.
    func menuDetail(now: Date) -> String {
        let parts = menuParts(now: now)
        return [parts.words.shown, parts.time].compactMap(\.self).joined(separator: " · ")
    }

    /// A sidebar row's second line, with its icons shown, and how long.
    func rowShown(now: Date) -> (words: String, time: String?) {
        let parts = rowParts(now: now)
        return (parts.words.shown, parts.time)
    }
}
