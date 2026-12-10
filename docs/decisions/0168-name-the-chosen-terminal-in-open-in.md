# 168. Name the chosen terminal in Open in

Accepted on 2026-12-10.

## Context

Settings › General has a Terminal popup that picks the app Open in Terminal uses: Terminal, iTerm, Ghostty, Warp, and Rex since [issue 234](https://github.com/tmarkovski/roga/issues/234). The command kept its name whichever app was chosen. Terminal is also the name of the app the Mac comes with, so with Rex chosen, Open in Terminal read as if Apple's Terminal would open.

There were three ways to show the chosen app:

- **Its name in parentheses**, as in Open in Terminal (Rex). The row still starts with the wrong app, and Mac menus rarely put parentheses in a command.
- **Its name dimmed at the right of the row.** In Roga's menus a dim value before an arrow marks a row that opens a set of options ([decision 66](0066-sentence-case-branch-icons-and-the-value-on-a-row.md)), so it would suggest a choice where there's a command. The menu bar has no room for it either, because the shortcut is there.
- **Its name in the command**, as in Open in Rex.

## Decision

**The command names the terminal it opens:** Open in Rex, Open in Ghostty, Open in iTerm, Open in Warp, and Open in Terminal for Terminal. It reads the same in the sidebar's menus, the tabs' menus, the Folder section of the branch popover and the menu bar, where Control-` stays its shortcut. When the chosen app is gone from the Mac, the command opens Terminal, so it says Open in Terminal.

The rows that build these menus watch the setting, so a menu shows the new name as soon as Settings changes it. Finding an app by its bundle identifier takes a few microseconds, so they look it up each time they draw.

The help under Terminal in Settings said "Default app for Open in Terminal.", naming a command whose name now changes. It says "Default app for opening worktrees in a terminal." Searching Settings for Open in Terminal still finds the setting.

## Consequences

- Nothing changes for someone who keeps Terminal.
- macOS's Help menu finds a command by its title, so searching it for "terminal" doesn't find Open in Rex.
- The design boards still draw Open in Terminal.
