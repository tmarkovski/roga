# Main window

This is the rough wireframe of Roga's main window for release 1. It settles the overall layout. Details will change as we build the real views.

The layout follows the Claude and ChatGPT apps. A sidebar on the left lists the worktrees that have agents and then repositories grouped by organization with their worktrees under them, with buttons for filtering, arranging and adding to the list in the title row over it and Settings at its foot ([decision 210](decisions/0210-list-agents-first-in-the-sidebar-with-its-commands-in-the-title-row.md)), and history and the selected worktree's files and diffs fill the rest of the window. History starts with a row for each worktree that has something going on ([decision 176](decisions/0176-a-row-in-history-for-every-busy-worktree-in-place-of-the-tabs.md)). The title row over it has the repository's name and what its agents are doing. In a wide window the branch is after them, and the message box is over the changed files, beside history. In a narrow one they're around history. The branch's name opens a card that lists the repository's worktrees, branches, stashes and tags. The sections in the middle are plain rectangles, and the ones under history have their own headers. [Decision 13](decisions/0013-repositories-in-a-sidebar.md) explains why repositories moved out of tabs and into the sidebar, [decision 16](decisions/0016-a-rail-of-organizations-in-the-sidebar.md) explains what folds, and [decision 53](decisions/0053-organizations-as-groups-in-the-list-and-add-and-settings-at-the-top.md) why organizations are groups in the list rather than a rail. The [main window preview](../prototypes/main-window/README.md) still shows the earlier layout, with tabs on top and worktrees in a navigator on the right.

```text
┌────────────────────────────────┬─────────────────────────────────────────────────────────────┐
│ ● ● ●  ◧               ⌕  ≡  + │ ⌂ agents-demo ⌄ ┊ ◌ 1 needs approval                  ☺  ⌕  │
├────────────────────────────────┼─────────────────────────────────────────────────────────────┤
│ Agents                         │ ⑂ main ⌄  up to date with ☁ origin           ↓3 ↑1 ⇣ ⑂ ┊ ≡  │
│ ◌ agent/add-tests  api         │ ○ [main] 3 uncommitted files                                │
│   Approval required: git push  │ │ ○ [agent/fix-login] ✻ Run the login tests       2   6 min │
│ ✻ agent/fix-login  api   6 min │ │ │ ○ [agent/add-tests] ◌ Approval required: git push   4   │
│   Run the login tests          │ │ ● │ agent/fix-login  Add login tests            48ba644   │
│ ACME                           │ ●     main    Update the changelog                5405371   │
│ api ⌄                      7   │ ●     Add parser tests                            bb3b6b6   │
│ │ agent/add-tests          4 ◌ ├──────────────────────┬──────────────────────────────────────┤
│ └ agent/fix-login          3 ✻ │ Commit 5405371  ⧉    │ CHANGELOG.md            ⌕  ↗  ⋯      │
│ auth                           ├──────────────────────┼──────────────────────────────────────┤
│ billing                    1   │ Update changelog     │ @@ -1,6 +1,10 @@                     │
│ web ›                          │ CHANGELOG.md +4 −0   │   # Changelog                        │
│ └ 2 worktrees              3   │                      │ + ## 0.3                             │
├────────────────────────────────┤                      │ +                                    │
│ ⚙ Settings                     │                      │ + - Read a file's history            │
└────────────────────────────────┴──────────────────────┴──────────────────────────────────────┘
```

## The parts of the window

Each part of the window has a page of its own:

- [The sidebar](main-window/sidebar.md): its buttons in the title row and Settings at its foot, the Agents section, the list of repositories and their worktrees, and adding repositories.
- [The title row](main-window/title-row.md): the repository's name and its agents, who commits go out as, and pull, push and the branch.
- [The history panel](main-window/history-panel.md): the worktrees' rows, the commits and their graph, selecting several rows, and the menu for a commit or a branch.
- [The commit and diff panels](main-window/commit-and-diff-panels.md): what the selected commit or the uncommitted changes hold, the diff, staging, discarding, stashing, resolving conflicts and the commit message.
- [The refs card](main-window/refs-card.md): the worktrees, branches, remotes, stashes and tags, the worktree's submodules, and what there is to know about the checkout.

The rest of this page holds what applies to the whole window.

## The graph beside the review

The drawing above is a narrow window's. When the middle column is at least 677 points wide, as it is in a new window, what's under history goes beside it ([decision 175](decisions/0175-float-the-commit-message-over-a-graph-beside-the-review.md)) as one pane that scrolls ([decision 189](decisions/0189-show-every-changed-file-in-one-scroll-under-the-message.md)):

```text
┌────────────────────────────────────────────────────────┐
│ ⌂ agents-demo ⌄ ┊ ⑂ main ⌄ ↑1 ⇣ ┊ ◌ 1           ≡  ☺  ⌕ │
├──────────────────────────┬─────────────────────────────┤
│ ○ [main] 4 changed files │ Retry a failed feed         │
│ │ ○ [agent/fix-login] ✻… │                             │
│ ●  main  Update the ch…  │ New ⌄  ✻ Describe    Commit │
│ ●  Add parser tests      ├─────────────────────────────┤
│ ●  Read the config once  │ ⊟ 4 files +14 −5 ⌄  ◫ ⌕ ↗ ⋯ │
│ ●  Split the importer    │ ☑ › M backoff.ts      +1 −1 │
│                          │ ☐ ⌄ M ingest.ts       +4 −3 │
│                          │ ↕ 19 unmodified lines       │
│                          │   20  for (let attempt = 1…  │
└──────────────────────────┴─────────────────────────────┘
```

- History runs the full height, with no row over it and nothing over its foot. Dragging the line after it changes its width, which is one setting for every window, apart from the ones for the panels under history.
- **The title row** has the branch after the repository's name, with the counts that pull and push and Fetch ([the title row](main-window/title-row.md#pull-push-and-branch)), and the switch for history's order before who commits go out as.
- **The pane** has the message of the next commit, or what's selected in history, then every file with its diff ([every file in one scroll](main-window/commit-and-diff-panels.md#every-file-in-one-scroll)).
- **The strip over the pane** says one thing at a time, and shows only while there's something to say: what Roga is doing or just did, or a worktree stuck partway, then an agent that waits, then how many files have changes and the message's first line while something else is selected. A click on that one goes back to them.
- Hide History, in the pane's row of buttons, gives the pane history's room, as Maximize does with the panels. There's no Minimize.
- Blame goes beside history only when the middle column is at least 961 points wide, because of its gutter. Until then it takes the panels under history, with the branch's row on top.

## Panels

The sections under or beside history are panels: plain rectangles with a 44-point header, as tall as the Claude app's rows of tabs and commands, separated from their neighbors by thin lines rather than cards or shadows. The icon buttons in a header are 32 points square, with 16-point icons. History has no header, because the branch's row above it, or the title row, says what it would. A header reads from left to right, from what the panel shows to what you can do with it:

- The left side says what the panel shows: a title or a file's path.
- Any state the panel depends on comes next, as a chip with a small chevron, such as which branches the history includes or which two commits a diff compares.
- The panel's commands follow as icon buttons with tooltips. An icon button is a thin, dark glyph that gets a rounded gray square when the pointer is over it, like the Claude app's. A command in words beside a file's path or a list's heading, such as Stage File or Stage All, is only its words, and gets a rounded gray fill while the pointer is over it, as an icon button does. One that's what comes next is orange all the time. In a diff panel under 560 points wide, staging and discarding the file are icons, and the buttons that would do nothing go.
- A menu for more commands comes last. It lists every command the panel has, including the ones shown as buttons, with their keyboard shortcuts. Every command is also in the menu bar.
- **A control that only opens a menu or a popover opens it as the mouse button goes down,** as the Mac's pop-up buttons do, and clicking it again closes it ([decision 111](decisions/0111-open-popovers-on-the-press-as-menus-do.md)). That's each chevron, ⋯, icon and row that opens one, in the panels, the sidebar and the title row, such as Add Repositories, Describe's chevron or the branch's name. A button with words acts as the mouse button comes back up, as the Mac's push buttons do, even when it opens a popover, as Set Identity… and Trust This Key… do.
- When several things in a panel are selected, such as files in release 2, the header can switch to commands that act on the selection.
- Dragging the lines between panels resizes them. A line gets thicker and turns to ink once the pointer has rested on it for a moment, and while it's being dragged, but not for a pointer that's only passing over it. The line after the sidebar does the same. The height and width of the commit panel are one setting each for every window. The panels above and below the line stay at least 100 points tall, unless the lower ones are minimized, and those beside it at least 180 points wide.

## Colors and type

- Surfaces are plain, with thin gray lines between sections. The sidebar is a shade darker. Dark mode keeps the same structure in dark grays.
- Selection is a soft gray fill, not the accent color.
- A line that can be dragged turns to the same ink while the pointer rests on it or drags it. It's 2 points thick then, drawn over the panels so that they don't move.
- The graph and the branches use Monokai's colors, which are fixed rather than following the accent color ([decision 27](decisions/0027-give-the-graph-and-branches-monokais-colors.md)). A branch has the color of its line everywhere: its badge, the ring in the graph, and its icon or fill in the refs card and the title row ([decision 200](decisions/0200-color-a-branch-by-its-line-and-put-clouds-in-ink.md)).
- A file's status letter is colored by what happened to it: orange for a change, like the sidebar's counts, green for an added file, red for a deleted file or a conflict, and blue for a file that was renamed or copied. An untracked file's `?` stays gray, because git doesn't have it yet. The letter says the same thing without the color.
- A count in the branch's row is orange when a click on it would run right now ([decision 19](decisions/0019-pull-and-push-from-the-branch-in-the-title-row.md)). Counts that don't run anything, on the worktrees' rows, in the menu of worktrees and in the refs card, are gray ([decision 119](decisions/0119-branches-on-one-line-and-what-the-pointer-lights-up.md)).
- Text uses the system font at 12.5 to 13 points. Rows in history, the refs card, the sidebar and menus are all 13 points, and so are shortcuts. The sidebar's second lines, and the gray details after a name there, are 12 points. A heading over a group of rows in a menu is 12-point medium in the system's secondary gray, so it's smaller and dimmer than the rows under it. A label over a section of the sidebar, which is Agents or a group of repositories, is 11-point semibold in the same gray ([decision 210](decisions/0210-list-agents-first-in-the-sidebar-with-its-commands-in-the-title-row.md)). A section of the refs card has the heading that a list of uncommitted files has: its title at 12-point medium in the text's own color, with its count in gray ([decision 125](decisions/0125-give-the-refs-panels-sections-the-headings-the-uncommitted-files-have.md)). Line counts, on headings and on rows alike, and a submodule's label in their place, use the font's own digits rather than digits of one width, so that every number on a heading looks the same. Hashes and diffs use the monospaced system font.

## Options we're keeping open

We sketched several ways to show uncommitted changes. [Decision 15](decisions/0015-uncommitted-changes-as-a-row-in-history.md) chose the row at the top of history for release 1, and these others are worth revisiting now that the real views exist.

- **One review pane for every set of changes**, like the diff panes in the Claude and ChatGPT apps. Chips in the header choose what to compare, such as uncommitted changes, a branch against its base, one commit or a stash, and show the lines added and removed. [Decision 56](decisions/0056-the-panels-show-a-run-of-commits-two-commits-a-branch-or-a-stash.md) put branch review and stashes in the panels under history instead, and [decision 189](decisions/0189-show-every-changed-file-in-one-scroll-under-the-message.md) made the files and their diffs one scroll. What's left of the idea is the chips, and a check for marking a file viewed.
- **Tabs in a panel's header**, from the ChatGPT app's pane for changes, so that several comparisons can stay open at once. Decision 56 compared this with the panels, and left it until there's a real need for several at once.

[Decision 13](decisions/0013-repositories-in-a-sidebar.md) lists the other places we sketched for repositories.

## Dialogs

Everything Roga asks or reports is one kind of sheet ([decision 29](decisions/0029-dialogs-that-say-what-happens-and-show-the-command.md)), 520 points wide. It has a left-aligned title in sentence case and an ×, then what will happen, any gray cards listing what's at stake, a small gray note, the buttons, and the exact command in a dark block along its bottom edge.

- **The block** is dark in both appearances, in Monokai's colors, with any option that can lose something in pink. It stops growing at 220 points and scrolls. Its button copies the commands that will run, or what happened if they've already run, and the text can be selected.
- **The buttons.** Red is only for what can't be brought back, and Return doesn't press it, so it takes a click or Command-Return. Other primary buttons are ink, and Return presses them. Escape and the × are always Cancel.
- **A failure** shows what ran and what git said. One with nothing from git to show has only words, and no block.
- **Rebase or merge** is asked when a branch has diverged and `pull.rebase` isn't set. Each option shows the graph it leaves behind: one straight line with your commits on top, or two lines joined by a merge commit. Up to 4 commits on a side get a dot each, and past that a dotted line stands for the rest and the label says how many. The left and right arrow keys pick, and the button and the command follow. **Remember for this repository**, which starts off, adds `git config pull.rebase` to the command.

Nothing here adds a question to pull or push, and checkout only asks before it would lose commits ([decision 37](decisions/0037-double-click-a-commit-to-go-to-it.md)).

## Still open

- Whether organizations' groups can be dragged into another order, and whether their labels show avatars, which takes the network.
- How often the sidebar updates the uncommitted counts of repositories that aren't showing.
- Whether blame has options, such as ignoring whitespace, following lines moved from other files, and skipping the commits listed in `.git-blame-ignore-revs`, and whether a run's popover can show the history of its lines with `git log -L`.
- Whether a folder has a history too, as the roadmap has it.
- Whether a remote's branch can be reviewed too, and whether the refs card's arrow keys go to stashes and submodules now that clicking one shows it.
- Whether a submodule that isn't checked out gets a button that checks it out, which `git submodule update --init` would do, and which downloads it.
- How wide the commit panel is by default, and whether it can be hidden.
- Whether going to another commit should stay on the same file, if the commit changed it, rather than selecting the first one.
- Whether the diff's tabs should be as wide as they are in a terminal, which is 8 columns.
- How Roga asks for a passphrase when someone asks for a fetch, pull or push.
