# 142. Write through jj in a jj workspace

Accepted on 2026-12-06. This is the second of the three steps the canvas's jj page draws, after [decision 141](0141-make-roga-jj-aware-with-git-still-the-only-engine.md). Showing conflicted changes as stacks comes next.

## Context

Decision 141 turned git's writes off in a jj workspace, so someone working in jj could watch their workspaces in Roga but had to go to a terminal to change anything but the files. The canvas draws what takes their place: Squash into Parent and Split where Stage was, Discard through jj, a message box that describes and commits, a push that names and moves its bookmark, and Revert in the Operation Log. Two spikes, written up in issue #205, settled how jj behaves for each of them.

## Decision

**Roga runs jj for every change in a jj workspace, and git for none.** `JJWriter` runs jj in the workspace's own folder without `--ignore-working-copy`, so jj records the files first and updates them after, as it does when someone types the command. Every command gets `--no-pager --color=never`, and `JJ_EDITOR` is `/usr/bin/false`, so a command that would open an editor fails rather than wait for one. Reading still goes through `JJReader`, with `--ignore-working-copy` (decision 141).

**A hunk goes through jj's diff editor, which is a shell script Roga writes.** jj has no command for one hunk. Its interactive commands hand a diff editor two folders, the left and the right side, and keep what the editor leaves in the right one. For each command, Roga writes a folder in the temporary folder with the hunk's patch, the script and a config file, and runs jj with `--config-file` and `--tool roga`. The script, run by `/bin/sh`, either copies the left side over the right and applies the hunk to it, for squash and split, which take only the hunk, or applies the hunk in reverse to the right side, for discard. It applies the patch with git, with git's environment cleared and `GIT_CEILING_DIRECTORIES` set above the editor's folders, so git can't find a repository around them. It's a script rather than Roga's own helper because it's a few lines that need nothing but git and rsync.

The patch is the one the diff panel shows. In a jj workspace git's index is the working copy's parent, so the unstaged diff is the working copy's own. Squash and split place the hunk on the parent's version of the file, and discard on the file on disk. A hunk that no longer applies, because the file changed since the diff was read, makes the script fail, and jj changes nothing.

**What each command runs:**

- **Squash into Parent**, on a file's row and in its menu, on a hunk's band, and on the working copy's row in history: `jj squash --keep-emptied --use-destination-message` with the file, or with the diff editor for a hunk, which keeps the working copy's change ID and description. For everything it's `jj squash`, which combines the two descriptions in an editor, so Roga passes them joined by a blank line, or whichever one there is.
- **Split**, in a file's menu and on a hunk's band: `jj split --message` with the file or the hunk. What's split out keeps the change ID and goes underneath, and the rest stays the working copy, with its description. Its message is what's in the message box, or the working copy's description when the box is empty, which is where jj's editor would start. The box empties after.
- **Discard**: `jj restore` with the file, `jj diffedit --revision @` with the diff editor for a hunk, and `jj restore` for everything. jj records the files before it restores them, so reverting the operation in the Operation Log brings them back. So discarding a file or a hunk doesn't ask, as in git (decision 39). Discarding everything asks.
- **Commit**: `jj commit --message` with what's in the box, or with the working copy's description when the box is empty, which the box shows in gray. It can be pressed while there's one or the other, since jj refuses to push a change with no description, and while the working copy changes a file.
- **Describe** and **New Change**, behind Commit's chevron and in the Changes menu: `jj describe --message` and `jj new`. Describe has Amend's keys.
- **Update Working Copy**: `jj workspace update-stale`.
- **Revert**, which shows on an operation's row in the Operation Log while the pointer is on it: `jj operation revert`. Any operation but a snapshot or jj's first can go. The log closes, and the revert is an operation of its own, so reverting that brings back what it took.

**Each runs as the branch row's work does** (`JJEdits`), one at a time, with what it's doing and then what it did in the title row. When jj refuses, a dialog shows what it said, and that nothing changed.

**Before rewriting a change another workspace's working copy is on, Roga asks.** jj rebases that working copy onto the new change, but leaves its files as they were, and refuses to run in that workspace until `jj workspace update-stale` runs there. An agent working there would stop. Before each edit, Roga asks jj which working copies are descendants of the change it rewrites, `@-` for squash and `@` for the rest, and if any are, the dialog names their workspaces and the command, with Cancel and the edit's own button.

**A stale workspace says so at the top of its message box,** with Update Working Copy, and nothing else that runs jj starts there. jj leaves git's `HEAD` on the working copy's parent as of when it last updated the files, so the workspace is stale when that isn't the parent jj's last operation recorded.

**↑ pushes a bookmark through jj.** There's no branch checked out for git to push, so the push button names the nearest bookmark behind the working copy, the one the branch row names, and it's orange while the remote doesn't have that bookmark where it is here. When the bookmark is further back than the working copy's parent, which is where `jj commit` leaves what it described, a click opens a menu that also has Move it to that change and push. A push that moves the bookmark is always the menu's item, even when it's the only one, so its title says where the bookmark goes: in an agent's workspace the nearest bookmark is often `main`, which one click would otherwise send to the remote on a change nobody has looked at. That runs `jj bookmark set`, then `jj git push --remote --bookmark`, to the remote the bookmark tracks, or `origin`. jj runs git to push, and it's told to run the git Roga runs (`git.executable-path`), because the first one on the `PATH` can be one Roga skipped as too old, and a git before 2.48 can't even read a repository once jj has added a workspace, which turns on git's relative worktrees. Nothing offers to move a bookmark to the working copy itself, whose files jj would record again first, so the commit it would move to isn't known until then. A conflicted bookmark has no push.

**History loads again after any jj operation, not only when a git ref moves.** Describing the working copy moves no ref git has. History keeps the operations in `.jj/repo/op_heads/heads` from when it read jj, read before jj runs, and a look compares them with what's in the folder now.

**The working copy always has its row in history,** even before it changes a file, as `jj log` always has `@`, rather than folding into its parent's row as decision 141 had it. jj's working copy is a change from the moment it starts, and describing it before any work goes into it is a common way to begin, so after Commit the new, empty working copy stays selected, with the box under it. With no files it says No changed files. Commit is off, as it is in git with nothing to commit, and so are its menu's Squash into parent and Discard all changes. New Change starts another. In a file's history it still only has a row while it changes that file.

**The Working Copy panel has the message box again.** It says Description while it's empty, or the working copy's description in gray. Generate isn't there, since an agent writes from what's staged, and neither is who the commit goes out as, since jj writes as its own user.

**Who a jj repository's changes go out as is jj's user,** in the title row's person, the sidebar and Settings › Git, in place of decision 103's git config. jj reads its own `user.name` and `user.email`, never git's, and Roga reads them with `jj config list user` in the repository's first workspace, with where each is set. jj makes a change with no name or email when they're missing, and `jj git push` refuses it, which a push in the app turned up while git had an email and Roga said nothing. So jj needs both, and the sidebar says jj needs a name and email while either is missing. The person's popover can't change them, since git's settings would change nothing: it shows jj's, where each is set, and the `jj config set` commands that change them, with the global git identity's name and email when jj has none, so they can be copied into a terminal. Coming back to Roga reads them again when jj's config files changed, including the user config `jj config set --user` writes to before it's there. How jj signs isn't read, so the person has no shield.

## Consequences

- Each edit is in jj's operation log as the command Roga ran. The Operation Log shows it without the options Roga adds to every command.
- Only a modified file's hunks can go one at a time. A new or deleted file is one hunk, as in git (decision 74), and a conflicted file has no buttons until conflict stacks.
- The diff panel's header has no Squash or Discard for the file showing. The file's row and its menu have both.
- jj's name and email are changed in a terminal, and Roga doesn't show how jj signs.
- The push doesn't make a bookmark, track a remote's, or push a change by the name jj makes up for it, as `jj git push --change` does.
- Still left from decision 141: an empty change says nothing where `jj log` says (no description set), and a conflicted bookmark, or one deleted here, looks like any other.
