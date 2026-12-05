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

/// A remote's cloud in SwiftUI, filled or outlined, as wide as the frame it's
/// given, with lines as thick as `Icon.remote`'s at the same size.
public struct CloudMark: View {
    public var isFilled: Bool
    /// How thick its line is in Lucide's 24-point box. A cloud drawn small
    /// needs a heavier line to read, as a symbol drawn small does.
    public var lineWidth: Double

    public init(isFilled: Bool, lineWidth: Double = Cloud.lineWidth) {
        self.isFilled = isFilled
        self.lineWidth = lineWidth
    }

    public var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let rect = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
            let path = Path(Cloud.path(in: rect))
            let width = lineWidth * side / 24
            if isFilled { context.fill(path, with: .foreground) }
            context.stroke(path, with: .foreground, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
