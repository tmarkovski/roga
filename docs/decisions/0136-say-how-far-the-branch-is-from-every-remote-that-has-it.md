# 136. Say how far the branch is from every remote that has it

Accepted on 2026-12-06. This adds to the line under the branch's name in the title row, which [decision 133](0133-say-the-branchs-upstream-under-its-name-and-leave-main-to-the-popover.md) made say how far the branch is from its upstream. It also changes when another remote's branch joins a branch's badge in history, which [decision 35](0035-one-cloud-for-each-remote-on-a-badge.md) allowed only while the branch's upstream was on the same commit.

## Context

A repository that pushes to two remotes, such as a project kept on two hosts, has a copy of `main` on each. Say `main` tracks `origin/main`, is 3 commits ahead of it, and has been pushed to `backup` already. The line said `3 ahead of origin`, and nothing said that `backup` had all three commits. The only way to find out was to make `backup` the upstream, which changes where pull and push go.

History didn't say it either. `backup/main`, on the same commit as `main`, had a badge of its own beside it, because another remote's branch joined a branch's badge only while the upstream was on that commit too. `origin/main` was further down, past the commits that merges had brought in from other branches, so nothing on screen showed where either copy stood. The refs panel's row for `main` had both clouds, but the branch checked out here has no counts in its row, since the title row has them.

## Decision

**After the upstream, the line names every other remote that has a branch of the branch's name, and how far the branch is from it.** Each remote follows its cloud in its color, outlined because the branch doesn't track it, in the order remotes take their colors. Remotes that the branch is as far from share their counts:

- `3 ahead of origin, up to date with backup`
- `1 ahead of origin and backup`
- `Up to date with origin and backup`

The first counts read as decision 133 has them. Later ones join their two numbers with "and" rather than a comma, as in `1 ahead and 2 behind backup`, because commas part the remotes. A branch without an upstream that a remote has says `No upstream` first, as in `No upstream, 1 ahead of origin`, where it would otherwise say `Not pushed yet`.

The counts come from the same look at the branch as the upstream's: a `git for-each-ref` over `refs/remotes/*/<name>` with `%(ahead-behind:HEAD)`, which runs alongside it. `↓` and `↑` still count against the upstream only, because that's where pull and push go.

**In history, every other remote's branch of a branch's name on its commit joins the branch's badge, wherever the upstream is,** as it's a cloud on the branch's row in the refs panel ([decision 135](0135-one-row-for-each-branch-with-a-cloud-for-each-remote-that-has-it.md)). With the upstream elsewhere, or none, the badge has only outlined clouds, so `main` with `backup/main` on its commit is one badge, in the color of `origin`, which it tracks, with `backup`'s cloud outlined.

## Consequences

- With one remote, nothing changes.
- With more, the line is longer. It's still cut at its end, so the upstream's counts always show and the last remotes give way first.
- Each look at the branch runs one more git, at the same time as the other, comparing a few refs with `HEAD`.
- The branch's tooltip and its popover still say only the upstream.
- A branch that tracks nothing has a cloud on its badge for a remote's branch of its name on its commit, where that had a badge of its own.

## Alternatives considered

- **Counts after each cloud in the refs panel's row,** as in `☁↑3 ☁`. The branch checked out here has no counts in its row, since the title row has them, and other branches' rows would grow a count for every remote.
- **`level with backup`** for a remote the branch is even with. It reads well alone, but the line already says `Up to date with` for the upstream, and two words for the same thing side by side would look like two different things.
- **Pointing at a cloud lights its copy in history,** as the boards for decision 135 draw it. It helps find a copy, but only when you go looking, and it doesn't say how far apart they are.
