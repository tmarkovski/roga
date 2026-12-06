# 139. Draw the branch row's popovers as Roga's own cards

Accepted on 2026-12-06. This changes how the branch's popover from [decision 120](0120-say-how-far-the-branch-is-from-main-and-make-its-menu-a-popover.md) and the agent's popover from [decision 100](0100-say-what-the-worktrees-agent-is-doing-in-the-branch-row.md) look and move. Add Repositories' popover from [decision 113](0113-clone-from-a-url-in-add-repositories.md) became a card too, beside its row, and so did New Branch's and New Worktree's, from [decisions 82](0082-make-worktrees-from-the-sidebar-where-theyre-listed.md) and [83](0083-open-a-new-refs-popover-where-it-was-asked-for.md), wherever they open. The identity popover from [decision 105](0105-show-who-commits-go-out-as-at-the-end-of-the-title-row.md), with the keys from [decision 106](0106-offer-the-signing-keys-this-mac-has.md) and New Key from [decision 108](0108-make-a-signing-key-and-say-which-signing-programs-are-here.md) on it, and the popover of a program's copies from [decision 101](0101-choose-a-programs-copy-in-a-popover-like-the-agents.md), became cards too, and so did the agent popover that Generate, Resolve and Fix open, from [decision 91](0091-one-agent-popover-for-every-agent-button.md). What they hold, and that they open on the press ([decision 111](0111-open-popovers-on-the-press-as-menus-do.md)), stay as they were.

## Context

Both popovers were SwiftUI's `popover`, which is an `NSPopover`. It grows out of its arrow with a zoom and a bounce as it opens, and fades away slowly as it closes, which felt clunky next to the branch row's quick grays. Its arrow and the system's shadow are also the only things in the row that Roga doesn't draw, and the shadow's tight, dark edge on top of a line around the card read as too much border.

## Decision

**The branch's and the agent's popovers are cards that Roga draws itself,** each in a borderless window of its own over the main window's, as a dropdown's list is in Settings. A window of its own lets a card reach past the main window's edges as a popover can, and draw over history's AppKit views without anything in the window having to make room for it.

**A card has no arrow.** It hangs 4 points under the gray box of what opened it, lined up with the box's leading edge, or with its trailing edge when the card would reach past the window's right edge, as from the identity button at the end of the title row. It goes over the box when there's no room under it, and stays inside the screen. The identity popover from the top of the message box hangs over its line instead, since the box is near the window's bottom, and slides up.

**It opens in 0.16 seconds, fading in as it slides 6 points down, and goes at once,** as a menu does. For someone who asked for less motion, it only fades in. It first closed with a 0.1-second fade, but the main thread runs a window's fade, and a table or a button holds the main thread until the mouse button comes up, so a card stayed in full until then after a press on history. The window under a card that had the keys also kept the main thread busy for a moment as it got them back, so the card lingered after Cancel.

**It looks like the Claude app's own menus:** white, or a step lighter than the window in the dark, with 12-point corners, a 1-point line of 8% black (10% white in the dark) that only just shows, and a soft shadow of its own: black at 30%, blurred over 12 points and 6 points down, with a closer one at 12% along its edge, and 70% and 40% in the dark. It started at 12% and 5%, and 45% and 25% in the dark, which hardly lifted the card off the window. The lines between its sections stop 14 points short of its edges, where the sections' words start, so that they don't meet the line around it.

**Add Repositories is a card too, beside its row rather than under it,** lined up with the row's top, so that the sidebar's list stays in sight while repositories are added to it. It slides in from the left, and it goes before its row when there's no room after it. It keeps the dialogs' white, which is a step darker than a card in the dark, because its gray buttons are the card's gray there.

**New Branch and New Worktree are cards too,** wherever they open: under New Branch's button and the + button after the tabs, under a worktree's tab, beside a row in the sidebar as Add Repositories is, under a row in history where the pointer was, and before a row in the refs panel, at the window's right. A press on a tab or a row that a card hangs from closes it, since the row's menu opened it, where a press on a button is left to the button, which closes the card itself.

**The identity popover, its keys, New Key and a program's copies are cards too.** The keys and New Key are cards on the identity popover's card, under the Key field's chevron and the field. Escape closes the one on top first, and a press on the identity popover closes them and leaves it open. The buttons that open the identity popover from the message box's warning and Settings' list of repositories, and New Key, now open on the press as the others do, so that a second press closes the card rather than opening it again.

**The agent popover is a card too,** lined up with the whole button that opens it rather than with its chevron. Over Generate, it hangs over the button, since the message box is near the window's bottom, and slides up. Under Resolve, in the diff's header, and under Fix, on a dialog's sheet, it hangs under the button. A press on the button's other half while it's open still runs what was just picked there, and closes it. Escape closes the card on a dialog without closing the dialog.

**It closes as a popover does:** on a press anywhere else in Roga, which still does what it does, on Escape, when Roga goes to the background, and on a press on what opened it. A press on the shadow around the card closes it and does nothing else, since it lands in the card's window rather than the one under it.

**The card's window takes the keys only when something in it asks,** as for selecting text, so the main window keeps its focus and history's selection keeps its color while a card is open. Add Repositories', New Branch's and New Worktree's take them as they open, for their fields, and the main window gets them back as they close. A menu whose command opened a card still has the keys then, and gives them back to the main window as it finishes, so a card from a menu takes them once the menu is done. A press on the button that opened a card gives the main window the keys back before the button sees it, as a press elsewhere does, since a window without the keys takes a press only as a click that brings it forward, which left the card open until a second press. A dropdown's list on a card is part of it: a press there doesn't close the card, and Escape closes the list first.

## Consequences

- The branch row's popovers come and go as quickly as its grays, and look like the menus in the Claude app beside it.
- Shadow Vocabulary gets a card popover's shadow. The other popovers, such as Rename Branch, New Tag and Trust This Key…, stay `NSPopover`s for now.
- Just after a card closes itself, as on Escape, SwiftUI can update the view it hangs from once more with what that view said before, which would open the card again a moment after it went. So a card that closed itself doesn't open again until its view says it's closed, or for a second at most.
- With Full Keyboard Access, Tab doesn't move into a card as it does into a popover. VoiceOver finds the card as a window of its own rather than as a popover.
- A card stays where it opened if the window's layout moves under it, as when the sidebar hides. Most of what moves the layout is a press, which closes it first.

## Alternatives considered

- **Keep `NSPopover` and turn its animation off.** It opens and closes at once, but keeps the arrow and the system's shadow and glass, and nothing about it can be tuned.
- **Draw the card inside the main window, over its content.** It can't reach past the window's edges, and it needs a layer at the top of every window for cards to draw in, above history's AppKit views.
- **Keep the system's window shadow, as a dropdown's list does.** Its edge is tight and dark, and with the card's line it reads as two borders.
