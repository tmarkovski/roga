# 151. Rebase onto a change, and delete a bookmark, in a jj workspace

Accepted on 2026-12-07. It adds two of the things [decision 149](0149-start-a-new-change-or-edit-one-from-history-in-a-jj-workspace.md) left for later: rebasing onto any change rather than only the trunk, and deleting bookmarks.

## Context

Dogfooding Roga on its own repository, decision 150's change had to go on top of decision 149's, so that one pull request carried both, and 149's bookmark then had to go, here and on origin. Roga's menu in a jj workspace had New change, Edit this change and Track, and ↓ rebased only onto the trunk. Neither the rebase nor the deletion could be done without a terminal. In git's menu, a branch has Rebase onto it and Delete, which decision 143 took away in a jj workspace until jj had its own.

## Decision

**Rebase onto main moves what the working copy is on onto the change that was clicked.** It's in the menu of a change's row in history, of a bookmark's badge and of a bookmark's row in the refs panel, after New change and Edit this change. It's Rebase onto main on a bookmark, Rebase onto main@origin on a remote's copy, and Rebase onto this change elsewhere. It runs `jj rebase -b @` with the commit's ID as the destination, which is what `jj rebase -d` does by default and what ↓ runs onto the trunk (decision 148). Every change between the two that the destination doesn't have moves onto it, with the bookmarks on them, and the working copy on top. The branch row says Rebased onto main, or onto the change's ID where there's no bookmark.

To move a bookmark's changes that the working copy isn't on, start a new change on the bookmark first, by double-clicking it, then rebase. That's how decision 150's change went onto decision 149's.

It's only offered where jj would move something, and not where it would refuse for a reason Roga can tell ahead of time:

- Not on a change the working copy's parent has, the parent included. jj moves nothing there.
- Not on a change on top of the working copy, which would go on top of itself.
- Not on any workspace's working copy, for the reason decision 149 gives for New change.
- Not when the parent is a change jj won't rewrite, such as the trunk's, unless the destination is on top of it, where only the working copy moves.

History's graph answers the first and last of these as the menu opens, as it does for `HEAD` in git's menu.

When the rebase would move another workspace's working copy, Roga asks first, as it does for the other edits that rewrite a change (decision 142). There's no double-click for it, since a double-click starts a new change.

**Delete bookmark… deletes a bookmark here and on each remote where jj tracks a copy.** It's at the end of the menu of a bookmark's badge and of its row in the refs panel, as git's Delete is. It always asks first: Delete feature? jj deletes it here and on origin. Its changes stay in history. Then it runs `jj bookmark delete feature`, and `jj git push --remote origin --bookmark exact:feature` for each such remote.

jj itself marks a tracked copy to be deleted along with the bookmark, and deletes it the next time the bookmark is pushed. Roga pushes straight away, because ↑ only pushes the bookmark behind the working copy, and nothing in Roga would ever send the deletion. jj's push checks that the remote's copy is where jj last saw it, as for any push. A bookmark no remote has is only deleted here.

The trunk's bookmark has no Delete. Every workspace rebases onto it, and deleting it on the remote would delete the repository's main branch.

## Consequences

- Deleting a bookmark on a remote closes any pull request open from it, on hosts such as GitHub.
- If the push fails after the bookmark is deleted, it's gone here but still on the remote. The refs panel then lists the remote's copy under Only on remotes, and `jj git push --deleted` in a terminal finishes the job. Roga has no command for that.
- jj refuses a rebase that would move a change it won't rewrite further down than the parent, and Roga then shows what jj said.
- Still left for later: deleting a remote's copy and keeping the bookmark here, rebasing a change the working copy isn't on without moving the working copy first (`jj rebase -s` and `-r`), `jj abandon`, `jj duplicate`, and making or moving bookmarks other than through ↑.
