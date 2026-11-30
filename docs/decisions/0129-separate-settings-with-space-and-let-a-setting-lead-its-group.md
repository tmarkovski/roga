# 129. Separate Settings with space, and let a setting lead its group

Accepted on 2026-11-30. This changes how [decision 110](0110-line-up-settings-rows-on-their-middle-and-give-git-fewer-sections.md) drew Settings' sections and rows: the lines go, and so do most of the headings. It also brings back the help that [decision 89](0089-one-switch-for-agents.md) removed from settings whose names seemed to say it all. Rows still line up their words and their control on their middles, and the Git page keeps the four groups decision 110 gave it.

## Context

Since decision 110, every group of settings had a heading, with a thin line under it and between its rows, 12 points above and below each row's words, and 40 points between sections. Several headings held settings that had little to do with each other, such as Lists, or a single setting, such as Open in. The sidebar had a line between its groups of pages, and the title bar had one along its bottom. Help was 12.5 points, smaller than a setting's name, and decision 89 had left it only under settings whose names didn't say it all.

The settings in GitHub's Copilot app have no lines and few headings. Measured from its screenshots:

- A setting that stands on its own has a semibold 13-point name with gray 13-point help under it, and 40 points separate it from the next.
- Settings that go with another, such as the sounds and the volume under Enable sound, come under it with regular names, 24 points apart. Only the first one, which stands for the group, is semibold.
- A heading appears only where it says something about what follows, such as Instructions or Palettes, and it looks like a group's first setting, with its words under it.
- Every setting has help. The help's lines are 19.5 points apart, and it sits 4 points under a regular name and 6 under a semibold one.
- The page's title is 14 points and semibold, with no line under it, and the sidebar puts 16 more points between groups of pages than between pages.

## Decision

**Space separates everything, and there are no lines between settings or sections.** Groups are 40 points apart. The settings in a group, and a heading and its first row, are 24 points apart. A row is as tall as its words or its control, with no padding or minimum height of its own.

**A setting that stands on its own leads a group, and its name is semibold.** A setting that depends on it, or that the same preview shows, comes under it with a regular name:

- Download updates automatically under Check for updates automatically.
- Format and Key under Sign commits.
- Code font under Colors, after the preview of both.

Every other setting outside a heading's section leads a group of its own, such as Terminal, Theme, File layout, Check signatures when a commit is selected, Fetch when Roga becomes active, Use agents, and an agent's Executable, Model and Reasoning effort.

**A heading stays only where it says something its rows need or carries a command:** Installation, Identity, Agents, Commit messages and Status. It's 13 points and semibold, like a group's first setting, with its gray words 6 points under it, and the rows under it are regular. Open in, Updates, Interface, Lists, Signing and Background tasks lose their headings, and an agent's page loses Configuration. Search still shows each group it finds under its heading, with its page's name, and finds a setting by its old heading's name.

**Every setting on a row has help again.** Terminal, Theme, Code font, File layout, Branch sorting, Fold commit descriptions, Default agent, Custom instructions, an agent's Model and Reasoning effort, and a custom agent's Name get a line each, mostly the wording decision 89 removed. Commit messages and Status get words under their headings. Git's identity and signing rows keep their line with the key and where it comes from. Help is 13 points, as large as the name, with gray setting it apart, and its lines are 19.5 points apart.

**The page's title is 14 points, and the line under it shows only while the page is scrolled.** The title was 15, as large as a dialog's. The line now appears as the page scrolls under the title bar, as a window's toolbar does, and the page starts 16 points under the title bar rather than 22.

**The sidebar's groups are 16 points further apart than its pages,** with no line between them.

**The cards that list what Roga found are outlined rather than gray.** The git Roga runs, the agents and their hooks sit on the page's own color with a one-point line around them and between their rows, so that they look like part of the open page rather than a block on it. Each sits 12 points under its heading's words rather than a row's 24, since it belongs to the heading more closely than a setting does. A dropdown or a button on such a card is the gray it is anywhere else. Setup keeps its gray cards.

**Controls stay as they were,** including the dropdowns, switches, segments, fields, buttons, and the rows in the cards.

## Consequences

- Each setting reads on its own, with its name and what it does, as in Copilot's settings.
- Pages with many settings that stand alone, such as Appearance and Git, are longer, since 40 points separate each.
- Some help says again a little of what the name says, which decision 89 avoided.
- `SetupCard(isOutlined:)` draws the outlined cards, and tells its rows through the environment whether they're on gray.
- `SettingsItem.parent` says which setting another goes under, and `SettingsGroup.showsHeading` which groups keep their heading. `SettingsLeadGroup` draws a group whose first setting leads it, and `SettingsMetrics` holds the spacing and the help's type. `SettingsBlock` and `SettingsHairline` are gone.
- The Settings boards on the design canvas still draw the lines and the old headings.

## Alternatives considered

- **Keep every heading as the group's semibold line, and change only the spacing.** It would keep groups such as Lists and Background tasks, whose settings have nothing to do with each other, and it isn't what Copilot does with settings that stand alone.
- **Make each section's first setting lead it.** File layout would look as though it governed Branch sorting, and Fetch as though it governed the commit-graph setting.
- **Copilot's 12 points between Enable sound and the first sound under it.** Its Themes page puts 24 points there, and one gap within a group reads more evenly.
- **Copilot's narrower margin of 21 points at the page's sides.** The margins don't separate one setting from another, so they stay at 28.
