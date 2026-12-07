import CoreGraphics
import SwiftUI

/// Lucide's cloud as a path of its own, which can be filled as well as stroked
/// (decision 134). A remote's cloud is filled where a branch here tracks the
/// remote's branch and outlined where nothing does, and a symbol can only be
/// drawn as it was made, so `Icon.remote` stays for the cloud that stands for
/// a remote in a command or a menu.
public enum Cloud {
    /// The box Lucide draws its icons in.
    private static let box = 24.0
    /// The width of Lucide's lines in that box.
    public static let lineWidth = 2.0
    /// How far above its box's bottom the cloud ends, as a share of the box's
    /// height: its path ends at 19 of 24, and its line reaches one further. A
    /// cloud beside words puts that on their baseline, as history's badges
    /// put their icons, since the box's middle sits too high beside lowercase.
    public static let bottomInset = (box - 19 - lineWidth / 2) / box

    /// The cloud in `rect`, a square that stands for Lucide's 24-point box, in
    /// coordinates whose y grows downward, as a flipped view and SwiftUI have
    /// them. The cloud fills its box's width and the middle of its height.
    public static func path(in rect: CGRect) -> CGPath {
        // M17.5 19 H9 a7 7 0 1 1 6.71-9 h1.79 a4.5 4.5 0 1 1 0 9 Z
        let scale = min(rect.width, rect.height) / box
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + x * scale, y: rect.minY + y * scale)
        }
        let path = CGMutablePath()
        path.move(to: point(17.5, 19))
        path.addLine(to: point(9, 19))
        // Around the left from the bottom of a circle of 7 to where it meets
        // the small one's top.
        path.addArc(center: point(9, 12), radius: 7 * scale, startAngle: .pi / 2, endAngle: atan2(-2, 6.71), clockwise: false)
        path.addLine(to: point(17.5, 10))
        // Around the right, from the top of a circle of 4.5 to its bottom.
        path.addArc(center: point(17.5, 14.5), radius: 4.5 * scale, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// A remote's cloud in SwiftUI, filled, outlined or dashed, as wide as the
/// frame it's given, with lines as thick as `Icon.remote`'s at the same size.
public struct CloudMark: View {
    public var isFilled: Bool
    /// Whether its outline is dashed, for a branch's upstream that's gone from
    /// its remote (decision 135).
    public var isDashed: Bool
    /// How thick its line is in Lucide's 24-point box. A cloud drawn small
    /// needs a heavier line to read, as a symbol drawn small does.
    public var lineWidth: Double

    public init(isFilled: Bool, isDashed: Bool = false, lineWidth: Double = Cloud.lineWidth) {
        self.isFilled = isFilled
        self.isDashed = isDashed
        self.lineWidth = lineWidth
    }

    public var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let rect = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            let path = Path(Cloud.path(in: rect))
            let scale = side / 24
            if isFilled { context.fill(path, with: .foreground) }
            context.stroke(path, with: .foreground, style: StrokeStyle(
                lineWidth: lineWidth * scale,
                lineCap: .round,
                lineJoin: .round,
                dash: isDashed ? [3 * scale, 2.6 * scale] : []
            ))
        }
        .accessibilityHidden(true)
    }
}

/// Lucide's branch drawn with a dashed line, for a branch that only remotes
/// have, which has no branch here (decision 135). The symbol can only be drawn
/// as it was made, so the dashed one is a path of its own.
public struct DashedBranchMark: View {
    /// How thick its line is in Lucide's 24-point box.
    public var lineWidth: Double

    public init(lineWidth: Double = 2.1) {
        self.lineWidth = lineWidth
    }

    public var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let scale = side / 24
            let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
            }
            // <line x1="6" x2="6" y1="3" y2="15"/> <circle cx="18" cy="6" r="3"/>
            // <circle cx="6" cy="18" r="3"/> <path d="M18 9a9 9 0 0 1-9 9"/>
            var path = Path()
            path.move(to: point(6, 3))
            path.addLine(to: point(6, 15))
            path.addEllipse(in: CGRect(origin: point(15, 3), size: CGSize(width: 6 * scale, height: 6 * scale)))
            path.addEllipse(in: CGRect(origin: point(3, 15), size: CGSize(width: 6 * scale, height: 6 * scale)))
            path.move(to: point(18, 9))
            path.addArc(center: point(9, 9), radius: 9 * scale, startAngle: .zero, endAngle: .degrees(90), clockwise: false)
            context.stroke(path, with: .foreground, style: StrokeStyle(
                lineWidth: lineWidth * scale,
                lineCap: .round,
                lineJoin: .round,
                dash: [3.2 * scale, 3.4 * scale]
            ))
        }
        .accessibilityHidden(true)
    }
}

/// Lucide's bookmark drawn with a dashed line, for a bookmark that only
/// remotes have in a jj workspace, where the dashed branch would say git's
/// word (decisions 135 and 143).
public struct DashedBookmarkMark: View {
    /// How thick its line is in Lucide's 24-point box.
    public var lineWidth: Double

    public init(lineWidth: Double = 2.1) {
        self.lineWidth = lineWidth
    }

    public var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let scale = side / 24
            let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: origin.x + x * scale, y: origin.y + y * scale)
            }
            // <path d="M17 3a2 2 0 0 1 2 2v15a1 1 0 0 1-1.496.868l-4.512-2.578
            // a2 2 0 0 0-1.984 0l-4.512 2.578A1 1 0 0 1 5 20V5a2 2 0 0 1 2-2z"/>
            // Each arc starts with a line from where the one before it ended.
            var path = Path()
            path.move(to: point(7, 3))
            path.addArc(center: point(17, 5), radius: 2 * scale, startAngle: .degrees(-90), endAngle: .zero, clockwise: false)
            path.addArc(center: point(18, 20), radius: scale, startAngle: .zero, endAngle: .degrees(120), clockwise: false)
            path.addArc(center: point(12, 20), radius: 2 * scale, startAngle: .degrees(-60), endAngle: .degrees(-120), clockwise: true)
            path.addArc(center: point(6, 20), radius: scale, startAngle: .degrees(60), endAngle: .degrees(180), clockwise: false)
            path.addArc(center: point(7, 5), radius: 2 * scale, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
            path.closeSubpath()
            context.stroke(path, with: .foreground, style: StrokeStyle(
                lineWidth: lineWidth * scale,
                lineCap: .round,
                lineJoin: .round,
                dash: [3.2 * scale, 3.4 * scale]
            ))
        }
        .accessibilityHidden(true)
    }
}
