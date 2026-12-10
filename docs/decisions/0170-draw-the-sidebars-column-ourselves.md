# 170. Draw the sidebar's column ourselves

Accepted on 2026-12-10. This changes how the sidebar of [decision 13](0013-repositories-in-a-sidebar.md) is made, which was the one macOS provides, and the part of [decision 96](0096-draw-the-title-row-at-44-points.md)'s title row that waited for the split view to move the middle over.

## Context

[Issue 199](https://github.com/tmarkovski/roga/issues/199) showed the sidebar on macOS 26 with a band of empty space at its top and edges that stood apart from the window's. The sidebar was SwiftUI's `NavigationSplitView`, and macOS 26 draws a split view's sidebar as a panel of glass that floats inside the window. The panel is 8 points in from the window's left and bottom edges, and its top is under macOS's 32-point title bar. Roga's 44-point title row then sat inside the panel as empty space, and the traffic lights and the sidebar's button, which are in the window's corner, ended up outside it. macOS 27 lays out the same sidebar flush with the window's edges, so it looked right on the Macs Roga is built on. Roga 0.0.18 in a Tart virtual machine with macOS 26.6 looked just as the issue showed.

In that virtual machine:

- Letting the sidebar's split item lay out under the title bar, with `allowsFullHeightLayout` and without adjusting its own safe area, changed nothing.
- Keeping the window's toolbar raised the panel to 8 points from the window's top, but it still floated.
- `UIDesignRequiresCompatibility` in Roga's `Info.plist` made the sidebar flush, but it gave every other control the macOS 15 look too, and Apple describes the key as temporary.
- A plain row of columns, with the sidebar as an ordinary view, was flush.

Roga already draws the rest of the window's frame itself: the title row, the traffic lights, and the refs panel with its line ([issue 7](https://github.com/tmarkovski/roga/issues/7)).

## Decision

**The sidebar is a column of Roga's own,** beside the middle as the refs panel is on the other side. The two are the same view, which keeps the panel's width, leaves the middle its 400 points first when the window gets narrow, and puts a thin line between them that drags to resize. The sidebar's column runs from the top of the window to the bottom, and its part of the title row stays empty under the traffic lights and the button.

**It's the gray macOS 27's sidebar had,** a shade darker than the panels in the light theme and a shade lighter in the dark, without the tint that one took from the desktop picture.

**It shows and hides at once,** like the refs panel, from the button next to the traffic lights, View › Hide Sidebar and Control-Command-S. While it's hidden, it stays in the window with no width, and it's turned off, so it takes no clicks, keys or VoiceOver. Whatever it's in the middle of carries on, as in the split view, such as deleting a worktree and the dialog that says how that went. The keys leave it as it hides.

**Its width is one setting for every window,** like the refs panel's, saved when a drag ends. The first time, it starts from the width macOS saved for the split view of the first window, kept between 256 and 560 points, or else from 312.

**The list takes the keys as the window opens.** It did so in the split view on its own. In Roga's column, with keyboard navigation turned on in System Settings, the window gave them to the first control at its top left, which is the sidebar's button. A default focus for the window didn't change that, so the list asks for the keys as it appears.

## Consequences

- The sidebar looks the same on macOS 15, 26 and 27: flush with the window's edges, with the traffic lights and its button inside it.
- It no longer slides in and out, and on macOS 27 it no longer takes on the desktop picture's tint.
- A width dragged in one window applies to every window, where each window used to keep its own.
- Roga no longer depends on how macOS lays out a split view's sidebar, which changed between macOS 26 and 27.
- The line after the sidebar is the refs panel's line. The one it replaces was drawn over macOS's own and watched the pointer with an AppKit tracking area, because macOS took the mouse there from the views on both sides.
