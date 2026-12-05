# 133. Say the branch's upstream under its name, and leave main to the popover

Accepted on 2026-12-05. This changes the line under the branch's name in the branch row, which [decision 120](0120-say-how-far-the-branch-is-from-main-and-make-its-menu-a-popover.md) made say how far the branch is from the main branch on the remote. The line now says the branch's upstream and how far the branch is from it, and how far it is from main is only in the branch's popover.

## Context

Decision 120's line said `4 ahead, 12 behind origin/main` for every branch except the main branch and branches that track it, which said their upstream instead, as in `origin/main · up to date · fetched 4 min ago`. That left two problems.

- The line didn't say which remote a branch tracks. In a repository with more than one remote, such as a fork with `origin` and `upstream`, you had to open the popover to see where `↑` would push.
- The main branch's line ended in when Roga last fetched. Roga fetches by itself each time it becomes active ([decision 20](0020-fetch-when-yaga-becomes-active.md)), so the line nearly always said `fetched just now`, which told nobody anything.

## Decision

**The line under the branch's name says its upstream and how far the branch is from it,** for every branch, as in `origin/agent/fix · 2 ahead` and `origin/main · up to date`. The words match the counts at the row's right end, which pull and push against the same upstream.

- A long upstream's name is cut in the middle, and how far the branch is from it is never cut.
- A branch without an upstream says why instead: `Not pushed yet`, `Upstream branch missing` or `No remote`.
- It leaves out when Roga last fetched, which the Fetch button shows while a fetch runs and says in its tooltip. After a fetch that failed, it says how old its counts are, as in `origin/main · up to date · as of 2 h ago`, or `couldn't reach origin` when Roga has never fetched there.
- A detached `HEAD`, a branch without commits and a locked worktree read as decision 120 has them.

**How far the branch is from main is only in the popover,** in its Main section, with which files a merge would conflict in and Rebase and Merge, as decision 120 has it. The orange `· 2 files would conflict` leaves the row with it.

## Consequences

- The row's two kinds of ahead and behind, which decision 120 worried people would mix up, become one kind: the words and the arrows both count against the upstream.
- A merge with main that would conflict no longer shows in the row. It shows when someone opens the popover, which is a click away, and `git merge-tree` still runs after each look so that the popover has it at once.
- In a repository with several remotes, the line says which one each branch tracks.

## Alternatives considered

- **Keep main's distance and add the upstream,** as in `origin/agent/fix · 4 ahead, 12 behind origin/main`. It doesn't fit at 329 points with a long branch name, and it puts two kinds of count side by side again.
- **Keep the orange conflict note after the upstream.** It's main's comparison too, and with it the line would again mix the upstream with main.
