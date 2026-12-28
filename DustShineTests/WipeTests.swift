import XCTest
import CoreGraphics
@testable import DustShine

final class WipeTests: XCTestCase {
    func testReducedMotionWaitsOnlyForAnInitialPersonChoice() {
        XCTAssertEqual(BrushMotion.startDelay(reduceMotion: true, hasAttribution: false, from: .parked), .zero)
        XCTAssertEqual(BrushMotion.startDelay(reduceMotion: true, hasAttribution: true, from: .parked), .seconds(3))
        let moving = BrushMotion.automatic(frame: 12, from: .parked).pose
        XCTAssertEqual(BrushMotion.startDelay(reduceMotion: true, hasAttribution: true, from: moving), .zero)
        XCTAssertEqual(BrushMotion.startDelay(reduceMotion: false, hasAttribution: false, from: .parked),
                       .milliseconds(340))
    }

    func testFlightLiftsBeforeMovingAndLeavesNoTrace() {
        let start = ClothPose.parked
        func frame(_ index: Int) -> BrushMotion.Frame {
            BrushMotion.automatic(frame: index, from: start)
        }
        XCTAssertEqual(frame(0).pose, start)
        let lifted = frame(4).pose
        XCTAssertEqual(lifted.point, start.point)
        XCTAssertGreaterThan(lifted.lift, 0)
        XCTAssertLessThan(lifted.tilt, 0)

        let middle = frame(BrushMotion.approachFrames / 2).pose
        let landing = frame(BrushMotion.approachFrames)
        XCTAssertGreaterThan(middle.lift, lifted.lift)
        XCTAssertLessThan(middle.point.x, start.point.x)
        XCTAssertGreaterThan(middle.point.x, landing.pose.point.x)
        XCTAssertLessThan(middle.point.y, start.point.y)
        XCTAssertGreaterThan(middle.point.y, landing.pose.point.y)
        XCTAssertTrue(landing.wiping)
        XCTAssertEqual(landing.pose.lift, 0)
        XCTAssertEqual(landing.pose.point.y, 0.1, accuracy: 0.0001)
        for tick in 0..<BrushMotion.approachFrames {
            XCTAssertFalse(frame(tick).wiping)
        }
        XCTAssertEqual(BrushMotion.automatic(frame: 0, from: middle).pose, middle)
    }

    func testTurnsRoundBothEdgesAndReachCompletionThreshold() {
        var trace = WipeTrace()
        let first = BrushMotion.approachFrames
        let stride = BrushMotion.passFrames + BrushMotion.turnFrames
        func pose(_ index: Int) -> ClothPose {
            BrushMotion.automatic(frame: index, from: .parked).pose
        }
        for row in 0..<(BrushMotion.rows - 1) {
            let end = first + row * stride + BrushMotion.passFrames
            let before = pose(end)
            let turn = pose(end + BrushMotion.turnFrames / 2)
            let after = pose(end + BrushMotion.turnFrames)
            XCTAssertEqual(before.point.x, after.point.x, accuracy: 0.0001)
            XCTAssertEqual(after.point.y - before.point.y, 0.2, accuracy: 0.0001)
            XCTAssertGreaterThan(turn.point.y, before.point.y)
            XCTAssertLessThan(turn.point.y, after.point.y)
            if row.isMultiple(of: 2) {
                XCTAssertGreaterThan(turn.point.x, before.point.x)
            } else {
                XCTAssertLessThan(turn.point.x, before.point.x)
            }
            XCTAssertEqual(before.tilt, -after.tilt)
        }
        var previous = pose(first).point
        for tick in first...BrushMotion.lastFrame {
            let frame = BrushMotion.automatic(frame: tick, from: .parked)
            XCTAssertTrue(frame.wiping)
            let point = frame.pose.point
            XCTAssertLessThan(abs(point.y - previous.y), 0.04)
            XCTAssertLessThan(abs(point.x - previous.x), 0.07)
            trace.drag(to: point)
            previous = point
            if tick == first + 3 * stride { XCTAssertFalse(trace.ready) }
            if tick == first + 4 * stride { XCTAssertTrue(trace.ready) }
        }
        XCTAssertTrue(trace.ready)
    }

    func testReleaseKeepsTheClothButDisconnectsTheStroke() {
        var trace = WipeTrace()
        let held = ClothPose.held(at: CGPoint(x: 0.3, y: 0.7))
        trace.drag(to: held.point)
        let coverage = trace.progress
        trace.lift()
        let frames = BrushMotion.release(at: held.point)
        XCTAssertNil(trace.tip)
        XCTAssertEqual(trace.progress, coverage)
        XCTAssertTrue(frames.allSatisfy { $0.pose.point == held.point && $0.seconds > 0 })
        XCTAssertGreaterThan(frames[0].pose.lift, held.lift)
        XCTAssertGreaterThan(frames[1].pose.tilt, 0)
        XCTAssertEqual(frames.last?.pose, held.resting)
        XCTAssertEqual(held.resting.lift, 0)
        XCTAssertEqual(held.resting.tilt, 0)
        trace.drag(to: CGPoint(x: 0.7, y: 0.3))
        XCTAssertEqual(trace.progress, 2 * coverage, accuracy: 0.002)
    }

    func testSampleIsHalfClean() {
        XCTAssertEqual(WipeTrace.sample.progress, 0.5, accuracy: 0.05)
        XCTAssertFalse(WipeTrace.sample.ready)
    }

    func testNoDuplicateCoverageOrBridging() {
        var trace = WipeTrace()
        let origin = CGPoint(x: 0.25, y: 0.25)
        trace.drag(to: origin)
        let area = trace.progress
        XCTAssertGreaterThan(area, 0)
        for _ in 0..<100 {
            trace.lift()
            trace.drag(to: origin)
        }
        XCTAssertEqual(trace.progress, area)
        trace.lift()
        trace.drag(to: CGPoint(x: 0.75, y: 0.75))
        XCTAssertEqual(trace.progress, area * 2, accuracy: 0.002)
    }

    func testFastDragAndThreshold() {
        var trace = WipeTrace()
        for row in 0..<5 {
            let y = (CGFloat(row) + 0.5) / 5
            trace.drag(to: CGPoint(x: 0, y: y))
            trace.drag(to: CGPoint(x: 1, y: y))
            XCTAssertEqual(trace.ready, row >= 3)
            trace.lift()
        }
        XCTAssertEqual(trace.progress, 1)
    }

    func testOutOfBoundsSamplesAreSafe() {
        var trace = WipeTrace()
        trace.drag(to: CGPoint(x: CGFloat.nan, y: 0))
        trace.drag(to: CGPoint(x: 0, y: CGFloat.infinity))
        trace.drag(to: CGPoint(x: -100, y: -100))
        trace.lift()
        trace.drag(to: CGPoint(x: 150, y: 170))
        XCTAssertEqual(trace.progress, 0)
    }
}
