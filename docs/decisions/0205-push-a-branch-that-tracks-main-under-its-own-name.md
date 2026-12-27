# 205. Push a branch that tracks main under its own name

Accepted on 2026-12-27. It changes what `↑` does for a branch whose upstream is the main branch, from [decision 120](0120-say-how-far-the-branch-is-from-main-and-make-its-menu-a-popover.md), and what **Push** does in another branch's menu, from [decision 65](0065-one-menu-for-a-commit-or-a-branch.md).

## Context

`git worktree add -b fix ../fix origin/main` makes a branch called `fix` that tracks `origin/main`, and so does `git switch -c fix origin/main`. Worktrees made outside Roga often start that way. The ones New Worktree makes don't, since they start from a commit.

`↑` ran a plain `git push` for such a branch. git refuses that when the branch and its upstream have different names, under `push.default=simple`, which is its default. Decision 120 left it that way so that `↑` couldn't put a branch's commits on main. But `↑` was orange, as if a click would work, and the only way on was a terminal.

**Push** in the menu of a branch that isn't checked out had no such exception. It ran `git push origin fix:main`, which puts the branch's commits on main straight away, without asking.

Both compared the upstream with one branch, the one `origin/HEAD` names. In a fork, where new branches start from `upstream/main`, `upstream/main` passed for any other branch, so `↑` ran `git push upstream fix:main`.

## Decision

**A branch that tracks the main branch is pushed under its own name, which becomes its upstream.** `↑` runs `git push --set-upstream origin HEAD`, as it does for a branch that has no upstream. The tooltip says `Push fix to origin for the first time` over the command.

**Push in a branch's menu does the same,** with `git push --set-upstream origin fix:fix`. It names both ends because, with `push.default` set to `upstream`, git sends a branch given only by its name to its upstream, which is main. `HEAD` always goes to the branch's own name.

**The main branch counts on any remote, and here.** An upstream is the main branch when it has the main branch's name, whether that's `origin/main`, `upstream/main` or the local `main`, which `branch.autoSetupMerge=always` makes a new branch track.

**Being behind main doesn't stop the push,** since main isn't where it goes. `↑` is orange then, beside `↓`.

**While there's no telling which branch is main,** `↑` keeps the plain push, which refuses, for a branch whose upstream has another name. **Push** in a branch's menu is off for it, since there's no plain push for a branch that isn't checked out. History's refs say which branch is main when the branch row hasn't worked it out, as when main itself is checked out.

## Consequences

- After the push the branch tracks its own branch, so `↑` and `↓` count against that, and how far it is from main moves to the branch's Details, with **Rebase onto origin/main** and **Merge origin/main**. A pull no longer brings main in.
- Where the push goes follows git's settings for the branch, as a first push does. In a fork without `remote.pushDefault`, a branch that tracks `upstream/main` goes to `upstream`, as `git push` would send it.
- A branch that someone means to push to main from another name can't be pushed there from Roga. It never could from `↑` with git's default settings.
- With `push.default` set to `upstream`, the plain push did put such a branch's commits on main. `↑` no longer does.

## Alternatives considered

- **Pushing `HEAD` without `--set-upstream`.** The push goes through, but the branch still tracks main, so `↑` goes on counting the same commits.
- **Doing this only in a linked worktree.** What makes git refuse is the branch's upstream, and a branch in the main worktree can have the same one.
- **Asking first.** There's one thing a push of such a branch can sensibly mean, and the tooltip shows the command.
