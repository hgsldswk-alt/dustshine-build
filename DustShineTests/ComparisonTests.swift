import CoreGraphics
import Foundation
import XCTest
@testable import DustShine

final class ComparisonTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    func testStaticPicturesMatchTheTwoEndStates() {
        for clean in [false, true] {
            let sweep = ComparisonSweep(clean: clean)
            XCTAssertFalse(sweep.moving)
            let pose = ComparisonPose(progress: sweep.progress(at: start))
            XCTAssertEqual(pose.cloth.x, clean ? 0.79 : 0.64, accuracy: 0.0001)
            XCTAssertEqual(pose.cloth.y, 0.80, accuracy: 0.0001)
            XCTAssertEqual(pose.tilt, 0)
            XCTAssertEqual(pose.remainingDust, clean ? 0 : 1)
            XCTAssertEqual(pose.glints, clean ? 1 : 0)
        }
    }

    func testClothAndMaskMoveTogetherBeforeGlintsArrive() {
        let sweep = ComparisonSweep(clean: false).changing(to: true, at: start, reduceMotion: false)
        func pose(_ fraction: Double) -> ComparisonPose {
            let time = start.addingTimeInterval(ComparisonSweep.duration * fraction)
            return ComparisonPose(progress: sweep.progress(at: time))
        }

        let middle = pose(0.5)
        XCTAssertGreaterThan(middle.cloth.x, pose(0).cloth.x)
        XCTAssertLessThan(middle.cloth.x, pose(1).cloth.x)
        XCTAssertLessThan(middle.cloth.y, pose(0).cloth.y)
        XCTAssertLessThan(middle.tilt, 0)
        XCTAssertGreaterThan(middle.remainingDust, 0)
        XCTAssertLessThan(middle.remainingDust, pose(0).remainingDust)
        XCTAssertEqual(middle.glints, 0)

        let settling = pose(0.85)
        XCTAssertGreaterThan(settling.cloth.y, middle.cloth.y)
        XCTAssertEqual(settling.remainingDust, 0)
        XCTAssertGreaterThan(settling.glints, 0)
        XCTAssertLessThan(settling.glints, pose(1).glints)
        XCTAssertEqual(pose(-1).cloth, pose(0).cloth)
        XCTAssertEqual(pose(2).cloth, pose(1).cloth)
    }

    func testUndoReversesFromTheCurrentFrame() {
        let forward = ComparisonSweep(clean: false).changing(to: true, at: start, reduceMotion: false)
        let turn = start.addingTimeInterval(ComparisonSweep.duration * 0.4)
        let reverse = forward.changing(to: false, at: turn, reduceMotion: false)
        XCTAssertEqual(reverse.progress(at: turn), forward.progress(at: turn))
        XCTAssertEqual(reverse.progress(at: turn.addingTimeInterval(ComparisonSweep.duration * 0.2)),
                       0.2, accuracy: 0.0001)
        XCTAssertEqual(reverse.progress(at: turn.addingTimeInterval(ComparisonSweep.duration)), 0)
    }

    func testReduceMotionSettlesImmediatelyEvenMidSweep() {
        let forward = ComparisonSweep(clean: false).changing(to: true, at: start, reduceMotion: false)
        let now = start.addingTimeInterval(ComparisonSweep.duration / 2)
        for clean in [false, true] {
            let settled = forward.changing(to: clean, at: now, reduceMotion: true)
            XCTAssertFalse(settled.moving)
            XCTAssertEqual(settled.progress(at: now), clean ? 1 : 0)
        }
    }
}
