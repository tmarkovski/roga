# 207. Delete the merged branches only remotes have, and only as they were last fetched

Accepted on 2026-12-28. It gives the Only on remotes heading of the refs card the button that [decision 119](0119-branches-on-one-line-and-what-the-pointer-lights-up.md) put on Branches. It also changes what deleting any branch from a remote runs, from [decision 38](0038-one-delete-on-a-commit-with-its-branches-in-the-dialog.md) and [decision 121](0121-delete-a-folder-of-branches-or-the-branches-picked.md).

## Context

**Delete Merged…** on Branches deletes the merged branches here and leaves their copies on the remote. Each one's row then moves to Only on remotes, where it still says `merged`, and the only way to delete it there was **Delete from origin…** in its own menu, one at a time. A repository whose pull requests are merged without deleting their branches collects dozens of them.

Decision 121 left a folder of a remote's branches without a menu, since deleting them affects everyone who uses the remote. That still holds for branches nobody has merged. A merged branch takes no commits with it, but it can still be one that someone keeps on purpose, such as `production` or `release/2.2`.

Deleting from a remote also had a fault that one branch at a time made unlikely and dozens would not. `git push --delete` deletes whatever the remote has by then, and Roga only knows what the last fetch brought. When someone has pushed to the branch since, their commits go too, and the dialog has said that nothing would be lost.

## Decision

**Only on remotes has Delete Merged… in red, while there are branches for it to delete.** Its tooltip says how many and where, as in `Delete 8 merged branches from origin…`, whatever the filter leaves. A jj workspace has no such button, as on Branches.

**It only offers branches that take no commits with them.**

- **A remote's main branch has all of its commits.** That can be main's upstream, the branch that `origin/HEAD` names, or the branch of main's name on any other remote, since a fork's own main is often behind the one it was forked from. A branch that's only merged into the main branch here says `merged`, but it isn't offered until that has been pushed.
- **It doesn't have one of main's names.** Those are `main`, `master` and whatever a remote's `HEAD` names ([decision 205](0205-push-a-branch-under-its-own-name-unless-it-was-renamed.md)), so `origin/main` stays in a repository whose `origin/HEAD` names `develop`. Such a branch no longer says `merged` either.
- **It's a copy of the remote's branch of that name,** by the rules in `remote.<name>.fetch`. Someone who fetches pull requests can have `refs/pull/7/head` as `origin/pr/7`, and the remote has no branch `pr/7` to delete.

**It opens Delete merged branches from origin?**, with a switch for each branch that says when its last commit was and whose. The dialog says that their commits are all in main and that the branches will be deleted from `origin` for everyone.

- **A branch starts on when it has work of yours,** which is when its last commit has the repository's `user.email` and isn't one of main's own. `production` points to a commit that main has been on too, and so does a branch that a colleague has just started. Whose commit that is says nothing about the branch, so its switch says `Points to a commit on main from 3 weeks ago`, and it starts off.
- **The rest start off too,** and the dialog says so. Without an email, they all do.
- **Yours come first, and the button says how many are on,** as in `Delete 4 Branches`, because a long list scrolls.
- **A branch that has moved since the card listed it** is left out, unless it's still merged.

**A remote deletes a branch only while it's on the commit it was on when someone was asked,** with `git push --delete --force-with-lease=refs/heads/fix-login:<commit> origin refs/heads/fix-login`. This goes for every way of deleting from a remote: this button, **Delete from origin…**, history's **Delete…**, and the switch for the remote branch when deleting a worktree. When the remote has it on another commit, or a fetch has moved the copy here since, it stays, and a message says `origin/fix-login has changed on the remote. Fetch, then try again.`

**Each remote's branches go in one push,** which git answers for each branch. The ones it can't delete stay, one remote's refusal doesn't stop the next, and the dialog says which went and which didn't. Roga turns `push.followTags` off for the push, since with that on, git would push tags along with it that nobody has pushed yet.

**A branch the remote no longer has only loses its copy here.** Those are common, since Roga's fetches don't prune. git deletes the other branches in the push and says `stale info` about that one, which is also what it says about one that has moved. So when a push fails, Roga asks where each branch is with `git push --dry-run --porcelain`, which changes nothing and runs no hook. It deletes the copies of those that are gone with `git update-ref`, each only while it's on the commit that someone was asked about.

## Consequences

- The commands in the dialogs are longer, since each names the commit in full. The block shows one command for each remote, and it scrolls when there are many branches.
- A dialog with switches keeps the room that its commands take with every switch on, since turning one on can make a command longer rather than add one.
- A squashed or rebased branch looks unmerged to git, here as on Branches, so the button leaves it out.
- A branch that main was fast-forwarded to has no commits that main hasn't been on, so it starts off, even when it's yours.
- An agent that commits under an address of its own leaves branches that start off.
- Deleting a merged branch everywhere takes two steps, one on each heading. The first never reaches a remote.
- The card runs two more gits when a remote's branch is merged. In Linux's 1.5 million commits, the slower one took under half a second for 959 refs.

## Alternatives considered

- **A switch in the Branches dialog that deletes the remote's copies too.** It's one step, but it would mix deletions that only matter here with ones that matter to everyone, and it wouldn't reach the branches whose copy here is already gone, which are most of them.
- **Every switch on, as on Branches.** It suits someone who works alone. On a shared remote, one click on Delete would take other people's branches with it.
- **Leaving out the branches with no commits of their own.** It would keep `production` out of the dialog, but it would also leave out every branch that main was fast-forwarded to, which git can't tell apart from it.
- **`--force-with-lease` without the commit.** The command is shorter, but it trusts the copy as last fetched, and Roga fetches by itself ([decision 20](0020-fetch-when-yaga-becomes-active.md)), so it would take commits that arrived while the dialog was open. Decision 206 names the commit for the same reason.
- **Fetching before asking.** It makes the list current, but someone can still push between the fetch and the answer.
- **A push for each branch.** It's what the dialog did for the one or two on a commit. Each push connects to the remote again, so thirty branches would take thirty connections.
- **`git ls-remote` to see which branches are gone.** It's what deleting one branch used. It only asks the URL that a remote is fetched from, and a remote can be pushed to at another URL, or at several.
