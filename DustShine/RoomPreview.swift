import SwiftUI
import UIKit

struct RoomPreviewSource: Equatable {
    let template: String
    let compact: Bool
    var filename: String? = nil
    var draft: UIImage? = nil
    var decoration: String? = nil

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.template == rhs.template && lhs.compact == rhs.compact &&
        lhs.filename == rhs.filename && lhs.draft === rhs.draft && lhs.decoration == rhs.decoration
    }

    func assets(for photo: UIImage?) -> [String] {
        var names = RoomAssets(template, compact: compact).names(for: photo)
        if let decoration { names.append(decoration) }
        return names
    }
}

struct RoomRevealPose {
    static let duration: TimeInterval = 0.36
    let opaqueEdge: CGFloat
    let clearEdge: CGFloat
    let finished: Bool

    init(elapsed: TimeInterval, reduceMotion: Bool) {
        let t = reduceMotion ? 1 : min(1, max(0, elapsed / Self.duration))
        let position = CGFloat(t * t * (3 - 2 * t))
        let feather: CGFloat = 0.48
        clearEdge = (1 + feather) * position
        opaqueEdge = clearEdge - feather
        finished = t >= 1
    }
}

struct RoomPreview: View {
    private struct Layer {
        let source: RoomPreviewSource
        let photo: UIImage?
    }

    private struct Reveal {
        let layer: Layer
        let start = Date.now
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let source: RoomPreviewSource
    private let dirt: Double
    private let halfWiped: Bool
    private let editing: Bool
    @State private var displayed: Layer
    @State private var ready: Layer?
    @State private var reveal: Reveal?

    init(_ source: RoomPreviewSource, dirt: Double, halfWiped: Bool = false, editing: Bool = false) {
        self.source = source
        self.dirt = dirt
        self.halfWiped = halfWiped
        self.editing = editing
        let initial = RoomPreviewSource(template: source.template, compact: source.compact)
        _displayed = State(initialValue: Layer(source: initial, photo: nil))
    }

    var body: some View {
        artwork(displayed)
            .overlay {
                if let reveal {
                    TimelineView(.animation) { tick in
                        let pose = RoomRevealPose(elapsed: tick.date.timeIntervalSince(reveal.start),
                                                  reduceMotion: reduceMotion)
                        artwork(reveal.layer)
                            .mask {
                                LinearGradient(colors: [.white, .clear],
                                               startPoint: UnitPoint(x: pose.opaqueEdge, y: 0.5),
                                               endPoint: UnitPoint(x: pose.clearEdge, y: 0.5))
                            }
                            .onChange(of: pose.finished, initial: true) { _, finished in
                                guard finished, self.reveal?.start == reveal.start else { return }
                                displayed = reveal.layer
                                self.reveal = nil
                            }
                    }
                }
            }
            .clipped().accessibilityHidden(true)
            .task(id: source) { await prepare() }
            .onChange(of: ready?.source == source && (reveal == nil || reduceMotion), initial: true) { _, canPresent in
                guard canPresent, let ready else { return }
                self.ready = nil
                if reduceMotion || displayed.source == source {
                    reveal = nil
                    displayed = ready
                } else {
                    reveal = Reveal(layer: ready)
                }
            }
    }

    @MainActor private func prepare() async {
        guard !Task.isCancelled else { return }
        ready = nil
        var picture = source.draft
        if let filename = source.filename {
            picture = await ArtCache.photo(filename, small: source.compact)
            guard !Task.isCancelled, picture != nil else { return }
        }
        let names = source.assets(for: picture)
        await ArtCache.preload(names)
        guard !Task.isCancelled, names.allSatisfy({ ArtCache.cached($0) != nil }) else { return }
        ready = Layer(source: source, photo: picture)
    }

    private func artwork(_ layer: Layer) -> some View {
        let key = layer.source
        return RoomArt(template: key.template, photo: layer.photo, dirt: dirt,
                       halfWiped: halfWiped, compact: key.compact)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: dirt)
            .overlay(alignment: .bottomTrailing) {
                if let decoration = key.decoration {
                    let edge: CGFloat = editing ? 35 : (key.compact ? 27 : 54)
                    ArtImage(decoration).scaledToFit()
                        .frame(width: edge, height: edge)
                        .shadow(color: editing ? .clear : .black.opacity(0.22), radius: 3, y: 2)
                        .padding(key.compact ? 5 : 12)
                }
            }
    }
}
