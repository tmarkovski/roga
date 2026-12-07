# 146. Make and delete jj workspaces in a jj repository

Accepted on 2026-12-07. It supersedes the part of [decision 143](0143-speak-jjs-language-in-a-jj-workspace.md) that kept New Worktree… and Delete Worktree… as git's in a jj repository.

## Context

Decision 143 left New Worktree… and Delete Worktree… running git in a repository jj shares, and said both should run jj. Using Roga on its own repository after switching it to jj showed why. New Worktree… makes a git worktree on a new branch, which jj doesn't know about. Roga then shows that folder in git's words, and `jj` run inside it walks up to the repository's own `.jj` and changes the working copy there instead. Deleting a jj workspace runs `git worktree remove`, which leaves jj with a workspace whose folder is gone.

Pushing from a new workspace had a gap too. ↑ only offers the nearest bookmark behind the working copy, which in a workspace made from `main` is `main`, so the only push on offer was moving `main`.

## Decision

**In a repository jj shares, New Worktree… is New Workspace…, and it runs `jj workspace add`.** That holds in the menu bar, on the + after the tabs, and in the menus of the sidebar's rows and the tabs, from any worktree of the repository, including a git worktree made on its own (decision 141). git's other ways of making a worktree go there too: New Branch's Create in a new worktree switch, and Worktree here… in history's right-click menu. A jj workspace already had neither (decision 143). One way to make a folder means no folder jj doesn't know about.

jj runs in the worktree the command starts from when that's a jj workspace, and otherwise in the repository's first one. jj runs git to make the workspace's git worktree, so it's told to run the git Roga runs, as for a push (decision 142).

**The popover names the workspace, and jj picks where it starts.** It's titled New workspace, with Workspace name in the field, Create Workspace, and `jj workspace add --name <name> ../<folder>` in the block. The folder goes next to the workspace jj runs in, named as a new worktree's is, with a branch's slashes turned into dashes. Without `-r`, jj starts the working copy where its `revsets.workspace-add` setting says, which by default is the newest change under the working copy that's immutable, usually `main`, so the two workspaces share no change either one could rewrite. The gray line under the title reads the same setting in the same workspace and names what it finds, as in From main. No bookmark is made, because a bookmark doesn't move as changes are added, so one made now would stay on `main`.

**Delete workspace runs `jj workspace remove`.** A jj workspace's menu has Delete workspace where a git worktree's has Delete worktree, since it has no branch to ask about. `jj workspace remove <name>` runs in the workspace, so jj first records the files there in the working copy's change, which stays in history unless it's empty. Then jj deletes the folder, ignored files included, and removes the git worktree it made, except a locked one, whose entry `git worktree remove --force --force` then takes away. A stale workspace runs `jj workspace update-stale` first, since jj won't record files there otherwise.

It asks first when ignored files would go with the folder, or when the workspace is locked. The dialog is titled Delete the workspace `<name>`?, and changed files are a row that says they stay in the working copy's change, since nothing's lost with them.

**↑ can push a change under a new bookmark.** In a jj workspace whose working copy's parent isn't already where the nearest bookmark is, ↑'s menu has New bookmark and push…, which opens a popover titled New bookmark, with On and the change's ID under it, Bookmark name in the field, and Create and Push. It runs `jj bookmark create <name> -r <change>`, which refuses a name that's taken rather than moving that bookmark, then `jj git push --remote <remote> -b <name>`, to `origin` or the only remote. The popover says when a bookmark of that name already exists, before anything runs. jj tracks the new bookmark on that remote. When there's no bookmark behind the working copy at all, ↑ shows Push, which opens the popover straight away.

## Consequences

- A workspace always starts where jj's setting says. Starting one on a change from history's right-click menu, as Worktree here… did, isn't built yet.
- Renaming a workspace (`jj workspace rename`) and moving one aren't offered.
- In a jj repository without a jj Roga can run, New Workspace… and Delete workspace say jj is missing, as other jj commands do.
- The menu bar keeps New Worktree…'s shortcut for New Workspace….
