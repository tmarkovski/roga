# 161. Show an agent's icon in place of its name

Accepted on 2026-12-08. This changes what [decision 68](0068-mark-an-agents-commands-with-an-orange-line-rather-than-sparkles.md) said about the words on an agent's buttons, and the words that [decision 47](0047-say-what-an-agent-is-doing-in-a-line-the-helper-makes.md), [decision 48](0048-a-second-line-under-a-sidebar-row-while-theres-something-to-say.md) and [decision 138](0138-put-the-branch-row-on-one-line-with-the-buttons-gray-under-the-pointer.md) start an agent's line with. Everything else about those stays as decided.

## Context

Roga names Claude Code or Codex wherever an agent does something or says what it's doing: Generate with Claude, Describe with Claude, Resolve with Claude and Fix with Claude on buttons, and `Claude Code: Run the test suite` or `Codex needs approval: git push` at the start of a line. The names take room in rows that are short of it, so Generate already dropped its name when the row was narrow, and Rewrite never had one. They also make the same few words, Claude Code, the loudest thing in every line about an agent.

Decision 68 ruled out the agents' own logos as the mark that says "an agent does this", since Claude's is a burst that reads like the sparkles it replaced. That still holds: the orange line is the mark. What changes here is the agent's name, which the icon replaces, while the line stays.

## Decision

**Claude Code and Codex each have an icon, drawn as Roga's other icons are.** Claude Code's is a burst of twelve uneven rays, and Codex's is a shell prompt, `>_`, in a cloud of ten round lobes, each after its own app icon. They're strokes on the 24-point grid in `docs/design/icons/roga/`, made into symbols with the rest, so they take the font, weight and color of the words around them. Codex's stays at one weight, since its lobes run together when they're bold. This record writes them ✻ and ◎.

**Buttons say what they do after the agent's icon.** Generate with Claude is ✻ Generate, Describe with Claude is ✻ Describe, Resolve with Claude is ✻ Resolve and Fix with Claude is ✻ Fix, with Codex's icon for Codex. Rewrite gets the icon too, now that it costs a few points rather than a word. Where the row is short of room, Generate, Describe and Rewrite stand alone, as before. The orange line around each stays.

**Status lines start with the agent's icon rather than its name.** The branch row's line is `✻ Run the test suite`, or with nothing said, `✻ Working`, and a request to allow something is `◎ Approval required: git push`. A sidebar row's second line and the worktree menu's start the same way, so a row now says which agent is speaking, which its line used to leave to the tooltip. Two sessions that are Claude Code and Codex have both icons, as in `✻ ◎ Working`, and more sessions are counted, as in `3 agents are working`, as before. The popover behind the branch row's line has the icon at the head of each session's section. The commit box's failure card says `✻ Generation failed` and `✻ Output`, the strip over a conflicted file says `✻ Resolving 2 conflicts… 3 s`, the dialogs about a fix say `✻ Suggested fix` or `✻ Couldn't suggest a fix`, and the blame popover says `with ✻`, with the icon in the blame gutter for the lines an agent helped write.

**The agent popover names the agents beside their icons,** which is where the icons are learned. Tooltips and VoiceOver keep the agents' names, as in Generate with Claude or Claude Code is working, since a tooltip can't hold an icon and the icons are decorative.

**A custom agent has no icon, so its words name it,** as in Generate with Ollama.

**Menus, sentences and Settings keep the names.** A menu's row names what it runs, as decision 68 left it. A sentence that names an agent in its middle, such as "Sending Git output and worktree diagnostics to Claude Code", would read badly with an icon there. Settings and setup are about the agents themselves.

## Consequences

- `AgentWords` holds the icons, the words after them and the words with the names, and every place above draws it, so a button, a line and its VoiceOver label can't drift apart.
- The worktree menu draws its details in AppKit, so `RefMenu.Detail` takes symbols to put before its text, in its color, and counts them in its width.
- The band over a conflict an agent resolved still says Resolved by Claude Code. `DiffUI` doesn't know about agents or Roga's icons, so it keeps the words.
- The landing page's screenshots show Resolve with Claude and Fix with Claude until they're taken again.

## Alternatives considered

- **The agents' real logos, filled.** They're the most recognizable, but the icon generator draws strokes, a filled mark would be the only one in Roga's set, and it wouldn't take the weight of the words around it.
- **The icon beside the name.** It's the clearest for someone who hasn't seen the icons, but it makes every line longer, which is what this sets out to undo. The agent popover does it, which is where someone picks an agent.
- **No icon on Rewrite**, as it had no name. It's the one state where the button said nothing about which agent, and the icon fits.
