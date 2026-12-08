# 141. Make Roga jj-aware, with git still the only engine

Accepted on 2026-12-06. This is the first of three steps the canvas's jj page draws. Writing through jj and showing conflicted changes as stacks come after it.

## Context

Jujutsu, whose command is `jj`, keeps its commits in a git repository. By default it shares the repository's `.git` folder with git, which jj calls colocated, so git and Roga can read everything jj writes. Since jj 0.46, each jj workspace in a colocated repository is also a git worktree, with a detached `HEAD`.

So Roga already opens a jj repository, and most of the window looks right. The canvas's red pins mark where it misleads:

- Every workspace is a detached worktree, so the tabs and the sidebar name each one by a hash.
- The branch row says not on a branch and has no counts, because `HEAD` is detached at `@-`, the working copy's parent.
- The uncommitted files are really a change jj has already recorded, which git doesn't list, and another workspace's working copy, or a change with a description and no bookmark, isn't in history at all.
- A conflicted change looks like an ordinary commit whose files include `.jjconflict` folders.
- Stage writes git's index, which jj ignores. Commit makes a git commit that jj then builds on, which leaves the old working copy behind as a stray change. `git stash -u` fails.

The last of those does harm today. The rest only mislead, but they make Roga hard to use for someone who works in jj or has agents working in jj workspaces.

## Decision

**Git stays the only engine, and Roga reads a little of jj beside it.** Roga still reads history, refs, diffs and files from git. It finds out that a worktree is a jj workspace from the `.jj` folder in it, not from a detached `HEAD`, and that a repository is one jj shares from `.jj/repo` beside its git directory. Only colocated repositories count, since one that isn't colocated has no git worktree or index for Roga to read.

**jj writes two things into each commit, and Roga reads them from git.** A commit jj made has a `change-id` header, and a conflicted one has a `jj:trees` header. A commit git made has no change ID of its own, and jj derives one from its hash, which Roga does the same way (`ChangeID.derived(from:)`). So every row's change ID and conflict come with its text, with no jj command.

**Roga runs jj for what git can't say, and only reads.** Each history load runs four commands at once, which take a few tens of milliseconds: `jj workspace list`, `jj log` of `visible_heads()`, `jj bookmark list --all-remotes`, and `jj log` of what `jj log` shows by default, for each change's shortest prefix. Listing worktrees runs `jj workspace list` again for the names. The Operation Log runs `jj op log`. Each command gets a template whose output is JSON or tab-separated IDs, which is output meant for machines.

**Every jj command runs with `--ignore-working-copy`.** Without it, jj first snapshots the working copy and imports git's refs, and each of those is an operation in the user's log, so merely looking would fill it. With it, jj reads what its last operation recorded, so a branch git made since then isn't a bookmark yet, which is why branches still come from git. `--at-op=@` isn't a way around that: jj 0.48 imports git's refs with it, which writes an operation. A test checks that reading adds no operations.

**Roga finds jj as it finds git,** in the login shell's `PATH`, then Homebrew's folders and `~/.cargo/bin`, and reads only jj 0.48 or later, which its templates were checked against. Without jj, a jj workspace still shows what git can, still has git's writes turned off, and its rows still show change IDs, without the stress on their prefixes.

**History shows what `jj log` would, all of it.** Its tips are git's refs and `HEAD` as before, and jj's visible heads besides. That brings in every other workspace's working copy and every change no bookmark points to. A workspace's own working copy is left out, because the row for uncommitted changes stands for it, with the files on disk. Another workspace's working copy that changes nothing and has no description, as a new one has, folds into its parent's row, and its parent starts history in its place. Roga leaves jj's own `refs/jj/` out of its refs, since jj keeps one for every commit it makes, snapshots included.

**Rows show change IDs where the hashes were.** The first eight letters, with the ones jj needs to name the change in full color and semibold, and the rest in the hash's gray. jj only works out the shortest prefixes of the changes `jj log` shows by default, so other rows have no stress. A conflicted change has a red cross in place of its dot, and **Conflict** in red after its subject. Each workspace has a `name@` badge in gray: filled on this workspace's row for uncommitted changes, which also gets the ring that marks where you are, and outlined on another's working copy, or on its parent's when it folds into it. While this workspace's working copy changes no files, there's no row for uncommitted changes, so its badge and ring fold into its parent's row in the same way. The `HEAD` badge goes, since `HEAD` is always detached at `@-`.

**A worktree git made on its own looks as it would without jj.** It's in a repository jj shares, but it isn't a jj workspace, jj won't run there, and git's writes are safe in it.

**Tabs and sidebar rows take each workspace's name from jj.** A workspace jj has just made has its `HEAD` on jj's `refs/jj/root` until jj runs there, which Roga doesn't show as a branch.

**The branch row names the change where the branch was,** as the canvas's option A has it: the change ID, then its description, or **No description** in gray, then how far the working copy is past the nearest bookmark on its first parents, as in `2 past rate-limits`. A bookmark is found from jj's own list, so it's where jj last saw it.

**The Changes panel is Working Copy.** Its title has the change ID after it. Its lists are **Changes**, which are the files jj has recorded, new ones included, and **New Files**, which are the ones jj hasn't seen yet and will record next time it runs. They have no buttons. In place of the commit box, a note says jj has no staging area, that edits go into the change as files are saved, and to run `jj commit` to describe the change and start the next one. The diff panel names a file's list the same way and has no Stage or Discard buttons, and its hunks have none either.

**Git's writes that harm a jj workspace are off there.** Staging, unstaging, discarding and ignoring a file, a hunk or everything, committing, amending and undoing a commit, stashing, checking out a branch or a commit, pulling, rebasing, merging, cherry-picking, reverting and resetting, and making a branch there rather than in a new worktree. Their menu items are disabled, and the menu for the row for uncommitted changes is empty. Fetching and pushing go on as in any worktree, since jj imports what they change.

**The refs panel says Bookmarks for Branches, and has no Stashes.** Bookmarks are git's branches in a colocated repository, so the rows are the same.

**The View menu has Operation Log in a repository jj shares.** It opens a dialog with jj's newest 200 operations, newest first: what each did, how long ago, in which workspace, and the command that ran it. jj's root operation, which every repository starts from, isn't one of them, since it did nothing and jj gives it the time 0, which would read as 57 years ago. Snapshots are in gray. It's read-only, because undoing or restoring an operation needs Roga to run jj for changes. In a jj workspace, the branch row has a button for it where New Branch is in a git worktree, a clock with an arrow that turns back, since the log is where to see what jj and the agents in every workspace did and, with decision 142's Revert, to take any of it back.

**The watcher reads a new operation as a change to refs,** from a file appearing in `.jj/repo/op_heads`, and ignores the rest of `.jj`.

## Consequences

- A jj user can watch their workspaces and their agents' in Roga without it doing harm, but has to go to a terminal to change anything but the files. Writing through jj, including Squash into Parent and Split in place of the hunks' Stage and Discard, and a Push that names and moves the bookmark it pushes, is the next step.
- jj's state is as new as jj's last operation. A workspace's working copy in history is as of its last snapshot, so its files on disk can be newer, which only that workspace's own row shows.
- A bookmark that moved and is conflicted, a bookmark deleted here that a remote still has, and whether a remote's bookmark is tracked are read but not shown. Nor is how far the working copy is ahead of the main bookmark on its remote, which option A puts after the bookmark.
- An empty change has no subject in its row, where `jj log` says (no description set). Nor does this workspace's working copy have a row while it changes no files, even when it has a description.
- CI runs the tests against jj 0.48, the oldest Roga reads, beside git 2.45, and against jj's newest release beside the newest git. Both come from jj's own releases, checked against their sha256, because the runners' Homebrew had jj 0.47.1. The release workflow's tests run with jj 0.48 too. On a Mac without jj, or with one older than 0.48, the tests that read a jj repository are skipped.
