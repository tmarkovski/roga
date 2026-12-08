# 159. Draw changes jj won't rewrite as diamonds, and stress every change ID's prefix

Accepted on 2026-12-08. It changes how history's rows draw a jj change, which [decision 141](0141-make-roga-jj-aware-with-git-still-the-only-engine.md) set.

## Context

After the jj work through [decision 158](0158-make-or-move-a-bookmark-from-a-changes-menu-in-a-jj-workspace.md) merged on GitHub, Roga's own history in a jj workspace drew the merged changes with their change IDs all in gray, and only the merge and the working copy stressed their prefixes. That read as though the merged changes weren't jj changes. They were: each carries its `change-id` header, which a merge commit keeps. Two things made them look otherwise.

- Decision 141 stressed a prefix only for the changes `jj log` shows by default, on the grounds that jj only works out prefixes for those. That isn't so. jj works one out for any change. It counts within the changes `jj log` shows by default first, so theirs stay short, and a prefix for any other is long enough to name it among all of them, two to five letters in Roga's history. `jj log -r mo` names the change whose ID starts `moupppmu`, though `jj log` doesn't show it by default.
- `jj log` hides merged changes by default because jj won't rewrite them, and draws those it does show, such as the trunk, as `◆` rather than `○`. Roga drew both the same, so history had no way to say which changes its menus can edit ([decision 149](0149-start-a-new-change-or-edit-one-from-history-in-a-jj-workspace.md)).

Roga already draws the rest of jj's marks its own way: a red cross for a conflict, as `jj log` draws `×`, and the ring where you are, as it draws `@`.

## Decision

**A change jj won't rewrite is a diamond** in history, in its lane's color, where other changes have a dot. It's 9 points corner to corner, a point wider than the dot, which makes them look the same size, and its corners leave a gap inside the ring that says you're here. That ring is often on a diamond, since it moves to the trunk's row while the working copy is empty after `jj new main`. Lines meet its corners as they meet a dot. A conflict's cross still takes its place, and the row for uncommitted changes is still a ring. VoiceOver adds "immutable" after the change ID, which is jj's word for it. A worktree that isn't a jj workspace has no diamonds, as it has no change IDs.

**What jj won't rewrite comes from `immutable_heads()`.** Roga asks jj for those commits with the other things it reads at each history load, and marks them and their ancestors as history puts its rows in order. Rows come children first, so a row's mark is settled before the row comes, and it costs one look at each marked row's parents. That covers all of history however large it is, and follows a config that changes `immutable_heads()`. A commit git made that jj hasn't read yet, such as one from `git commit` in a jj workspace, keeps its dot, since jj would let it be rewritten once it reads it, and Roga runs jj without reading git's refs (decision 141).

**Every change ID's prefix is stressed,** for the newest 10,000 changes besides those `jj log` shows by default, with one more `jj log` at each history load. A row past those keeps its change ID in gray. History waits for jj before its first rows, so the limit keeps that wait short: in a repository of 200,000 commits, jj took 0.16 seconds for the newest 10,000, 0.09 more than the other commands, and 0.01 more in Roga's own, of about 650. Without jj, rows still show change IDs without stress, as before.

The design is on the canvas's "Changes jj won't rewrite" page, drawn by the app's own row view.

## Consequences

- Most of a jj repository's history is diamonds, and the dots are the changes that can still be rewritten, as in `jj log -r ::`.
- In a repository of more than 10,000 changes, rows below the newest 10,000 have no stress on their change IDs. Their diamonds are still right.
- A change that git made and jj hasn't read is a dot even when it's on the trunk, until jj next runs.
- A config whose `immutable_heads()` jj can't read already failed the `jj log` of what it shows by default, which uses it, so history goes without jj's state then, as before.
