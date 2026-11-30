import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import RogaUI

/// The About window: its house's moves, where the house stands on the stage,
/// and where the links go (decision 130).
@MainActor
@Suite struct AboutWindowTests {
    nonisolated static let moves: [AboutHouseMove] = [.shuffle, .turn]

    /// A moment every sixtieth of a second until the move is over.
    func moments(_ move: AboutHouseMove, facing: Double) -> [AboutHouseMoment] {
        stride(from: 0, through: move.duration, by: 1.0 / 60).map { move.moment(at: $0, facing: facing) }
    }

    func points(_ pose: HousePose) -> [CGPoint] {
        pose.rearLeg.points + pose.frontLeg.points
    }

    /// Whether two poses are the same to within `tolerance` of the mark's
    /// units at every joint and toe.
    func isClose(_ a: HousePose, _ b: HousePose, within tolerance: CGFloat = 0.01) -> Bool {
        let joints = zip(points(a), points(b)).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) <= tolerance }
        let body = zip([a.body.place(HouseRig.rearHip), a.body.place(CGPoint(x: 806, y: 190))], [b.body.place(HouseRig.rearHip), b.body.place(CGPoint(x: 806, y: 190))])
            .allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) <= tolerance }
        return joints && body
    }

    @Test(arguments: moves, [1.0, -1.0])
    func eachMoveStartsAndEndsInTheMarksStride(_ move: AboutHouseMove, _ facing: Double) {
        let first = move.moment(at: 0, facing: facing)
        #expect(isClose(first.pose, .mark))
        #expect(first.facing == facing)
        #expect(first.lift == 0)
        #expect(first.squash == 1)
        // It's nearly standing a frame before the end, so the end doesn't jump.
        let nearlyOver = move.moment(at: move.duration - 1.0 / 60, facing: facing)
        #expect(isClose(nearlyOver.pose, .mark, within: 2))
        #expect(nearlyOver.lift == 0)
        #expect(move.moment(at: move.duration, facing: facing) == .standing(facing: move.facing(after: facing)))
    }

    @Test func onlyTheTurnTurnsItAround() {
        #expect(AboutHouseMove.turn.facing(after: 1) == -1)
        #expect(AboutHouseMove.turn.facing(after: -1) == 1)
        #expect(AboutHouseMove.shuffle.facing(after: 1) == 1)
        #expect(moments(.shuffle, facing: 1).allSatisfy { $0.facing == 1 && $0.lift == 0 })
    }

    @Test(arguments: [1.0, -1.0])
    func itTurnsInTheAir(_ facing: Double) {
        let moments = moments(.turn, facing: facing)
        // Whenever it's partway round, it's off the ground.
        for moment in moments where abs(moment.facing) < 0.95 {
            #expect(moment.lift > 0)
        }
        #expect(moments.contains { $0.lift > AboutHouseMove.hopHeight * 0.99 })
        #expect(moments.contains { abs($0.facing) < 0.05 })
        // It never turns back the way it came.
        var previous = facing
        for moment in moments {
            #expect(moment.facing * facing <= previous * facing + 1e-9)
            previous = moment.facing
        }
    }

    @Test(arguments: moves)
    func itsFeetNeverGoThroughTheGround(_ move: AboutHouseMove) {
        for moment in moments(move, facing: 1) {
            for point in points(moment.pose) {
                #expect(point.y + HouseRig.toeWidth / 2 - moment.lift <= HouseRig.floor + 0.5)
            }
        }
    }

    @Test(arguments: moves, [1.0, -1.0])
    func itStaysOnTheStage(_ move: AboutHouseMove, _ facing: Double) {
        let stage = CGRect(origin: .zero, size: AboutScene.size)
        for moment in moments(move, facing: facing) {
            let transform = AboutScene.transform(for: moment)
            let body = HouseOutline.body.applying(moment.pose.body.transform).boundingRect.applying(transform)
            #expect(stage.contains(body))
            for point in points(moment.pose) {
                let placed = point.applying(transform)
                let reach = HouseRig.legWidth / 2 * AboutScene.scale
                #expect(stage.contains(CGRect(x: placed.x - reach, y: placed.y - reach, width: reach * 2, height: reach * 2)))
            }
        }
    }

    @Test(arguments: [1.0, -1.0])
    func aClickAnywhereOnTheStandingHouseTurnsIt(_ facing: Double) {
        let moment = AboutHouseMoment.standing(facing: facing)
        let body = HouseOutline.body.boundingRect.applying(AboutScene.transform(for: moment))
        #expect(AboutScene.houseTarget.contains(body))
    }

    @Test func itStandsOnTheNearHill() {
        // The near hill's top edge, under the house's feet.
        let hill = AboutScene.hills[2]
        let middle = CGPoint(x: hill.middle.x * AboutScene.size.width, y: hill.middle.y * AboutScene.size.height)
        let radii = CGSize(width: hill.radii.width * AboutScene.size.width, height: hill.radii.height * AboutScene.size.height)
        let across = (AboutScene.foot.x - middle.x) / radii.width
        let ground = middle.y - radii.height * (1 - across * across).squareRoot()
        #expect(abs(ground - AboutScene.foot.y) < 4)
    }

    @Test func aReleaseLinksToItsNotesAndADevelopmentBuildToEveryRelease() {
        #expect(AboutLinks.version(info: ["CFBundleShortVersionString": "0.0.12"]) == "0.0.12")
        #expect(AboutLinks.version(info: ["CFBundleShortVersionString": "0.0.0"]) == nil)
        #expect(AboutLinks.version(info: nil) == nil)
        #expect(AboutLinks.releaseNotes(for: "0.0.12").absoluteString == "https://github.com/tmarkovski/roga/releases/tag/v0.0.12")
        #expect(AboutLinks.releaseNotes(for: nil).absoluteString == "https://github.com/tmarkovski/roga/releases")
    }

    @Test func itsInBetaUntilOnePointOh() {
        #expect(AboutLinks.isBeta("0.0.12"))
        #expect(AboutLinks.isBeta(nil))
        #expect(!AboutLinks.isBeta("1.0.0"))
        #expect(!AboutLinks.isBeta("2.3"))
    }

    @Test func checkForUpdatesAsksSparkle() {
        let updates = Updates()
        let sparkle = GeneralPageTests.FakeSparkle()
        updates.controls = sparkle
        updates.checkForUpdates()
        #expect(sparkle.asked == ["check"])
    }
}
