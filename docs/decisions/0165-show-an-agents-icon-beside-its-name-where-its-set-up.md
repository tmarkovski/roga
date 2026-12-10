# 165. Show an agent's icon beside its name where it's set up

Accepted on 2026-12-10. It changes what [decision 161](0161-show-an-agents-icon-in-place-of-its-name.md) said about Settings, setup and the Generate With menu, which kept the agents' names alone. Everything else about the icons stays as decided.

## Context

Decision 161 put each agent's icon in place of its name on buttons and status lines, so the icons stand for the agents in most of Roga. It left Settings and setup with the names alone, since they're about the agents themselves, and the agent popover as the one place that shows an icon beside its name.

That makes the icons hard to learn. Someone who sets up their agents in Settings never sees which icon is which there, and the popover only opens from the Generate button. With OpenCode as a third agent ([decision 164](0164-support-opencode-with-its-status-from-its-servers-events.md)), there's one more icon to tell apart.

## Decision

**Where an agent is set up or chosen, its icon comes before its name.** That's:

- in Settings › Agents, each agent's row in the list, the Default agent choice and its list, each agent's row under Status, and the title of the agent's own page;
- in setup, the agent's row while Roga looks for it, its row on the Agents screen, and its row on the Hooks screen;
- in the Changes menu, each agent under Generate With, or Describe With in a jj workspace.

The icon is part of the name's text, so it takes the name's font, weight and color, and a name that's gray because Roga can't use the agent has a gray icon. A custom agent has no icon, so it has its name alone. VoiceOver reads the name, as before.

Sentences that name an agent, such as "Claude Code is the default", keep the name alone, as decision 161 said.

## Consequences

- A dropdown's list can have an icon before an item's title, and counts it in the list's width.
- The Hooks screen counts the icon when it decides whether a row's status fits beside the agent's name.

## Alternatives considered

- **The icon in place of the name, as on buttons.** Settings is where someone learns which icon is which, so it needs the name there too.
- **The icons only in the agents' list on the Agents page.** It's the one place that shows every agent at once, but Status and setup are where people look at the marks' agents, and the Default agent's list is where they choose one.
