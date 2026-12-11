# 171. Rename a repository in Roga and leave its folder alone

Accepted on 2026-12-11. This adds a name of the person's own to the list that [decision 14](0014-the-sidebar-keeps-every-added-repository.md) saves.

## Context

Roga names a repository after its folder: the folder that holds `.git`, or a bare repository's git directory without `.git`. That's usually right, but not always. A clone made under a short or old name, a fork whose folder has the same name as the original, or several checkouts of one project with folders such as `app-2` all read badly in the sidebar. Renaming the folder fixes the sidebar but breaks everything else that knows the path, such as shells, editors, scripts, agents' sessions and each linked worktree's link back to it.

There were two places to keep a name:

- In the repository, as `git config roga.name`. It would survive removing the repository from the sidebar and adding it again, and it would follow the repository to another Mac with the same config. But Roga would be writing into the person's repository for something only Roga reads, and anyone running `git config --list` there would see it.
- In Roga's own list, `repositories.json` in Application Support, beside what it already keeps about each repository there, such as whether it's expanded and who owns it.

## Decision

**A repository can have a name in Roga** that takes the place of its folder name, and its folder stays as it is. Linked worktrees and jj workspaces can't, because their rows already show their branch, and a jj workspace's name is jj's.

**The name is kept in Roga's list,** as `name` on the repository's entry in `repositories.json`. Nothing is kept when the name is the folder name, so a repository that wasn't renamed goes on following its folder's name when the folder is renamed. Removing a repository from the sidebar forgets its name, as it forgets everything else Roga kept about it.

**Rename… is in the repository row's menu,** with Remove from sidebar, since both are about the sidebar's entry rather than the folder. A repository that can't be found has it too. Return renames the repository whose row is selected, as it renames a file in Finder. Either turns the row's name into a field. Return or a click elsewhere keeps what's typed, and Escape leaves the name as it was. Spaces at either end go, and an empty field goes back to the folder name, which it shows until something is typed. There's no menu bar command and no undo, because typing the old name again is as quick.

**The name is used wherever Roga names the repository:** its row, sorting by name, Other's `owner/name`, the tab, the window's title, the popovers, the screens for a repository that's missing, can't be shown or is being cloned, and the replay's poster. Two repositories with the same name, as the sidebar shows them, each show their folder after it, and the row's tooltip always has the folder.

**An agent's mark still picks its daily animation by the folder name,** so renaming a repository doesn't change what plays.

## Consequences

- The folder, git's config and every worktree's link stay as they were, so the terminal and other tools see no change.
- The name stays on this Mac, and only in this copy of Roga's list.
- A repository that's moved keeps its name, whether Roga finds it from its bookmark or the person finds it with Locate….
- Any name is allowed, including one with `/` or one another repository has.
