# 152. Update a jj workspace before deleting it, and take jj's word that it's stale

Accepted on 2026-12-07. It changes how [decision 146](0146-make-and-delete-jj-workspaces-in-a-jj-repository.md) deletes a jj workspace, and how [decision 142](0142-write-through-jj-in-a-jj-workspace.md) tells that a workspace is stale.

## Context

Dogfooding Roga in its own repository, deleting the workspace `jj-counts` from the sidebar failed with "Can't delete the workspace jj-counts" and jj's own error: the working copy is stale. Earlier, `jj op restore`, run in another workspace, had put an empty working copy on `main` in place of the change `jj-counts` had been editing, whose parent was `main` too. jj had moved the working copy but not the files, so it refused to run in `jj-counts` until they were updated.

Roga already updates a stale workspace before deleting it (decision 146), and the message box already says when a workspace is stale, with Update Working Copy (decision 142). Neither happened here, because Roga tells that a workspace is stale from git's `HEAD`. jj keeps `HEAD` at the working copy's parent as of the last time it updated the files. When another workspace rewrites the change the working copy is on, that's no longer the parent, and Roga sees it. When another workspace puts a new working copy on the same parent, `HEAD` still matches. `jj op restore` can do that, and so can `jj abandon` of another workspace's working copy, which leaves a new, empty one on the same parent.

jj tells by the operation each workspace's files were last updated at, which it keeps in the workspace's `.jj/working_copy/checkout`. Finding out from that which working copy the workspace had would take a jj command for each workspace every time history is read.

`jj workspace update-stale`, as jj 0.48 runs it, first records any file jj hadn't recorded yet, in the change the working copy was on at that operation, and then checks out the new working copy. Nothing made in the workspace is lost, and a change that was abandoned comes back when it gets such a file. In a workspace that isn't stale, it says so and changes nothing.

## Decision

**Deleting a jj workspace always updates it first.** When jj runs in the workspace's own folder, the deletion runs `jj workspace update-stale` before `jj workspace remove`, whether or not Roga can tell that the workspace is stale. The dialog lists it, as it lists everything it runs. When the folder is gone, jj runs in the repository's first workspace, and doesn't update anything.

**When jj refuses to run because the working copy is stale, Roga takes jj's word for it.** That holds for anything the branch row runs through jj in a workspace, such as an edit or a push. The window then treats the workspace as it treats one it can tell is stale: the message box says so, with Update Working Copy, jj's actions are dimmed, ↑ and ↓ have nothing to offer, and the workspace's tab is marked. The dialog for the refusal says, above jj's own words: "Another workspace changed this working copy, so jj won't run here until its files are updated. Click Update Working Copy at the top of the message box."

The window goes by the refusal until jj has updated the files. It keeps jj's `.jj/working_copy/checkout` as it was when jj refused, and stops once the file has changed, which jj does when it updates the files, whether through Update Working Copy or in a terminal. It looks whenever it reads history again or hears that the workspace's files changed on disk. It also stops once Update Working Copy has run, since jj doesn't rewrite the file when the working copy turns out not to be stale, as when the operation that left it stale was undone.

**The message box no longer says that another workspace rewrote the change the working copy is on,** since that's one way among several:

| Before | After |
| --- | --- |
| Another workspace rewrote the change it's on, so jj won't run here until the files are updated. Edits made here stay on top. | Another workspace changed this working copy, so jj won't run here until its files are updated. Updating keeps edits made here. |

## Consequences

- Deleting a jj workspace runs one more jj command, which does nothing in a workspace that isn't stale.
- Roga still can't tell ahead of time that a workspace is stale when its working copy was replaced on the same parent. Until jj refuses there, the window offers jj's actions, the sidebar doesn't mark the workspace, and the sidebar counts its files against git's `HEAD`, which can show changed files that jj's working copy doesn't have.
- Updating a stale workspace can rewrite the change its working copy was on, to record a file jj hadn't recorded yet. A workspace whose working copy is on top of that change is then stale in turn.
- Roga recognizes the refusal by jj's words, "The working copy is stale", as jj 0.48 says them. If a later jj says it otherwise, the dialog shows jj's words alone, as before.
