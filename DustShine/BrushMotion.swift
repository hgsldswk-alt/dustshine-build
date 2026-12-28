import Foundation
import CoreGraphics

struct ClothPose: Equatable {
    var point: CGPoint
    var lift: CGFloat = 0
    var tilt: Double = 0

    static let parked = ClothPose(point: CGPoint(x: 0.79, y: 0.84))
    static let sample = ClothPose(point: CGPoint(x: 0.56, y: 0.62))

    static func held(at point: CGPoint) -> ClothPose {
        let visible = CGPoint(x: min(0.92, max(0.08, point.x)),
                              y: min(0.92, max(0.08, point.y)))
        return ClothPose(point: visible, lift: 0.22, tilt: -6)
    }

    var resting: ClothPose { ClothPose(point: point) }
}

enum BrushMotion {
    static let frameInterval = 1.0 / 60
    static let approachFrames = 24
    static let passFrames = 18
    static let turnFrames = 9
    static let rows = 5
    static let lastFrame = approachFrames + rows * passFrames + (rows - 1) * turnFrames

    static func startDelay(reduceMotion: Bool, hasAttribution: Bool, from pose: ClothPose) -> Duration {
        if reduceMotion && (!hasAttribution || pose != .parked) { return .zero }
        return .milliseconds(hasAttribution ? 3000 : 340)
    }

    struct Frame {
        let pose: ClothPose
        let wiping: Bool
    }

    static func automatic(frame: Int, from start: ClothPose) -> Frame {
        let tick = min(lastFrame, max(0, frame))
        let left: CGFloat = 0.095
        let inset = 0.5 / CGFloat(rows)
        if tick < approachFrames {
            let lift = ease(CGFloat(tick) / 6)
            let travel = ease(CGFloat(tick - 4) / 16)
            let land = ease(CGFloat(tick - 18) / 6)
            let point = CGPoint(x: start.point.x + (left - start.point.x) * travel,
                                y: start.point.y + (inset - start.point.y) * travel)
            let height = (start.lift + (1 - start.lift) * lift) * (1 - land)
            let angle = start.tilt + (-15 - start.tilt) * Double(lift) + 20 * Double(land)
            return Frame(pose: ClothPose(point: point, lift: height, tilt: angle), wiping: false)
        }

        let offset = tick - approachFrames
        let row = offset / (passFrames + turnFrames)
        let local = offset % (passFrames + turnFrames)
        let direction: CGFloat = row.isMultiple(of: 2) ? 1 : -1
        let y = (CGFloat(row) + 0.5) / CGFloat(rows)
        let end: CGFloat = direction > 0 ? 1 - left : left
        if local <= passFrames {
            let t = CGFloat(local) / CGFloat(passFrames)
            let fraction = 0.35 * t + 0.65 * ease(t)
            let x = 1 - end + direction * (1 - 2 * left) * fraction
            let pose = ClothPose(point: CGPoint(x: x, y: y), tilt: Double(direction) * 5)
            return Frame(pose: pose, wiping: true)
        }
        let angle = CGFloat.pi * CGFloat(local - passFrames) / CGFloat(turnFrames)
        let point = CGPoint(x: end + direction * 0.045 * sin(angle),
                            y: y + inset * (1 - cos(angle)))
        return Frame(pose: ClothPose(point: point, tilt: 5 * Double(direction * cos(angle))), wiping: true)
    }

    private static func ease(_ fraction: CGFloat) -> CGFloat {
        let t = min(1, max(0, fraction))
        return t * t * (3 - 2 * t)
    }

    static func release(at point: CGPoint) -> [(pose: ClothPose, seconds: Double)] {
        [
            (ClothPose(point: point, lift: 0.54, tilt: -10), 0.06),
            (ClothPose(point: point, tilt: 2), 0.10),
            (ClothPose(point: point), 0.08)
        ]
    }
}
