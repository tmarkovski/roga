# 150. Relate a bookmark to the remote copies jj tracks

Accepted on 2026-12-07. In a jj workspace, it changes which remote copies [decision 135](0135-one-row-for-each-branch-with-a-cloud-for-each-remote-that-has-it.md) puts on a bookmark's row and how the row counts, which of [decision 134](0134-color-a-branch-by-the-remote-its-upstream-is-on.md)'s badges share a cloud, and what [decision 148](0148-fetch-through-jj-and-rebase-onto-the-trunk.md) left to git's upstream setting.

## Context

The refs panel and history related a branch to its remote copies through git's upstream setting, `branch.<name>.merge`, in a jj workspace too. jj neither reads nor writes that setting, so in Roga's own repository the panel told a different story from jj's:

- `tm/jj-new-edit`, pushed with `jj git push --named`, showed ↑1 and an outlined cloud. jj tracked `tm/jj-new-edit@origin`, and the two were on the same commit. git had no upstream for it, so Roga counted it against main and drew its copy as one that nothing tracks. Its badge in history had the same outlined cloud.
- `tm/jj-migration-dogfooding-fb44e2`, pushed with git before the move to jj and deleted on GitHub once it was merged, showed a dashed cloud for an upstream that's gone. jj had no copy of it at all. The cloud came from a setting jj never reads.
- A remote's copy of a bookmark's name that jj doesn't track joined the bookmark's row as an outlined cloud. jj treats it as a bookmark of its own, `name@origin`, which `jj bookmark list --all-remotes` lists apart from the one here, and which `jj git push` won't update until it's tracked.

Decision 148 noted the counts and left them, because git's `for-each-ref` only compares a branch with an upstream git knows about. jj's bookmark template has its own counts for each copy it tracks, `tracking_ahead_count` and `tracking_behind_count`, so there's no need for git's.

## Decision

**In a jj workspace, a bookmark's remote copies are the ones jj tracks.** The refs panel and history read `jj bookmark list --all-remotes` with a template that adds jj's counts for each tracked copy, and use those in place of git's upstream setting and git's counts. A bookmark's upstream is one of the copies jj tracks: the one git's setting names, if jj tracks that one too, then origin's, then the first one jj lists.

- **A tracked copy has a filled cloud.** The row's ↓ and ↑ count against the upstream, as `jj bookmark list` counts, and a bookmark in step with it shows nothing after its name. Its tooltip says `Up to date with main@origin`, or how far apart the two are. A copy the bookmark also tracks on another remote has a filled cloud too, on the row and on the badge. Its tooltip in the refs panel says `main tracks it too`, and the row doesn't count against it.
- **A tracked copy the remote doesn't have has a dashed cloud.** jj keeps tracking a copy that was deleted on the remote when the bookmark here had moved on, and leaves the bookmark conflicted, shown as `done??` (decision 142). The bookmark's tooltip says `Tracks done@origin, which origin doesn't have`. `jj bookmark list` shows the same copy as `@origin (not created yet)`.
- **A bookmark jj tracks no copy of has no cloud.** It counts against main, as a branch without an upstream does, and its tooltip says `Tracks no remote bookmark`.
- **A remote's copy that no bookmark tracks is under Only on remotes,** even when a bookmark here has its name, and has a badge of its own in history. Its tooltip says `On origin, and no bookmark here tracks it`. Track name@remote (decision 148) is in its menu and in the bookmark's.

When jj can't be read, the refs panel goes by git's upstream setting, as history leaves out jj's heads when jj fails (decision 141). A git worktree in a jj repository isn't a jj workspace, and goes by git's setting as before.

## Consequences

- Loading the refs panel in a jj workspace runs one more jj command. History's read of jj's bookmarks now asks for the counts too.
- A bookmark and a copy of its name that jj doesn't track show twice, under Bookmarks and under Only on remotes, until Track joins them.
- A copy tracked on a second remote shows no counts on the row. Its cloud's tooltip says the bookmark tracks it, without how far apart they are.
- What decision 148 said about the refs panel's counts no longer holds: a bookmark jj pushed counts against its copy, and an untracked bookmark with an upstream in git counts against main.
