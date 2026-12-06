# 135. One row for each branch, with a cloud for each remote that has it

Accepted on 2026-12-06. This changes how [decision 119](0119-branches-on-one-line-and-what-the-pointer-lights-up.md) lists a remote's branches and what it lights up when the pointer rests on one, and where [decision 50](0050-branches-in-folders-at-each-slash-of-their-names.md) puts a remote's folders. It's the second of the two steps that [decision 134](0134-color-a-branch-by-the-remote-its-upstream-is-on.md) began, and its clouds take that decision's colors. Option A was picked from four on the Local and remote page of the design canvas, and [`docs/design/local-and-remote/`](../design/local-and-remote/README.md) has the script that draws them.

## Context

Decision 119's panel listed a branch that had been pushed twice: once under Branches, and again under its remote, after the remote's row. In a fork with `origin` and `upstream`, `main` was three rows in three places. Nothing in the branch's own row said whether it had been pushed or where. The tint that pointing at a row added was what tied the copies together, and a remote with hundreds of branches pushed the remotes, tags and stashes far down the list.

## Decision

**Each branch has one row, which stands for every remote's copy of it as well.** After the row's counts, a cloud for each copy says which remote has it, in that remote's color:

- filled for its upstream,
- dashed for an upstream that's gone from its remote, as after a fetch that prunes once a pull request is merged,
- outlined for another remote's branch of the same name that nothing here tracks.

The upstream comes first, then the others in the order remotes take their colors. No cloud means no remote has it. A branch whose upstream has another name says that name after its clouds, in gray, as `tm/fix-labels` after `fix-labels`.

**Branches has the branches here, and Only on remotes has the rest.** Only on remotes lists each branch that a remote has and that nothing here has or tracks, once however many remotes have it, with an outlined cloud for each. Its rows have a dashed branch in light gray where a branch here has its icon, their names are gray, and one that's merged on every remote that has it says `merged`. It goes in folders at each slash, as Branches does, and it's there only while it has a row. Remotes lists the remotes, without their branches under them.

A remote's branch goes with the branches here that track it. One that nothing tracks goes with the branch here of the same name, and without one, it's under Only on remotes, with the other remotes' branches of that name.

**Clicking a cloud selects its copy's commit,** and the row stays selected while history shows it. Each cloud has a tooltip of its own: the copy's name with its remote, whether the branch here tracks it and how far apart they are, or that nothing does, and when it last changed. VoiceOver can't click a cloud, so a row's actions select each copy, as in **Select origin/main**. Clicking a row under Only on remotes selects its first remote's copy, and double-clicking checks that copy out.

**The menus act on the copies too.** A branch's menu ends with **Delete from origin…** for each remote's copy, after **Delete branch**, since those copies don't have rows of their own any more. A branch only on remotes has the menu of its first remote's copy, with **Delete from origin…** for each remote that has it. When more than one remote has it, **Check out from** › with each remote's copy takes the place of **Check out**, because git can't tell which one the new branch should track. `git switch release/2.2` refuses for the same reason, unless `checkout.defaultRemote` says which.

**History's badges join the same way.** The remotes' branches of one name on a commit that no branch's badge takes share one badge, where each had its own before. It has a cloud for each, filled for the ones a branch here tracks, and it's named for the first in the order remotes take their colors, which double-clicking it checks out. Its menu has **Check out from** › when there's no branch here of their name, as the row under Only on remotes does.

**The filter matches a branch by its name or by a copy's name with its remote,** so `upstream/` finds every branch that upstream has, whether a branch here tracks it or not, and `tm/fix-labels` finds `fix-labels`. A remote's row matches by its own name.

**Pointing at a branch lights up its worktree's tab,** in its color. Decision 119 also tinted its upstream's row, which is now its own row. Pointing at a tab still tints its branch's row.

## Consequences

- A pushed branch is one row, and the row says which remotes have it and which one it tracks. The list is as long as the branches here and the ones only on remotes, and a remote with thousands of branches no longer pushes the remotes and tags down past them.
- Deleting a branch here leaves its copies on remotes, and the row moves to Only on remotes rather than disappearing, which says so.
- The arrow keys move from row to row, so they select a branch here rather than its copies. A copy is selected by clicking its cloud.
- A branch in another worktree swaps its counts and clouds for its button while the pointer is on it, as decision 119 swaps its counts, so its clouds can't be clicked then.
- Roga's menus have no icons yet, so **Check out from**, **Delete from…** and **Set upstream** name their remotes in words, where the boards drew each remote's cloud before them.
- The boards also have pointing at a row light every copy it stands for in history, pointing at a cloud light only its copy there, and pointing at a badge tint its row. None of that is built: the panel doesn't light anything in history yet.
- Which of a remote's folders were closed doesn't carry over. Only on remotes' folders are one setting across remotes, stored as `refs/remotes/*/tm/`, since a branch's name can't have an asterisk.

## Alternatives considered

- **B: the upstream's cloud in the corner of the branch's icon,** and a cloud alone for a branch only on remotes. It leaves the most room for names, but it can only show one remote, and a cloud that small is hard to read next to a worktree's icon or the lock.
- **C: a column for each remote,** with a dot in it. It's the easiest to scan down for what isn't pushed, but it's a table in a list, it costs every row 18 points, and with one remote it's a column of dots that says less than a cloud.
- **D: the remote's name as a tag.** It's the plainest for someone new, but with one remote every pushed branch says `origin`, and two tags take 90 points from the name.
- **Keep decision 119's rows under each remote.** It's the layout git's own commands follow, but it's what made a pushed branch two or three rows.

A was picked because its cloud is the one history already puts on a badge, so one mark means the same in both places, and filled and outlined match jj's tracked and untracked remote bookmarks one to one.
