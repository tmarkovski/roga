# 207. Offer a force push once a branch has diverged

Accepted on 2026-12-28. It changes which count is orange on a diverged branch, and where Force Push is, from [decision 19](0019-pull-and-push-from-the-branch-in-the-title-row.md). What Force Push runs and overwrites stays as [decision 206](0206-force-push-only-over-the-branchs-own-remote-branch.md) has it.

## Context

After a branch that was pushed is rebased onto a new main, it's ahead of its remote branch by the rebased commits and behind it by the old ones. Roga took that for a branch that had missed someone's work. It showed a filled **Pull 1**, and a gray `↑ 2` that opened a menu with Push disabled. Force Push was only there while Option was held, and nothing said so.

Pulling is wrong then. It puts the old commits back beside the rebased ones, or stops with conflicts between two versions of the same change.

## Decision

**A diverged branch offers both ways on.** The menu that a gray count opens, the menu bar's Branch menu and the menu of the current branch in history have **Force push with lease…** as a row of its own while the branch and the remote branch it pushes to each have commits the other doesn't. Otherwise it's still behind Option in the first two, and not in the third.

**After a rewrite, the force push comes first.** When the branch has had every commit on that remote branch, what it's missing there was left behind here, by a rebase, an amend or a reset. `↑` is then orange, or a filled **Force push 2** where the next step is a filled button. `↓` is gray and opens the menu, so a pull is still there to choose. In the menus, Force Push takes Push's place and its shortcut. It always asks first, and names the commits it removes.

**Roga goes by the branch's reflog,** as `--force-if-includes` does, so it doesn't offer first what git would reject. It only looks once the branch has diverged.

**The main branch never gets this.** Its reflog has everyone's commits, from every pull, so having had them doesn't make them this person's to replace. Force Push is still in its menus.

## Consequences

- A branch that someone else has pushed to since still says Pull first, even when it was also rebased here.
- A branch rebased in another clone, or whose reflog has expired, says Pull first too, and Force Push is one click away in the menu.
- A branch that tracks main keeps an orange `↓` for main's commits, which are worth pulling, whatever happened to its own remote branch.
- Someone who pulled a teammate's commit into a shared branch and then reset past it is offered the force push first. The dialog lists the commit before anything runs.

## Alternatives considered

- **Only adding the row to the menu.** The filled button would still say Pull, which is the wrong thing to do after a rebase.
- **Comparing the changes in the commits**, as `git cherry` does, to see that the old ones were rebased. It misses a commit that was amended, squashed or changed while resolving a conflict.
