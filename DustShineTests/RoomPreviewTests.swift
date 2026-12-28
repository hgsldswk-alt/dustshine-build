import UIKit
import XCTest
@testable import DustShine

final class RoomPreviewTests: XCTestCase {
    func testRevealCrossesTheFrameWithoutExposingItsBackground() {
        let before = RoomRevealPose(elapsed: -1, reduceMotion: false)
        XCTAssertEqual(before.clearEdge, 0)
        XCTAssertFalse(before.finished)
        let middle = RoomRevealPose(elapsed: RoomRevealPose.duration / 2, reduceMotion: false)
        XCTAssertGreaterThan(middle.opaqueEdge, 0)
        XCTAssertLessThan(middle.opaqueEdge, 0.5)
        XCTAssertGreaterThan(middle.clearEdge, 0.5)
        XCTAssertLessThan(middle.clearEdge, 1)
        XCTAssertFalse(middle.finished)

        var previous = before
        for step in 1...24 {
            let elapsed = RoomRevealPose.duration * Double(step) / 24
            let pose = RoomRevealPose(elapsed: elapsed, reduceMotion: false)
            XCTAssertGreaterThan(pose.opaqueEdge, previous.opaqueEdge)
            XCTAssertGreaterThan(pose.clearEdge, previous.clearEdge)
            previous = pose
        }
        XCTAssertEqual(previous.opaqueEdge, 1, accuracy: 0.0001)
        XCTAssertTrue(previous.finished)
    }

    func testReduceMotionImmediatelyShowsTheWholeReplacement() {
        let after = RoomRevealPose(elapsed: 2, reduceMotion: false)
        for elapsed in [0.0, 0.1, 0.2] {
            let reduced = RoomRevealPose(elapsed: elapsed, reduceMotion: true)
            XCTAssertTrue(reduced.finished)
            XCTAssertEqual(reduced.opaqueEdge, after.opaqueEdge)
            XCTAssertEqual(reduced.clearEdge, after.clearEdge)
        }
    }

    func testSourceIdentityAndPairedAssets() {
        let template = RoomPreviewSource(template: "kitchen", compact: true)
        XCTAssertEqual(template.assets(for: nil), ["Thumb-kitchen", "ThumbDirty-kitchen"])
        var edited = template
        edited.decoration = "Cat"
        XCTAssertNotEqual(template, edited)
        edited.draft = UIImage()
        XCTAssertEqual(edited.assets(for: edited.draft), ["ThumbDust", "Cat"])
        var replacement = edited
        XCTAssertEqual(replacement, edited)
        replacement.draft = UIImage()
        XCTAssertNotEqual(replacement, edited)
        let full = RoomPreviewSource(template: "kitchen", compact: false, filename: "first.jpg")
        var changed = full
        changed.filename = "second.jpg"
        XCTAssertNotEqual(full, changed)
        XCTAssertEqual(full.assets(for: edited.draft), ["PhotoDust"])
    }
}
