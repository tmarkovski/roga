import AppKit
import IconUI

/// How a row shows a conflicted jj change (decisions 141 and 145).
public enum ConflictMark: Sendable, Hashable {
    /// A red cross in place of the dot and the word Conflict after the
    /// subject, for a change whose stack isn't known, as without jj.
    case conflicted
    /// Where a conflict starts: the red cross, then Starts here in a red pill
    /// after the subject, and a Resolve… button when the window can resolve
    /// it.
    case start(canResolve: Bool)
    /// A change that carries the conflict from the one named, by its change
    /// ID and how many of its letters to stress: a red ring with a small
    /// cross in it, then From and the change in gray after the subject.
    case carried(from: String, stress: Int)

    /// Whether it's drawn as a ring with a small cross, rather than a cross.
    var isRing: Bool {
        if case .carried = self { true } else { false }
    }
}

/// The red line in the margin beside the rows of a conflict stack, which
/// joins each row to the next one when that's in the same stack (decision
/// 145). It stops short of the middle of the stack's first and last rows.
public struct StackLine: Sendable, Hashable {
    public var joinsAbove: Bool
    public var joinsBelow: Bool

    public init(joinsAbove: Bool, joinsBelow: Bool) {
        self.joinsAbove = joinsAbove
        self.joinsBelow = joinsBelow
    }

    /// Where it runs, in the margin left of history's graph.
    static let x: CGFloat = 4
    static let width: CGFloat = 2.6
    /// How far past the middle of the stack's first and last rows it goes.
    static let reach: CGFloat = 5

    func draw(height: CGFloat) {
        let middle = height / 2
        let path = NSBezierPath()
        path.move(to: NSPoint(x: Self.x, y: joinsAbove ? 0 : middle - Self.reach))
        path.line(to: NSPoint(x: Self.x, y: joinsBelow ? height : middle + Self.reach))
        path.lineWidth = Self.width
        path.lineCapStyle = joinsAbove && joinsBelow ? .butt : .round
        GitColors.red.setStroke()
        path.stroke()
    }
}

/// Where what follows a conflicted change's subject goes: the word Conflict,
/// a Starts here pill and its Resolve… button, or From and the change it
/// carries the conflict from (decision 145). The subject gives up room first.
struct ConflictPlacement {
    /// How much of the subject shows.
    var subjectWidth: CGFloat
    /// Where the mark after the subject starts.
    var markX: CGFloat
    /// How wide the mark is, cut to the room there is.
    var markWidth: CGFloat
    /// Where the Resolve… button is, when there's one and room for it.
    var resolveButton: NSRect?
    /// Where the body can start.
    var bodyX: CGFloat

    static let pillHeight: CGFloat = 19
    static let pillPadding: CGFloat = 7
    static let pillRadius: CGFloat = 5
    static let buttonHeight: CGFloat = 22
    static let buttonPadding: CGFloat = 9
    static let buttonRadius: CGFloat = 6
    static let iconSize: CGFloat = 11
    static let iconGap: CGFloat = 4
    /// Between the pill and the button.
    static let buttonGap: CGFloat = 6
    static let startWords = "Starts here"
    static let resolveWords = "Resolve…"
    static let fromWords = "From"

    /// How wide the mark is, given the room after the subject.
    static func width(of mark: ConflictMark) -> (mark: CGFloat, button: CGFloat) {
        switch mark {
        case .conflicted:
            return (CommitRowLayout.width(of: CommitCellView.conflictWord, in: CommitCellView.Style.conflict), 0)
        case .start(let canResolve):
            let pill = pillPadding * 2 + iconSize + iconGap + CommitRowLayout.width(of: startWords, in: CommitCellView.Style.startsHere)
            let button = canResolve ? buttonPadding * 2 + CommitRowLayout.width(of: resolveWords, in: CommitCellView.Style.resolveButton) : 0
            return (pill, button)
        case .carried(let from, _):
            let words = CommitRowLayout.width(of: fromWords, in: CommitCellView.Style.carriedFrom)
                + 4 + CommitRowLayout.width(of: from, in: CommitCellView.Style.stressedCarriedChange)
            return (iconSize + iconGap + words, 0)
        }
    }

    init(mark: ConflictMark, subject: String, subjectStyle: CommitCellView.Style, layout: CommitRowLayout, size: NSSize) {
        let widths = Self.width(of: mark)
        let whole = widths.mark + (widths.button > 0 ? Self.buttonGap + widths.button : 0)
        let room = layout.subjectMaxX - layout.subjectX
        subjectWidth = subject.isEmpty ? 0 : min(CommitRowLayout.width(of: subject, in: subjectStyle), max(0, room - whole - CommitRowLayout.bodyGap))
        markX = layout.subjectX + subjectWidth + (subjectWidth > 0 ? CommitRowLayout.bodyGap : 0)
        markWidth = max(0, min(widths.mark, layout.subjectMaxX - markX))
        let buttonX = markX + widths.mark + Self.buttonGap
        if widths.button > 0, buttonX + widths.button <= layout.subjectMaxX {
            resolveButton = NSRect(
                x: buttonX, y: ((size.height - Self.buttonHeight) / 2).rounded(.down), width: widths.button, height: Self.buttonHeight
            )
            bodyX = buttonX + widths.button + CommitRowLayout.bodyGap
        } else {
            resolveButton = nil
            bodyX = markX + widths.mark + CommitRowLayout.bodyGap
        }
    }
}
