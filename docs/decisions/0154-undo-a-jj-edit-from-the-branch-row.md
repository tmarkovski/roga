# 154. Undo a jj edit from the branch row

Accepted on 2026-12-08. It gives the edits Roga runs through jj ([decision 142](0142-write-through-jj-in-a-jj-workspace.md)) the Undo that git's commit, stash and discard have beside what the branch row says once they're done.

## Context

Dogfooding Roga in its own repository, Squash into Parent was clicked on five files to see what it did, and it moved each one into the change below. Taking that back meant opening the Operation Log and reverting one operation at a time.

jj has `jj undo`, but it takes back the newest operation in the workspace, whatever recorded it. That can be an agent's command in the same workspace, or the files on disk, which jj records in an operation of its own before most commands. Pressed again, it goes further back. Some of Roga's edits run more than one command, such as squashing a fix and going back to where the working copy was ([decision 145](0145-resolve-a-jj-conflict-where-it-starts.md)), and `jj undo` would take back only the last. A push can't be taken back at all: jj puts the bookmark back here, and the remote keeps what it got.

## Decision

**Undo takes back exactly what the edit recorded.** Before an edit, Roga notes the operation jj is at. After each of the edit's commands, it reads jj's newest operations. The command's operation is the newest one when it comes straight after the one noted, or after an operation that only recorded the files on disk, which jj makes first when they've changed. Undo runs `jj operation revert` on each of the edit's operations, newest first, as Revert in the Operation Log does. Files that changed before the edit stay as they are, since jj recorded them first.

**Only when that's clear.** When any other operation came in between, or jj had more than one newest operation, there's no Undo. The Operation Log still lists every operation.

**Most edits have it.** Undo shows as long as the branch row's words do, as git's does, and goes as soon as anything else runs:

| Edit | Undo's tooltip | Once it's done | When jj refuses |
| --- | --- | --- | --- |
| Squash into parent | Undo the squash | Undid the squash | Can't undo the squash |
| Split | Undo the split | Undid the split | Can't undo the split |
| Discard, Discard All | Undo the discard | Undid the discard | Can't undo the discard |
| Describe | Undo the new description | Undid the new description | Can't undo the new description |
| Commit | Undo the commit | Undid the commit | Can't undo the commit |
| New change, New change here or on X, `↓` onto a trunk that has the working copy | Undo the new change | Undid the new change | Can't undo the new change |
| `↓` otherwise, Rebase onto X | Undo the rebase | Undid the rebase | Can't undo the rebase |
| Edit this change | Stop editing X | Stopped editing X | Can't stop editing X |
| Track X | Stop tracking X | Stopped tracking X | Can't stop tracking X |
| Delete bookmark X, when no remote has it | Restore X | Restored X | Can't restore X |

These have no Undo:

- Deleting a bookmark that a remote has a copy of, since it pushes the deletion.
- Updating a stale workspace, whose Undo would leave it stale again.
- Starting, squashing or cancelling a fix for a conflict, which has Cancel, and which Roga remembers for the workspace.
- Revert in the Operation Log, which has its own way back, and Undo itself.

## Consequences

- Undo doesn't ask first, even when it rewrites a change another workspace's working copy is on, as Revert in the Operation Log doesn't.
- Edits made elsewhere between the edit and Undo stay, because Undo reverts only the edit's own operations. When those touched the same changes, jj merges the two as it does for any revert.
- The question before Discard All still names the Operation Log, which keeps every operation once Undo has gone.
- After each command of an edit, Roga reads jj's three newest operations, which takes a few tens of milliseconds.
