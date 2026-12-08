# 148. Fetch through jj, and rebase onto the trunk

Accepted on 2026-12-07. It changes how [decision 141](0141-make-roga-jj-aware-with-git-still-the-only-engine.md) fetches in a repository jj shares, gives a jj workspace the ↓ and the Fetch that decisions 141 and [143](0143-speak-jjs-language-in-a-jj-workspace.md) left it without, and keeps [decision 146](0146-make-and-delete-jj-workspaces-in-a-jj-repository.md)'s new bookmark off a commit that's already on the trunk.

## Context

Dogfooding Roga in its own repository after `jj git init`, the local `main` bookmark stayed four commits behind `main@origin`, and the working copy stayed on the old `main`. Roga had nothing to fix either, for four reasons:

- In a jj workspace git's `HEAD` is detached, so the branch status that Fetch, ↓ and the fetch Roga runs by itself (decision 20) read is empty. Fetch was dimmed and nothing fetched there by itself, as decision 143 noted.
- Where Roga did fetch, from a git worktree in the same repository, it ran `git fetch`. jj takes in what git fetched only the next time jj runs without `--ignore-working-copy`, which Roga's reading never does. History showed the new `main@origin` from git's refs, but jj's bookmarks hadn't moved.
- `jj git init` in an existing clone leaves every remote bookmark untracked, and jj ignores git's `branch.<name>.merge`. A fetch moves a bookmark only when it tracks its remote copy, so `main` would never have moved. The refs panel's ↓4 beside it came from git's upstream setting, which jj doesn't read.
- jj has no pull. Bringing work up to date with what was fetched is a rebase, and Roga ran none.

## Decision

**In a repository jj shares, Roga fetches through jj.** Fetch, and the fetch Roga runs by itself, run `jj git fetch --remote <remote>` and then `jj git export`, both with `--ignore-working-copy`. They run in the worktree's jj workspace, or in the repository's first workspace from a git worktree. Fetching doesn't involve the files on disk, so jj doesn't record them, whether anyone asked for the fetch or not, and a stale workspace doesn't stop it. Ignoring the working copy also leaves git's refs as they were until jj next runs normally, and Roga reads branches from git, so `jj git export` writes them. A fetch that brings nothing adds nothing to jj's operation log. One that brings something adds two operations, the fetch and the export. A bookmark that tracks its remote copy moves with it as jj fetches, so history shows it moved straight away. Without a jj Roga can run, it fetches with git, as before.

jj runs git to fetch, so it's told to run the git Roga runs (`git.executable-path`), as for a push (decision 142). It also gets the variables that let git ask for a credential in the window (decision 144), which now holds for jj's push too. The fetch Roga runs by itself gets the ones that stop it from asking, as git's does.

**In a jj workspace, Fetch fetches from `origin`, or else the first remote,** since there's no branch to say which. Fetch isn't dimmed there any more, the Workspace menu has it, and Roga fetches by itself there as in any worktree.

**↓ rebases the working copy onto the trunk.** jj's `trunk()` is the main bookmark on the main remote, such as `main@origin`, unless the user's config says otherwise. Each history load in a jj workspace asks jj for `trunk() | (@..trunk())`, which is the trunk and the changes it has that the working copy doesn't. While there are any, ↓ shows how many, in orange as git's does, before ↑. Its tooltip names the trunk and the command. A click runs `jj rebase --branch @ --destination main@origin`. That moves every change between the trunk and the working copy onto the trunk, with the bookmarks on them, as `jj rebase -b @` does in a terminal. The Workspace menu has the same thing as Rebase onto main@origin, with Pull's ⇧⌘L. Hovering over ↓ tints the changes that would come in, as it does for a pull.

It runs as the other jj edits do (decision 142). One thing runs at a time, Roga asks first when the rebase would leave another workspace stale, the house plays a pull while jj works, and the row says Rebased onto main@origin afterward. It doesn't ask whether to rebase or merge, as git's pull does for a branch that has diverged. Rebasing is how jj brings work up to date, and a conflict doesn't stop it: jj records the conflict in the change, and Resolve takes it from there (decision 145). A stale workspace, or one partway through resolving a conflict, has no ↓, as it has no ↑.

**Once the trunk has the working copy, ↓ starts a new change on it.** That happens when a pull request with the working copy's change merges. A rebase then moves nothing, and jj says there are no revisions to rebase. jj starts a new change by itself when a fetch makes the working copy immutable, but only in the workspace whose command fetched. When an agent's workspace fetches the merge, this working copy stays on the change that merged, and ↓ still counts the merge commit. The query for the trunk also asks jj whether the trunk is in `@::`. When it is, a click runs `jj new main@origin`, the tooltip says `Start a new change on main@origin, which already has the working copy`, the Workspace menu has New Change on main@origin, and the row says Started a new change on main@origin afterward.

**↑ doesn't offer a new bookmark for an immutable parent.** Once a fetch moves `main` past the working copy's parent, no bookmark is left there, and decision 146's ↑ then offered to push that parent under a new bookmark, although it's already on the trunk. Each history load now reads which of a working copy's parents jj won't rewrite, with `immutable()` in the template that lists the workspaces, and ↑ leaves those out.

**Track name@remote is in a bookmark's menu while jj doesn't track that remote's copy.** It's on the bookmark's row in the refs panel and its badge in history, and on a bookmark only a remote has. It runs `jj bookmark track main --remote origin`. When the bookmark here is behind its remote copy, jj moves it up to there. When the two have moved apart, jj leaves the bookmark conflicted, shown as `main??` (decision 142). Roga never tracks a bookmark by itself, because tracking changes what every later fetch does to it.

## Consequences

- A fetch that brings something is two operations in jj's log, and the fetch Roga runs by itself adds them without anyone asking.
- A git worktree in a jj repository fetches through jj too.
- A bookmark's ↓ and ↑ in the refs panel still come from git's upstream setting, not from what jj tracks. A bookmark jj pushed has no upstream in git, so its row counts against main, and an untracked bookmark with an upstream in git still shows how far behind it is, with Track in its menu. Counting each bookmark against the copy jj tracks needs a comparison for each one, which git's `for-each-ref` only makes against an upstream git knows about.
- A rebase onto the trunk can rewrite changes that were already pushed under a bookmark. The next push sends them, and jj checks first that the remote's copy is still where jj last saw it.
- ↓ counts up to 10,000 changes.
- With no main bookmark on any remote, `trunk()` is jj's root, and ↓ never shows.
