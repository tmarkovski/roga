# 138. Put the branch row on one line, with the buttons' gray under the pointer

Accepted on 2026-12-06. This supersedes [decision 132](0132-make-the-branch-rows-parts-as-tall-as-the-row-with-a-line-after-each.md), which made the branch, a worktree stuck partway and the agent's line as tall as the row, with a line after each. It also takes the branch and the agent's line from the two lines [decision 120](0120-say-how-far-the-branch-is-from-main-and-make-its-menu-a-popover.md) gave them down to one, and moves what [decision 133](0133-say-the-branchs-upstream-under-its-name-and-leave-main-to-the-popover.md) put under the branch's name to after it.

## Context

The branch row had two lines on its left: the branch's name over how far it is from its upstream, and then, after a line as tall as the row, the agent's state and how long over what it's doing. With 13-point text on both lines of a 44-point row, the row looked packed, and it read as four pieces of text stacked in pairs rather than as one row.

Decision 132 also gave each of those parts a square gray as tall as the row under the pointer, with a line after each part to end the gray. The buttons at the row's right end have a rounded gray 32 points tall. So the row had two shapes under the pointer, and the lines showed all the time, even after the last part with nothing to separate.

## Decision

**Everything in the branch row is on one line.** It reads `tm/ui-nits  up to date with ☁ origin | Claude Code: Run the test suite`, with the counts, Fetch, New Branch and the order at the right end as before.

**How far the branch is from its upstream follows its name, in lowercase and gray,** as in `up to date with origin`, `2 ahead of origin`, `not pushed yet` and `no upstream`, since it goes on from the name rather than starting a line of its own. The clouds and the remotes' colors stay as decisions 134 and 136 have them. A detached `HEAD` shows the commit's ID and `detached`, with nothing after them, since `not on a branch` would say the same thing again. A locked worktree's lock goes before the upstream.

**A short line separates the branch from what follows it,** as tall as the icons, like the one before the order. It shows only when something follows: what the worktree is stuck partway through, Roga's words, or the agent.

**The agent's words are its name and a colon, then what it's doing,** as in `Claude Code: Run the test suite`. The name is in the color of its state, amber while it waits for you and red after an error, and the words are gray. The mark and the light running through the words say the rest, so the state isn't repeated, except that an agent asking to be allowed something says so, as in `Codex needs approval: git push`, since the words alone would read as something it's doing. An agent that hasn't said anything is named with its state, as in `Claude Code is working`. How long it has been at it is in the tooltip and the popover rather than in the row.

**While Roga says what it's doing or just did after the branch, as in `Committed 9f2c1ab` with Undo, its words take the agent's place,** as they did before. They start where the agent's name does.

**The branch, a worktree stuck partway and the agent's words take the icon buttons' gray under the pointer,** in the same rounded box, 32 points tall, with 8 points between the words and the box's edges. While a popover from one of them is open, it keeps the pressed gray, as an icon button that opened one does. The gray doesn't fade in, as an icon button's doesn't. The words of the first part still start 13 points in, above history's graph.

## Consequences

- Everything in the row that can be clicked lights up the same way.
- The row has room to spare in the default window. The branch is at most 480 points wide, its name and upstream together, and the agent's words at most 280 after its name.
- How long an agent has been working or waiting is one hover or click away rather than always in view.
- The type scale's Caption no longer covers anything in the branch row. Decision 132 had already made both lines 13 points.

## Alternatives considered

- **Keep two lines and make the row taller.** It takes height from history and makes the row taller than the title row above it, which decision 132 ruled out for the same reason.
- **Keep the square gray as tall as the row, on one line.** The gray would still be a different shape from the buttons' beside it, and it needs a line after each part to end it.
- **Keep the agent's state in words, as in `Claude Code is working: Run the test suite`.** It's longer by the state, which the mark and the light already show.
- **Keep how long after the agent's words.** It's the part of the line that changes by itself every minute, and the row was packed.
- **Keep the line under the name in sentence case.** A capital in the middle of a line reads as the start of another sentence.
