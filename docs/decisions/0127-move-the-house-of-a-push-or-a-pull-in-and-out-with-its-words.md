# 127. Move the house of a push or a pull in and out with its words

Accepted on 2026-11-29. This changes where [decision 124](0124-put-pull-and-push-beside-fetch.md) put the words of a push or a pull, which was after the branch, at the other end of the row from their house. They now go with the house, in the counts' place beside Fetch, and the two come in and go out together, the way the commits go. It also changes how [decision 25](0025-the-house-zooms-and-the-words-move-the-way-the-commits-go.md) and [decision 93](0093-keep-the-house-going-while-the-title-row-says-pushed-or-pulled.md) have the house come and go for a push or a pull, and it shortens how long **Pushed** and **Pulled** stay from 3 seconds to 2.

## Context

Decision 124 moved the counts beside Fetch and played the house of a push or a pull where they had been, but it left Roga's words after the branch. Clicking `↑` started the house beside Fetch while **Pushing…** faded in at the other end of the row, so the two no longer read as one thing. Since decision 25 the house had pushed its words along or heaved them toward itself, and that was lost. Decision 124 itself noted that a push and a pull then looked alike except for the house.

The house also stayed beside **Pushed** for 3 seconds, as decision 93 has it, which felt long once git had finished.

## Decision

**The house and its words are one piece, in the counts' place beside Fetch.** The house comes first and its words follow, as in decision 25, and the counts give way to the piece while it shows. A force push and deleting a branch from a remote show the push's house, so they do the same.

**The piece comes in and goes out the way the commits go.** A push comes in from the left and goes on out to the right, toward Fetch. A pull comes in from the right and goes out to the left. The piece moves across a room of its own, which is as wide as the house and the words it came in with, so nothing shows beyond that room and nothing beside it moves while the piece does.

**The room stays as wide when the words change to what happened.** **Pushing…** becomes **Pushed** in the same room while the house keeps going, as decision 93 has it. Words that are wider than the ones the piece came in with, such as **Pushed · uncommitted changes restored**, widen it.

**Pushed and Pulled stay for 2 seconds,** and then the piece goes out and the counts come back. Notes about anything else that have no button still stay for 3 seconds, and ones with Undo stay for 8.

**The agent's line stays while a push or a pull runs,** since nothing is said after the branch then. Roga's other words, what a worktree is stuck partway through, and the waddle of undoing a pull, aborting or continuing a rebase stay after the branch, as decision 124 has them, and the waddle still zooms in and out.

**With the house off in Settings,** a push or a pull shows its words after the branch while the counts stay, as [decision 112](0112-let-the-house-be-turned-off-in-settings.md) has it, and **Pushed** stays 2 seconds there too. **Someone who asked for less motion** sees the piece in place straight away, with the still house, and it goes without moving.

## Consequences

- When you click `↑`, the house and its words both play where you clicked.
- A push and a pull look different again, because they cross the row in opposite directions.
- The piece is wider than the counts it replaces, so the empty space before the row's right end shrinks while it shows. When the row is short of room, the agent's words are cut shorter for those seconds.
- The piece's room appears all at once, rather than opening a frame at a time as decision 25 opened the words'. Only empty space is to its left, so nothing jumps.
- For a push or a pull, the house no longer zooms in and out.

## Alternatives considered

- **Bring the house back to the words after the branch,** where decision 25 had them both. The words would push along whatever followed them again, but the house would play at the other end of the row from the `↑` that started it, which is what decision 124 moved it away from.
- **Open the piece's room a frame at a time as it comes in.** Beside Fetch the room opens to the left, so the house would seem to back away from its words while they came in from the left, rather than push them.
