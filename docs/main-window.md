# Main window

This is the rough wireframe of Roga's main window for release 1. It settles the overall layout. Details will change as we build the real views.

The layout follows the Claude and ChatGPT apps. A sidebar on the left has rows for adding repositories and for Settings at its top, and lists repositories grouped by organization with their worktrees under them, the selected worktree's history and diffs fill the middle, and a panel on the right lists the repository's branches, remotes, tags and stashes, and the worktree's submodules. The top row of the middle column holds the repository's worktrees as tabs, and a row under it holds the branch and what acts on it ([decision 95](decisions/0095-a-repositorys-worktrees-as-tabs.md)). The sections in the middle are plain rectangles, and the ones under history have their own headers. [Decision 13](decisions/0013-repositories-in-a-sidebar.md) explains why repositories moved out of tabs and into the sidebar, [decision 16](decisions/0016-a-rail-of-organizations-in-the-sidebar.md) explains what folds, and [decision 53](decisions/0053-organizations-as-groups-in-the-list-and-add-and-settings-at-the-top.md) why organizations are groups in the list rather than a rail. The [main window preview](../prototypes/main-window/README.md) still shows the earlier layout, with tabs on top and worktrees in a navigator on the right.

```text
┌──────────────────────────────┬──────────────────────────────────────────────────┬────────────────────────┐
│ ● ● ●  ◧                     │ ⌂ agents-demo ┊ ⑂ add-tests 4  ◌ fix-login  +  ◨ │               ⌕  ⇅  ⋯  │
├──────┬───────────────────────┼──────────────────────────────────────────────────┼────────────────────────┤
│ [▣]  │ All repositories  19  │ main ⌄                 ↓3 ↑1 ⇣ ⑂ ┊ 128 commits ≡ │ Branches ⌄           4 │
│ AC   │ api ⌄                7│ ○  3 uncommitted files                           │   main               ✓ │
│ NO   │ │ agent/add-tests    4│ ●  agent/fix-login  Add login tests      48ba644 │   agent/add-tests   ↑1 │
│ TM   │ │ agent/fix-login    3│ ●  main    Update the changelog          5405371 │   agent/fix-login ↑3 ↓2│
│ …    │ └ agent/rename-parser │ ●  Add parser tests                      bb3b6b6 │ Remotes ⌄            1 │
│      │ auth  release/2.3     ├───────────────────┬──────────────────────────────┤   origin               │
│      │ billing              1│ Commit 5405371  ⧉ │ CHANGELOG.md     ⌕  ↗  ⋯     │ Tags ⌄               2 │
│      │ docs                  ├───────────────────┼──────────────────────────────┤   v0.2                 │
│      │ infra                 │ Update changelog  │ @@ -1,6 +1,10 @@             │   v0.1                 │
│  +   │ web ›                 │ CHANGELOG.md +4 −0│   # Changelog                │ Stashes ⌄            1 │
│      │ └ 2 worktrees        3│                   │ + ## 0.3                     │                        │
└──────┴───────────────────────┴───────────────────┴──────────────────────────────┴────────────────────────┘
```

## The parts of the window

Each part of the window has a page of its own:

- [The sidebar](main-window/sidebar.md): the rows at its top, the list of repositories and their worktrees, and adding repositories.
- [The title row](main-window/title-row.md): the worktrees as tabs, who commits go out as, and pull, push and the branch.
- [The history panel](main-window/history-panel.md): the commits and their graph, selecting several rows, and the menu for a commit or a branch.
- [The commit and diff panels](main-window/commit-and-diff-panels.md): what the selected commit or the uncommitted changes hold, the diff, staging, discarding, stashing, resolving conflicts and the commit message.
- [The refs panel](main-window/refs-panel.md): the branches, remotes, tags and stashes, and the worktree's submodules.

The rest of this page holds what applies to the whole window.

## Panels

The sections under history are panels: plain rectangles with a 44-point header, as tall as the Claude app's rows of tabs and commands, separated from their neighbors by thin lines rather than cards or shadows. The icon buttons in a header are 32 points square, with 16-point icons. History has no header, because the branch's row above it says what it would. A header reads from left to right, from what the panel shows to what you can do with it:

- The left side says what the panel shows: a title or a file's path.
- Any state the panel depends on comes next, as a chip with a small chevron, such as which branches the history includes or which two commits a diff compares.
- The panel's commands follow as icon buttons with tooltips. An icon button is a thin, dark glyph that gets a rounded gray square when the pointer is over it, like the Claude app's. A command in words beside a file's path or a list's heading, such as Stage File or Stage All, is only its words, and gets a rounded gray fill while the pointer is over it, as an icon button does. One that's what comes next is orange all the time.
- A menu for more commands comes last. It lists every command the panel has, including the ones shown as buttons, with their keyboard shortcuts. Every command is also in the menu bar.
- **A control that only opens a menu or a popover opens it as the mouse button goes down,** as the Mac's pop-up buttons do, and clicking it again closes it ([decision 111](decisions/0111-open-popovers-on-the-press-as-menus-do.md)). That's each chevron, ⋯, icon and row that opens one, in the panels, the sidebar and the title row, such as Add Repositories, Generate's chevron or the + after the tabs. A button with words acts as the mouse button comes back up, as the Mac's push buttons do, even when it opens a popover, as Set Identity… and Trust This Key… do.
- When several things in a panel are selected, such as files in release 2, the header can switch to commands that act on the selection.
- Dragging the lines between panels resizes them. A line gets thicker and turns to ink once the pointer has rested on it for a moment, and while it's being dragged, but not for a pointer that's only passing over it. The lines after the sidebar and before the refs panel do the same. The height and width of the commit panel are one setting each for every window. The panels above and below the line stay at least 100 points tall, unless the lower ones are minimized, and those beside it at least 180 points wide.

## Colors and type

- Surfaces are plain, with thin gray lines between sections. The sidebar is a shade darker. Dark mode keeps the same structure in dark grays.
- Selection is a soft gray fill, not the accent color.
- A line that can be dragged turns to the same ink while the pointer rests on it or drags it. It's 2 points thick then, drawn over the panels so that they don't move.
- The graph and the branches use Monokai's colors, which are fixed rather than following the accent color ([decision 27](decisions/0027-give-the-graph-and-branches-monokais-colors.md)). The current branch has one color everywhere: its badge, the ring in the graph and its icon in the refs panel.
- A file's status letter is colored by what happened to it: orange for a change, like the sidebar's counts, green for an added file, red for a deleted file or a conflict, and blue for a file that was renamed or copied. An untracked file's `?` stays gray, because git doesn't have it yet. The letter says the same thing without the color.
- A count in the branch's row is orange when a click on it would run right now ([decision 19](decisions/0019-pull-and-push-from-the-branch-in-the-title-row.md)). Counts that don't run anything, on the tabs, in the worktree menu and in the refs panel, are gray ([decision 119](decisions/0119-branches-on-one-line-and-what-the-pointer-lights-up.md)).
- Text uses the system font at 12.5 to 13 points. Rows in history, the refs panel, the sidebar and menus are all 13 points, and so are the sidebar's second lines and shortcuts. A label over a group of rows, which is an organization in the sidebar or a heading in a menu, is 12-point medium in the system's secondary gray, so it's smaller and dimmer than the rows under it. A section of the refs panel has the heading that a list of uncommitted files has: its title at 12-point medium in the text's own color, with its count in gray ([decision 125](decisions/0125-give-the-refs-panels-sections-the-headings-the-uncommitted-files-have.md)). Line counts, on headings and on rows alike, and a submodule's label in their place, use the font's own digits rather than digits of one width, so that every number on a heading looks the same. Hashes and diffs use the monospaced system font.

## Options we're keeping open

We sketched several ways to show uncommitted changes. [Decision 15](decisions/0015-uncommitted-changes-as-a-row-in-history.md) chose the row at the top of history for release 1, and these others are worth revisiting now that the real views exist.

- **One review pane for every set of changes**, like the diff panes in the Claude and ChatGPT apps. Chips in the header choose what to compare, such as uncommitted changes, a branch against its base, one commit or a stash, and show the lines added and removed. Every file is a collapsible block in one scrolling diff, with a check for marking it viewed, and a tree of files on the right jumps between them. [Decision 56](decisions/0056-the-panels-show-a-run-of-commits-two-commits-a-branch-or-a-stash.md) put branch review and stashes in the panels under history instead, and the scrolling diff could still come to the diff panel later. Showing many files in one scrolling diff needs a prototype first, because decision 9's text view shows one file at a time.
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
- What gives way after the refs panel when the window gets narrow, such as a sidebar someone dragged wide.
- What Control-Tab does now that there are no tabs, such as going back to the worktree shown before.
- Whether a worktree with uncommitted changes opens with their row selected.
- Whether untracked files show how many lines they have, which takes reading each one.
- Whether blame has options, such as ignoring whitespace, following lines moved from other files, and skipping the commits listed in `.git-blame-ignore-revs`, and whether a run's popover can show the history of its lines with `git log -L`.
- Whether a folder has a history too, as the roadmap has it.
- Whether a remote's branch can be reviewed too, and whether the refs panel's arrow keys go to stashes and submodules now that clicking one shows it.
- Whether a submodule that isn't checked out gets a button that checks it out, which `git submodule update --init` would do, and which downloads it.
- How wide the commit panel is by default, and whether it can be hidden.
- Whether a worktree opens with `HEAD` selected, rather than with nothing selected.
- Whether going to another commit should stay on the same file, if the commit changed it, rather than selecting the first one.
- Whether the diff's tabs should be as wide as they are in a terminal, which is 8 columns.
- How Roga asks for a passphrase when someone asks for a fetch, pull or push.
