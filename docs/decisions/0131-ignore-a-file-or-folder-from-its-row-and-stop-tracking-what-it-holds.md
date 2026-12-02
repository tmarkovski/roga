# 131. Ignore a file or folder from its row, and stop tracking what it holds

Accepted on 2026-12-01.

## Context

Adding something to `.gitignore` meant leaving Roga for an editor or the terminal. That comes up often while reviewing what agents did, because they leave build output, logs and scratch files behind. Roga lists untracked files with `--untracked-files=all`, so a folder such as `node_modules` or `.venv` shows up as one row for each of its files rather than one row for the folder.

Most Git clients let someone ignore a file from its row, and they differ in how much they let them choose. GitHub Desktop has one row for the file and one for its extension. Sourcetree and Tower open a small dialog with a choice of patterns and of the file the rule goes in. JetBrains IDEs let you pick which `.gitignore` to use, or `.git/info/exclude`.

Ignoring a file that git tracks does nothing by itself, because git goes on tracking whatever is in the index, whatever the ignore files say. The way out is `git rm --cached`, which takes the file out of the index and leaves it on disk, and other clients offer that separately as Stop Tracking. We considered them as two commands and as one. Stopping tracking without ignoring leaves the file under Untracked, where it's usually ignored or deleted next. Ignoring a tracked file without stopping tracking it looks like a command that didn't work. The most common case, a `.env` that was committed and added to `.gitignore` afterward and still shows up, needs only the untracking. So it's one command that does what the path needs.

We left out `git update-index --assume-unchanged` and `--skip-worktree`, which some clients offer for keeping local edits to a tracked file out of `git status`. They hide real changes from git's own status, which Roga is meant to show as it is, and Roga would need a list of the files it hid so that someone could find them again.

## Decision

**Right-clicking a row under Unstaged, Untracked or Staged** offers one more command, after the ones every file's row has. It's **Ignore…** under Untracked and **Stop tracking and ignore…** under Unstaged and Staged, so that the menu says when files will leave the index. A folder's row in the tree gets a menu too, with the folder's path as its heading and the same command. Conflicts and submodules have none. Changes > Ignore…, Option-Command-I, does the same for the selected file, and the row's menu shows that shortcut.

**One dialog holds the choice**, as [decision 33](0033-one-row-in-a-menu-and-the-choice-in-the-dialog.md) asks of commands that differ only in how far they go. Before it opens, Roga works out what the path needs:

- the tracked files at the path, or under it for a folder, from `git ls-files --stage`;
- how many of those `HEAD` has, and which have staged changes that differ from both `HEAD` and the file on disk, from `git status` limited to the path;
- whether a rule already ignores the path once it's out of the index, from `git check-ignore --no-index --verbose`, leaving out a rule that starts with `!`;
- whether `.gitignore` could be staged without taking other changes of its own along.

It refuses a folder with a submodule in it, a conflict, and a name with a line break, which an ignore file can't hold, and a dialog says why. An untracked path needs only the first of those commands.

The dialog has these parts:

- **The rules are rows in one outline**, with a line between them, no fill but the pointer's shade, and a radio on each, the one the agent popover has ([decision 91](0091-one-agent-popover-for-every-agent-button.md)). It's one choice, so it's one outline, where Reset's dialog has a gray card for each way with an ink edge on the one that's picked. They're narrowest first, with the first picked to start with: the path itself (`/logs/run.log`, or `/build/` for a folder), anything with its name at any depth (`run.log`, `build/`), and for a file, any file with its extension (`*.log`) and everything in its folder (`/logs/`). Each row shows the line as it will be written, with what it matches under it, and the up and down arrow keys pick. Names are escaped the way git reads them: `*`, `?`, `[` and `\` anywhere, `#` and `!` at the start of a line, and spaces at the end. There's no field for writing a rule, which would take the letter keys away from the switch. Any other rule is a line in `.gitignore`.
- **Only in this clone** is a switch straight on the dialog, with no card, flipped with C, that adds the rule to `.git/info/exclude` instead of the `.gitignore` at the top of the worktree. It starts off. Every worktree of the repository reads the same exclude file.
- **The words** say that untracked files the rule matches stop showing and that files git already tracks aren't affected. With tracked files at the path, they say that the files leave the index and stay on disk, and either that anyone who pulls the commit loses them from their working tree, or that nobody else is affected when no commit has them yet. A folder's tracked files are listed. When a rule already ignores the path, the dialog says which rule, on which line of which file, and has no rows or switch, because there's nothing to add.
- **The terminal block** shows `git rm --cached -- .env`, with `-r` for a folder and `--force` when staged changes would be lost, then `# Adds /.env to .gitignore`, then `git add -- .gitignore` when Roga will stage it. That line keeps its room while the switch sends the rule to the exclude file, because a sheet can't change size.
- **The button** is **Ignore** or **Stop Tracking and Ignore**. Following [decision 29](0029-dialogs-that-say-what-happens-and-show-the-command.md), it's red, and Return doesn't press it, when staged changes would be lost. `git rm --cached` refuses a file whose staged version differs from both `HEAD` and the file on disk, and `--force` loses that version.

**git goes first.** Roga runs `git rm --cached`, then adds the rule on a line of its own at the end of the file, after a line break if the file doesn't end with one, and makes the file if it isn't there. If git refuses, as when another git holds the index, nothing has changed. Then, when files that `HEAD` has left the index, the rule went in `.gitignore`, and `.gitignore` had no unstaged changes, Roga stages `.gitignore`, so that the commit that deletes the files for everyone else carries the rule too. Otherwise it leaves `.gitignore` alone, and the dialog says so. The command waits in the same queue as staging, behind anything already waiting. The branch's row says `Ignored run.log` or `Stopped tracking and ignored .env`.

**Only the path that was right-clicked leaves the index.** Picking `*.log` doesn't take other tracked `.log` files out, which git goes on tracking, so a rule that reaches further than someone meant can't untrack files they didn't look at.

## Consequences

- The list doesn't change until git lists the files again, unlike staging and discarding, which move rows straight away. Ignoring nearly always leaves `.gitignore` as a change, and taking the path's rows out first could leave the list empty for a moment, which takes away the row for uncommitted changes and selects something else.
- There's no Undo. Taking it back means removing a line and unstaging the deletion, and the dialog is where someone agrees first. Staged changes that `--force` loses can't be brought back.
- Rules only go in the `.gitignore` at the top of the worktree, never a nested one, and not in the global excludes file, which Roga doesn't watch.
- A tracked file that hasn't changed isn't in the list, so stopping tracking one of those still takes the terminal.
- Preparing a tracked path runs four git commands, each limited to one path. An untracked path runs one.
