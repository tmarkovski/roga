# 132. Make the branch row's parts as tall as the row, with a line after each

Accepted on 2026-12-02. This changes the size and shape of the branch, a worktree stuck partway and the agent's line, which [decision 120](0120-say-how-far-the-branch-is-from-main-and-make-its-menu-a-popover.md) set at 36 points and [decision 126](0126-give-the-branch-rows-buttons-a-headers-size.md) left there. They're now as tall as the row, with square corners and a line after each. The buttons at the right end stay at 32 points. Amended in place the same day: the second lines are as big as the first, as in the sidebar.

## Context

A click on the branch or the agent's line opens a popover that shows more, and a click on a worktree stuck partway opens a menu. Under the pointer, each filled with gray in a rounded box 36 points tall, in a row that's 44. The box floated in the row and its sides lined up with nothing, since each part is as wide as its words.

We tried taking the gray away and darkening the words instead. Both parts then looked like labels, and the gray that marks an open popover appeared from nothing on the press. The branch's name also had to be lighter at rest for the change to show, though it's the main thing in the row.

## Decision

**The branch, a worktree stuck partway and the agent's line are as tall as the row,** and the first starts at the row's left edge. The gray under the pointer, and the gray while a popover is open, fill a part from the top of the row to its bottom, with square corners. The grays are the ones they were: a row's under the branch and the agent's line, which only show more, and a button's under a worktree stuck partway, which has a menu.

**A thin line follows each of them,** as tall as the row, so that the gray ends at a line on every side. Each line comes and goes with the part before it.

**The words stay where they were at the left edge,** 13 points in, above history's graph. Elsewhere there are 12 points between a part's words and the line on either side of them. Roga's own words, as in `Committed 9f2c1ab` with Undo, start a little after the line before them, and have no line of their own, since they aren't a button and go away by themselves.

**Both lines are at 13 points, as a sidebar row's are.** The second lines were at 11, which fit two lines in the 36-point box. The same words about an agent were then smaller in the row than in the sidebar beside it. The row stays 44 points tall. The two lines take 32 of them, with 2 between the lines, where the sidebar has 4, and 5 above and below, so that the room between the lines looks like the room around them.

**The branch is at most 329 points wide, and the agent's second line 280,** where they were 309 and 240, so that about as many words fit at the new size.

## Consequences

- A part is a bigger target, and the pointer can't slip between the branch and the agent's line.
- The row has two shapes under the pointer: square parts as tall as the row, which open a popover or a menu, and rounded 32-point buttons, which act. The line after the last part keeps the two apart.
- The lines show all the time, in a row that had only the one before the order.
- The row needs about 5 points more for the branch and the agent's line, and about 18 more with a worktree stuck partway. In the default window, a rebase that has stopped while an agent works cuts a detached `HEAD` short.

## Alternatives considered

- **Make the row 52 points tall,** as a sidebar row with two lines is, with the sidebar's 4 points between the lines. It takes 8 points from history, and the row is then taller than the title row above it.
- **The sidebar's 4 points between the lines, at 44.** It leaves 4 above and below, and the lines look pushed toward the row's edges. With none between them, they read as one block.
- **Keep the rounded 36-point box.** It matches the tabs above and the buttons in the same row, and it needs no lines.
- **Darken the words and leave out the gray.** It's the quietest, but nothing then says that a part can be clicked.
- **Square and as tall as the row, with no lines.** The sides of the gray still line up with nothing.
- **A label on hover that says what a click does.** The branch's first line usually leaves room for one, and the agent's usually doesn't, and the agent's words are the first to be cut short when the row is narrow.
