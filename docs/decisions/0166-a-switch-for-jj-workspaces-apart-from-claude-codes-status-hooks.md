# 166. A switch for jj workspaces, apart from Claude Code's status hooks

Accepted on 2026-12-10. It changes how [decision 160](0160-make-claude-codes-worktrees-jj-workspaces-in-repositories-jj-shares.md) turns the `roga-jj-workspaces` plugin on and off. The plugin, the helper's `worktree` commands and the launcher stay as decision 160 has them.

## Context

Decision 160 tied the plugin to Claude Code's status hooks. Install… turned it on in each open repository jj shares, Roga turned it on by itself in each jj repository opened afterward while the hooks were installed, and Remove… turned it off everywhere before removing the hooks. The only place it showed was one row in the Install and Remove dialogs, "N jj repositories", and only while there was a repository to turn it on or off in.

Dogfooding it, the user couldn't find it in Settings at all. There was no way to see whether it was on, to turn it off without losing the sidebar's marks, or to have it without the marks. The two plugins do unrelated things: one reports what an agent is doing, and the other changes how Claude Code makes worktrees.

We considered a Plugins list on the Agents page, and moving the `roga` marketplace to a repository on GitHub so it could be shared. A list of two, one of which already shows as Status, would describe how Roga is built rather than what it does. A hosted marketplace would gain nothing, since both plugins run Roga's own launcher and helper and do nothing without Roga, and a hosted copy could fall behind the helper it calls. Codex would also ask people to trust the hooks again each time the plugin's files changed.

## Decision

**A switch on the Agents page, "Create Claude Code's worktrees as jj workspaces", leads a group of its own after Status.** Its help says "In repositories that use jj. Saved in each repository's .claude/settings.local.json." It shows while Use agents is on, as the rest of the page does (decision 89), and search finds it as jj workspaces, under Agents. It can't be turned on or off while Roga hasn't found Claude Code ("Requires Claude Code."), jj ("Requires jj.") or the helper ("Couldn't find the helper needed to install hooks."), and it waits while Claude Code turns the plugin on or off.

**Flipping it acts at once, with no dialog,** as Roga's other switches do. Turning it on runs `claude plugin marketplace add <plugins folder>`, then `claude plugin install roga-jj-workspaces@roga --scope local` in the main folder of each open repository jj shares where it isn't on yet, including any where someone turned it off by hand. Turning it off runs `claude plugin uninstall roga-jj-workspaces@roga --scope local` in each open repository where it's on and in each repository Roga turned it on in that still has it, open or not. When Claude Code doesn't have Roga's status hooks, it then runs `claude plugin marketplace remove roga`, so that nothing of Roga's stays in Claude Code. Workspaces the plugin made stay where they are. When a command fails, a notice under the switch says which way it was turning, in which repository, and what Claude Code said, as in "Couldn't turn jj workspaces on in api: …", with Try Again.

**While it's on, each repository jj shares gets the plugin once, as it opens,** as decision 160 had it while the hooks were installed. Roga notes each repository it turned the plugin on in, so where someone turns it off by hand, it stays off until the switch goes off and on again. Turning the switch off forgets them. A failure there shows under the switch too, where decision 160 dropped it.

**Install… and Remove… for Claude Code no longer touch the plugin.** Their dialog loses the "N jj repositories" row, and its commands lose the comment naming the folder each runs in, since none of them runs in a repository now. Remove… leaves the `roga` marketplace while the switch is on, because the plugin comes from it.

**The switch starts off for everyone,** including anyone whose repositories already have the plugin from 0.0.18's Install…, so Roga changes no repository's settings until someone asks. Where the plugin is already on, it stays on and keeps working, since it's in the repository's own settings, but Roga doesn't turn it on in repositories opened later. Roga keeps its list of those repositories, `jjWorkspacesTurnedOn`, so turning the switch on and then off reaches them.

## Consequences

- Someone can have jj workspaces without the sidebar's marks, or the marks without jj workspaces.
- Installing Claude Code's status hooks no longer makes worktrees jj workspaces. Someone who used to get that from Install… turns the switch on instead.
- Turning the switch on adds the `roga` marketplace from this copy's folder. When another copy of Roga with another bundle ID installed the status hooks, Claude Code then reads them from this copy's folder and the other copy stops hearing them, as Install… already does (decision 41).
- Settings shows the switch, not where the plugin is on. A repository where someone turned it off by hand doesn't say so in Roga, and neither does one where 0.0.18 turned it on while the switch is off.
- Turning the switch off reaches only the repositories Roga noted or has open. One turned on by hand, or by another copy of Roga, keeps the plugin until someone runs the uninstall there.
