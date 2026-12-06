# 140. Draw a conflict's band and its sides as the canvas does

Accepted on 2026-12-06. This supersedes what [decision 79](0079-head-hunks-and-conflicts-alike-from-the-views-edge.md) says about a conflict's band, which it drew as a hunk's band. It also changes how [decision 60](0060-resolve-conflicts-in-the-diff-panel.md) drew the row that names each side, and puts back the band's short button names from decision 60.

## Context

Option A on the canvas's Resolving conflicts page, which decision 60 chose, drew a conflict as a gray band with its label in the system's type and buttons with borders, the two that keep a side in that side's color. Under the band, each side had a row that named it, starting from the view's left edge, in the same tint as the side's lines.

What Roga built drifted from that in three ways. Decision 79 drew a conflict's band as a hunk's band, with no fill, a bold label in the code font and buttons that are only their words, so that the two kinds of band looked alike. A pass over the app's words on 2026-11-27 lengthened Keep main's to Keep version from main. And a side's row had always been a line of text in the code font, so it started where the code starts, after the line numbers, and it had a tint of its own, more than twice as strong as its lines'.

Seen side by side with the canvas, the canvas read better. Its band looks like a place to make a choice, its side rows read as headings of what's under them, and its buttons' words are short enough to take in at a glance.

## Decision

**A conflict's band is gray, with buttons that have borders.** Its two rows are filled with a light gray, `#F4F4F2`, or `#2A2A29` in the dark, with a line above and below, and no gap above it. Its label is in the system's type at 12.5 points. Until the conflict is resolved, it's the warning icon and **Conflict 2 of 3** in red and semibold. After, it's a check in green, then what was kept and which conflict, as **Kept main's  Conflict 2 of 3**, in gray. Its buttons are 22 points tall, with 6-point corners and a 1-point border, and their words are 12 points and medium. **Keep main's** and **Keep origin/main's** are in their side's color, border included. **Keep Both**, **Edit…** and **Show Sides** are in the text's color with a gray border. **Undo** is orange words alone, as a button that runs at once is. Each fills with gray under the pointer.

**The band's fill and lines are under the text,** in the rows the band takes, as a hunk's band's line is, and the bar over them has only the icon, the label and the buttons. So the outline that goes around a conflict while an agent works on it shows over the fill. It starts at the band's top, since the band has no gap above it now.

**A side's row says what it is from the view's left edge.** A view of its own draws it over the gutter and the text, starting where the band's icon does, and it stays put as the text scrolls sideways. It has the side's name in the side's color, in semibold, then the commit's short hash and subject in gray, in the system's type at 12 points. Its row has the same tint as the side's lines, and the side's bar in the gutter runs through it. What both sides started from, with the `diff3` or `zdiff3` conflict style, is named **Common ancestor** in gray, then the label git wrote. The row is empty in the text, as a band's rows are, so selecting, copying and Find in Diff leave it out.

**A side's lines stand at the top of their rows,** so that its last line doesn't run up against the next side's row or the file's next line. A row is a fifth taller than its font's own line, and TextKit puts that air above the text, so the last line of a tint ended right at its edge. A side's lines and their numbers stand that much higher, a few points, which puts the air under each line, and the side ends with the same space under its last line as there is between two lines. Every row of a diff is the same height, which is how a place in the view becomes a row, so the rows stay as they are. An empty row after each side, which was tried first, put a whole row there, which was too much.

**The buttons say Keep main's and Kept main's again,** as decision 60 had them, rather than Keep version from main.

**A side's lines keep their numbers,** the lines on disk, as decision 60 says. The canvas leaves them out, but with them the conflict reads like the rest of the diff.

## Consequences

- A hunk's band and a conflict's band look different again. Decision 79 made them alike, but they never show in the same file, and a conflict's band asks for a choice, which buttons with borders make plain.
- VoiceOver doesn't read a side's name any more, since it's drawn rather than being text in the view, as a band's label already was.
- A side's name and the band's label are in the system's type at a fixed size, as the band's buttons are, whatever size the code font is. In the smallest code fonts, a side's name fills its row.
- The canvas's **Before**, which shows what both sides started from even with git's default conflict style, isn't built. Nor is asking an agent about one conflict, with what it said under that conflict's band, as the canvas's Resolving where it starts page draws it for jj. Both are the next steps.
