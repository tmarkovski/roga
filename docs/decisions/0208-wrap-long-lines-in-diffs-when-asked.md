# 208. Wrap long lines in diffs when asked

Accepted on 2026-12-28. This changes "Diffs don't wrap" in [decision 9](0009-diff-view-uses-textkit-1.md), and what [decision 189](0189-show-every-changed-file-in-one-scroll-under-the-message.md) could take for granted about how tall a file's diff is.

## Context

The pane beside history is often narrower than the code in it, and side by side each half is narrower still. Reading the end of a long line meant scrolling sideways, one file at a time, and back again for the next line.

Diffs didn't wrap because every line of a patch was one row of one height. A row's place came from its number alone, so nothing had to be laid out to know how tall a file is, where a hunk's buttons go, or which line the pointer is over.

## Decision

**Wrap Lines is a choice in two menus, and starts off.** It's in the More menu of the pane's row of buttons, under Show whole files, and in the View menu under Diff View. The row of buttons has no room for another one. One setting covers every diff, conflict and blame, and Roga remembers it.

**A line of the patch is still one row.** A row that's too long takes several visual lines, which all have the same height. `DiffDocument` keeps the visual line that each row starts at, so a place in the view still becomes a row without any layout. The line's number shows once, at its top.

**A wrapped line goes on under its own indentation**, up to half the width, so the shape of the code stays. It breaks between words, and inside one only when the word doesn't fit on a line by itself.

**Side by side, a row has the same height on both sides**, and the shorter side's color fills the rest.

**In the scroll of every file, heights are estimates until a file comes near the view.** They come from how long the lines are. Once the text is built, two windows' heights ahead, its real height takes the estimate's place, and the row at the top of the view stays where it is.

## Consequences

- Wrapped text is as wide as a whole number of columns, so dragging the pane's edge only builds text again when another column fits.
- The scroller can move a little as estimates give way to real heights.
- A patch over 50,000 lines doesn't wrap, because wrapping it would mean laying out all of it.
- A line that's wrapped copies as one line, since the breaks aren't in the text.

## Alternatives considered

- **Wrapping all the time.** Code that's laid out in columns is easier to compare when its lines stay whole, and most lines fit in a wide pane.
- **A button in the row of buttons.** That row already gives up buttons in a narrow pane, and this is something to set once.
- **A mark at the start of each wrapped line.** The line number shows only once and the color goes on, which says the same.
