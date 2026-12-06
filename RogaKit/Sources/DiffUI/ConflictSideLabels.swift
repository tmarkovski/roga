import AppKit

/// The row above each side of a conflict, which says what the side is: its name in
/// its color, then more about it in gray, such as a commit's short hash and
/// subject (decision 140). It's drawn over the gutter and the text from the view's
/// left edge, where the side's bar is, so that it reads as the heading of the lines
/// under it and stays put as the text scrolls sideways. Its rows are empty in the
/// text, as a band's are, so copying lines across a conflict doesn't pick it up.
/// It lets every click through to the text under it.
final class ConflictSideLabels: NSView {
    struct Label: Equatable {
        var label: ConflictSideLabel
        /// The row it's drawn in, from where its words start to the scroller.
        var box: NSRect
    }

    var labels: [Label] = [] {
        didSet {
            if labels != oldValue { needsDisplay = true }
        }
    }

    /// The size of a band's buttons, in the system's type rather than the code's.
    private static let fontSize: CGFloat = 12

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        for label in labels where label.box.intersects(dirtyRect) && label.box.width > 0 {
            let text = Self.text(label.label)
            // Centered in its row, as a band's words are in the band.
            let height = text.size().height.rounded(.up)
            let box = label.box
            text.draw(
                with: NSRect(x: box.minX, y: (box.minY + (box.height - height) / 2).rounded(), width: box.width, height: height),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
            )
        }
    }

    static func text(_ label: ConflictSideLabel) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let color: NSColor = switch label.part {
        case .ours: ConflictColors.ours
        case .theirs: ConflictColors.theirs
        case .base, .kept: .secondaryLabelColor
        }
        let text = NSMutableAttributedString(string: label.name, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color,
            .paragraphStyle: paragraph,
        ])
        guard !label.detail.isEmpty else { return text }
        // Two spaces set the name apart from what follows it.
        text.append(NSAttributedString(string: "  " + label.detail, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]))
        return text
    }
}
