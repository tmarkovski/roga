# 158. Make or move a bookmark from a change's menu in a jj workspace

Accepted on 2026-12-08. It builds what [decision 155](0155-abandon-a-change-from-history-in-a-jj-workspace.md) left for later, making or moving a bookmark other than through `↑`, on the Undo of [decision 154](0154-undo-a-jj-edit-from-the-branch-row.md).

## Context

While dogfooding Roga in its own repository, someone right-clicked a change to put a bookmark on it and found nothing to click. [Decision 143](0143-speak-jjs-language-in-a-jj-workspace.md) took git's Create submenu out of a jj workspace's menus, since its Branch here… switches the worktree, and hid the New Branch button, because Roga made no bookmarks. The one way since was `↑`'s New bookmark and push… from [decision 146](0146-make-and-delete-jj-workspaces-in-a-jj-repository.md), which only puts a bookmark on the working copy's parent and pushes it at once. Moving a bookmark, such as `main` onto finished work before pushing it, took a terminal.

In jj 0.48, which Roga needs, `jj bookmark create` refuses a name that's taken, and `jj bookmark set` moves a bookmark whichever way it goes, backwards or sideways with only a warning. Both read the name as they read a revision, so a name with `@` or `..` in it, or one that starts with `-`, has to be quoted. Neither rewrites a change, so neither leaves another workspace stale.

## Decision

**A change's menu has New bookmark here….** It's on every change in history and on a bookmark's row in the refs panel, the trunk's change too, since a bookmark rewrites nothing. It opens the popover `↑` has for a new bookmark, hung from the row whose menu asked for it, as git's Branch here… is ([decision 83](0083-open-a-new-refs-popover-where-it-was-asked-for.md)). Its button says Create, and under the name it shows `jj bookmark create <name> -r <commit>`. A name that's taken is refused in the popover before anything runs. It pushes nothing: `↑` offers the push afterwards, as it does for any bookmark.

**It also has Move bookmark here,** a submenu with every bookmark here that's somewhere else, each by its name in bold. The trunk's bookmark is there too, since moving it onto finished work is how that work goes onto the trunk before a push. Choosing one runs `jj bookmark set <name> -r <commit>` without asking, whichever way it moves, since Undo moves it back. A remote's copy stays where it was until `↑` pushes the bookmark, and jj's push checks that the copy is where jj last saw it. A bookmark that was deleted here, which jj keeps until the deletion is pushed, isn't listed.

**Both go with Track,** in a group of their own after the rows that move the working copy, and both wait while the branch row runs something, as every jj row does.

| Where | Words |
| --- | --- |
| The menu's rows | New bookmark here…, and Move bookmark here, with each bookmark's name |
| The popover | New bookmark, On X, Bookmark name, Create, Type the bookmark's name |
| When the name is taken | A bookmark named feat already exists. |
| The branch row while it runs | Creating…, or Moving… |
| Once it's done | Created feat on X, or Moved feat to X |
| Undo's tooltip, and once that's done | Delete feat, then Deleted feat, or Move feat back, then Moved feat back |
| When jj refuses | Can't create feat, Can't move feat to X, Can't delete feat, or Can't move feat back |

**A name is quoted where jj needs it,** by the rule [decision 147](0147-start-a-workspace-from-a-git-worktree-on-its-branch.md) uses for a branch's name in a revision. `↑`'s new bookmark now quotes it too: it passed a name such as `me@home` as it was, and jj refused it.

## Consequences

- An operation in the Operation Log has no bookmark rows, because a bookmark points at a change. To put one where things were at an operation, revert to that operation first, then use the change's menu.
- jj makes a bookmark whose name git can't hold, such as one with `..` in it, and only warns that it couldn't write it to git. Roga doesn't check a name first.
- A bookmark moves to one change at a time, from the menu. Dragging a badge onto another row isn't built.
- Still left for later: renaming a bookmark, and a tag on a change in a jj workspace.
