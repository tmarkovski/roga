# 163. Update the workspaces an edit moves, and say when one is stale in the branch row

Accepted on 2026-12-08. It changes what [decision 142](0142-write-through-jj-in-a-jj-workspace.md) does around an edit that rewrites a change another workspace's working copy is on, and where a stale workspace says so. It corrects what [decision 152](0152-update-a-jj-workspace-before-deleting-it-and-take-jjs-word-that-its-stale.md) says updating keeps, and it has Undo of such an edit ([decision 154](0154-undo-a-jj-edit-from-the-branch-row.md)) update the same workspaces.

## Context

Dogfooding Roga in its own repository, the only way to update a stale workspace was to select its working copy's row and find Update Working Copy at the top of the message box. The tab's amber arrow said something was wrong without saying what to do about it, and the dialog for jj's refusal sent people to the message box.

Most stale workspaces came from Roga itself. Before an edit that rewrites a change another workspace's working copy is on, such as Squash into Parent under an agent's workspace, Roga asked "Leave agent stale?", and going ahead did exactly that. jj moved the agent's working copy onto the new change and left its files as they were, so jj refused to run there until someone updated them.

Updating isn't as harmless as decision 152 says. `jj workspace update-stale`, as jj 0.48 runs it, first records any file jj hadn't recorded yet. It records them in the change the working copy was on as of the operation its files were last updated at. When another workspace has rewritten that change since, which is the usual reason a workspace is stale, the change ends up with two versions. jj checks out the rewritten one, and the one with the newly recorded files stays beside it as a divergent change. The files jj hadn't recorded come off the disk. They aren't lost, since the other version has them, but they're gone from the folder where the agent was writing them. In an agent's workspace this is common: Roga reads jj with `--ignore-working-copy`, and an agent writes files without running jj, so nothing records them until the next jj command there.

Recording the files first avoids it. When `jj util snapshot` runs in the agent's workspace before the edit, the agent's change has its files before the edit rewrites anything under it, the edit rebases them with the rest, and `jj workspace update-stale` after the edit has nothing new to record. Neither command adds an operation when nothing changed, and `jj util snapshot` refuses in a workspace that's already stale.

## Decision

**An edit that moves another workspace's working copy updates that workspace too.** Roga still asks first, since the files in that workspace will change. Going ahead runs `jj util snapshot` in each such workspace, then the edit, then `jj workspace update-stale` in each workspace it recorded. The update also runs when jj refuses partway through an edit of more than one command, since an earlier command may have moved the working copy. A workspace that's already stale, whose folder is gone, or where jj can't record the files is left as it is, and its own window still says it's stale.

The question changes:

| | Before | After |
| --- | --- | --- |
| Title | Leave agent stale? | Update agent's working copy? |
| Title, for more than one workspace | Leave 2 workspaces stale? | Update 2 working copies? |
| Second sentence | Until `jj workspace update-stale` runs in that workspace, jj refuses to run there, and an agent working there would stop. Files on disk stay as they are. | Edits made there are recorded first, and then its files are updated to match. |

The first sentence, which says the working copy is on top of the change the edit rewrites, so jj will move it onto the new one, stays as it was. The commands under the question list `jj -R <folder> util snapshot` for each workspace before the edit and `jj -R <folder> workspace update-stale` after it. The folder is written from the home folder, as in `~/src/app-agent`, unless that would need quoting, which would stop the shell from reading `~`.

**Undo of such an edit updates the same workspaces,** since reverting the edit's operations moves their working copies back. It records them first and updates them afterwards, without asking, as Undo never asks.

**A stale workspace says so in the branch row,** in the place a jj conflict uses, and ahead of it, since jj won't run anything else until the files are updated. It shows the tab's amber circling arrow, Working copy stale, and Update, which runs `jj workspace update-stale`. The words' tooltip is "Another workspace changed this working copy, so jj won't run here until its files are updated." The message box no longer says that the workspace is stale and no longer has Update Working Copy. The dialog for jj's refusal ends with "Click Update below the tabs." in place of "Click Update Working Copy at the top of the message box."

## Consequences

- An agent working in a workspace under the edit sees its files change once the edit is done, as it would after updating by hand, and jj keeps running there.
- A file the agent writes between the moment its files are recorded and the moment they're updated is recorded the old way and comes off the disk. That window lasts as long as the edit.
- If the agent's files were recorded again after the edit, which any jj command in that workspace does, Undo leaves the agent's change with two versions, because jj reverts the edit's operations against a change that has moved on since. Recording first means the version the working copy ends up on keeps the agent's files on disk. The other version shows in history.
- When something else leaves a workspace stale, such as a command in a terminal, `jj op restore` or Revert in the Operation Log, nothing updates it automatically. Update in the branch row runs `jj workspace update-stale` there, which can still take files jj hadn't recorded off the disk, into a second version of the change. Saying so after Update, and offering to bring those files back, is left for later.
- Each edit that moves another workspace's working copy runs two more jj commands for every such workspace.
