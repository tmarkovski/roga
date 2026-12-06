# 137. The checked-out branch's name keeps its row's weight in the refs panel

Accepted on 2026-12-06. This changes how [decision 134](0134-color-a-branch-by-the-remote-its-upstream-is-on.md) sets the name of the branch checked out here in the refs panel. History keeps it bold.

## Context

Decision 134 filled the name of the branch checked out here in its remote's color, like its badge in history, and set it in semibold, as the badge is bold. The other branches' names are regular, at the same 13 points. Semibold sets a name about 5% wider, and white on a fill already reads heavier than ink on white, so the name looked bigger than the names around it, not only set apart from them.

## Decision

**In the refs panel, the name of the branch checked out here is regular, like every other branch's.** Its fill is what sets it apart, the way a selected row in a Mac sidebar keeps its weight and changes only its background. Its size, colors and tooltip stay as decision 134 has them.

## Consequences

- The name lines up in size and weight with the rows above and below it, and the fill is shorter by the width the heavier weight took.
- History keeps the badge bold. There it goes with the bold subject of the commit `HEAD` is on, which together say where the worktree is.
- The text on the fill keeps decision 134's contrast of 4.5:1 at least, which doesn't depend on the weight.

## Alternatives considered

- **Medium,** between the two. It still reads a little bigger than its neighbors, and nothing else in the list uses it.
- **Keep semibold and make the name smaller,** so it measures as wide as the others. The letters would be shorter than their neighbors', which looks as wrong the other way.
