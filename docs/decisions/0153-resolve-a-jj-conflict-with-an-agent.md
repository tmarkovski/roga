# 153. Resolve a jj conflict with an agent

Accepted on 2026-12-07. It builds what [decision 145](0145-resolve-a-jj-conflict-where-it-starts.md) left out, asking an agent to resolve a conflict in a jj workspace, with the Resolve with Claude of [decision 60](0060-resolve-conflicts-in-the-diff-panel.md).

## Context

Dogfooding Roga in its own repository, rebasing one change onto another left a conflict in `docs/decisions/README.md`, where both changes had edited the same rows. Resolve… started a fix, and the diff panel showed the conflicts with their bands, but its header had no Resolve with Claude, as it has for a conflict in git. Decision 145 had left it out. Squash into the change was pressed four times, and the conflict stayed, because each squash recorded the markers as they were.

In git, Resolve with Claude sends the selected file's conflicts that are left to the agent Generate runs, which has no tools, and writes the lines it sends back where the conflicts were, only over what Roga read, for someone to read over before marking the file resolved. All of that works on the file on disk. In a jj workspace's fix, the files have the conflict between git's markers (decision 145), git's index lists the file under Conflicts, and the bands already name jj's sides, so the same request and the same writing work there too.

Trying it out turned up a gap in decision 145. Told to use git's markers, `jj new` writes only the files that differ from the change it leaves. When the working copy already held a conflicted file just as the change where the conflict starts has it, as an empty change on top of that change does, the fix kept the file with jj's own markers. The diff panel found no conflicts in it, so there was nothing to ask an agent about. Resolve… also left the selected row where it was, often on the conflicted change, which shows read-only.

What comes after doesn't carry over. jj has no Mark Resolved: the fix is squashed into the change where the conflict starts. Squash into the change and Cancel also take the fix away, and with it the files an agent may still be writing to.

## Decision

**A fix offers Resolve with Claude.** While the working copy is a fix for a conflict, a file under Conflicts has Resolve with Claude in the diff panel's header, or the name of whichever agent Generate runs, as in git. The agent is asked as it is in git: the file's path, both sides as the bands name them, and each conflict that's left with eight of the file's lines on each side. The header's menu stays hidden, since keeping a whole side and putting the conflicts back run git.

**A fix always has git's markers.** Once `jj new` has started the fix, Roga writes git's markers over jj's own in each conflicted file jj left as it was, as `jj file show` writes them in git's style. jj reads them back as the same conflict, so the fix records no change. A file that isn't exactly as jj wrote it stays as it is.

**Resolve… shows the fix.** Once the fix has started, the working copy is selected, and with it the first file under Conflicts.

**Only in a fix.** A working copy that carries a conflict without being a fix for it has the file with jj's own markers, in a change that isn't where the conflict gets resolved, so nothing there goes to an agent.

**What comes next is a squash.** Once the agent has answered, the strip above the file says what to do next, and the button's tooltip says it too:

| Where | In git | In a jj workspace's fix |
| --- | --- | --- |
| The strip, after the agent answers | Review the changes before marking the file resolved. | Review the changes, then squash the fix into X. |
| Resolve with Claude's tooltip | Review the result before marking the file resolved. | Review the result, then squash the fix into X. |

**Squash waits for the agent, and Cancel stops it.** While an agent is resolving conflicts in the fix, Squash into X is dimmed, and its tooltip says "Claude Code is still resolving conflicts in the fix. Squash once it's done, or stop it." Squashing moves the working copy back, so the agent's lines would come back to files that are no longer the fix's. Roga writes only over what it read, so nothing would be lost, but the answer would go nowhere. Cancel still asks first, and once someone agrees, it stops the agent before jj abandons the fix. A squash or a cancel lets go of what agents said about the fix's files.

## Consequences

- The agent sees what it sees in git: the conflicts and the lines around them, not the change's description or the rest of the stack. It's the agent and model Generate uses.
- jj records whatever the files hold when Squash runs, so a conflict the agent didn't answer stays a conflict in the change, as it does after any squash.
- The rules the agent is sent still say that git left the conflicts. In a fix, jj left them, written with git's markers, which is what the agent reads.
- If reading or writing a file fails, the fix has started anyway, and that file keeps jj's markers. With `ui.conflict-marker-style = "git"` set, jj writes git's markers itself, and Roga writes nothing.
- Starting a fix and asking an agent about every conflicted file in one step, from the branch row or the conflict note, isn't built. One file at a time keeps the review that decision 60 asks for.
