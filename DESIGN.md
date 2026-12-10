---
name: Roga
description: A fast, native Git client for the Mac, made for reviewing what your agents wrote.
colors:
  ember-orange: "#C94402"
  ember-orange-dark: "#F0813F"
  on-fill: "#FFFFFF"
  agent-amber: "#9A5200"
  agent-amber-dark: "#F0A54A"
  agent-blue: "#2F6DE1"
  agent-light: "#E8590C"
  agent-light-dark: "#FFB27D"
  current-branch: "#547A02"
  current-branch-dark: "#A6E22E"
  other-branch: "#00566E"
  other-branch-dark: "#66D9EF"
  added: "#4D7000"
  added-dark: "#A6E22E"
  removed: "#CD1755"
  removed-dark: "#FC5884"
  surface: "#FFFFFF"
  surface-dark: "#222222"
  title-row: "#F5F5F5"
  title-row-dark: "#282828"
  separator: "#E2E2E2"
  separator-dark: "#393939"
  ink: "#1A1A1A"
  ink-dark: "#ECECEC"
  on-ink-dark: "#161616"
  history-selection: "#E8E8E8"
  history-selection-dark: "#3E3E3E"
  row-hover: "rgba(0, 0, 0, 0.075)"
  row-hover-dark: "rgba(255, 255, 255, 0.075)"
  row-selection: "rgba(0, 0, 0, 0.11)"
  row-selection-dark: "rgba(255, 255, 255, 0.11)"
  button-hover: "rgba(0, 0, 0, 0.10)"
  button-hover-dark: "rgba(255, 255, 255, 0.15)"
  button-pressed: "rgba(0, 0, 0, 0.13)"
  button-pressed-dark: "rgba(255, 255, 255, 0.20)"
  dialog-surface-dark: "#2A2A2A"
  dialog-card: "#F2F2F2"
  dialog-card-dark: "#353535"
  dialog-secondary: "#EFEFEF"
  dialog-secondary-dark: "#3B3B3B"
  note-gray: "#6B6B6B"
  note-gray-dark: "#A9A9A9"
  terminal: "#272822"
  terminal-dark: "#1A1B17"
  logo-orange: "#D54802"
  logo-ink: "#16150E"
typography:
  headline:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 600
  title:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 600
  emphasis:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 500
  body:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "13px"
    fontWeight: 400
  secondary:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 400
  button:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "12px"
    fontWeight: 500
  note:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "12.5px"
    fontWeight: 400
  caption:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 400
  badge:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "11px"
    fontWeight: 500
  mono-id:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "11.5px"
    fontWeight: 400
  code:
    fontFamily: "SF Mono, ui-monospace, Menlo, monospace"
    fontSize: "12px"
    fontWeight: 400
rounded:
  word: "3px"
  badge: "5px"
  row: "6px"
  control: "7px"
  box: "8px"
  button: "9px"
  picker: "10px"
  card: "12px"
  pill: "9999px"
spacing:
  hair: "2px"
  xs: "4px"
  sm: "6px"
  md: "8px"
  header: "10px"
  lg: "12px"
  card: "14px"
  popover: "16px"
  dialog: "18px"
  section: "40px"
components:
  button-run:
    backgroundColor: "{colors.ember-orange}"
    textColor: "{colors.on-fill}"
    typography: "{typography.button}"
    rounded: "{rounded.control}"
    height: "22px"
    padding: "0 8px"
  button-commit:
    backgroundColor: "{colors.ember-orange}"
    textColor: "{colors.on-fill}"
    typography: "{typography.button}"
    rounded: "{rounded.control}"
    height: "26px"
  button-contextual:
    textColor: "{colors.ember-orange}"
    typography: "{typography.button}"
  button-outlined:
    textColor: "{colors.ink}"
    typography: "{typography.secondary}"
    rounded: "{rounded.control}"
    height: "22px"
    padding: "0 8px"
  button-icon:
    rounded: "{rounded.box}"
    size: "32px"
  button-icon-hover:
    backgroundColor: "{colors.button-hover}"
  button-icon-pressed:
    backgroundColor: "{colors.button-pressed}"
  button-dialog-primary:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-fill}"
    typography: "{typography.emphasis}"
    rounded: "{rounded.button}"
    height: "28px"
    padding: "0 12px"
  button-dialog-secondary:
    backgroundColor: "{colors.dialog-secondary}"
    textColor: "{colors.ink}"
    typography: "{typography.emphasis}"
    rounded: "{rounded.button}"
    height: "28px"
    padding: "0 12px"
  button-dialog-destructive:
    backgroundColor: "{colors.removed}"
    textColor: "{colors.on-fill}"
    typography: "{typography.emphasis}"
    rounded: "{rounded.button}"
    height: "28px"
    padding: "0 12px"
  row-sidebar:
    typography: "{typography.body}"
    rounded: "{rounded.box}"
    height: "32px"
  row-sidebar-hover:
    backgroundColor: "{colors.row-hover}"
  row-sidebar-selected:
    backgroundColor: "{colors.row-selection}"
  row-history:
    typography: "{typography.body}"
    height: "28px"
  row-history-selected:
    backgroundColor: "{colors.history-selection}"
    rounded: "{rounded.control}"
  row-file:
    typography: "{typography.body}"
    rounded: "{rounded.row}"
    height: "24px"
  badge-branch:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.other-branch}"
    typography: "{typography.badge}"
    rounded: "{rounded.badge}"
    height: "18px"
    padding: "0 6px"
  badge-current:
    backgroundColor: "{colors.current-branch}"
    textColor: "{colors.on-fill}"
    typography: "{typography.badge}"
    rounded: "{rounded.badge}"
    height: "18px"
    padding: "0 6px"
  tab-worktree:
    typography: "{typography.body}"
    rounded: "{rounded.box}"
    height: "32px"
  tab-worktree-selected:
    backgroundColor: "{colors.surface}"
  title-row:
    backgroundColor: "{colors.title-row}"
    height: "44px"
  panel-header:
    backgroundColor: "{colors.surface}"
    typography: "{typography.emphasis}"
    height: "44px"
    padding: "0 10px"
  field-settings:
    backgroundColor: "{colors.dialog-card}"
    typography: "{typography.body}"
    rounded: "{rounded.box}"
    height: "28px"
  field-search:
    backgroundColor: "{colors.surface}"
    typography: "{typography.body}"
    rounded: "{rounded.box}"
    height: "32px"
  dialog:
    backgroundColor: "{colors.surface}"
    typography: "{typography.body}"
    width: "520px"
    padding: "16px 18px 14px 18px"
  card-dialog:
    backgroundColor: "{colors.dialog-card}"
    rounded: "{rounded.card}"
    padding: "10px 14px"
  command-block:
    backgroundColor: "{colors.terminal}"
    textColor: "{colors.ink-dark}"
    typography: "{typography.code}"
    padding: "11px 18px 13px 44px"
---

# Design System: Roga

## Overview

**Creative North Star: "The Signal Box"**

Roga's window works like a signal box beside the tracks. The room itself is calm and gray, and the person in it reads the lines and pulls the levers. The commit graph's lanes are the lines, drawn in the colors of the chosen theme. Ember Orange is the lever: it appears only on what a click would run right now. Everything else, from the sidebar to the panels and dialogs, stays in neutral grays separated by one-point lines, so that history, branches and diffs are the loudest things on screen.

The mood is calm, exact and native. It is calm because gray carries the work and very little moves, and nothing moves at rest. It is exact because every color stands for something in Git, and the same thing is drawn the same way wherever it appears, as with the current branch's green or the orange line on an agent's button. It is native because Roga is built on SwiftUI and AppKit with the system font, standard menus and windows, and it follows the Mac's light and dark appearance, its Reduce Motion setting and its accent color for keyboard focus. Where Roga draws its own parts, such as the graph, the badges and the hunk bands, they still behave the way Mac controls do.

The house on chicken legs is the one character in the room. It pushes, heaves and drops on a thread while Git works, and its windows light up while an agent works. It stands still under Reduce Motion, and Settings can turn it off.

Roga has two oranges, and they aren't interchangeable. The interface uses Ember Orange. The logo and app icon use Logo Orange (`#D54802`) with Logo Ink, and that pairing belongs to the artwork in `docs/design/branding`, the house's idle windows and the replay's house.

The landing page at roga.sh shares Ember Orange (as its `--agent-orange`), the ink and the house, but it keeps its own paper palette, hills and display drawing in `site/public/index.html`. That page's tokens aren't recorded in this file.

The frontmatter gives each color in the light appearance, with a `-dark` token for its dark counterpart. Components in the frontmatter use the light values. All sizes are in points, written as `px` for the format.

**Key Characteristics:**

- Neutral gray surfaces, one-point separator lines, and no shadows on anything that sits in the window.
- One action color, Ember Orange, used only where a click runs something now.
- Meaning colors for Git (lanes, branches, what was added or removed, conflict sides) come from the chosen theme, Monokai or Xcode, in both appearances.
- The system font at explicit Mac point sizes, with 13 as the body size, and SF Mono for anything typed.
- Controls stay quiet until the pointer reaches them, then answer with a gray fill.
- Motion is short and eased out, and every animation has a Reduce Motion version.

## Colors

The palette is gray almost everywhere, with Ember Orange for action, an amber and a blue for agents, and the chosen theme's colors for Git's meanings.

### Primary

- **Ember Orange** (`ember-orange`, `ember-orange-dark`): The color of what a click would run right now. It fills the Commit button, the button for the next step in a panel header (such as Mark Resolved), and Setup's brand button. As text, it marks a branch's pull or push count when that click would run, contextual commands in Settings, and Undo after an agent has written a message. At about half strength (42% in light, 45% in dark) it draws the one-point line around an agent's command, which brightens to 85% or 90% when the pointer arrives or the agent works. Filled buttons keep the light value in both appearances, so that white text on it stays readable.

### Secondary

- **Agent Amber** (`agent-amber`, `agent-amber-dark`): An agent that is waiting for an approval, and warnings that aren't errors. The waiting mark in the sidebar is a circle-alert icon in this color.
- **Agent Blue** (`agent-blue`): The dot for an agent that finished while nobody was looking, the same in both appearances.
- **Agent Light** (`agent-light`, `agent-light-dark`): The bright front of the light that runs along an agent's orange line once when the pointer arrives, with a soft glow around it. It never appears at rest.

### Tertiary

These come from the color theme chosen in Settings › Appearance (decision 71). The values here are Monokai's, the default. The Xcode theme gives each role its nearest Xcode syntax color in Display P3, darkened in light mode until a lane clears 3:1 against a row and a selected row, and text clears 4.5:1.

- **Current Branch Green** (`current-branch`, `current-branch-dark`): The current branch wherever it shows: its filled badge in history, the ring around the commit `HEAD` is on, and its icon in the refs panel.
- **Other Branch Teal** (`other-branch`, `other-branch-dark`): The name of any other local branch, on its badge and in the refs panel.
- **Added Green** (`added`, `added-dark`) and **Removed Rose** (`removed`, `removed-dark`): What was added and what was removed, commits ahead of and behind the upstream, and conflicts. Removed Rose also fills a destructive button.
- **The lane colors:** the graph takes turns with eight colors, each with a light and a dark value. In Monokai they are pink (`#DB1C61` / `#FF3478`), sky (`#10819E` / `#66D9EF`), green (`#608A00` / `#A6E22E`), violet (`#7240C0` / `#AE81FF`), yellow (`#968505` / `#E6DB74`), blue (`#2552AA` / `#6796E6`), stone (`#676450` / `#A59F85`) and seafoam (`#0D906D` / `#A1EFE4`). Neither theme has an orange among its lanes.
- **Diff tints:** an added line sits on its theme green at 14% with a solid bar beside it, and a removed line sits on its theme red at 14% with stripes beside it. Changed words get the same color at 28%.
- **Conflict sides:** ours is a blue and theirs is a violet from the theme, with system blue and system purple tints behind their lines.
- **Terminal** (`terminal`, `terminal-dark`): the command block under a dialog, which stays dark in both appearances. Its words use the theme's command colors, with a red for an option that can lose something.

### Neutral

- **Window White** (`surface`, `surface-dark`): Panels, panel headers, the branch bar, dialogs in light mode, and the plain fill of a history badge.
- **Title Row Gray** (`title-row`, `title-row-dark`): The 44-point band along the top of the window, under the worktrees' tabs and the refs panel's commands. It's close to the sidebar's gray, so that the selected white tab stands out against it.
- **Separator Gray** (`separator`, `separator-dark`): Every one-point line between sections, under headers and around outlined controls.
- **Ink** (`ink`, `ink-dark`, `on-ink-dark`): The strongest mark that isn't a color. It fills the main button in a dialog or Settings, outlines a picked card, and thickens a divider to two points while it's being dragged.
- **Hover and selection fills** (`row-hover`, `row-selection`, `button-hover`, `button-pressed` and their dark tokens): Black in light mode and white in dark mode at low opacity, so they darken or lighten whatever is behind them. A row under the pointer takes 7.5%, a selected row 11%, a button under the pointer 10% in light and 15% in dark, and a pressed button 13% and 20%.
- **History Selection** (`history-selection`, `history-selection-dark`): The opaque gray block behind selected commits. Neighboring selected rows merge into one block.
- **Dialog grays** (`dialog-surface-dark`, `dialog-card`, `dialog-secondary`): A dialog's surface, the gray cards inside it, and the secondary button. Settings uses the same family, with a slightly darker sidebar, and space rather than lines between its settings.
- **Note Gray** (`note-gray`, `note-gray-dark`): Help text under a setting and small words on a card, darker than the system's secondary label, which is too faint there. Elsewhere, secondary text uses the system's secondary label color.
- **System Orange:** the system's orange marks counts of uncommitted files and tags. It is the system color rather than Ember Orange, and it doesn't mean a click runs anything.

### Named Rules

**The Lever Rule.** Ember Orange means a click would run something right now. When a branch is both ahead and behind, its push arrow stays gray because Git would reject the push. Orange is never decoration, never a lane color, and never a way to highlight.

**The Soft Gray Selection Rule.** Selection is a soft gray, not the accent color. The system accent color appears only as a keyboard focus ring and as the outline of a history row whose menu is open.

**The Theme Owns Meaning Rule.** Any color that stands for something in Git comes from `ThemeColors`, so it follows both the chosen theme and the appearance. A view never hard-codes a lane, branch or diff color.

## Typography

**Display Font:** none. Roga has no display type in the app.
**Body Font:** SF Pro, the system font (with `-apple-system, system-ui` as fallbacks).
**Label/Mono Font:** SF Mono, the system's monospaced font. The code font in diffs and conflicts is the user's choice in Settings, any installed fixed-width family from 11 to 20 points, and it defaults to SF Mono at 12.

**Character:** The system font at the sizes Mac apps use, with weight doing the work that size does elsewhere. Anything a person would type at the command line, such as a commit ID, a hash, a command or a path in a dialog card, is in SF Mono.

Sizes are explicit points on the Mac scale, not text styles. The iPhone guidance about Dynamic Type and a 17-point body doesn't apply to Roga.

### Hierarchy

- **Headline** (semibold, 15): A dialog's title and the Add Repositories heading.
- **Title** (semibold, 13): Popover titles, Settings headings, and the name of a setting that leads its group in Settings. The sidebar's list header and a Settings page's title are a step larger at 14 semibold.
- **Emphasis** (medium, 13): Panel titles, dialog buttons, segments and the repository's name in the title row.
- **Body** (regular, 13): The base size for rows, tabs, commit subjects, menus, the branch name and dialog text.
- **Secondary** (regular, 12): Secondary text, labels on outlined buttons and hunk buttons, and menu details.
- **Button** (medium, 12): The Commit and Generate buttons, contextual actions and small Settings buttons.
- **Note** (regular, 12.5, with 3 points of extra line spacing): Descriptions in dialogs. Help under a setting or a Settings heading is 13, as large as the setting's name, with 4 points of extra line spacing, so its lines are 19.5 points apart, and gray sets it apart rather than size. Every setting on a row has help.
- **Badge** (medium, 11): Text on history badges. The current branch's badge is bold, and marks are regular.
- **Mono ID** (SF Mono regular, 11.5): Short commit IDs in history, in the tertiary label color, and hashes on dialog cards.
- **Code** (the code font, 12 by default): Diff lines and command blocks. Line numbers are one point smaller, in monospaced digits.

### Named Rules

**The Digits Line Up Rule.** Every count uses monospaced digits, so numbers don't jump as they change.

**The Typed Words Are Mono Rule.** If a person could type it into a terminal, it's set in SF Mono. Everything else is SF Pro.

## Layout

The window has three columns. The sidebar on the left is 312 points wide by default and can be dragged from 256 to 560. The middle column holds history above and the panels for the selected commit, changes or branch below, split at a divider that both panels can maximize or minimize, with each panel at least 100 points tall. The refs panel on the right is 288 points wide by default, at most 560, and the middle column keeps at least 400. A new window opens at 1,280 by 800 points, or as much of that as the screen has, and the window's minimum size is 720 by 480.

A 44-point title row runs along the top of the middle and right columns, holding the worktrees as 32-point tabs. Under it, a 44-point branch bar holds the branch and what acts on it. Panel headers are also 44 points tall, with 10 points of padding at each side, a title on the left and 32-point icon buttons on the right. Headings that stay in view while a list scrolls are 32 points tall.

Rows are dense and fixed in height. A history row is 28 points, a sidebar row 32 points, or 52 when it has a second line, a file row 24, a refs row 28, or 40 with a subtitle, and a menu command 28. A Settings row is as tall as its words or its control, whichever is taller.

Spacing comes from a small set of steps: 2, 4, 6, 8, 10, 12, 14 and 16 points, with 8 the most common gap between items in a row and 0 between stacked sections that a line separates. Cards use 10 points above and below and 14 at the sides. Popovers are 280 to 400 points wide with a 16-point inset. Dialogs are 520 points wide, with 16 points above, 18 at the sides and 14 below. Settings is a sheet of 880 by 613 points that separates things with space and no lines (decision 129). A setting that stands on its own leads a group with a semibold name, and the settings that go with it come under it with regular names. Groups are 40 points apart, the settings in a group and a heading and its first row 24, and help sits 4 points under a regular name and 6 under a semibold one. Its sidebar puts 16 more points between groups of pages, and the line under the page's title shows only while the page is scrolled.

There are no breakpoints. The window resizes its columns and panels, the sidebar hides with the standard button and shortcut, and anything that doesn't fit fades at its edge rather than wrapping.

## Elevation & Depth

Roga is flat, and it lifts only what floats. Panels, rows, cards, headers and the sidebar never cast shadows. Depth inside the window comes from one-point separator lines and from steps of gray: the title row and sidebar are a shade darker than the white panels, and cards are a shade darker than the dialog around them. Things that float above the window, such as popovers, the dropdown list and the refs panel's pill, get a shadow, and so do a few tiny controls that are raised by design: the selected segment, a switch's knob and the selected worktree tab.

### Shadow Vocabulary

- **Raised control** (black at 8%, 1-point blur, 1 point down): The selected segment in a segmented control.
- **Knob** (black at 25%, 1-point blur, 1 point down; the slider's knob is black at 30% with a 1.5-point blur): Switch and slider knobs.
- **Selected tab** (black at 12% in light and 40% in dark, 2-point blur, no offset): The worktree tab that's showing.
- **Floating pill** (black at 12%, 5-point blur, 2 points down): The pill that points to a branch scrolled out of view in the refs panel.
- **Card popover** (black at 30%, 12-point blur, 6 points down, with black at 12%, 1-point blur, 1 point down along the edge; 70% and 40% in dark): The branch row's popovers, New Branch, New Worktree, Add Repositories, the identity popover with its keys and New Key, a program's copies, and the agent popover that Generate, Resolve and Fix open, which Roga draws as cards in borderless windows of their own, with a 1-point line of 8% black (10% white in dark) around them (decision 139).
- **System float**: The other popovers are standard `NSPopover`s, and the dropdown list is a borderless panel with the system's window shadow. Roga doesn't draw its own shadow for these.

### Named Rules

**The Hairline Rule.** Two things in the window are separated by a one-point line or a step of gray, never by a shadow. Settings, which has room to spare, separates its settings with space alone.

**The Glow Is Not a Shadow Rule.** The soft glow around the front of an agent's light exists only while the light moves. It isn't used to lift anything.

## Shapes

Corners are continuous, the Mac's squircle curve, on every rounded shape Roga draws. The radius grows with the size of the thing it rounds: 3 points for a changed word in a diff, 5 for a history badge, 6 for file and refs rows and hunk buttons, 7 for a history selection, outlined and Commit buttons and an agent's outline, 8 for 32-point icon buttons, sidebar rows, tabs, fields and dropdowns, 9 for dialog buttons and menu highlights, 10 for segment strips, picker cards and Setup's buttons, and 12 for cards, notices and the dropdown list. A switch, a slider's track and the refs panel's pill are capsules, and knobs, the finished dot and radio buttons are circles.

Lines are one point wide by default, in Separator Gray. A picked card has a two-point ink line (1.5 points on the choice sheets), a destructive outline is one point in Removed Rose, and a mark badge in history has a dashed edge. The graph draws lines 1.5 points wide with round caps, dots with a 4-point radius, and a 6-point ring around the commit `HEAD` is on.

Icons come from Lucide, drawn with strokes on a 24-point grid and turned into custom symbols (decision 24), with Roga's own icons drawn to match. An icon's font size is its width divided by 1.128, so that it fills the frame it's given.

### Named Rules

**The Radius Follows Size Rule.** A larger thing gets a larger radius, from 3 points for a word to 12 for a card. A new control takes the radius of the existing control nearest its height.

## Components

### Buttons

Controls are quiet until pointed at. At rest, most buttons are words or plain icons. A gray fill answers the pointer, and a filled button means this is the one that runs.

- **Shape:** continuous corners, 7 points on 22- and 26-point buttons and 9 on 28-point dialog buttons.
- **Run (primary):** Ember Orange filled with white medium 12-point text. The Commit button is 26 points tall, and the next step in a panel header is 22, with 8 points of padding at each side. Under the pointer and when pressed, a white overlay lightens the fill by 12% and 22%.
- **Dialog primary:** Ink filled with white text in light mode and near-black text in dark mode, 28 points tall, medium 13-point text and 12 points of padding at each side. Secondary dialog buttons are filled with Dialog Secondary gray, a destructive one with Removed Rose, and a partly destructive one has a one-point rose outline. A pressed dialog or Settings button dims to 75% opacity, and a disabled one to 45%.
- **Agent:** A secondary button with a one-point Ember Orange line at about half strength and no icon. The words say who does the work, as in Generate with Claude or Fix with Claude (decision 68). When the pointer arrives, a light runs once around the line and the line brightens. While the agent works, the light loops. Under Reduce Motion the light stays still and the line is simply brighter.
- **Icon:** 32 points square with an 8-point radius, or 24 points for a dialog's close button and a copy button. The icon is 16 points in the secondary label color, turning primary on hover, with the button hover fill behind it. A button that's turned on looks pressed. Disabled icons dim to 40%.
- **Outlined:** 22 points tall with a one-point Separator Gray outline and regular 12-point text. In the diff header it grows to 28 points and drops the outline.
- **Words only:** Heading and row buttons, such as Stage All, Discard All… or Show Sides, are plain text that gets a 5-point gray fill on hover. Discard and other destructive words are in Removed Rose.
- **Contextual:** Medium 12-point words in Ember Orange, for a command that runs at once from inside a setting.

### Chips

- **History badges:** 18 points tall with 6 points of padding and a 5-point radius. The current branch's badge is filled with Current Branch Green and has bold white text. Other local branches are white with a gray edge (`#BDBDB8`, or `#62625C` in dark) and Other Branch Teal text, and remote branches and tags have gray text. A remote's name follows its branch's after a thin divider, with a cloud for each remote that has the branch. The badge under the pointer gets an edge in its text color.
- **Counts:** Ahead and behind counts sit in the branch bar with 15-point arrows and monospaced digits. They are semibold Ember Orange when a click would run and gray otherwise.

### Cards / Containers

- **Corner Style:** 12 points for cards, notices, the dropdown list and card popovers, and 10 for picker cards in popovers.
- **Background:** Dialog Card gray inside dialogs, in setup, and for Settings' notices. The cards in Settings that list what Roga found, the git it runs, the agents and their hooks, are the page's own color with a one-point line around them and between their rows (decision 129). Picker cards in popovers take a light hover fill (black at 5%, or white at 7% in dark mode).
- **Shadow Strategy:** none, as the Hairline Rule says.
- **Border:** none on dialog cards and Settings' notices. Settings' lists of programs and agents have a one-point line, 12 points under their heading's words. Picker cards have a one-point line, which becomes two points of ink when the card is picked.
- **Internal Padding:** 10 points above and below and 14 at the sides, with 6 points between rows. Hashes and names on a card are SF Mono at 11.5 and 12.

### Inputs / Fields

- **Style:** Settings fields and dropdowns share one box, 28 points tall with an 8-point radius, filled with Dialog Card gray and no border. Under the pointer the fill moves a step toward the text color, darker in light mode and lighter in dark mode. The panel search field is 32 points tall, white, with a one-point separator border.
- **Focus:** a one-point line in the system accent color two points outside the box, with a faint glow of four rings fading from 22% to 3% opacity.
- **Dropdown list:** a separate floating panel with a 12-point radius and a one-point border, 28-point rows with a 7-point highlight, a check in the accent color, and at most 420 points tall. It opens on the press, as menus do (decision 111).
- **Switch and slider:** a 34-by-20 capsule switch with a 16-point knob, filled with ink when on and the line gray when off. The slider's track is 4 points tall with an 18-point knob.

### Navigation

- **Sidebar:** the system's sidebar, a shade darker than the panels, with Add Repositories and Settings at its top and repositories grouped by organization below. Rows are 32 points, or 52 with a second line that shows only while there's something to say (decision 48). A row under the pointer takes the row hover fill, and a selected row the selection fill, both with an 8-point radius. The agent's mark sits in a 24-point column at the right of the row, and the row's commands replace it on hover.
- **Worktree tabs:** 32 points tall in the title row, with regular 13-point labels. The selected tab is white (a 23% gray in dark mode) with a one-point gray edge and the selected-tab shadow, so it stands out from the title row's gray. When the pointer is on a branch in the refs panel that a worktree has checked out, that worktree's tab lights up in the branch's color, with a 14% fill and a 1.5-point ring that pulses once, and the pointer on a tab lights up its branch's row in return (decision 119).
- **Branch bar:** 44 points on white, on one line at 13 points as in the sidebar: the branch's name, then how far it is from its upstream in gray and lowercase, then an 18-point separator and the agent's name and a colon before its words in gray. A section that opens a popover or a menu gets the icon button's hover fill under the pointer, in a 32-point box with an 8-point radius and 8 points of padding, and the pressed fill while its popover is open (decision 138).
- **Menus:** commands are 28 points tall at 13 points, with a highlight inset 6 points and rounded 9. Branch names in menus are bold rather than marked with an icon (decision 77).

### Commit Graph

The graph is drawn in AppKit, in columns 12 points apart, up to 10 columns wide. Lines are 1.5 points wide with round caps and run down to their parent in their lane's color (decision 42). A commit is a dot with a 4-point radius. The commit `HEAD` is on has a 6-point ring in Current Branch Green, and lines stop short of the ring. The uncommitted row has a hollow dot and gray words. Commits the checked-out branch is missing, which a pull would bring in, are drawn with their lines and dots at 35% opacity. Lines that are cut short end in small arrows.

### Agent Mark and Agent Line

The mark is a 14-point figure at the right of a sidebar row. While an agent works, it's the house's windows lighting up in turn (decision 122). While an agent waits for approval, it's a circle-alert in Agent Amber. When an agent has finished and nobody has looked, it's an Agent Blue dot. Under the branch, a line of 11-point words says what the agent is doing, with a band of Ember Orange shimmering across the letters every 2.4 seconds. The shimmer stops when the window is hidden or Reduce Motion is on.

### Hunk Bands and the Conflict Bar

A hunk's band is two rows tall and heads the lines under it from the view's left edge (decision 79). Its header is the bold code font in the secondary label color, over a one-point separator across the full width. Hunk buttons are words at 12 points, 22 points tall with a 6-point radius, and show only while the pointer is in the hunk. A conflict's band is the same two rows, but it's filled with a light gray (`#F4F4F2`, `#2A2A29` in the dark) with a line above and below, as the canvas draws it (decision 140). Its label is the system font at 12.5 points: a warning icon and a red, semibold label until it's resolved, and a check in green with gray words after. Its buttons are always visible, 22 points tall with a 6-point radius and a 1-point border, with 12-point medium words. Keep Ours and Keep Theirs use the theme's ours and theirs colors for their words and borders, the others have the text's color and a gray border, and Undo is orange words alone. The row above each side names it from the view's left edge, in the 12-point system font, with the side's name semibold in its color and the commit in gray, on the same tint as the side's lines. A side's lines stand at the top of their rows, so that the air a row has goes under them and the last one has room under it.

### Dialogs and the Command Block

Every dialog follows one shape (decision 29). It's 520 points wide, with a 15-point semibold title and an × button, a sentence saying what will happen, any cards, a row of buttons trailing with 8 points between them, and the exact command along the bottom edge. The command block is full width on the theme's terminal color, dark in both appearances, set in 12-point mono with a `$` prompt, and has a copy button that shows a check for 1.5 seconds.

### The House

The house is drawn from the mark's outline and two legs built from joints (decision 21). In the title row it pushes or heaves during a push or a pull and waddles during an undo, an abort or a rebase's next step, and during a fetch it drops through the Fetch button on a thread (decision 57). Its loops last between 0.36 and 2.8 seconds and play at 60 frames a second, or 30 below 28 points. Under Reduce Motion it holds a still pose, and with Animate the House turned off it doesn't appear at all, and words take its place.

In the About window the house stands on a hill in the landing page's dusk, drawn in the near hill's color so that the sky shows through its windows (decision 130). Every 9 seconds while the window is in front, it either hops and turns around in the air or rocks over its toes, and a click turns it around. Under Reduce Motion, or with Animate the House turned off, it stands still there, and a click turns it without the hop. The window's other side uses the landing page's paper and ink rather than the interface's grays.

### Motion

Motion is short and eased out. Fades and fills take 0.12 to 0.2 seconds, a chevron turns in 0.18 seconds, and panels resize in 0.22 seconds. Counts change with a snappy numeric transition. Larger arrivals, such as a sidebar row appearing or a Setup screen sliding in, use smooth curves of 0.35 to 0.6 seconds. Every animation has a Reduce Motion version: movement is removed or becomes a fade, and anything that loops holds a still frame.

## Do's and Don'ts

### Do:

- **Do** use Ember Orange (`#C94402`, or `#F0813F` for text and lines in dark mode) only for what a click would run right now, and fill run buttons with the light value in both appearances.
- **Do** separate sections with a one-point Separator Gray line or a step of gray.
- **Do** show hover and selection with the shared fills: 7.5% for a row under the pointer, 11% for a selected row, 10% (15% in dark) for a button under the pointer and 13% (20% in dark) for a pressed one.
- **Do** take every color that means something in Git from the active theme through `ThemeColors`, and check it in Monokai and Xcode, in light and dark.
- **Do** set type in the system font at explicit Mac point sizes, with 13 as the body size, and use monospaced digits for every count.
- **Do** give a new control the corner radius of the existing control nearest its height, with continuous corners.
- **Do** draw new icons from Lucide on the 24-point grid and add them as custom symbols, as `docs/design/README.md` describes.
- **Do** give every animation a Reduce Motion version, and keep the house switchable off.
- **Do** keep text at 4.5:1 and graph lanes at 3:1 against both a plain and a selected row, as the Xcode theme's light colors were tuned to.

### Don't:

- **Don't** use Ember Orange for decoration, for status, or as a lane color, and don't use it on a count whose click Git would refuse.
- **Don't** use the system accent color for selection. It's for keyboard focus and the history row whose menu is open.
- **Don't** put shadows on panels, rows, cards or headers. Only popovers, the dropdown list, the refs pill and raised controls such as knobs, segments and the selected tab float.
- **Don't** mark an agent's work with sparkles, a purple and pink gradient, or a glowing border that moves at rest. An agent's command gets the still orange line and its own words (decision 68).
- **Don't** use web views, or glass buttons in the window's chrome. Icon buttons are plain icons that get a gray square under the pointer.
- **Don't** use Logo Orange (`#D54802`) for interface controls. It belongs to the mark, the app icon and the house.
- **Don't** hard-code a color in a view. Add it to `Palette`, `DialogColors`, `SettingsColors` or `AgentColors`, or to the theme if it means something in Git.
