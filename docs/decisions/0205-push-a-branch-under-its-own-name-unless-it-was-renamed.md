# 205. Push a branch under its own name, unless it was renamed

Accepted on 2026-12-27. It changes what `↑` does for a branch whose upstream has another name on the remote, from [decision 120](0120-say-how-far-the-branch-is-from-main-and-make-its-menu-a-popover.md), and what **Push** does in another branch's menu, from [decision 65](0065-one-menu-for-a-commit-or-a-branch.md).

## Context

A branch's upstream has another name than the branch in two cases.

**It was started from its upstream.** `git worktree add -b fix ../fix origin/main` makes a branch called `fix` that tracks `origin/main`, and so does `git switch -c fix origin/main`. Worktrees made outside Roga often start that way, from main or from another shared branch such as `develop`. The ones New Worktree makes don't, since they start from a commit.

**It was renamed.** After Rename Branch…, `fix-login` still tracks `origin/agent/fix`.

`↑` told the two apart by whether the upstream was the main branch. A branch that tracked main got a plain `git push`, which git refuses when the names differ under `push.default=simple`, its default. `↑` was orange all the same, as if a click would work, and the only way on was a terminal. Any other branch was taken for a renamed one, so a branch started from `origin/develop` went straight to `develop`. **Push** in the menu of a branch that isn't checked out made no exception for main either, and ran `git push origin fix:main`.

Which branch is main isn't a safe thing to go by. `origin/HEAD` stays as it was cloned when a remote changes its main branch, and in a fork the original's main can have another name than the fork's.

## Decision

**A branch is pushed under its own name, which becomes its upstream.** `↑` runs `git push --set-upstream origin HEAD`, as it does for a branch that has no upstream, and **Push** in a branch's menu runs `git push --set-upstream origin fix:fix`. That one names both ends because, with `push.default` set to `upstream`, git sends a branch given only by its name to its upstream.

**A renamed branch goes on to the remote branch with its old name,** as decision 120 has it, with `git push origin fix-login:agent/fix`.

**git's own record says whether a branch was renamed.** A rename writes `Branch: renamed refs/heads/agent/fix to refs/heads/fix-login` to the branch's reflog and takes the reflog along, so a second rename doesn't lose the first. Roga follows it back from the name the branch has now, since `git branch -c` copies the reflog with the renames of the branch it copied.

**Two renamed branches don't count.** One is a branch that was main, as after committing to main by mistake and renaming it. `main` and `master` always count as main here, and so does what any remote's `HEAD` names. With none of those to go by, any branch could be main. The other is a branch whose old name another branch here has taken, since the remote branch is that one's then.

**Being behind the branch it was started from doesn't stop the push,** since that isn't where it goes. `↑` is orange then, beside `↓`. What does stop it is a remote branch of its own name with commits it doesn't have, as when it was pushed from a terminal and amended since. `↑` is gray then, and a click opens the menu, with Force Push in it.

## Consequences

- After the push the branch tracks its own branch, so `↑` and `↓` count against that, and how far it is from main moves to the branch's Details, with **Rebase onto origin/main** and **Merge origin/main**. A pull no longer brings main in.
- Where the push goes follows git's settings for the branch, as a first push does. In a fork without `remote.pushDefault`, a branch that tracks `upstream/main` goes to `upstream`, as `git push` would send it. A branch that tracks one here goes to `origin`, or to the only remote.
- **Nobody can push a branch to `develop` from another name in Roga any more.** `↑` used to do that for a branch started from it.
- git drops what's in a reflog after 90 days, unless `gc.reflogExpire` says otherwise. A branch renamed longer ago than that is pushed under its new name, and so is one in a repository that keeps no reflogs.
- `git branch -m develop fix` still counts as a rename, so pushes go on to `develop`. The branch did have that name, and nothing git keeps says that others use it too.
- For a branch whose upstream has another name, Roga runs up to two more gits to find this out. For one that tracks `main` or `master` it runs none.

## Alternatives considered

- **Keeping off main only.** It leaves every other shared branch open, and it's only as good as Roga's idea of which branch is main.
- **Pushing `HEAD` without `--set-upstream`.** The push goes through, but the branch still tracks main, so `↑` goes on counting the same commits.
- **Doing this only in a linked worktree.** What makes git refuse is the branch's upstream, and a branch in the main worktree can have the same one.
- **Writing down renames in Roga's own settings.** It would miss the ones made in a terminal or by an agent.
- **Asking first.** There's one thing a push of such a branch can sensibly mean, and the tooltip shows the command.
