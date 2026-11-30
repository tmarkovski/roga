import CoreGraphics
import Foundation

/// What the house in the About window does now and then, and when it's
/// clicked: a shuffle on the spot, or a hop that turns it around in the air,
/// the way the hut in the tale turns its back to the forest and its front to
/// whoever asks (decision 130). Each move starts and ends in the stride the
/// mark is drawn in.
nonisolated enum AboutHouseMove: Equatable, Sendable {
    case shuffle
    case turn

    var duration: TimeInterval {
        switch self {
        case .shuffle: 1.4
        case .turn: 1.5
        }
    }

    /// Which way the house faces once the move is over, for one that faced
    /// `facing` when it started.
    func facing(after facing: Double) -> Double {
        self == .turn ? -facing : facing
    }

    /// The house this long into the move, for one that faced `facing` when it
    /// started.
    func moment(at elapsed: TimeInterval, facing: Double) -> AboutHouseMoment {
        guard elapsed < duration else { return .standing(facing: self.facing(after: facing)) }
        let share = max(0, elapsed) / duration
        switch self {
        case .shuffle: return Self.shuffle(at: share, facing: facing)
        case .turn: return Self.turn(at: share, facing: facing)
        }
    }

    // MARK: The turn

    /// When the house leaves the ground and when it lands, as shares of the
    /// turn. It crouches before it leaves and sinks onto its feet after.
    static let takeoff = 0.22
    static let landing = 0.7
    /// How high its feet go, in the mark's coordinates.
    static let hopHeight: CGFloat = 170
    /// How much shorter it is at the bottom of its landing.
    static let landingSquash: CGFloat = 0.07

    private static func turn(at share: Double, facing: Double) -> AboutHouseMoment {
        if share < takeoff {
            let pose = HousePose.mark.mixed(with: crouch, by: Tween.smooth(share / takeoff))
            return AboutHouseMoment(pose: pose, facing: facing)
        }
        if share < landing {
            // It turns while it's in the air, edge on at the top of the hop.
            let air = (share - takeoff) / (landing - takeoff)
            return AboutHouseMoment(
                pose: crouch.mixed(with: tuck, by: Tween.arc(air)),
                facing: facing * cos(.pi * Tween.smooth(air)),
                lift: hopHeight * Tween.arc(air)
            )
        }
        let after = (share - landing) / (1 - landing)
        return AboutHouseMoment(
            pose: crouch.mixed(with: .mark, by: Tween.smooth(after)),
            facing: -facing,
            squash: 1 - landingSquash * Tween.arc(min(1, after * 2.2))
        )
    }

    /// Both feet on the ground and the body sunk onto them, ready to spring.
    static let crouch: HousePose = {
        let body = HouseBody(lean: -2, offset: CGVector(dx: 0, dy: 40))
        return HousePose(
            body: body,
            rearLeg: HouseLeg(hip: body.place(HouseRig.rearHip), foot: HouseFoot(x: 470, pitch: 0), length: 250, fold: 0.22),
            frontLeg: HouseLeg(hip: body.place(HouseRig.frontHip), foot: HouseFoot(x: 742, pitch: 0), length: 240, fold: 0.22)
        )
    }()

    /// In the air, with both feet drawn up and their toes curled.
    static let tuck: HousePose = {
        let body = HouseBody(lean: 5, offset: CGVector(dx: 0, dy: -6))
        return HousePose(
            body: body,
            rearLeg: HouseLeg(hip: body.place(HouseRig.rearHip), foot: HouseFoot(x: 505, lift: 64, pitch: 24, curl: 1), length: 250, fold: 0.3),
            frontLeg: HouseLeg(hip: body.place(HouseRig.frontHip), foot: HouseFoot(x: 705, lift: 64, pitch: 24, curl: 1), length: 240, fold: 0.3)
        )
    }()

    // MARK: The shuffle

    /// How far it rocks each way at most, in degrees, which is as far as the
    /// waddle goes.
    static let shuffleSwing = 7.0

    /// Rocking forward over its toes and back, twice each way, growing and
    /// dying away, the way setup's house rocks when it stops.
    private static func shuffle(at share: Double, facing: Double) -> AboutHouseMoment {
        let rock = sin(2 * .pi * 2 * share) * Tween.arc(share)
        return AboutHouseMoment(pose: SetupHouseTrip.tipped(shuffleSwing * rock), facing: facing)
    }
}

/// The About window's house at one moment.
nonisolated struct AboutHouseMoment: Equatable, Sendable {
    var pose: HousePose
    /// Which way it faces: 1 the way the mark does, -1 the other way, and in
    /// between while it turns.
    var facing: Double
    /// How far it's off the ground, in the mark's coordinates.
    var lift: CGFloat = 0
    /// How tall it is against how tall it stands, a little less as it lands.
    var squash: CGFloat = 1

    static func standing(facing: Double) -> Self {
        AboutHouseMoment(pose: .mark, facing: facing)
    }
}
