# 128. Select a sidebar row on the press, as a list does

Accepted on 2026-11-29. This answers the question that [decision 111](0111-open-popovers-on-the-press-as-menus-do.md) left open, of selecting a repository's row in the sidebar on the press, as a tab does since [decision 96](0096-draw-the-title-row-at-44-points.md).

## Context

The sidebar's rows for repositories and worktrees selected their worktree as the mouse button came back up, through a tap gesture. The tabs above the panels select as the button goes down, and so does a row in a Mac list, such as Finder's sidebar, so the sidebar felt slower than both, by however long the button was held. Since decision 111, every menu and popover that a control only opens also comes up on the press, which left the sidebar's rows as one of the few places where selecting something waited for the release.

## Decision

**A repository's row and a worktree's row select as soon as the mouse button goes down.** With worktrees hidden, a repository's row then goes back to the worktree the window showed last there, as a click did. As in a list, a press can't be dragged off the row to cancel, and moving the pointer while the button is down does nothing more. A worktree whose folder is missing, or that's being deleted, still can't be selected, and a repository that's being cloned still can't either.

**The row's own controls keep their timing.** The chevron after a repository's name shows or hides its worktrees as the button comes up, without selecting the row, as before. The ⋯ button opens the row's menu on the press, as decision 111 has it, and a right-click or a Control-click opens the same menu, all without selecting the row.

**Rows that don't select stay as they were.** Add Repositories already opens its popover on the press. Settings and the row for a new version of Roga act as the button comes up, as a button with words does. So do the row for hidden worktrees and a group's label, which show or hide rows rather than select one.

**`SidebarRow` takes the press with a drag gesture that starts at once,** attached with `gesture`, so that the row's own buttons, such as the chevron, take a press on them first. The ⋯ isn't a SwiftUI button: it opens its menu through `RefMenuArea`'s AppKit view, and SwiftUI's gestures still see a press there, which at first selected the row as the menu opened. So the row's commands have a drag gesture of their own, which takes a press on them from the row's. The arrow keys and VoiceOver's press select as before.

## Consequences

- Clicking a row in the sidebar shows its worktree as fast as clicking a tab does.
- A press on the wrong row can't be taken back by dragging off it, as in Finder's sidebar or Mail's list.

## Alternatives considered

- **Make each row a button with `SelectsOnPress`, as a tab is.** The tab needs a button, because the title bar takes a press on anything else for the start of moving the window (decision 96). The sidebar has no such problem, a button runs its action a second time as the mouse button comes up, and it would make every row a stop for the Tab key while keyboard navigation is on, besides the list's own focus.
- **Take the press with a long press's `onPressingChanged`.** It's told of a press on the chevron too, so pressing the chevron would select the row as well as show or hide its worktrees. The drag gesture isn't, because the chevron's button takes that press first.
- **Take the press with an AppKit view over the row, as `opensOnPress` does.** The view would take the press from the chevron under it too, which would then select the row rather than show its worktrees.
