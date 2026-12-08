# Dragging changes in a jj workspace

Boards for picking changes up in a jj workspace's history and dropping them somewhere else. They're on the Dragging changes in jj page of the design canvas [yaga layout options](https://claude.ai/artifact/4WQVua6gwKqSBoiRdf2FhX#page-jjdrag), and [`boards.py`](boards.py) draws every board. Five boards each show one moment of a drag, and Try it is the whole window working. They all run the same component, with a small model of jj standing in for jj itself, and each static board opens it at its moment. The repository, its changes and the agent in it are made up.

Today a jj workspace in Roga can rebase a change and everything on it onto another ([decision 151](../../decisions/0151-rebase-onto-a-change-and-delete-a-bookmark-in-a-jj-workspace.md)), abandon a change ([decision 155](../../decisions/0155-abandon-a-change-from-history-in-a-jj-workspace.md)) and take an edit back from the branch row ([decision 154](../../decisions/0154-undo-a-jj-edit-from-the-branch-row.md)). Selecting several rows only shows their combined diff ([decision 56](../../decisions/0056-the-panels-show-a-run-of-commits-two-commits-a-branch-or-a-stash.md)). These boards try making the selection something you act on: pick up one change or several, drop them somewhere, and the graph rearranges.

## What jj does with it

Every drop maps to one jj command, and every command records one operation, so one drop is one thing to take back. Each of these was checked against jj 0.48, the oldest version Roga reads:

| Where you let go | What happens | jj runs |
| --- | --- | --- |
| Between two rows on one line | The selection slots in between them. | `jj rebase -r S -A lower -B upper` |
| A row's bottom edge | The selection goes right under that change, which then sits on top of it. | `jj rebase -r S -B T` |
| A row's top edge | The selection goes on top of that change, under anything that was on it. | `jj rebase -r S -A T` |
| On a row: Move onto | The selection starts a new line on that change. The gap it leaves closes. | `jj rebase -r S -o T` |
| On a row: Squash into | The selection's edits go into that change, and the selection goes away. | `jj squash --from S --into T -u` |
| On a row: Merge into | That change gets the selection as another parent. Nothing else moves. | `jj rebase -s T -o 'T- \| S'` |
| On a row: New merge change | A new working copy starts with both as parents. | `jj new T S` |
| On a row: Duplicate onto | Copies of the selection go onto that change, with new change IDs. | `jj duplicate S -o T` |
| A bookmark on a row | The bookmark moves there. | `jj bookmark set B -r T` |

⌫ abandons the selection (`jj abandon`) and ⌘D duplicates it in place.

What you select is what moves. Every move uses `-r`, which lifts out just the selected changes and closes the gap they leave, rather than `-s` or `-b`, which carry along everything on top. To take a change with everything on it, ⌥-click it, which selects its descendants too, and drag that. `-r` can also drop a change onto something that sits on top of it, which `-s` refuses.

When the selection is a run of changes from one line, it stays a run when it lands. When it's changes from separate lines, jj puts them side by side, so a drop on an edge makes whatever sits on top of them a merge with both as parents.

## The edges of a row

A row is 28 points tall. The top 8 and the bottom 8 are its edges, and the 12 between them are the row itself.

- Letting go on a row's bottom edge puts the selection right under that change.
- Letting go on its top edge puts it right on top.
- When the rows on either side of the gap are parent and child, both edges mean the same place, between them.

An edge drop never asks. Reordering is the thing you'll do most, and the edge already says exactly where. The drop line starts at the lane of the line the selection will join, so when two lines sit next to each other in the list you can see which one you're about to land in.

## The middle of a row

A drop on the middle of a row could mean five different things: move the selection onto it, squash it in, make the selection another parent of that change, start a new merge with both, or copy it there. So letting go there opens a menu:

| Menu item | Shortcut |
| --- | --- |
| Move onto | Return, once the menu opens |
| Squash into | Hold ⇧ as you let go, which skips the menu |
| Merge into | Hold ⌘ as you let go |
| New merge change with | |
| Duplicate onto | Hold ⌥ as you let go |

A choice that can't work on that row is dimmed, with the reason in its tooltip. Holding its key shows the reason by the pointer, and letting go then does nothing. While you're over a row, the label by the pointer lists what letting go offers and the keys under it. Holding a key changes the label to what that key will do.

Two other ways of choosing were tried and dropped, and commit `e4b0270` has a standalone page with all three:

- Moving on a plain drop, with ⌥, ⇧ and ⌘ for the rest. It's quicker, but squash and merge would hide behind keys people won't find, and only ⌥, which copies in Finder, means anything on the Mac already.
- A small target for each choice at the row's right end while you hover it. They're easy to find, but small to hit while dragging, and they cover the end of the row you're aiming at.

The menu costs one click, on a drop you'll make less often than a reorder, and moving, squashing and merging do very different things to your work.

The right-click menu has the choices that make sense without a drop target: New merge change for a selection from two lines, Squash together, Squash into parent, Duplicate, Select what's on top and Abandon.

## Seeing the result first

While you drag, the right panel, which otherwise shows the Operation Log, says what letting go would do. With **Also draw the result** it draws the graph as it would be afterwards too. The list itself doesn't move under the pointer, so the row you're aiming for stays where it is.

The panel also says when the drop would cause a conflict, turn a change into a merge, or rewrite another workspace's working copy. A row that can't take the drop gets a red outline, and the panel says why, as for a change jj won't rewrite.

## Taking it back

Each drop ends with a line in the branch row, like `Moved nzsmuvlw under kxwlpyoq · 1 conflict`, and decision 154's Undo button. ⌘Z and ⇧⌘Z work too.

The Operation Log can also take back one operation from the middle of the history, as `jj op revert` does, without touching the ones after it. That only works cleanly when no later operation touched the same changes. When one did, jj makes the changes divergent and the bookmarks conflicted, as in `topic??`, which is harder to clean up than the operation you wanted gone. So the log offers Delete only on an operation no later one overlaps, and Undo to Here on the rest, which takes the repository back to just before it, along with everything after (`jj op restore`).

## What testing against jj turned up

- A reorder that makes a conflict goes through anyway. jj records the conflict, and moving the change back clears it. The boards mark a conflicted change with an × and counts conflicts in the branch row.
- jj refuses to rewrite the changes it won't touch, which Roga draws as diamonds ([decision 159](../../decisions/0159-draw-changes-jj-wont-rewrite-as-diamonds.md)), and records nothing.
- Rewriting a change that another workspace's working copy is on leaves that workspace stale until it updates, or until the edit is taken back. The boards' agent workspace shows ↻ on its tab when that happens.
- `jj squash` without `-m` or `-u` opens an editor for the combined description, so Roga has to pass one. Squashing also moves the source's bookmarks to the target.
- Making exactly the same rewrite twice within a second, as in a drag, ⌘Z and the same drag again, fails with `Newly-created commit … already exists`, because the new commit comes out identical down to its timestamp. Running it again a second later works, so JJEdits could wait and retry once.
- `jj new` makes a merge even when one parent is already an ancestor of the other. The boards turn New merge change off then.
- `jj undo` and `jj redo` refuse operations from another workspace without `--allow-cross-workspace`. Roga's own Undo ([decision 154](../../decisions/0154-undo-a-jj-edit-from-the-branch-row.md)) reverts exactly the edit's operations, so it doesn't run into that.
- `jj arrange`, added in jj 0.39, rearranges changes in a terminal screen. It has no form Roga could run, so there's nothing in it to reuse.

## Suggested

- **Edges insert without asking.**
- **Always draw the result.** Words are enough for a simple reorder. The drops that surprise people, like picks from two lines turning a change into a merge, are easier to catch in the drawing than in a sentence.
- **Delete in the Operation Log only where it's clean,** and Undo to Here everywhere else.

## Open questions

- Roga's Operation Log calls this Revert today, which is jj's word, as [decision 143](../../decisions/0143-speak-jjs-language-in-a-jj-workspace.md) asks for. Delete reads more plainly in a list, but jj doesn't call it that.
- When both changes in a squash have descriptions, the boards keep the target's, which is `-u`, and drops the others. Roga could offer to combine them instead, but that needs somewhere to edit the result.
- The boards' history fits without scrolling. The app's history doesn't, so a drag needs to scroll the list near its top and bottom edges, and the preview has to stay readable while it does.
- There's no way to reorder from the keyboard. Something like ⌥⌘↑ and ⌥⌘↓ to move the selection one row could cover the edges, and the right-click menu already covers most of the rest.
- An NSMenu item's key equivalent needs a key, not just a modifier, so the menu can't show ⇧, ⌘ and ⌥ the way the boards do without drawing them itself.
- Whether a drop that rewrites an agent's working copy should ask first. The boards say so in the panel and go ahead, as decision 154's Undo does.
