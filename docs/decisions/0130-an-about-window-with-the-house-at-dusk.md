# 130. An About window with the house at dusk

Accepted on 2026-11-30.

## Context

About Roga in the app menu opened the standard About panel, which shows the app icon and the version and nothing else of Roga's own. It's small, it doesn't say which git Roga runs, and it has no way to reach the release notes, the website or the source.

The house moves in the title row only while git works, so people who rarely push or pull hardly see it. PRODUCT.md gives the house the humor in Roga, and an About window is a place where a little of it costs nobody any time.

Four directions were drawn on the About window page of the design canvas: the house turning around on a hill at dusk, a departure board with the releases as stations on a line, the fetch house hanging from its thread, and the house's windows blinking ROGA in Morse at night. The first was chosen.

## Decision

**About Roga opens a window of Roga's own,** 800 by 540 points, which can't be resized or minimized, isn't restored at launch, and isn't listed in the Window menu.

**Its left side is the landing page's dusk,** with the landing page's sky, sun and hills. The house stands on the near hill in the near hill's color, so it's one shape against the sky, and the sky shows through its windows. Under it, in small italic words, is a warning: "Commit before dark, or I'll come and take your changes." South Slavic parents warn children that Baba Roga comes at night for those who misbehave, and this is that warning turned to git, without naming her.

**The house moves now and then, not all the time.** 1.6 seconds after the window opens, and every 9 seconds after that while the window is in front, it either crouches, hops and turns around in the air, or rocks forward over its toes and back, taking turns. Clicking the house turns it around, and the next move then waits another 9 seconds. Both moves are built from the house's joints, as [decision 21](0021-draw-the-houses-animations-from-joints.md) has it. They start and end in the mark's stride, and they last 1.5 and 1.4 seconds.

**Someone who asked for less motion, or who turned the house off in Settings** ([decision 112](0112-let-the-house-be-turned-off-in-settings.md)), sees it stand still, and a click turns it straight round without the hop.

**Its right side says what Roga is,** on the landing page's paper and ink, which follow the light and dark appearance. It has the wordmark, Rather Opinionated Git App, the version with a Beta badge until 1.0.0, the one-sentence description, the git Roga runs with its version and path, and the license. **Check for Updates…** shows when this copy of Roga updates itself, and **Release Notes** opens the release's page on GitHub. Links at the bottom open roga.sh, the repository, and a popover that acknowledges Sparkle and Lucide. A development build says Development Build where a release has its version, and its Release Notes opens the list of releases.

## Consequences

- The window takes the logo's and the landing page's colors rather than the interface's grays, because it's about Roga rather than part of the work. Its buttons have a dialog's shape, 28 points tall with 9-point corners, in ink and paper rather than Ember Orange, so the Lever Rule in DESIGN.md still holds.
- `UpdaterControls` gains `checkForUpdates()`, which the app target answers with Sparkle's own check, the same one the app menu's command runs.
- `HouseFigure.draw` can draw the rear leg in the same color as the rest, for a house that's one shape.
- The window has no copyright line, because the repository doesn't record a holder to name.

## Alternatives considered

- **A line from the tale under the house.** The chosen board had the words from the Russian tales that make the hut on chicken legs turn around, under the house. They were replaced, because Roga's name was chosen for its South Slavic origin, and the line would tie the window to the Russian tales instead.
- **Keep the standard panel and give it a credits file.** It would show the version and the links, but not the house moving, and the git Roga runs would be words in a file rather than what Roga found.
- **The departure board.** It ties in with the history replay, but it needs a new station for every release, and it's busier than an About window should be.
- **The house on its thread.** It's the quietest and the most like the rest of the app, but it repeats what a fetch already shows.
- **The windows in Morse.** It's bold, but it's dark in both appearances, and the house's windows already play while an agent works ([decision 122](0122-play-the-houses-windows-for-an-agent-at-work.md)), so another window animation would blur what they mean.
