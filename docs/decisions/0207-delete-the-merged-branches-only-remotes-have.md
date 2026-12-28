# 207. Delete the merged branches only remotes have, and only as they were last fetched

Accepted on 2026-12-28. It gives the Only on remotes heading of the refs card the button that [decision 119](0119-branches-on-one-line-and-what-the-pointer-lights-up.md) put on Branches. It also changes what deleting any branch from a remote runs, from [decision 38](0038-one-delete-on-a-commit-with-its-branches-in-the-dialog.md) and [decision 121](0121-delete-a-folder-of-branches-or-the-branches-picked.md).

## Context

**Delete Merged…** on Branches deletes the merged branches here and leaves their copies on the remote. Each one's row then moves to Only on remotes, where it still says `merged`, and the only way to delete it there was **Delete from origin…** in its own menu, one at a time. A repository whose pull requests are merged without deleting their branches collects dozens of them.

Decision 121 left a folder of a remote's branches without a menu, since deleting them affects everyone who uses the remote. That still holds for branches nobody has merged. A merged branch takes no commits with it, but it can still be one that someone keeps on purpose, such as `production` or `release/2.2`.

Deleting from a remote also had a fault that one branch at a time made unlikely and dozens would not. `git push --delete` deletes whatever the remote has by then, and Roga only knows what the last fetch brought. When someone has pushed to the branch since, their commits go too, and the dialog has said that nothing would be lost.

## Decision

**Only on remotes has Delete Merged… in red, while there are branches for it to delete.** Its tooltip says how many and where, as in `Delete 8 merged branches from origin…`, whatever the filter leaves. A jj workspace has no such button, as on Branches.

**It only offers branches that take no commits with them.**

- **The main branch on the same remote has all of its commits.** That's the branch that the remote's `HEAD` names, the one with main's name there, or main's upstream when it's on that remote. A branch that's only merged into the main branch here says `merged`, but it isn't offered until that has been pushed. Another remote's main doesn't count either. With a fork as `origin` and the repository it came from as `upstream`, deleting a branch from the fork that only `upstream/main` has would take its commits from the fork.
- **It doesn't have one of main's names.** Those are `main`, `master` and whatever a remote's `HEAD` names ([decision 205](0205-push-a-branch-under-its-own-name-unless-it-was-renamed.md)), so `origin/main` stays in a repository whose `origin/HEAD` names `develop`. Such a branch no longer says `merged` either.
- **It's a copy of the remote's branch of that name,** by the rules in `remote.<name>.fetch`. Someone who fetches pull requests can have `refs/pull/7/head` as `origin/pr/7`, and the remote has no branch `pr/7` to delete.

**It opens Delete merged branches from origin?**, with a switch for each branch that says when its last commit was and whose. The dialog says that their commits are all in main and that the branches will be deleted from `origin` for everyone.

- **A branch starts on when it looks like finished work of yours,** which is when its last commit has the repository's `user.email` and a merge brought exactly that commit into main. `production` points to a commit of main's own, and so does a branch that a colleague has just started. Whose commit that is says nothing about the branch, so its switch says `Points to a commit on main from 3 weeks ago`, and it starts off. A pull that merges brings main's own commits in as a merge does, but its subject says that it merged main, so those don't count. Neither does a commit merged by its hash, since the subject doesn't say which branch it's from.
- **The rest start off too,** and the dialog says `Branches that may still be in use start switched off.` Without an email, they all do.
- **Yours come first, and the button says how many are on,** as in `Delete 4 Branches`, because a long list scrolls.
- **A branch that has moved since the card listed it** is left out, unless it's still merged.

**A remote deletes a branch only while it's on the commit it was on when someone was asked,** with `git push --delete --force-with-lease=refs/heads/fix-login:<commit> origin refs/heads/fix-login`. This goes for every way of deleting from a remote: this button, **Delete from origin…**, history's **Delete…**, and the switch for the remote branch when deleting a worktree. When the remote has it on another commit, it stays, and a message says `origin/fix-login has changed on the remote. Fetch, then try again.` When a fetch has already moved the copy here, it says `origin/fix-login has changed since it was listed. Try again.`

**Each remote's branches go in one push,** which the remote answers for each branch. The ones it refuses stay, one remote's refusal doesn't stop the next, and the dialog says what became of each when it isn't the same for all of them. Cancelling a question that git asks, as for a password, does stop the remotes after that one, since there's no other way to stop a deletion that's running. Roga turns off two settings that would change what gets pushed. With `push.followTags`, git would push tags along with it that nobody has pushed yet, and with `push.recurseSubmodules` set to `only`, it would push nothing but submodules and say that it went well.

**After a push that fails, Roga asks the remote what it has.** git can't tell what became of each branch then. It says `stale info` about one that has moved, and the same about one that was gone already, which is common, since Roga's fetches don't prune. When the connection drops before the remote's answer arrives, the branches can be gone without git knowing. So `git ls-remote --heads origin` lists what's there:

- **A branch that isn't on the list is gone,** and `git update-ref` deletes its copy here, only while that's on the commit someone was asked about.
- **One that's still on that commit stays,** and the dialog shows git's own words.
- **One on another commit has moved,** and the message says to fetch.

The dialog only says that nothing changed when git printed that every branch was refused, as in `! [remote rejected] fix-login (hook declined)`. Without that line, the remote's answer may have been lost while it was still working on the push, and a branch that's on the list can go a moment later. git doesn't print it when a `pre-push` hook here refuses either, so the dialog doesn't say it then, though it's true.

Only a branch that git itself refused to push, as with `stale info`, is likely to be gone. So Roga lets this question ask for a password when there's one of those and the remote answered about the rest, and otherwise waits ten seconds for it at most. A copy is of what the remote has where it's fetched from, so that's what gets asked, even for a remote that pushes to another URL.

## Consequences

- The commands in the dialogs are longer, since each names the commit in full. The block shows one command for each remote, and it scrolls when there are many branches.
- A dialog with switches keeps the room that its commands take with every switch on, since turning one on can make a command longer rather than add one.
- A squashed or rebased branch looks unmerged to git, here as on Branches, so the button leaves it out.
- A branch that main was fast-forwarded to has no commits that main hasn't been on, so it starts off, even when it's yours. So does one that came in along with a branch made from it.
- `develop` or `release/2.2`, which main merges now and then, looks finished right after each merge. It starts on when its last commit is yours, unless a remote's `HEAD` names it.
- With a fork as `origin`, a branch there isn't offered until the fork's own main has its commits, however long ago `upstream` merged it.
- A merge of main under a subject that someone wrote themself looks like a merge of a branch. If the last commit that it brought in is yours, a branch on that commit starts on.
- An agent that commits under an address of its own leaves branches that start off.
- Deleting a merged branch everywhere takes two steps, one on each heading. The first never reaches a remote.
- When a remote's branch is merged, the card runs one more git, and another for each remote that has such a branch. In Linux's 1.5 million commits, that one took under half a second for 959 refs.
- Opening the dialog reads main's merges since the oldest of the branches' last commits, which took a second and a half for three years of Linux's.

## Alternatives considered

- **A switch in the Branches dialog that deletes the remote's copies too.** It's one step, but it would mix deletions that only matter here with ones that matter to everyone, and it wouldn't reach the branches whose copy here is already gone, which are most of them.
- **Every switch on, as on Branches.** It suits someone who works alone. On a shared remote, one click on Delete would take other people's branches with it.
- **Leaving out the branches with no commits of their own.** It would keep `production` out of the dialog, but it would also leave out every branch that main was fast-forwarded to, which git can't tell apart from it.
- **`--force-with-lease` without the commit.** The command is shorter, but it trusts the copy as last fetched, and Roga fetches by itself ([decision 20](0020-fetch-when-yaga-becomes-active.md)), so it would take commits that arrived while the dialog was open. Decision 206 names the commit for the same reason.
- **Fetching before asking.** It makes the list current, but someone can still push between the fetch and the answer.
- **A push for each branch.** It's what the dialog did for the one or two on a commit. Each push connects to the remote again, so thirty branches would take thirty connections.
- **`git push --dry-run` to see which branches are gone.** It asks the URL that a remote pushes to. A branch that was never pushed there, or that the server hides from pushes, looks the same as one that's gone, and its copy here would go while the branch is still there.
- **git's exit status to tell whether the remote answered.** It's 1 when a remote refuses a branch and 128 when the connection drops, but over HTTP it's 1 for both.
- **Main on any remote.** A fork's own main is often behind the one it came from, so more branches would be offered. But deleting one would take commits from that remote, and a server that main is only deployed to would count too.
