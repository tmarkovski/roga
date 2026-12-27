# 206. Force push only over the branch's own remote branch

Accepted on 2026-12-27. It changes when Force Push is offered and what it runs, from [decision 19](0019-pull-and-push-from-the-branch-in-the-title-row.md).

## Context

Force Push ran `git push --force-with-lease --force-if-includes`, which leaves it to git's settings what goes where.

- With `push.default` set to `upstream`, a branch that was started from `origin/main` takes main's place on the remote.
- With `push.default` set to `matching`, or a refspec in `remote.origin.push`, every other branch that has moved is force pushed along with it.
- With `remote.pushDefault`, the push goes to another remote than the upstream's, which is the one the dialog talked about.
- For a renamed branch, git refuses the command under its default settings, and naming both ends isn't enough. `--force-if-includes` looks for the remote's commits in the reflog of a local branch with the remote branch's name. After a rename there's no local `agent/fix`, so git rejects even a push that only replaces the branch's own commits.

## Decision

**Force Push only overwrites the remote branch that a push of the branch goes to,** which [decision 205](0205-push-a-branch-under-its-own-name-unless-it-was-renamed.md) settles: the one with its own name, or with the name it had before it was renamed. The dialog's counts and commits are about that one. Force Push is off while the remote has no such branch.

**The command names both ends in full,** as in `git push --force-with-lease --force-if-includes origin refs/heads/fix:refs/heads/fix`. No setting sends that anywhere else, or anything else along. It pushes the branch the dialog was about even when another one has been checked out since, and it can't move a tag that has the branch's name. When the branch still tracks the one it was started from, `--set-upstream` makes its own its upstream, as `↑` does.

**A renamed branch is force pushed over the commit the dialog was about,** with `git push --force-with-lease=refs/heads/agent/fix:<commit> origin refs/heads/fix-login:refs/heads/agent/fix`. git refuses when the remote branch is on any other commit, even if a fetch has brought that one in since.

**Roga checks what `--force-if-includes` would have.** Before it asks about a renamed branch, it looks for the remote branch's commit in everything the branch has contained, from its own reflog. When it isn't there, there's no question, and a message says `origin/agent/fix has commits that aren't in the reflog of fix-login, so they may be someone else's. Pull them first, or if they're yours, force push from a terminal.`

## Consequences

- The note in the dialog says what git checks. For a renamed branch that's whether the remote branch has moved, since what the branch has contained is already known by then.
- A branch that was started from `origin/develop` can't take its place, whatever git's settings say.
- A branch that was pushed from a terminal without becoming the upstream can be force pushed.
- The box for a commit says that amending will need a force push when the commit is on that same remote branch, whichever branch the upstream is. The rebase dialog doesn't say it for a branch that was started from its upstream.

## Alternatives considered

- **Only naming both ends for a renamed branch, with both options.** git rejects every such push. It goes through when there happens to be another local `agent/fix`, and then it's that branch's reflog git goes by.
- **`--force-with-lease` without the commit.** It trusts the remote branch as last fetched, and Roga fetches by itself ([decision 20](0020-fetch-when-yaga-becomes-active.md)), so it could overwrite commits that arrived while the dialog was open.
- **Short names at both ends.** When the remote has no such branch and a tag has the name, git moves the tag.
