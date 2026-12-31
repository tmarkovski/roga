# 210. List agents first in the sidebar, with its commands in the title row and Settings at the foot

Accepted on 2026-12-31. It changes [decision 53](0053-organizations-as-groups-in-the-list-and-add-and-settings-at-the-top.md): Add Repositories and Settings leave their rows at the top of the sidebar, and the list's header goes, with its menu. The count that [decision 84](0084-headers-show-no-counts.md) put in the header's tooltip is in the tooltip of Repositories, the label over a list without groups. What an agent is doing moves from the second line under its worktree's row, where decisions [48](0048-a-second-line-under-a-sidebar-row-while-theres-something-to-say.md) and [51](0051-marks-at-the-right-of-a-sidebar-row-and-names-that-fade.md) put it, to a section of its own. The new version of [decision 43](0043-show-a-new-version-in-the-sidebar-rather-than-sparkles-window.md) moves to the foot, Add Repositories' card of [decision 139](0139-draw-the-branch-rows-popovers-as-rogas-own-cards.md) hangs under a button, and a repository's name is medium, which [decision 40](0040-the-repositorys-name-opens-a-menu-of-its-worktrees.md) had made regular. Rows are 28 points tall, or 46 with a second line, where decision 51 had 32 and 52.

## Context

The sidebar grew one decision at a time, and nobody had looked at it whole. Drawn with 7 repositories, 8 linked worktrees and 5 agents, six things stood out:

- Add Repositories and Settings held the first 77 points under the title row for two things that are used rarely.
- An organization's name sat in the middle of a line across the sidebar, away from the edge that every other name starts on, and it scrolled off with its first rows.
- A repository and its worktrees had the same size and weight, and only an indent told them apart.
- In a branch name that an agent's tool made, such as `agent/fix-login-3f9a2c`, the prefix and the hash had the same ink as the part someone reads.
- What an agent was doing was set as large as the name over it, and a row grew by 20 points when an agent started, which moved every row under it.
- What needed someone was wherever its repository fell in the list, which could be out of view.

The title row and history's first rows already say what agents are doing in the repository that the window shows ([decision 176](0176-a-row-in-history-for-every-busy-worktree-in-place-of-the-tabs.md)). Only the sidebar can say it for the others.

The boards are in [docs/design/sidebar](../design/sidebar/README.md), with three arrangements. This is the second, B.

## Decision

**The sidebar starts with an Agents section,** which lists every worktree that has an agent, whichever repository it's in. Worktrees whose agents wait for someone come first, then those whose agents finished, then those still at work, and within each the one that has been that way longest.

- **A row is 46 points tall, with two lines.** The first has the agent's mark, the worktree's branch, in gray the repository it's in, and at the right, while the agent works or waits, how long it has, from a minute on. A repository's own worktree goes by the repository's name, with its branch in gray unless that's `main` or `master`. The second line says what the agent is doing, at 12 points after the agent's icon, in amber while it waits.
- **Clicking a row selects its worktree** as the mouse button goes down, and scrolls the list to the worktree's own row. Both rows are gray while the window shows that worktree. A row here has no menu, since the worktree's own row has one.
- **A finished agent's row stays while its worktree is selected,** with a gray check in place of the blue dot. Selecting a worktree clears its dot ([decision 41](0041-agents-status-from-their-hooks-and-messages-from-their-clis.md)), and without this the row would go from under the click that selected it. It goes when the window shows something else.
- **While the pointer is over the sidebar, the section keeps its rows and their order,** so that nothing moves out from under a click. Each row still says what its agent is doing now. A row that would leave stays, under a check, and a new one waits. When the pointer leaves, the section catches up and its rows slide to their places. Only the window that's in front holds its section still.
- **The section takes up to half the room between the title row and the foot.** With more rows than that, they scroll under the label, and fade into the sidebar at the bottom while there are more below.
- **A line across the sidebar is under the section,** like the one over the foot. The section's label is set like a group's, so with a few agents it read as the first group in the list. The line marks it as a part that stays in place, as the foot does, and it's the edge the list scrolls under. The section has no color of its own, because amber, blue and each agent's mark already say what an agent is doing, and a tint would compete with them.
- **Its label folds it, for every window.** Folded, the label counts the worktrees that wait, in amber after the waiting mark, and those that finished, after the blue dot. With neither, it shows the working mark alone. These are the counts someone acts on, so [decision 84](0084-headers-show-no-counts.md) still holds.
- **With no agent anywhere, there's no section,** and none while Use agents is off. The line goes with it.

**A row in the list has one line, unless Roga has something of its own to say.** A second line still says that a merge, rebase or revert stopped partway, that the next commit would go wrong because of who it goes out as, or how far along a clone is. Agents' lines are in the Agents section. A worktree's row keeps its agent's mark at the right, and its tooltip says which agent, what it's doing and for how long, over its folder. The mark's own tooltip says the same without the folder, but the menu's button covers the mark under the pointer ([decision 58](0058-the-mark-under-the-menus-button-and-the-count-before-it.md)).

**The title row has the sidebar's commands at its right end,** as three icon buttons, each as tall as a row, with Roga's tooltips ([decision 198](0198-show-tooltips-roga-draws-in-its-ink.md)):

- **Filter** opens a field under the title row, which has the keys as it opens. What's typed narrows the list and the Agents section to the repositories and worktrees whose names have it. A repository whose name matches keeps all its worktrees, and one that doesn't keeps the worktrees that match. Both look in the name on a repository's row, which has its owner in Other. Folded groups and collapsed repositories show what matches, and nothing folds while something is typed. With nothing left, the list says `No matches`. The down arrow goes on into the list when it has rows. Escape, in the field or in the list, or the button closes the field and clears it. The filter is a window's own, and isn't saved.
- **Group and Sort** opens the menu that the list's header had, with Group by, Sort by and Show worktrees.
- **Add Repositories** opens its card under the button, which stays gray while the card is open.

**Settings is at the foot,** under a line across the sidebar, and it's gray while its sheet is open. A new version of Roga shows beside it at the right, as `Update to 26.12.4` or `Restart to Update` in orange, because a click on it runs something. When the sidebar is too narrow for both, Settings is its gear alone, with a tooltip.

**Every group of rows has a label on the left edge,** where the rows' text starts: Agents, each organization, Other, and Repositories over a list without groups. It's 11-point semibold in gray, and it stays at the top of the list while its rows scroll under it. A label that folds shows a chevron after its name while the pointer is over it, and a folded one always shows it, with the mark of the most urgent agent among the worktrees it hides. Repositories has nothing to fold into, so it doesn't.

**A repository's name is medium, and its worktrees' are regular,** so that a repository reads as the head of the rows under it. The chevron after the name and the lock are in the faintest gray, and counts and the branch after a name are 12 points.

**The parts of a name that carry little are dimmed,** in the Agents section and in the list. One is everything up to the last slash, as in `agent/` or the owner before a repository in Other. The other is a hash at the end: a dash and six to eight characters of lowercase hex, with both a digit and a letter among them, so that `decade` and `123456` stay as they are. Nothing is taken out, so the name reads the same and still fades at its end.

## Consequences

- A worktree with an agent has two rows, one in each list. Both are gray while it's selected.
- The list's rows no longer change height when an agent starts or stops, and a row is 4 points shorter, so more of the list is in view.
- The arrow keys move through the list's rows only. An Agents row takes a click, or VoiceOver's press.
- A row that the list scrolls to stops under the label that stays at the top, because the label covers the very top.
- With scroll bars always showing, the Agents section has one of its own while its rows scroll.
- Hash-like endings that mean something to someone, as in `release-2a3b4c`, are dimmed too.
- The picture of the marks in Settings › Agents and in setup draws the Agents section, since that's where the marks' words are now.
- The section lists finished agents before working ones. A mark that stands for several agents, as on a collapsed repository or a folded group, still shows working over finished ([decision 41](0041-agents-status-from-their-hooks-and-messages-from-their-clis.md)), so the two orders differ.
- The button that hides the sidebar stays 32 points, beside buttons of 28.
- While something is typed in the filter, groups and repositories don't fold. The list shows every match whichever way they are, so a fold would show nothing in this window and still fold the group in the others.
- Return renames the selected repository only while the filter leaves its row in the list.
- Grouped by organization, no label stands for the whole list, so nothing says how many repositories it has in all. Without groups, Repositories has that in its tooltip, as the list's header did ([decision 84](0084-headers-show-no-counts.md)).
- [The main window](../main-window.md) said that a label over a group of rows is 12-point medium. The sidebar's are now 11-point semibold, and a menu's headings stay as they were.

## Alternatives considered

- **The same list, redrawn.** Shorter rows, labels on the left edge, medium names and dimmed prefixes, with everything where decision 53 put it. It fixes the type and leaves what needs someone scattered through the list.
- **Chips that filter.** A row of chips that count what's waiting, finished and working, where a click narrows the list to those rows. It takes a click to see them, and the list keeps its second lines, so rows still change height.
- **A Work view to switch to.** It was put on hold on 2026-11-02, until Roga heard from agents through hooks. A switch means two lists, and someone in one doesn't see the other. This is that view as a section of the one list.
- **Moving repositories with agents to the top of the list.** The order is the person's, by name or by changes, and it would change every time an agent started or stopped.
- **Keeping an agent's line under its worktree too.** It says the same thing twice, and the rows go back to changing height.
- **Reordering the section under the pointer.** A click could land on the row that had just moved into its place.
- **A count of all agents on the label.** A total isn't something to act on (decision 84).
