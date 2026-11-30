# 129. Separate Settings' rows and sections with space rather than lines

Accepted on 2026-11-30. This changes how [decision 110](0110-line-up-settings-rows-on-their-middle-and-give-git-fewer-sections.md) drew Settings' sections and rows: the lines under each heading and between rows go, and so does the room that went with them. Rows still line up their words and their control on their middles, and the Git page keeps the four sections that decision gave it.

## Context

Since decision 110, each Settings section had a thin line under its heading and between its rows, with 12 points above and below each row's words, 60-point rows when there was help, and 40 points between sections. The sidebar had a line between its groups of pages, and the title bar had one along its bottom. Help was 12.5 points with 3 points between lines, smaller than a setting's name.

The settings in GitHub's Copilot app separate rows and sections with space alone. Measured from its screenshots, a heading is 13 points and semibold, a setting's name and its help are both 13 points, with the help in gray and its lines 19.5 points apart, rows are 16 points apart, a heading is 12 points above its first row, and a section's last row is 28 points above the next heading. Its page title is 14 points and semibold, with no line under it, and its sidebar puts 16 more points between groups than between pages. With fewer lines and less padding, the page reads more calmly and more of it fits in the sheet.

## Decision

**Rows and sections are separated by space, not lines.** Rows are 16 points apart, a heading or the gray words under it is 12 points above its first row, and sections are 28 points apart. A row is as tall as its words or its control, with no padding or minimum height of its own. Cards, notices, the theme preview and the program and agent lists keep their own looks, and sit among the rows with the same 16 points around them.

**Help is as large as the name it explains.** A setting's help, and the gray words under a heading, are 13 points with 4 points between lines, so its lines are 19.5 points apart, and it sits 4 points under the name. Names typed in the code font, such as `user.email`, are 13 points too.

**A heading is one line tall.** It stays 13 points and semibold. A button beside it, such as Rescan, hangs over the space around the heading rather than making it taller, so every heading is as far from its rows.

**The page's title is 14 points, and its line shows only while the page is scrolled.** The title was 15, as large as a dialog's title. The line under the title bar now appears as soon as the page scrolls under it, as a window's toolbar does, and the page starts 16 points under the title bar rather than 22.

**The sidebar's groups are 16 points further apart than its pages,** with no line between them.

**Controls stay as they were,** including the dropdowns, switches, segments, fields, buttons, the cards for git and the agents, and the hooks' rows.

## Consequences

- Pages are shorter, and more of each fits in the sheet without scrolling.
- Help is a little larger and wraps sooner beside a wide control.
- A row with a control taller than its words, such as Theme's segments, sits a little further from its heading than a row with a switch does, since the gap is measured from the control.
- `SettingsBlock` and `SettingsHairline` are gone. Anything that isn't a setting goes straight into a section, and `SettingsMetrics` holds the spacing and the help's type.
- The Settings boards on the design canvas still draw the lines.

## Alternatives considered

- **Keep the lines and only change the sizes.** The lines were what made the page busy, and space alone already tells one row from the next.
- **Give each setting a semibold name and 36 points around it, as Copilot's General page does.** That page has no sections. Roga's pages are all in sections, which Copilot draws with regular names and 16 points between rows, as on its Experimental page.
- **Copilot's narrower margin of 21 points at the page's sides.** The margins don't separate one thing from another, so they stay at 28.
