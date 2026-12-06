# 134. Color a branch by the remote its upstream is on

Accepted on 2026-12-05. This changes the colors that [decision 27](0027-give-the-graph-and-branches-monokais-colors.md) gave branches, the clouds of [decision 35](0035-one-cloud-for-each-remote-on-a-badge.md), and how [decision 119](0119-branches-on-one-line-and-what-the-pointer-lights-up.md) marks the branch checked out here in the refs panel. The options were drawn on the Local and remote page of the design canvas, and [`docs/design/local-and-remote/`](../design/local-and-remote/README.md) has the script that draws them.

## Context

Decision 27 gave the branch checked out here green and every other local branch sky, wherever they pushed. Neither color said anything about remotes. In a fork with `origin` and `upstream`, nothing in history or the refs panel said which remote a branch tracked, short of hovering over it or opening the branch's popover.

A remote's branch said its remote in words, as in `tm/fix | origin`, which took room from the subject on every commit that had one. The refs panel marked the branch checked out here with a checkmark after its name, because its row had no fill to set it apart the way its badge does.

This is the first of two steps. The second gives each branch one row in the refs panel, with its remotes after it, and it builds on these colors.

## Decision

**Each remote has a color, in an order every view shares.** `origin` comes first, because it's the remote a clone starts with and the one most branches track, and the rest follow from A to Z. A remote that's been removed but still has branches takes a color too, as the refs panel lists it. Monokai's colors are sky, yellow, violet, seafoam and blue, and Xcode's are sky, gold, lavender, mint and blue. Past the fifth remote, the colors go round again.

**A local branch takes the color of the remote its upstream is on,** wherever the upstream is, even on another commit.

- In history, its badge is outlined in that color with its name in a darker shade of it, and the branch checked out here is filled with it, in bold.
- A branch with no upstream, or whose upstream is gone or is another branch here, is gray: outlined in gray with its name in ink, or filled gray when it's checked out here. A detached `HEAD` is filled gray.
- The ring around the commit `HEAD` is on takes the color of the branch checked out here, as it took decision 27's green.

**Each cloud is in its own remote's color.** On a badge that stands for a branch and its upstream, the upstream's cloud is filled and the other remotes' clouds are outlined, since the branch tracks only one of them. Decision 35 drew them all the same. On a filled badge, the clouds take the color of its text, so they read on the fill.

**A remote's branch drops its remote's name.** It shows the branch's own name, so that it reads like the local branch of that name, and a cloud in its remote's color says which remote it's on. The cloud is filled while a branch here tracks it and outlined while none does. The badge stays decision 23's warm gray. Only when another remote has the same color, because there are more remotes than colors, does it name its remote again, as in `tm/fix | origin`. The tooltip and VoiceOver always say the whole name, and whether a branch here tracks it.

**The refs panel takes the same colors.**

- A local branch's icon is in its upstream's remote's color, and gray without one.
- The branch checked out here has its name filled like its badge, with its text in the badge's colors, in place of decision 119's checkmark. Its tooltip and VoiceOver still say "Checked out here".
- A remote branch's icon is in its remote's color while a branch here tracks it, and gray while none does, as decision 119 has it.
- A remote's row has its cloud filled in its color, which its branches take.
- What lights up when the pointer rests on a branch, the rows' tint, the tab's glow and the pill at the edge of the list, is in that branch's color, where decision 119 had green for the branch checked out here and sky for the rest.

**The branch row in the title row says the same.** Its icon is in the upstream's remote's color, and the line under its name puts the remote's cloud, filled, before the upstream, as in `1 ahead of origin` with a cloud before `origin`.

**Green stays only where it stands for no branch in particular:** the tip in the picture in the pull dialog, and `HEAD` in the first run's lane.

## Consequences

- In a repository with several remotes, every branch says which one it tracks, in history, in the refs panel and in the title row, and a remote's branch says which remote it's on without its name.
- The branch checked out here is told apart by its fill and its bold name rather than by a color of its own, since its color is now its remote's. The fill was already what set it apart; decision 27 dropped the badge's checkmark for the same reason.
- Color alone can't tell remotes apart for someone who can't see the difference. The tooltip and VoiceOver name each remote, and each remote's row in the refs panel shows its name beside its color.
- Adding a remote that sorts ahead of others moves their colors. `origin` keeps sky, which covers most repositories.
- Each remote's colors read at the contrast decision 27 holds to, in both themes and appearances: the name on an outlined badge and the text on a filled one at 4.5:1 at least, and clouds, icons and the ring at 3:1 on a row and on a selected one. Tests check every one.
- History learns the configured remotes just after it loads. Until then, it colors by the remotes its branches name, and it draws again if the configured ones change the order.

## Alternatives considered

- **Keep decision 27's green for the branch checked out here,** and color only the others by remote. It would say where the others push and leave out the one branch most often pushed.
- **Keep the refs panel's checkmark,** or mark the branch here with its name in its remote's color, a filled icon or a filled row. All of them were drawn side by side. The filled name is the one that matches its badge, so the two views say it the same way.
- **Keep `| origin` on a remote's branch,** or name the remote in a tag of its own, as one of the canvas's options for the refs panel did. Either is clear without color, but it repeats on every commit with a remote's branch, and the cloud's color says it in less room.
