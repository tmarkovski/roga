# Sidebar

Boards for a UI pass over the sidebar, which grew one decision at a time and had never been looked at whole. They're on the Sidebar at scale page of Roga's [design canvas](https://claude.ai/artifact/4WQVua6gwKqSBoiRdf2FhX#page-sidebar), under that page's older rows, because the canvas already has as many pages as it can hold. [`boards.py`](boards.py) draws every board.

Every board draws the same list: 7 repositories in two organizations, 8 linked worktrees and 5 agents, in a sidebar 312 points wide in a 900-point window.

## What the pass goes after

The first board is today's sidebar with six things marked:

1. Add Repositories and Settings hold the first 77 points under the title strip for two things used rarely.
2. An organization's name is centered between two lines, away from the edge every other name starts on, and it scrolls off with its first rows.
3. A repository and its worktrees have the same size and weight, and only a 20-point indent tells them apart.
4. In a name an agent's tool made, the prefix and the hash get the same ink as the part you read.
5. What an agent is doing is set as large as the name over it, and a row grows by 20 points when an agent starts.
6. What needs you is wherever its repository falls in the list.

## Three arrangements

- **A, the same list, redrawn.** Everything stays where [decision 53](../../decisions/0053-organizations-as-groups-in-the-list-and-add-and-settings-at-the-top.md) put it. Rows are 28 points, repositories are medium weight over regular worktrees, an organization's label sits on the left edge, the second line is 12 points, and a name's prefix and hash are gray. It could ship on its own.
- **B, Agents first.** Every worktree with an agent is listed in an Agents section at the top, whichever repository it's in: waiting, then finished, then working. Each row says what the agent is doing on its second line, so the tree goes back to one line a row. Filter, Group and Sort and Add Repositories are buttons in the title strip, organizations are the sidebar's sections, and Settings is at the foot.
- **C, chips that filter.** B's strip and foot, with the tree keeping its second lines. A row of chips counts what's waiting, finished and working, and a click narrows the list to those rows.

B is the one recommended. The title row and history already say what agents are doing in the repository you're in, and only the sidebar can say it for the others. Its cost is that a worktree with an agent has two rows.

After those come B in the whole window, every row of B in every state, B with 25 repositories and nine agents, at 256 points, with Agents folded, with no agents, while filtering and with grouping off, and a clickable board that runs agents through today's sidebar and A, B and C.

Two rules in B come from using that board:

- A finished agent keeps its row in Agents, with a check, while its worktree is selected.
- While the pointer is over the sidebar, Agents keeps its rows and their order. A row that would leave stays, a new one waits, and the section catches up when the pointer leaves.

## Built

B was built on December 31, 2026 ([decision 210](../../decisions/0210-list-agents-first-in-the-sidebar-with-its-commands-in-the-title-row.md)), to the boards' measurements. It changes three earlier decisions:

- **The top rows.** [Decision 53](../../decisions/0053-organizations-as-groups-in-the-list-and-add-and-settings-at-the-top.md) put Add Repositories and Settings in rows at the top. They're in the title row and at the foot now.
- **The agent's line.** Decisions [48](../../decisions/0048-a-second-line-under-a-sidebar-row-while-theres-something-to-say.md) and [51](../../decisions/0051-marks-at-the-right-of-a-sidebar-row-and-names-that-fade.md) put an agent's line under its worktree. It's in Agents now, and Roga's own lines, such as a rebase stopped on conflicts, are still in the tree.
- **The Work view.** It was put on hold on November 2 until Roga heard from agents through hooks. Agents is that view as a section of the one list, with no switch.

Where the app differs from the boards:

- **The button that hides the sidebar keeps its 32 points** beside the three 28-point buttons, because it's the title row's and stays in the window's corner when the sidebar is hidden.
- **Only the window in front holds Agents still** while the pointer is over its sidebar. A window behind it has nothing about to be clicked.
- **A row the list scrolls to stops under the label** at the top of the list. The label stays in place over its rows, so a row brought in at the very top would be covered by it.
- **Settings is its gear alone beside a new version** when the sidebar is too narrow for both, with its name in a tooltip. At 256 points `Restart to Update` wouldn't fit after the word.
- **Escape closes the filter from the list too,** since the down arrow leaves the field for the list.
- **Nothing folds while something is typed in the filter.** The list shows every match whether its group or repository is folded or not, so the labels and repositories have no chevrons then.
- **A row's tooltip says what its agent is doing,** over its folder. The menu's button covers the mark under the pointer, and with Agents folded nothing else in the list would say it.
- **A line across the sidebar is under Agents,** like the one over the foot. On the boards the section runs straight into the list's first label, and in the app, with two or three agents, it read as the first group.

## Regenerating the boards

Read `project/canvas.json` from the canvas into a folder first, so that the merge starts from what's live, then:

```bash
uv run docs/design/sidebar/boards.py --out <folder> --canvas <folder>/project/canvas.json
```

It writes the `Sb-*.dc.html` boards into `<folder>/project/` and replaces only the `Sb-` boards and the `tSb` and `nSb` notes in that `canvas.json`, under whatever else the page has. It imports the message box, changes and workspace generators for their window, icons and colors.
