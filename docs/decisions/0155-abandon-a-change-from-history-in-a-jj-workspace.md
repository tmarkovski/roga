# 155. Abandon a change from history in a jj workspace

Accepted on 2026-12-08. It builds `jj abandon`, which [decision 149](0149-start-a-new-change-or-edit-one-from-history-in-a-jj-workspace.md) and [decision 151](0151-rebase-onto-a-change-and-delete-a-bookmark-in-a-jj-workspace.md) left for later, on the Undo of [decision 154](0154-undo-a-jj-edit-from-the-branch-row.md).

## Context

Abandoning a change from history's menu was asked for while dogfooding Roga in its own repository. A change's menu could start a new change on it, edit it and rebase onto it, but getting rid of it took a terminal.

`jj abandon` drops a change, moves the changes on top of it onto its parent, and deletes the bookmarks that point at it. jj doesn't ask first, and `jj op revert` brings it all back, which Undo now runs from the branch row.

## Decision

**A change's menu has Abandon this change.** It runs `jj abandon` on the change, and sits at the end of the menu with Delete bookmark…. It's offered where Edit this change is: only on a change jj lets be rewritten, and not on any workspace's working copy, since that workspace is still writing it. It isn't offered while a conflict is being resolved, as Rebase onto this change isn't.

**It asks only when there's more to it.** A change with no bookmark goes at once, and the branch row says "Abandoned X", with Undo, whose tooltip says "Restore X". When jj deletes bookmarks with it, the row reads "Abandon this change…", and it asks first:

| Where | Words |
| --- | --- |
| The question's title | Abandon X? |
| What it says, for one bookmark | jj deletes its bookmark feature too. |
| What it says, for more | jj deletes its bookmarks feature and fix too. |
| Its button | Abandon |
| The branch row while it runs | Abandoning… |
| Once it's done | Abandoned X |
| Undo's tooltip, and once that's done | Restore X, then Restored X |
| When jj refuses | Can't abandon X, or Can't restore X |

It also asks, as every jj edit does, when it would leave another workspace stale because that workspace's working copy is on top of the change.

## Consequences

- jj deletes a bookmark here with its change. A copy of it on a remote stays until something pushes the deletion, and Undo brings the bookmark back while it shows.
- The working copy's own row has no Abandon this change.
- One change at a time: abandoning several selected rows at once isn't built.
- Still left for later: `jj duplicate`, and making or moving bookmarks other than through `↑`.
