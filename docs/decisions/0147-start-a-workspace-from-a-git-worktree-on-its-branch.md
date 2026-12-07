# 147. Start a workspace from a git worktree on its branch

Accepted on 2026-12-07. It changes where [decision 146](0146-make-and-delete-jj-workspaces-in-a-jj-repository.md)'s New workspace… starts when it starts from a git worktree.

## Context

A repository jj shares can have git worktrees jj doesn't know about: ones made before jj was set up, or by a program that runs `git worktree add`, such as an agent's session. Roga shows them in git's words, and `jj` run inside one walks up to the repository's own `.jj` and changes the working copy there instead. jj can't turn such a folder into a workspace: `jj workspace add` refuses a folder that isn't empty, and no jj command adopts a git worktree. Decision 146's New workspace… from one of them started where jj's setting says, usually `main`, so the worktree's own branch was left behind.

## Decision

**New workspace… from a git worktree starts on that worktree's branch.** It runs `jj workspace add --name <name> -r <branch> ../<folder>` in the repository's first workspace, so the new working copy is a change on top of the branch, which jj knows as a bookmark. The popover's gray line says From and the branch, as New worktree's did. A detached worktree starts on its commit, named by its short hash, and one with no commit yet starts where jj's setting says. From a jj workspace nothing changes, and jj's setting decides.

A branch's name goes to jj as it is, unless it has a character jj reads as part of a revset, such as `@`, in which case it's quoted.

It's New workspace… rather than an item of its own. New worktree… from a git worktree always started from its branch, and the gray line says where.

**Uncommitted files stay in the git worktree.** When there are any, the popover says how many, as in 2 uncommitted files stay in this worktree. Copying them could leave them half in each folder, and a program still working in the old folder would go on changing them there. The git worktree stays too, until it's deleted from its menu.

## Consequences

- Moving the branch's bookmark from the new workspace, as ↑'s Move … and push does, moves the branch the git worktree has checked out. git there then shows the new commits' changes as undone until the worktree is deleted or switched to another branch, so it's best deleted once its work has moved.
- Starting a workspace on a change from history's right-click menu still isn't offered.
