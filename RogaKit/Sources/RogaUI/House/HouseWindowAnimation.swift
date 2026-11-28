import CoreGraphics
import Foundation
import SwiftUI

/// A looping busy animation made from the four panes of the Roga mark.
public nonisolated enum HouseWindowAnimation: String, CaseIterable, Identifiable, Sendable {
    case windowChase
    case shutterFlip
    case sashShift
    case lanternSweep
    case doubleTap
    case stackAndDeal
    case carouselOrbit
    case hearthBreath
    case slidingPuzzle
    case swingCasement
    case pendulumRock
    case morseSignal

    public static let logoRotation = Angle.degrees(11)

    /// Picks an animation deterministically from `repositoryName` and the
    /// calendar day of `date` (ignoring the time of day), so each repository
    /// shows one animation throughout the day and gets a fresh selection on
    /// another day, regardless of app launches.
    public static func forRepository(
        _ repositoryName: String,
        on date: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Self {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        let key = "\(repositoryName)\u{0}\(day.year ?? 0)-\(day.month ?? 0)-\(day.day ?? 0)"
        let index = Int(stableHash(key) % UInt64(allCases.count))
        return allCases[index]
    }

    /// FNV-1a 64-bit with a SplitMix64 finalizer: deterministic across
    /// launches (unlike Swift's `Hasher`) and well-distributed across nearby
    /// dates and repository names.
    private static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        hash ^= hash >> 30
        hash &*= 0xBF58_476D_1CE4_E5B9
        hash ^= hash >> 27
        hash &*= 0x94D0_49BB_1331_11EB
        hash ^= hash >> 31
        return hash
    }

    public var id: Self { self }

    public var title: String {
        switch self {
        case .windowChase: "Window Chase"
        case .shutterFlip: "Shutter Flip"
        case .sashShift: "Sash Shift"
        case .lanternSweep: "Lantern Sweep"
        case .doubleTap: "Double Tap"
        case .stackAndDeal: "Stack and Deal"
        case .carouselOrbit: "Carousel Orbit"
        case .hearthBreath: "Hearth Breath"
        case .slidingPuzzle: "Sliding Puzzle"
        case .swingCasement: "Swing Casement"
        case .pendulumRock: "Pendulum Rock"
        case .morseSignal: "Morse Signal"
        }
    }

    var duration: TimeInterval {
        switch self {
        case .windowChase: 1.60
        case .shutterFlip: 1.90
        case .sashShift, .doubleTap, .swingCasement: 2.20
        case .lanternSweep, .carouselOrbit: 2.80
        case .stackAndDeal: 2.45
        case .hearthBreath: 2.60
        case .slidingPuzzle: 2.50
        case .pendulumRock: 1.75
        case .morseSignal: 2.40
        }
    }

    /// A readable, stationary frame for Reduce Motion.
    var stillTime: TimeInterval {
        switch self {
        case .windowChase: 0.042
        case .shutterFlip: 0.151
        case .sashShift: 0.55
        case .lanternSweep: 0.13
        case .doubleTap: 0
        case .stackAndDeal: 1.90
        case .carouselOrbit: 0.34
        case .hearthBreath: 1.05
        case .slidingPuzzle: 0.72
        case .swingCasement: 0.48
        case .pendulumRock: 0.42
        case .morseSignal: 0.92
        }
    }

    struct PanePose: Equatable, Sendable {
        var offset = CGPoint.zero
        var turn = 0.0
        var scale = 1.0
        var shutterWidth = 1.0
        var skewY = 0.0
        var hingeOffset = 0.0
        var opacity = 1.0
        /// 0 is the resting orange, 0.5 is warm orange, and 1 is lit.
        var warmth = 0.0
        var glow = 0.0

        func transform(around center: CGPoint) -> CGAffineTransform {
            let tilt = HouseWindowAnimation.logoRotation.radians
            return CGAffineTransform(translationX: -center.x, y: -center.y)
                .concatenating(CGAffineTransform(rotationAngle: -tilt))
                .concatenating(CGAffineTransform(translationX: -hingeOffset, y: 0))
                .concatenating(CGAffineTransform(scaleX: scale * shutterWidth, y: scale))
                .concatenating(CGAffineTransform(a: 1, b: skewY, c: 0, d: 1, tx: 0, ty: 0))
                .concatenating(CGAffineTransform(translationX: hingeOffset, y: 0))
                .concatenating(CGAffineTransform(rotationAngle: tilt + turn * .pi / 180))
                .concatenating(CGAffineTransform(translationX: center.x + offset.x, y: center.y + offset.y))
        }

        func mixed(with end: Self, by amount: Double) -> Self {
            Self(
                offset: Tween.mix(offset, end.offset, amount),
                turn: Tween.mix(turn, end.turn, amount),
                scale: Tween.mix(scale, end.scale, amount),
                shutterWidth: Tween.mix(shutterWidth, end.shutterWidth, amount),
                skewY: Tween.mix(skewY, end.skewY, amount),
                hingeOffset: Tween.mix(hingeOffset, end.hingeOffset, amount),
                opacity: Tween.mix(opacity, end.opacity, amount),
                warmth: Tween.mix(warmth, end.warmth, amount),
                glow: Tween.mix(glow, end.glow, amount)
            )
        }
    }

    func pose(of pane: HouseOutline.Pane, at time: TimeInterval) -> PanePose {
        switch self {
        case .carouselOrbit: return Self.carouselPose(of: pane, at: time, duration: duration)
        case .hearthBreath: return Self.hearthPose(of: pane, at: time, duration: duration)
        case .pendulumRock: return Self.pendulumPose(of: pane, at: time, duration: duration)
        default: break
        }
        let tracks: [Track]? = switch self {
        case .windowChase: Self.chase
        case .shutterFlip: Self.shutter
        case .sashShift: Self.sash
        case .lanternSweep: nil
        case .doubleTap: Self.tap
        case .stackAndDeal: Self.stack
        case .slidingPuzzle: Self.puzzle
        case .swingCasement: Self.casement
        case .morseSignal: Self.morse
        case .carouselOrbit, .hearthBreath, .pendulumRock: nil
        }
        guard let tracks else { return PanePose() }
        let track = tracks[pane.rawValue]
        let phase = Self.phase(at: time + track.lead, duration: duration)
        return track.pose(at: phase)
    }

    /// How far the band of light has traveled, in the mark's coordinates.
    func beamTravel(at time: TimeInterval) -> Double? {
        guard self == .lanternSweep else { return nil }
        let phase = Self.phase(at: time + 0.64, duration: duration)
        switch phase {
        case 0.09 ..< 0.46: return 204 * UnitCurve.easeInOut.value(at: (phase - 0.09) / 0.37)
        case 0.46 ..< 0.55: return 204
        case 0.55 ..< 0.92: return 204 * (1 - UnitCurve.easeInOut.value(at: (phase - 0.55) / 0.37))
        default: return 0
        }
    }

    private static func phase(at time: TimeInterval, duration: TimeInterval) -> Double {
        let cycles = time / duration
        return cycles - cycles.rounded(.down)
    }

    private struct Track: Sendable {
        var lead: TimeInterval
        var curve: UnitCurve = .easeInOut
        var keyframes: [(phase: Double, pose: PanePose)]

        func pose(at phase: Double) -> PanePose {
            var start = keyframes[0]
            for end in keyframes.dropFirst() {
                if phase < end.phase {
                    let progress = (phase - start.phase) / (end.phase - start.phase)
                    return start.pose.mixed(with: end.pose, by: curve.value(at: progress))
                }
                start = end
            }
            return start.pose
        }
    }

    private static let rest = PanePose()

    // Pane tracks are in clockwise order from the top left.
    private static let chase = [0.23, 1.43, 1.03, 0.63].map { lead in
        Track(lead: lead, keyframes: [
            (0, rest), (0.17, PanePose(warmth: 1, glow: 15)),
            (0.33, PanePose(warmth: 0.5, glow: 6)), (0.56, rest), (1, rest),
        ])
    }

    private static let shutter = [0.40, 0.24, 1.19, 1.35].map { lead in
        Track(lead: lead, keyframes: [
            (0, rest), (0.15, PanePose(shutterWidth: 0.10, warmth: 0.5)),
            (0.29, PanePose(warmth: 1, glow: 11)), (0.58, rest), (1, rest),
        ])
    }

    private static let sash = HouseOutline.Pane.allCases.map { pane in
        let upper = pane == .topLeft || pane == .topRight
        let left = pane == .topLeft || pane == .bottomLeft
        let row = PanePose(offset: upper ? CGPoint(x: -27, y: -5) : CGPoint(x: 27, y: 5))
        let column = PanePose(offset: left ? CGPoint(x: 4, y: -24) : CGPoint(x: -4, y: 24))
        let aligned = PanePose(warmth: 0.5)
        return Track(
            lead: 0.31,
            curve: .bezier(startControlPoint: UnitPoint(x: 0.44, y: 0.06), endControlPoint: UnitPoint(x: 0.25, y: 1)),
            keyframes: [
                (0, rest), (0.17, row), (0.24, row), (0.38, aligned), (0.44, aligned),
                (0.61, column), (0.68, column), (0.83, aligned), (0.89, aligned), (1, rest),
            ]
        )
    }

    private static let tap = [0.22, 1.32, 0.22, 1.32].map { lead in
        Track(lead: lead, keyframes: [
            (0, rest), (0.10, PanePose(offset: CGPoint(x: 0, y: -7), scale: 1.12, warmth: 1, glow: 9)),
            (0.17, rest), (0.23, PanePose(offset: CGPoint(x: 0, y: -4), scale: 1.08, warmth: 0.5, glow: 5)),
            (0.30, rest), (1, rest),
        ])
    }

    private static let stack = [
        stackTrack(x: 20, y: 31, turn: 24, warmth: 0, lead: 0.30),
        stackTrack(x: -43, y: 20, turn: 29, warmth: 0.5, lead: 0.38),
        stackTrack(x: -23, y: -35, turn: 36, warmth: 0.71, lead: 0.46),
        stackTrack(x: 40, y: -14, turn: 41, warmth: 1, glow: 7, lead: 0.54),
    ]

    private static func stackTrack(
        x: Double, y: Double, turn: Double, warmth: Double, glow: Double = 0, lead: TimeInterval
    ) -> Track {
        let stacked = PanePose(offset: CGPoint(x: x, y: y), turn: turn, scale: 0.82, warmth: warmth, glow: glow)
        let dealt = PanePose(offset: CGPoint(x: x * -0.12, y: y * -0.12), turn: -4, warmth: 0.5)
        return Track(
            lead: lead,
            curve: .bezier(startControlPoint: UnitPoint(x: 0.49, y: 0.02), endControlPoint: UnitPoint(x: 0.25, y: 1)),
            keyframes: [(0, rest), (0.14, rest), (0.43, stacked), (0.56, stacked), (0.76, dealt), (0.85, rest), (1, rest)]
        )
    }

    private static let windowCenter = CGPoint(x: 638, y: 368)
    private static let paneCenters = HouseOutline.Pane.allCases.map { pane in
        let bounds = pane.path.boundingRect
        return CGPoint(x: bounds.midX, y: bounds.midY)
    }

    /// Turns an offset in the upright window's axes into the mark's tilted coordinates.
    private static func markOffset(x: Double, y: Double) -> CGPoint {
        let tilt = logoRotation.radians
        let c = cos(tilt)
        let s = sin(tilt)
        return CGPoint(x: x * c - y * s, y: x * s + y * c)
    }

    private static func easeInOutCubic(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// Each pane steps clockwise around all four seats, bowing slightly outward
    /// along each quarter-turn and warming as it crosses the top.
    private static func carouselPose(of pane: HouseOutline.Pane, at time: TimeInterval, duration: TimeInterval) -> PanePose {
        let stepFloat = phase(at: time, duration: duration) * 4
        let step = Int(stepFloat)
        let local = stepFloat - Double(step)
        let move = local < 0.64 ? easeInOutCubic(local / 0.64) : 1

        let index = pane.rawValue
        let fromSeat = (index + step) % 4
        let toSeat = (index + step + 1) % 4
        let home = paneCenters[index]
        let start = paneCenters[fromSeat]
        let end = paneCenters[toSeat]

        let midX = (start.x + end.x) / 2 - windowCenter.x
        let midY = (start.y + end.y) / 2 - windowCenter.y
        let midLength = max(hypot(midX, midY), 1)
        let arc = sin(move * .pi) * 14

        let x = Tween.mix(start.x, end.x, move) + (midX / midLength) * arc
        let y = Tween.mix(start.y, end.y, move) + (midY / midLength) * arc
        let travelArc = local < 0.64 ? sin((local / 0.64) * .pi) : 0
        let topGlow = (fromSeat == 0 ? 1.0 : 0.0) * travelArc
        let travelWarm = travelArc * 0.42

        return PanePose(
            offset: CGPoint(x: x - home.x, y: y - home.y),
            turn: sin(move * .pi) * 14,
            scale: 1 - sin(move * .pi) * 0.08,
            warmth: min(1, travelWarm + topGlow * 0.62),
            glow: topGlow * 12
        )
    }

    /// All four panes breathe gently outward from the center mullion with
    /// diagonal pairs offset and a subtle ember shimmer at peak warmth.
    private static func hearthPose(of pane: HouseOutline.Pane, at time: TimeInterval, duration: TimeInterval) -> PanePose {
        let index = pane.rawValue
        let lead = (pane == .topLeft || pane == .bottomRight) ? 0.0 : 0.13 * duration
        let p = phase(at: time + lead, duration: duration)
        let breath: Double = switch p {
        case ..<0.46: UnitCurve.easeInOut.value(at: p / 0.46)
        case ..<0.54: 1
        default: 1 - UnitCurve.easeInOut.value(at: (p - 0.54) / 0.46)
        }

        let center = paneCenters[index]
        let vx = center.x - windowCenter.x
        let vy = center.y - windowCenter.y
        let length = max(hypot(vx, vy), 1)
        let push = breath * 10.5
        let flicker = 0.5 + 0.5 * sin(p * .pi * 6 + Double(index) * 1.4)

        return PanePose(
            offset: CGPoint(x: (vx / length) * push, y: (vy / length) * push),
            scale: 1 + breath * 0.075,
            warmth: breath * (0.78 + 0.22 * flicker),
            glow: breath * 13
        )
    }

    /// Bottom-right tucks away to open a gap, the other three slide crisply into
    /// the open slot in turn, and then unwind back home.
    private static let puzzle: [Track] = {
        let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.42, y: 0.02), endControlPoint: UnitPoint(x: 0.22, y: 1))
        let shift = { (from: HouseOutline.Pane, to: HouseOutline.Pane) -> CGPoint in
            let a = paneCenters[from.rawValue]
            let b = paneCenters[to.rawValue]
            return CGPoint(x: b.x - a.x, y: b.y - a.y)
        }

        let topLeftMoved = PanePose(offset: shift(.topLeft, .topRight), warmth: 0.8)
        let topRightMoved = PanePose(offset: shift(.topRight, .bottomRight), warmth: 0.55)
        let bottomLeftMoved = PanePose(offset: shift(.bottomLeft, .topLeft), warmth: 1, glow: 11)

        return [
            // topLeft
            Track(lead: 0, curve: curve, keyframes: [
                (0, rest), (0.22, rest),
                (0.36, PanePose(offset: topLeftMoved.offset, warmth: 1, glow: 10)),
                (0.54, topLeftMoved), (0.68, PanePose(warmth: 0.5)), (0.78, rest), (1, rest),
            ]),
            // topRight
            Track(lead: 0, curve: curve, keyframes: [
                (0, rest), (0.10, rest),
                (0.24, PanePose(offset: topRightMoved.offset, warmth: 0.85, glow: 7)),
                (0.66, topRightMoved), (0.80, PanePose(warmth: 0.45)), (0.88, rest), (1, rest),
            ]),
            // bottomRight
            Track(lead: 0, keyframes: [
                (0, rest),
                (0.10, PanePose(scale: 0.12, opacity: 0, warmth: 0.5)),
                (0.80, PanePose(scale: 0.12, opacity: 0, warmth: 1)),
                (0.92, PanePose(scale: 1.08, opacity: 1, warmth: 1, glow: 9)),
                (1, rest),
            ]),
            // bottomLeft
            Track(lead: 0, curve: curve, keyframes: [
                (0, rest), (0.34, rest), (0.46, bottomLeftMoved),
                (0.54, PanePose(offset: bottomLeftMoved.offset, warmth: 0.7, glow: 6)),
                (0.64, PanePose(warmth: 0.3)), (0.72, rest), (1, rest),
            ]),
        ]
    }()

    /// Left panes hinge on their left edge and right panes on their right edge,
    /// swinging open in perspective to spill warm light.
    private static let casement: [Track] = {
        let leads = [0.00, 0.08, 0.34, 0.26]
        let curve = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.65, y: 0), endControlPoint: UnitPoint(x: 0.35, y: 1))
        return HouseOutline.Pane.allCases.map { pane in
            let isLeft = pane == .topLeft || pane == .bottomLeft
            let hinge = isLeft ? -29.0 : 29.0
            let skew = isLeft ? -0.24 : 0.24
            let closed = PanePose(hingeOffset: hinge)
            let open = PanePose(shutterWidth: 0.26, skewY: skew, hingeOffset: hinge, warmth: 1, glow: 13)
            let ajar = PanePose(shutterWidth: 0.72, skewY: skew * 0.4, hingeOffset: hinge, warmth: 0.55, glow: 5)
            return Track(lead: leads[pane.rawValue] * 2.20, curve: curve, keyframes: [
                (0, closed), (0.20, open), (0.32, open), (0.48, ajar), (0.62, closed), (1, closed),
            ])
        }
    }()

    /// All four panes sway together like lanterns inside the striding house,
    /// with the top pair leading the bottom pair.
    private static func pendulumPose(of pane: HouseOutline.Pane, at time: TimeInterval, duration: TimeInterval) -> PanePose {
        let isTop = pane == .topLeft || pane == .topRight
        let isRight = pane == .topRight || pane == .bottomRight
        let p = phase(at: time + (isTop ? 0 : -0.10), duration: duration)
        let theta = p * .pi * 2
        let sway = sin(theta)
        let bob = abs(cos(theta))
        let sideLit = min(max(isRight ? sway : -sway, 0), 1)

        return PanePose(
            offset: markOffset(x: sway * (isTop ? 13 : 9), y: -bob * 8 + 4),
            turn: sway * 13,
            scale: 1 + sideLit * 0.06,
            warmth: sideLit * 0.88,
            glow: sideLit * 10
        )
    }

    /// An asymmetric dot-dot-dash rhythm of warm light taps across the panes.
    private static let morse: [Track] = {
        let tap = { (warmth: Double, lift: Double, glow: Double) in
            PanePose(offset: markOffset(x: 0, y: -lift), scale: 1 + lift * 0.015, warmth: warmth, glow: glow)
        }
        return [
            // topLeft: quick double dot
            Track(lead: 0, keyframes: [
                (0, rest), (0.07, tap(1, 6, 9)), (0.14, rest), (0.21, tap(1, 6, 9)), (0.29, rest), (1, rest),
            ]),
            // topRight: sustained warm dash
            Track(lead: 0, keyframes: [
                (0, rest), (0.26, rest), (0.35, tap(1, 5, 10)), (0.50, tap(0.85, 4, 8)), (0.59, rest), (1, rest),
            ]),
            // bottomRight: warm finishing beat
            Track(lead: 0, keyframes: [
                (0, rest), (0.70, rest), (0.79, tap(1, 6, 10)), (0.88, tap(0.6, 3, 6)), (0.97, rest), (1, rest),
            ]),
            // bottomLeft: crisp dot
            Track(lead: 0, keyframes: [
                (0, rest), (0.56, rest), (0.65, tap(0.95, 5, 9)), (0.74, rest), (1, rest),
            ]),
        ]
    }()
}
