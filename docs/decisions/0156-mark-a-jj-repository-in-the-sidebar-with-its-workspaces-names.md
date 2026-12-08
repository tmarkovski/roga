# 156. Mark a jj repository in the sidebar with its workspaces' names

Accepted on 2026-12-08. It carries the `name@` that [decision 143](0143-speak-jjs-language-in-a-jj-workspace.md) gave history's badges into the sidebar.

## Context

The sidebar didn't say which repositories jj shares. A repository's row shows gray text after its name only when there's something unusual about it: the main checkout's branch when it isn't `main` or `master`, or its folder when another repository has the same name. In a repository jj shares, the main checkout's title is jj's name for its workspace, so most showed a gray `default`, which read as jj only to someone who knew. Its workspaces' rows showed their bare names, as `agent`.

Elsewhere, Roga already names a workspace's working copy as `jj log` does: history's badges say `default@` and `agent@`, the branch popover says "Working copy of default@", and the Operation Log names each operation's workspace the same way. An icon was considered and left out: the sidebar has none on its rows, Lucide has nothing for jj, and color there means status.

## Decision

**A jj repository's rows end in `@`.** The repository's row shows its main workspace's name followed by `@`, as `default@`, in the gray text after its name, whatever the name is. When another repository has the same name, the folder comes first: `~/git/one · default@`. Each workspace's row under it is named the same way, as `agent@`. The words match the badges history shows once the repository opens.

**Its collapsed row says workspaces.** The row that stands for the workspaces a repository hides says `1 workspace`, `2 workspaces` or `2 more workspaces`, where a git repository's says worktrees. Decision 143 had changed the chevron's tooltip and the spoken description but left this row saying worktrees.

## Consequences

- The gray text fades from its right end when the sidebar is narrow, so the `@` goes first there.
- VoiceOver reads a workspace's row by its name alone, without the `@`.
- A git repository's rows are as they were.
