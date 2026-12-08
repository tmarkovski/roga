# 143. Speak jj's language in a jj workspace

Accepted on 2026-12-07. It finishes what [decision 141](0141-make-roga-jj-aware-with-git-still-the-only-engine.md) and [decision 142](0142-write-through-jj-in-a-jj-workspace.md) began, before conflict stacks.

## Context

After decision 142, a jj workspace showed change IDs in history and ran jj for every change, but most of the window still spoke git. The refs panel drew branches, the tabs drew git's worktree folders, the commit panel was a Commit with a hash, the Changes menu listed Stage and Stash, and history's right-click menu offered checkout, cherry-pick, rebase and reset, none of which did anything there. Someone who works in jj thinks in bookmarks, workspaces, changes and descriptions, and a window that names git's things makes them translate, and makes it look as if the git commands would work.

## Decision

**In a jj workspace, Roga uses jj's words and icons.** A repository whose workspaces are all git's looks as it always has.

| git | jj | Where |
|---|---|---|
| branch | bookmark | The refs panel's rows, with Lucide's bookmark, and a dashed one for a bookmark only remotes have. Its folders' counts, and badges' tooltips, as in `tracked by a bookmark here`. |
| `origin/name` | `name@origin` | Badges' tooltips, history's menu heading and the commit panel's comparisons, as `jj log` names a remote's bookmark. |
| worktree | workspace | Each jj workspace's tab and its row in the worktree menu have `@` (Lucide's at-sign), the repository's own included, since jj has no main workspace. The View menu has Show Workspace, Next Workspace and Previous Workspace. The sidebar shows and hides Workspaces, and says `2 other workspaces`. The repository's tab's tooltip says `in workspace default` where git's says `on main`. |
| branch you're on | working copy | The branch row has `@`. Its popover names the change by its change ID, says `Working copy of default@ in repo`, and copies the change ID. The menu bar's Branch menu is the Workspace menu. |
| commit | change | The commit panel's title, its counts and its links, history's count, a file's history, `4 changes`, and blame's note for a file no change has touched. |
| hash | change ID, and commit ID | The commit panel names a change by its change ID, with the commit ID in its tooltip. Parents, links, blame's blocks and blame's header (`at rlmvpkmy`) use the change ID. Copy Commit Hash is Copy Commit ID. |
| `HEAD` | the change | Replay History's title names the change git's `HEAD` is on, by its change ID. |
| commit message | description | Show Description and Hide Description in the commit panel, the message box's VoiceOver label, and Write Description in the Changes menu. |
| uncommitted | in the working copy | Go to Working Copy, blame's `In the working copy`, the diff's `The working copy doesn't change this file any more.`, and the sidebar's VoiceOver count of `changed files`. |

`RepositoryWords` in `JJViews.swift` holds the pairs that come up in more than one place, and `Ref.jjName` writes a remote's bookmark as jj does. The views read `isJJWorkspace` from the environment, which the repository view sets.

**git's commands that a jj workspace never runs are hidden, not dimmed.** Decision 142 has Roga run no git command that changes a jj workspace, so these would be dimmed forever, and a dimmed item says the command is there for later. In a jj workspace:

- The Changes menu has no Stage File, Stage All, Unstage All, Undo Discard, Ignore…, Stash Changes, Generate Message or Generate With. The Operation Log takes back a discard.
- The Workspace menu has no New Branch…, Switch Branch…, Rename Branch… or Review Branch, and the title row has no New Branch button, with the Operation Log's button in its place (decision 141). A jj workspace is never on a branch.
- The branch row's popover has no Switch Branch, Rename or New Branch Here.
- The refs panel has no Delete Merged…, and a folder or a set of picked bookmarks has no menu, since all it had was deleting them through git.
- History's right-click menu has a heading, Copy (Change ID, Commit ID, Subject, and Bookmark name or Tag name), Review against main for a bookmark, and Replay history. Checkout, cherry-pick, merge, rebase, reset, revert, new branch and new tag go until jj has its own.

**Some git words stay, because they're what Roga does.** New Worktree… and Delete Worktree… still make and remove a git worktree, not a jj workspace. A file's history shows `git log --follow`, which is what Roga runs. Commit stays, since `jj commit` is jj's own. Show Worktrees in Sidebar and Settings › Git are about every repository, and the identity popover kept decision 142's words.

## Consequences

- Fetch is dimmed in a jj workspace, and nothing fetches by itself there, since both wait for a branch with an upstream, which a jj workspace never has.
- New Worktree… in a jj repository makes a git worktree and a branch, which jj doesn't know about, and deleting one runs `git worktree remove` without `jj workspace forget`. Both should run jj.
- Roga has no way to make, rename, move or delete a bookmark, and no commands on a change's row, such as `jj new`, `jj edit`, `jj abandon` or `jj duplicate`. When those come, Lucide's bookmark-plus and bookmark-minus are the icons for making and deleting a bookmark.
- A remote-only bookmark's dashed icon is a path of its own, as the dashed branch is (decision 135), because a symbol can only be drawn as it was made.
- The menu bar's menu is named for the focused window. It says Branch when no window has focus.
