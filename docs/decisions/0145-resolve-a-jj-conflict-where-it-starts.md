# 145. Resolve a jj conflict where it starts

Accepted on 2026-12-07. It's the third part of jj support, after [decision 141](0141-make-roga-jj-aware-with-git-still-the-only-engine.md), [decision 142](0142-write-through-jj-in-a-jj-workspace.md) and [decision 143](0143-speak-jjs-language-in-a-jj-workspace.md), and the design canvas's option B for conflict stacks.

## Context

jj never stops partway. When a rebase or a squash can't settle a file, jj writes the conflict into that change and goes on, and every change on top of it carries the conflict until someone resolves it in the change where it started. Once that change is fixed, jj rebases what's on top, and the conflict goes from all of them at once. A conflict in jj is a stack of changes with one place to fix it, rather than a worktree stuck in a merge.

Decision 141 marked each conflicted change with a red cross and the word Conflict, the same for all of them, so nothing said which one to fix. git saw the rest. While the working copy's parent is conflicted, git lists every conflicted file as `UU` and jj's folders with each side of the conflict as staged deletions, and Roga showed that as a git conflict with Mark Resolved, which in a jj workspace does nothing useful.

Other jj clients resolve in one of two ways. `jj resolve` opens a merge tool on the change itself, which leaves the working copy where it was but needs a merge tool and can't be undone halfway. The way jj's own docs describe, and most GUI clients follow, is to start a new change on the conflicted one, fix the files there, and squash the fix in. That's what Roga does, since its diff panel already resolves conflicts in files on disk (decision 60) and draws them with the band of decision 140.

## Decision

**History says where each conflict starts.** In a jj workspace, the change where a conflict starts keeps the red cross, with a red Starts here pill after its subject and a Resolve… button. A change that carries the conflict has a red ring with a small cross in it, and says From and the change where it starts, in gray. A red line in the margin joins the rows of each stack, from the newest change that carries it down to where it starts. A conflict starts in a conflicted change none of whose parents is conflicted, and a merge carries its first conflicted parent's. Only changes jj can still rewrite, from `mutable()`, count, so a conflict that's already in an immutable change keeps decision 141's cross and the word Conflict. Outside a jj workspace nothing changes.

**The branch row and the sidebar count changes.** While the working copy is on a stack, the branch row says Conflict from the change and how many changes, in red, with Resolve…, in place of git's conflicts. The sidebar, the tab's tooltip and the workspace's menu say `3 changes conflict`. The red numbers on the sidebar row and the tab still count files, as they do everywhere else, so that a number means the same thing wherever it shows. jj counts them with one command, `(::@ & mutable() & conflicts()) ~ (@ & empty() & description(exact:""))`, and only for a workspace with changed files, since a working copy on a conflict always has some in git's eyes. The working copy itself doesn't count while it's an empty change with no description. Push is off while a conflict lasts, since jj won't push a conflicted change.

**The change panel lists the conflicts.** A conflicted change lists the files it has conflicts in under Conflicts, from `jj file list`, and its other changes under Changes. jj's folders, `.jjconflict-*` and `JJ-CONFLICT-README`, are left out of every list, git's list of the working copy included. A conflicted file's diff is the file as `jj file show --config ui.conflict-marker-style=git` writes it, read-only, and its header says how many conflicts it has. A note under the change's details says where the conflict starts and how many changes carry it, with Resolve… where it starts. An empty working copy with no description isn't counted, as the sidebar leaves it out.

**Resolve… starts a fix on the change.** It runs `jj new X --config ui.conflict-marker-style=git` in the workspace the window shows, so the files have the conflict between git's markers, which the diff panel reads and jj still reads as the conflict when it next records the files. The band names each side from jj's labels: by the bookmark on its commit, as `main@origin`, or else by its change ID, with `Change being rebased` for the change that was rebased, and the common ancestor by its change and description. Keep, Keep Both and Edit… write the file, as they do in git. In place of the message box, the Working Copy panel says what to do, with Squash into the change and Cancel. History's first row says Resolving and the change, without a mark.

- **Squash into X** runs `jj squash`, through decision 142's question when it would leave another workspace stale, and then moves the working copy back to where it was. It isn't held back by conflicts left in the files: jj records what's there, and the marks say what's left.
- **Cancel** abandons the fix and moves the working copy back. It always asks first, because git can't tell a file someone fixed from one jj wrote with markers, and jj only knows once it records the files. The fix stays in jj's operation log.
- **Where the working copy goes back to** depends on what it was. A change with a description or changed files is edited again with `jj edit`. An empty change with no description was abandoned by `jj new`, so the way back is `jj new` on its parents, by their change IDs, which a squash doesn't change.

**A resolve is remembered per workspace**, in Roga's settings, as a draft message is: the change where the conflict starts, the fix and the way back. It counts only while the working copy is still the fix, so moving away in a terminal leaves it, and going back to the fix picks it up again.

**Resolve… asks first when an agent is working or waiting in the workspace**, going by what the agents' hooks say (decision 41), because the files change under the agent and whatever it writes next goes into the fix.

## Consequences

- Roga never runs `jj resolve`, so a conflict jj can't write as text, such as a binary file or one a side deleted, has no band and has to be settled in a terminal.
- The sidebar's count is every conflicted change under the working copy that jj can rewrite, while the branch row's follows first conflicted parents down to where the conflict starts. They differ only when the working copy is on two separate stacks.
- While a fix is being made, the working copy is a change on a side branch, so the sidebar counts the fix and the change it's on, not the stack above.
- Asking an agent to resolve a conflict in a jj workspace isn't built yet, and the diff header's git commands for a conflicted file, Mark Resolved and keeping a whole side, stay hidden there.
