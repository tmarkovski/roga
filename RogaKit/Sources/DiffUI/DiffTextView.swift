import AppKit

/// The diff's text, which can be selected and searched but not edited. Nobody
/// sees an insertion point in text they can't edit, so the up and down arrows
/// scroll it instead of moving one.
final class DiffTextView: NSTextView {
    /// What right-clicking a place in the text offers beside what text views do.
    var menuItems: ((NSPoint) -> [NSMenuItem])?
    /// Whether something sits over the text at a place in the window, such as a
    /// button on a band.
    var isCovered: ((NSPoint) -> Bool)?

    /// Says that someone clicked a place in the window without selecting any text.
    var clicked: ((NSPoint) -> Void)?
    /// Handles a key, and returns whether it did.
    var keyPressed: ((NSEvent) -> Bool)?

    /// Says that the text has been given the keyboard.
    var focused: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        // It leaves drawing clipped to the text's container.
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        (layoutManager as? DiffLayoutManager)?.drawBackgroundsBesideText(in: dirtyRect, at: textContainerOrigin)
    }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        focused?()
        return true
    }

    override func keyDown(with event: NSEvent) {
        if keyPressed?(event) != true { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        let hadSelection = selectedRange().length > 0
        // This returns when the button is let go. A click that only takes away a
        // selection has done what it was for.
        super.mouseDown(with: event)
        guard event.clickCount == 1, !hadSelection, selectedRange().length == 0,
              event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty, let window
        else { return }
        let end = window.mouseLocationOutsideOfEventStream
        guard abs(end.x - event.locationInWindow.x) < 4, abs(end.y - event.locationInWindow.y) < 4 else { return }
        clicked?(event.locationInWindow)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // A copy, because a text view's menu can be shared by all of them.
        let menu = (super.menu(for: event)?.copy() as? NSMenu) ?? NSMenu()
        // Otherwise macOS 27 puts Ask Siri above everything else in it.
        menu.allowsContextMenuPlugIns = false
        if #available(macOS 15.2, *) {
            menu.automaticallyInsertsWritingToolsItems = false
        }
        let items = menuItems?(convert(event.locationInWindow, from: nil)) ?? []
        if !items.isEmpty {
            for (index, item) in items.enumerated() {
                menu.insertItem(item, at: index)
            }
            menu.insertItem(.separator(), at: items.count)
        }
        return menu
    }

    // A text view can put up its text cursor as the pointer moves over it, even
    // where something else is on top.
    override func mouseMoved(with event: NSEvent) {
        if isCovered?(event.locationInWindow) == true {
            NSCursor.arrow.set()
        } else {
            super.mouseMoved(with: event)
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isCovered?(event.locationInWindow) == true {
            NSCursor.arrow.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    /// What the keys that scroll act on, when this is one of many files in one
    /// scroll, which goes on past this file's end.
    weak var stack: NSScrollView?

    /// Dragging a selection past the top or bottom of the stack scrolls the stack,
    /// and past the sides, only this file.
    override func autoscroll(with event: NSEvent) -> Bool {
        guard let stack, let clip = enclosingScrollView?.contentView else { return super.autoscroll(with: event) }
        let scrolled = stack.contentView.autoscroll(with: event)
        let pointer = clip.convert(event.locationInWindow, from: nil)
        let past = pointer.x < clip.bounds.minX ? pointer.x - clip.bounds.minX : max(0, pointer.x - clip.bounds.maxX)
        guard past != 0 else { return scrolled }
        let x = min(max(0, clip.bounds.minX + past), max(0, frame.width - clip.bounds.width))
        guard x != clip.bounds.minX else { return scrolled }
        clip.scroll(to: NSPoint(x: x, y: clip.bounds.minY))
        enclosingScrollView?.reflectScrolledClipView(clip)
        return true
    }

    override func moveUp(_ sender: Any?) {
        (stack ?? self).scrollLineUp(sender)
    }

    override func moveDown(_ sender: Any?) {
        (stack ?? self).scrollLineDown(sender)
    }

    override func scrollPageUp(_ sender: Any?) {
        if let stack { stack.scrollPageUp(sender) } else { super.scrollPageUp(sender) }
    }

    override func scrollPageDown(_ sender: Any?) {
        if let stack { stack.scrollPageDown(sender) } else { super.scrollPageDown(sender) }
    }

    override func scrollToBeginningOfDocument(_ sender: Any?) {
        if let stack { stack.scrollToBeginningOfDocument(sender) } else { super.scrollToBeginningOfDocument(sender) }
    }

    override func scrollToEndOfDocument(_ sender: Any?) {
        if let stack { stack.scrollToEndOfDocument(sender) } else { super.scrollToEndOfDocument(sender) }
    }
}
