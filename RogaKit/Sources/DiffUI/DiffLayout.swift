import Foundation

/// How a file's diff is laid out (decision 74).
public enum DiffLayout: String, Sendable, CaseIterable {
    /// Only the hunks: each change with a few lines around it, under a header
    /// that says where in the file it is.
    case hunks
    /// The whole file, with its changes where they are in it, and no headers.
    case inline
}

/// One side of a change, for showing the two beside each other (decision 189).
nonisolated public enum DiffSide: Sendable {
    /// The file before the change.
    case old
    /// The file after it.
    case new

    /// How wide each side is in a view of some width, with a line one point wide
    /// between them.
    static func widths(in width: CGFloat) -> (old: CGFloat, new: CGFloat) {
        let old = max(0, (width / 2).rounded())
        return (old, max(0, width - old - 1))
    }
}
