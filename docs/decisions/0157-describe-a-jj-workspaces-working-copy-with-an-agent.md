# 157. Describe a jj workspace's working copy with an agent

Accepted on 2026-12-08. It brings Generate ([decision 41](0041-agents-status-from-their-hooks-and-messages-from-their-clis.md)), which [decision 142](0142-write-through-jj-in-a-jj-workspace.md) left out of a jj workspace's message box, back there as Describe.

## Context

In a git worktree, Generate at the left of the message box's row has an agent write the commit message from what's staged, and puts it in the box. Decision 142 left it out of a jj workspace, since jj has no staging area for the agent to read. So a change made in a jj workspace, often by an agent and often large, had to be described by hand or from a terminal.

In jj, a change has a description from the moment it's made. `jj describe` changes it at any time, and `jj commit` keeps it. So an agent's words can go straight onto the change. In git, the next commit doesn't exist yet, so they wait in the box for Commit.

## Decision

**A jj workspace's message box has Describe with Claude where git's has Generate.** It names the default agent as Generate does, has the same chevron for choosing another, and says Describe alone when the row is short of room. It doesn't turn into Rewrite when the box has words. It can be pressed while the working copy changes files and nothing else runs jj. While the working copy changes none, its tooltip says to edit files first. The Changes menu has Describe with Agent and Describe With in Generate's place, on Generate's ⌥⌘L.

**The agent reads the whole change.** Roga runs `jj log -r @` in the workspace, which first records the files on disk in the working copy's change, new ones included, as Describe would. That gives the change's ID, its commit and its parents' commits, and git reads the diff between the change's commit and its parent's, cut down the way the staged diff is (decision 41). A change on jj's root is read from the empty tree, and one with several parents from the first. The prompt asks for the description of a jj change, and its context counts the files as changed, where git's says staged. The recent subjects come from git's `HEAD`, which in a jj workspace is the working copy's parent.

**The agent starts from words when there are some:** the box's, or else the change's own description. A `wip` left by an agent, or a description written by hand, gets completed.

**The agent's words go on the change it read.** When the agent's done, Roga runs `jj describe` with the change ID it read, since the working copy may have moved meanwhile. The box empties as it does after Describe, and shows the new description in gray. The branch row says Described, with Undo the new description beside it ([decision 154](0154-undo-a-jj-edit-from-the-branch-row.md)). While the agent writes, the box waits with its bars and Stop, as for Generate, and the seconds' tooltip says Describing with Claude Code. Stop leaves the change and the box as they were. If jj can't run by the time the agent is done, because the workspace went stale or something else is running jj, the words go in the box with Undo, as Generate's do, for Describe or Commit to use.

**A fix for a conflict isn't described,** since it's squashed into the change where the conflict starts ([decision 145](0145-resolve-a-jj-conflict-where-it-starts.md)). The message box gives way to the fix's own box then, and the menu item is off.

## Consequences

- Reading the working copy records its files, which is an operation in jj's log when they changed since jj last looked, before the describe's own operation. Undo takes back only the describe.
- A merge's diff is read from its first parent, so the agent also sees what the other parents brought.
- Generate in a git worktree is as it was.
