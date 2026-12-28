# 207. Delete the merged branches only remotes have, and only as they were last fetched

Accepted on 2026-12-28. It gives the Only on remotes heading of the refs card the button that [decision 119](0119-branches-on-one-line-and-what-the-pointer-lights-up.md) put on Branches. It also changes what deleting any branch from a remote runs, from [decision 38](0038-one-delete-on-a-commit-with-its-branches-in-the-dialog.md) and [decision 121](0121-delete-a-folder-of-branches-or-the-branches-picked.md).

## Context

**Delete Merged…** on Branches deletes the merged branches here and leaves their copies on the remote. Each one's row then moves to Only on remotes, where it still says `merged`, and the only way to delete it there was **Delete from origin…** in its own menu, one at a time. A repository whose pull requests are merged without deleting their branches collects dozens of them.

Decision 121 left a folder of a remote's branches without a menu, since deleting them affects everyone who uses the remote. That still holds for branches nobody has merged. A merged branch takes no commits with it, but it can still be one that someone keeps on purpose, such as `develop` or `release/2.2`.

Deleting from a remote also had a fault that one branch at a time made unlikely and dozens would not. `git push --delete` deletes whatever the remote has by then, and Roga only knows what the last fetch brought. When someone has pushed to the branch since, their commits go too, and the dialog has said that nothing would be lost.

## Decision

**Only on remotes has Delete Merged… in red, while a row there says `merged`.** Its tooltip says how many and where, as in `Delete 8 merged branches from origin…`. It counts the copies on every configured remote, whatever the filter leaves. A jj workspace has no such button, as on Branches.

**It opens Delete merged branches from origin?**, with a switch for each branch that says when its last commit was and whose. The dialog says that their commits are all in main and that the branches will be deleted from `origin` for everyone.

- **A branch starts on when its last commit is yours,** which is when its author has the repository's `user.email`. The others start off, and the dialog says so. Without an email, they all start off.
- **A branch that has moved since the card listed it** starts off when it leads to commits that nothing else has, and its switch says how many.
- **A remote's main branch is never merged,** so it's never in the dialog. That now includes whichever branch a remote's `HEAD` names, when it has another name than the main branch here.

**A remote deletes a branch only while it's on the commit it was on when someone was asked,** with `git push --delete --force-with-lease=refs/heads/fix-login:<commit> origin refs/heads/fix-login`. This goes for every way of deleting from a remote: this button, **Delete from origin…**, history's **Delete…**, and the switch for the remote branch when deleting a worktree. When the remote has it on another commit, it stays, and a message says `origin/fix-login has changed on the remote since the last fetch. Fetch, then try again.`

**Each remote's branches go in one push,** which git answers for each branch. The ones it can't delete stay, and the dialog says which went and which didn't.

**A branch the remote no longer has doesn't stop the others.** git gives up on the whole push over one of those, and they're common, since Roga's fetches don't prune. Roga asks `git ls-remote` which branches are still there, deletes its own copies of the rest with `git branch -d -r`, and pushes again for what's left.

## Consequences

- The commands in the dialogs are longer, since each names the commit in full. The block shows one command for each remote, and it scrolls when there are many branches.
- A dialog with switches keeps the room that its commands take with every switch on, since turning one on can make a command longer rather than add one.
- A squashed or rebased branch looks unmerged to git, here as on Branches, so the button leaves it out.
- An agent that commits under an address of its own leaves branches that start off.
- Deleting a merged branch everywhere takes two steps, one on each heading. The first never reaches a remote.

## Alternatives considered

- **A switch in the Branches dialog that deletes the remote's copies too.** It's one step, but it would mix deletions that only matter here with ones that matter to everyone, and it wouldn't reach the branches whose copy here is already gone, which are most of them.
- **Every switch on, as on Branches.** It suits someone who works alone. On a shared remote, one click on Delete would take other people's branches with it.
- **`--force-with-lease` without the commit.** The command is shorter, but it trusts the copy as last fetched, and Roga fetches by itself ([decision 20](0020-fetch-when-yaga-becomes-active.md)), so it would take commits that arrived while the dialog was open. Decision 206 names the commit for the same reason.
- **Fetching before asking.** It makes the list current, but someone can still push between the fetch and the answer.
- **A push for each branch.** It's what the dialog did for the one or two on a commit. Each push connects to the remote again, so thirty branches would take thirty connections.
