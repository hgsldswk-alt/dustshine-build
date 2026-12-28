import SwiftUI
import UIKit

struct RoomAssets {
    let clean: String
    let dirty: String
    let dust: String

    init(_ template: String, compact: Bool) {
        let id = RoomTemplate.all.contains { $0.id == template } ? template : "living"
        clean = (compact ? "Thumb-" : "Room-") + id
        dirty = (compact ? "ThumbDirty-" : "Dirty-") + id
        dust = compact ? "ThumbDust" : "PhotoDust"
    }

    func names(for photo: UIImage?) -> [String] {
        photo == nil ? [clean, dirty] : [dust]
    }
}

struct RoomSurface: View {
    let assets: RoomAssets
    let photo: UIImage?

    var body: some View {
        Color.clear.overlay {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                ArtImage(assets.clean).scaledToFill()
            }
        }.clipped()
    }
}

struct SoiledRoom: View {
    let assets: RoomAssets
    let customPhoto: Bool
    let dirt: Double

    var body: some View {
        Color.clear.overlay {
            if customPhoto {
                Color.black.opacity(0.23)
                ArtImage(assets.dust)
            } else {
                ArtImage(assets.dirty).scaledToFill()
            }
        }
        .clipped()
        .opacity(min(1, max(0, (dirt - 0.05) / 1.45)))
        .allowsHitTesting(false)
    }
}

struct RoomArt: View {
    let template: String
    let photo: UIImage?
    let dirt: Double
    var halfWiped = false
    var compact = false
    var comparison: ComparisonPose? = nil

    var body: some View {
        let assets = RoomAssets(template, compact: compact)
        ZStack {
            RoomSurface(assets: assets, photo: photo)
            if halfWiped || comparison != nil {
                let remaining = comparison?.remainingDust ?? 1
                if remaining > 0 {
                    SoiledRoom(assets: assets, customPhoto: photo != nil, dirt: max(0.86, dirt))
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .white, location: 0.49 * remaining),
                                .init(color: .clear, location: 0.51 * remaining)
                            ], startPoint: compact ? UnitPoint(x: 0, y: 0.2) : .leading,
                               endPoint: compact ? UnitPoint(x: 1, y: 0.8) : .trailing)
                        }
                }
                let glints = comparison?.glints ?? 0
                if glints < 1 {
                    RoomGlints(partial: true).offset(y: -8 * glints).opacity(1 - Double(glints))
                }
                if glints > 0 {
                    RoomGlints(partial: false).offset(y: 12 * (1 - glints)).opacity(Double(glints))
                }
            } else if dirt > 0.05 {
                SoiledRoom(assets: assets, customPhoto: photo != nil, dirt: dirt)
            } else {
                RoomGlints(partial: false)
            }
        }
        .clipped().accessibilityHidden(true)
    }
}

struct ComparisonSweep: Equatable {
    static let duration: TimeInterval = 0.88
    private var started: Date = .distantPast
    private var from: CGFloat
    let clean: Bool
    var target: CGFloat { clean ? 1 : 0 }
    var moving: Bool { from != target }

    init(clean: Bool) {
        self.clean = clean
        from = clean ? 1 : 0
    }

    func changing(to clean: Bool, at date: Date, reduceMotion: Bool) -> Self {
        var next = Self(clean: clean)
        if !reduceMotion {
            next.from = progress(at: date)
            next.started = date
        }
        return next
    }

    func progress(at date: Date) -> CGFloat {
        let elapsed = max(0, date.timeIntervalSince(started))
        let step = CGFloat(elapsed / Self.duration)
        return target > from ? min(target, from + step) : max(target, from - step)
    }
}

struct ComparisonPose {
    let cloth: CGPoint
    let tilt: Double
    let remainingDust: CGFloat
    let glints: CGFloat

    init(progress: CGFloat) {
        func eased(_ value: CGFloat) -> CGFloat {
            let t = min(1, max(0, value))
            return t * t * (3 - 2 * t)
        }
        let slide = eased(progress)
        let lift = 4 * slide * (1 - slide)
        cloth = CGPoint(x: 0.64 + 0.15 * slide, y: 0.80 - 0.075 * lift)
        tilt = -8 * Double(lift)
        remainingDust = 1 - eased(progress / 0.84)
        glints = eased((progress - 0.70) / 0.30)
    }
}

struct FramedComparison: View {
    let template: String
    let photo: UIImage?
    let dirt: Double
    let allClean: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep: ComparisonSweep

    init(template: String, photo: UIImage?, dirt: Double, allClean: Bool = false) {
        self.template = template
        self.photo = photo
        self.dirt = dirt
        self.allClean = allClean
        _sweep = State(initialValue: ComparisonSweep(clean: allClean))
    }

    var body: some View {
        let current = reduceMotion ? ComparisonSweep(clean: allClean) : sweep
        Group {
            if current.moving {
                TimelineView(.animation) { clock in
                    let progress = current.progress(at: clock.date)
                    picture(ComparisonPose(progress: progress))
                        .onChange(of: progress == current.target, initial: true) { _, ended in
                            if ended && current == sweep && current.clean == allClean {
                                sweep = ComparisonSweep(clean: allClean)
                            }
                        }
                }
            } else {
                picture(ComparisonPose(progress: current.target))
            }
        }
        .onChange(of: allClean, initial: true) { _, clean in
            guard sweep.clean != clean else { return }
            sweep = sweep.changing(to: clean, at: .now, reduceMotion: reduceMotion)
        }
        .onChange(of: reduceMotion, initial: true) { _, reduced in
            if reduced && sweep.moving { sweep = ComparisonSweep(clean: allClean) }
        }
        .transaction { $0.animation = nil }
        .aspectRatio(1.83, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func picture(_ pose: ComparisonPose) -> some View {
        GeometryReader { bounds in
            let width = bounds.size.width
            let height = bounds.size.height
            let corner = width * 0.044
            let frame = RoundedRectangle(cornerRadius: corner, style: .continuous)
            ZStack {
                ArtImage("Oak").scaledToFill()
                    .frame(width: width * 1.01, height: height)
                    .clipShape(frame).rotationEffect(.degrees(-4.5))
                    .shadow(color: Palette.shadow.opacity(0.3), radius: 5, y: 4)
                RoomArt(template: template, photo: photo, dirt: dirt, comparison: pose)
                    .clipShape(RoundedRectangle(cornerRadius: width * 0.032, style: .continuous))
                    .padding(width * 0.023)
                    .background {
                        ArtImage("Oak").scaledToFill()
                            .frame(width: width, height: height)
                            .overlay(Color(red: 1, green: 0.94, blue: 0.86).opacity(0.74))
                            .clipShape(frame)
                    }
                    .overlay { frame.strokeBorder(.white.opacity(0.38), lineWidth: 1) }
                    .shadow(color: Palette.shadow.opacity(0.32), radius: 6, y: 5)
            }
            .frame(width: width, height: height)
            .overlay {
                let side = width * 0.295
                ArtImage("Cloth").scaledToFit().frame(width: side, height: side)
                    .rotationEffect(.degrees(pose.tilt))
                    .shadow(color: .black.opacity(0.29), radius: width * 0.017, x: -3, y: 6)
                    .position(x: width * pose.cloth.x, y: height * pose.cloth.y)
            }
        }
    }
}

struct RoomGlints: View {
    let partial: Bool

    var body: some View {
        GeometryReader { bounds in
            let w = bounds.size.width
            let h = bounds.size.height
            let points: [(CGFloat, CGFloat, CGFloat)] = partial
                ? [(0.71, 0.24, 0.012), (0.77, 0.19, 0.018), (0.82, 0.60, 0.029),
                   (0.86, 0.58, 0.02), (0.91, 0.62, 0.034), (0.88, 0.77, 0.014)]
                : [(0.17, 0.38, 0.032), (0.22, 0.31, 0.016), (0.81, 0.47, 0.035), (0.74, 0.52, 0.02)]
            ForEach(points.indices, id: \.self) { index in
                let point = points[index]
                Image(systemName: "sparkle").font(.system(size: max(2, min(w, h) * point.2)))
                    .foregroundStyle(.white).shadow(color: .white, radius: 3)
                    .position(x: w * point.0, y: h * point.1)
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct WipeTrace {
    private static let resolution = 90
    static let radius: CGFloat = 0.108
    private(set) var path = Path()
    private(set) var tip: CGPoint?
    private var touched = Set<Int>()

    init() {}

    var progress: Double {
        Double(touched.count) / Double(Self.resolution * Self.resolution)
    }

    var ready: Bool { progress >= 0.8 }

    mutating func lift() { tip = nil }

    mutating func drag(to location: CGPoint) {
        guard location.x.isFinite, location.y.isFinite else { return }
        let point = CGPoint(x: min(1.2, max(-0.2, location.x)), y: min(1.2, max(-0.2, location.y)))
        let start = tip ?? point
        let dx = point.x - start.x
        let dy = point.y - start.y
        let lengthSquared = dx * dx + dy * dy
        if tip == nil {
            path.move(to: point)
            path.addLine(to: CGPoint(x: point.x + 0.0001, y: point.y))
        } else {
            guard lengthSquared > 0.000009 else { return }
            path.addLine(to: point)
        }
        tip = point

        let r = Self.radius
        let side = CGFloat(Self.resolution)
        let x0 = max(0, Int((min(start.x, point.x) - r) * side))
        let y0 = max(0, Int((min(start.y, point.y) - r) * side))
        let x1 = min(Self.resolution, Int((max(start.x, point.x) + r) * side) + 1)
        let y1 = min(Self.resolution, Int((max(start.y, point.y) + r) * side) + 1)
        guard x1 > x0, y1 > y0 else { return }
        for row in y0..<y1 {
            for col in x0..<x1 {
                let vx = (CGFloat(col) + 0.5) / side - start.x
                let vy = (CGFloat(row) + 0.5) / side - start.y
                let t = lengthSquared == 0 ? 0 : min(1, max(0, (vx * dx + vy * dy) / lengthSquared))
                let rx = vx - t * dx
                let ry = vy - t * dy
                if rx * rx + ry * ry <= r * r { touched.insert(row * Self.resolution + col) }
            }
        }
    }

    static let sample: WipeTrace = {
        var trace = WipeTrace()
        for i in 0..<5 {
            let y = (CGFloat(i) + 0.5) / 5
            trace.drag(to: CGPoint(x: 1.04, y: y))
            trace.drag(to: CGPoint(x: 0.59, y: y))
            trace.lift()
        }
        return trace
    }()
}

struct WipeMask: View {
    let trace: WipeTrace

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            context.blendMode = .destinationOut
            context.scaleBy(x: size.width, y: size.height)
            let brush = StrokeStyle(lineWidth: WipeTrace.radius * 2, lineCap: .round, lineJoin: .round)
            context.stroke(trace.path, with: .color(.black), style: brush)
        }
    }
}

struct EmptyHouseArt: View {
    var body: some View {
        ArtImage("EmptyHouse").scaledToFit()
    }
}

struct SleepingDustArt: View {
    var body: some View {
        ArtImage("SleepingDust").scaledToFit()
    }
}
