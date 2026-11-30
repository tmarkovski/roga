# About window

Boards for Roga's own About window, which replaces the standard About panel. They're on the About window page of the design canvas [yaga layout options](https://claude.ai/artifact/4WQVua6gwKqSBoiRdf2FhX).

Unlike the other pages, these boards aren't drawn by a `boards.py`. Each one is a hand-written interactive artboard in [`boards/`](boards), because each plays the house's moves with a JavaScript copy of the joints in `HouseRig.swift` and `HouseMotions.swift`. To change a board, edit its file here and publish it to the canvas under the same name.

The chosen board is built, as [decision 130](../../decisions/0130-an-about-window-with-the-house-at-dusk.md) records, in [`RogaKit/Sources/RogaUI/About`](../../../RogaKit/Sources/RogaUI/About).

## The boards

All four are 800 by 540 points, a little smaller than Settings, and each plays its move every few seconds and when it's clicked. Each has a setting in Tweaks for how often the move plays and a switch for less motion.

| Board | What it is |
| --- | --- |
| [A · Izbushka](boards/Ab-A-Izbushka.dc.html) | The house on a hill in the landing page's dusk, with what Roga is on paper beside it. It shuffles, or hops and turns around, and a click turns it around. It has a light and a dark side. |
| [B · Departures](boards/Ab-B-Departures.dc.html) | A split-flap board that flips the facts into place, with the releases as stations on a line under it. The house runs a lap of the line now and then while the board's status flips from Departed to Arriving to On Time. |
| [C · On a Thread](boards/Ab-C-Thread.dc.html) | Settings' grays and cards, with the fetch house hanging from its thread. It swings and kicks its legs now and then, and a click drops it on the thread and reels it back up. |
| [D · Lights On](boards/Ab-D-LightsOn.dc.html) | A large house leaning in from the left at night with its windows lit. Now and then they go dark one by one and blink R-O-G-A in Morse, with the code spelled out beside them. |

## Decided

- **A, the house at dusk.** It keeps the landing page's look, and the turn is a small surprise for whoever clicks. Decided on November 30, 2026.
- **The build differs from the board in a few places.** The shuffle rocks forward over the toes and back, the way setup's house rocks when it stops, rather than lifting off the ground, so that its toes never dip into the hill. The board's copyright line is left out, because the repository doesn't record a holder. The line from the Russian tale under the house is replaced by the warning South Slavic parents give about Baba Roga, turned to git: "Commit before dark, or I'll come and take your changes." Roga's name was chosen for its South Slavic origin. Check for Updates… shows only in a copy of Roga that updates itself. The git row shows the git Roga found, where the board has a made-up one. The moves play only while the window is in front. Built on November 30, 2026.
