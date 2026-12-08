# 149. Start a new change or edit one from history in a jj workspace

Accepted on 2026-12-07. It gives a jj workspace what [decision 37](0037-double-click-a-commit-to-go-to-it.md)'s double-click and [decision 65](0065-one-menu-for-a-commit-or-a-branch.md)'s Check out do elsewhere, which [decision 143](0143-speak-jjs-language-in-a-jj-workspace.md) took away there until jj had its own.

## Context

Dogfooding Roga in its own repository, the working copy sat on an old `main` after a fetch had moved `main` on. Decision 148's ↓ rebases onto the trunk, but there was no way to put the working copy anywhere else. Double-clicking a row, a bookmark's badge or a bookmark's row in the refs panel did nothing in a jj workspace, and right-clicking offered only Copy, Review and Replay. Decision 143 listed this among what it left out: no commands on a change's row, such as `jj new` and `jj edit`. Moving the working copy took a terminal.

## Decision

**New change here starts a new, empty change on the one that was clicked.** It's in the menu of a change's row in history. On a bookmark, its badge or its row in the refs panel, it's New change on main, or New change on main@origin for a remote's copy. It runs `jj new` with the commit's ID, which is the commit that was clicked even when jj has more than one commit for the change. The branch row says Started a new change on main, or on the change's ID where there's no bookmark.

The working copy's change stays where it was. jj drops it if it's empty and has no description. Otherwise it stays as a change of its own, and history still shows it, since history starts from every head jj shows (decision 141). Its files don't come along, because that would be a rebase, which ↓ does onto the trunk.

**Double-clicking does the same,** on a change's row, on a bookmark's badge and on a bookmark's row in the refs panel. A row with a bookmark on it is named by the bookmark. Nothing is rewritten and nothing is lost, so it doesn't ask, as decision 37 goes to a commit without asking when nothing would be lost. VoiceOver's action for the refs panel's row is New Change, where it's Check Out elsewhere.

**Edit this change moves the working copy into the change,** with `jj edit` and the commit's ID. From then on, what changes on disk goes into that change, and jj rebases what's on top of it. It's only in the menu, not on a double-click, because the next file that's saved rewrites the change. The branch row says Editing and the change's ID.

**Neither is offered where it would go wrong:**

- The change the working copy is on has no New change here, and a double-click there does nothing. The working copy's own row has New change for that.
- No workspace's working copy has either, this one's or another's. That workspace is still writing the change: a new change on it would leave this workspace stale each time that one recorded its files, and editing it would have two workspaces record files into one change.
- Edit this change is only on a change jj lets be rewritten, which leaves out the trunk, tags and remote bookmarks jj doesn't track. Each history load reads which changes those are with the changes `jj log` shows by default, which take in every one of them, so it adds no jj run.

Both run as the other jj edits do (decision 142), one at a time, and not while the workspace is stale. Neither asks about other workspaces, because neither rewrites anything as it runs.

## Consequences

- A double-click can leave the working copy's files behind in their change without asking. History shows that change on its own line, and Edit this change on it goes back to it.
- Editing a change that another workspace's working copy is on top of leaves that workspace stale the next time jj records files here. Roga asks before the edits that rewrite a change straight away, but not before this one.
- Still left for later: rebasing onto any change rather than only the trunk, `jj abandon`, `jj duplicate`, and making, moving or deleting bookmarks.
