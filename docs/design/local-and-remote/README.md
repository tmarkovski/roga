# Local, remote or both

Boards for giving each branch one row in the refs panel, with marks that say whether it's here, on a remote or both, which remote its upstream is on, and which worktree has it. They're on the "Local, remote or both" page of the [Roga design canvas](https://claude.ai/artifact/4WQVua6gwKqSBoiRdf2FhX#page-localremote), and [`boards.py`](boards.py) draws every board. The colors from the last two boards are built, as [decision 134](../../decisions/0134-color-a-branch-by-the-remote-its-upstream-is-on.md), and option A's one row per branch as [decision 135](../../decisions/0135-one-row-for-each-branch-with-a-cloud-for-each-remote-that-has-it.md). What pointing lights up in history, from "A in the window", and the clouds in A's menus aren't built.

The story is a fork of tideline, with `origin` as the fork and `upstream` as the original, because a remote's color only matters once there are two.

- **Today**: decision 119's panel, where a pushed branch is a row under Branches and another under each remote that has it.
- **A**: a cloud for each remote after the branch's counts, in that remote's color. Filled when the branch here tracks it, outlined when the remote has a branch of that name that nothing here tracks, dashed when the upstream it tracked is gone.
- **B**: the upstream's cloud in the corner of the branch's icon, and a cloud alone for a branch that's only on a remote.
- **C**: a column for each remote, with a dot in it.
- **D**: the remote's name as a tag.

Every option keeps decision 119's left icon for the local side and draws a dashed icon where there's no branch here. The list has two sections: Branches, for every branch you have, and Only on remotes, for the ones you don't.

After those come every state a row can be in under each option, how remotes get their colors, history's badges with colored clouds, and the panel as jj bookmarks, where filled and outlined are jj's tracked and untracked remote bookmarks.

## A, taken further

A was picked on 5 December 2026 to take further. Three boards follow it: the whole window, showing what pointing at a row, a cloud or a badge lights up; A's menus, where a row standing for copies on two remotes asks which one; and what pushing, checking out, pruning, deleting, changing the upstream and adding a remote do to a row.

The last board, "A branch in its remote's color", draws the user's idea from the same day. A local branch takes the color of the remote its upstream is on: filled when it's checked out here, outlined when it isn't, and gray with no upstream. A remote's branch drops `| origin` for its cloud alone. The first remote takes sky and the second gold, so a repository with one remote looks as it does today, except that the branch here is filled sky where it was green. Sky first was settled the same day.

The board after it drops the check. In history the fill already says which branch is here. In the panel, where the branch here would otherwise look like any other branch on its remote, its name is filled like its badge. It compares that with the check, the name in its remote's color, the icon filled and the whole row filled. A detached HEAD, and a branch here with no upstream, are filled gray. The filled name was picked the same day.

## Regenerating the boards

It borrows the styles, icons and panel from [`../branch-list/boards.py`](../branch-list/boards.py). Read `project/canvas.json` from the canvas into a folder first, so that the merge starts from what's live, then:

```bash
uv run docs/design/local-and-remote/boards.py --out <folder> --canvas <folder>/project/canvas.json
```

It writes the `Rb-*.dc.html` boards into `<folder>/project/` and replaces this page's boards and notes in that `canvas.json`, leaving every other page alone. Publish those files to the canvas.
