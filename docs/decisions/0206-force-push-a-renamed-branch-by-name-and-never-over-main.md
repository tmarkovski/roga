# 206. Force push a renamed branch by name, and never over main

Accepted on 2026-12-27. It changes when Force Push is offered and what it runs, from [decision 19](0019-pull-and-push-from-the-branch-in-the-title-row.md), for a branch whose upstream has another name on the remote.

## Context

Force Push ran `git push --force-with-lease --force-if-includes`, which leaves it to git's settings where the push goes. That's fine while the branch and its upstream have the same name. When they don't, there are two cases, and both went wrong.

**A branch that tracks main,** as `git worktree add -b fix ../fix origin/main` makes it. git refuses the push under `push.default=simple`, its default. With `push.default` set to `upstream`, it puts the branch in place of main on the remote. [Decision 205](0205-push-a-branch-that-tracks-main-under-its-own-name.md) keeps `↑` from pushing such a branch to main, but Force Push still could.

**A renamed branch,** as `fix-login` that still tracks `origin/agent/fix`. git refuses the plain command, and naming both ends isn't enough. `--force-if-includes` looks for the remote's commits in the reflog of a local branch with the remote branch's name. After a rename there's no local `agent/fix`, so git rejects even a push that only replaces the branch's own commits.

## Decision

**Force Push is off for a branch that only tracks main.** `↑` pushes it under its own name first, and from then on Force Push overwrites that.

**A renamed branch is force pushed by name, over the commit the dialog was about.** The command is `git push --force-with-lease=agent/fix:<commit> origin fix-login:agent/fix`. git refuses when the remote branch is on any other commit, even if a fetch has brought that one in since.

**Roga checks what `--force-if-includes` would have.** Before it asks, it looks for the upstream's commit in everything the branch has contained, from the branch's own reflog, which a rename keeps. When the branch never had it, there's no question, and a message says `origin/agent/fix has commits that fix-login has never contained. Pull them before you push.`

**A branch with its upstream's name keeps the command it had.** git's own check works there.

**While there's no telling which branch is main,** Force Push is off for a branch whose upstream has another name, since that could be main.

## Consequences

- The note in the dialog says what git checks. For a renamed branch that's whether the remote branch has moved, since what the branch has contained is already known by then.
- Where a repository keeps no reflogs, only the commits a renamed branch still has count, so a force push that would replace any is refused.
- The box for a commit no longer says that amending will need a force push when the branch only tracks main, and neither does the rebase dialog. The next push goes under the branch's own name.
- Someone who keeps main as the upstream and pushes under the branch's own name with `push.default=current` can't force push from Roga until `↑` has made that the upstream.

## Alternatives considered

- **Only naming both ends, with both options.** git rejects every such push. It goes through when there happens to be another local `agent/fix`, and then it's that branch's reflog git goes by.
- **`--force-with-lease` without the commit.** It trusts the remote branch as last fetched, and Roga fetches by itself ([decision 20](0020-fetch-when-yaga-becomes-active.md)), so it could overwrite commits that arrived while the dialog was open.
