import SwiftUI
import UIKit

struct WipeView: View {
    let assets: RoomAssets
    let photo: UIImage?
    let dirt: Double
    let automatic: Bool
    let haptics: Bool
    let demo: Bool
    @Binding var choosingPerson: Bool
    let onSave: () -> Bool
    let onComplete: () -> Void
    let onCancel: () -> Void
    var attribution: AnyView? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var trace = WipeTrace()
    @State private var cloth = ClothPose.parked
    @GestureState private var dragging = false
    @State private var sparkles: [FingerSpark] = []
    @State private var finishing = false
    @State private var saveFailed = false
    @State private var celebrated = false
    @State private var touched = false
    @State private var cancelled = false

    private enum BrushAction: Equatable {
        case idle, sweep(reduced: Bool), release(CGPoint)
    }

    private var brushAction: BrushAction {
        guard !demo, !finishing, !saveFailed, !cancelled, !choosingPerson else { return .idle }
        if !touched && automatic { return .sweep(reduced: reduceMotion) }
        if touched && trace.tip == nil && !reduceMotion { return .release(cloth.point) }
        return .idle
    }

    private var current: WipeTrace { demo ? .sample : trace }
    private var progress: Double { finishing ? 1 : current.progress }
    private var finishLabel: String { saveFailed ? L("重试保存") : L("直接完成") }
    private var title: String {
        if finishing { return L("已擦亮") }
        if saveFailed { return L("尚未保存") }
        if choosingPerson { return L("谁打扫的？") }
        return automatic && !touched && !demo ? L("自动擦亮中") : L("用手指擦亮")
    }

    var body: some View {
        ZStack {
            VStack(spacing: 14) {
                header
                GeometryReader { box in
                    let width = max(0, min(box.size.width, box.size.height * 1.65))
                    let height = max(0, min(box.size.height, width * (photo == nil ? 0.92 : 1.26)))
                    surface(size: CGSize(width: width, height: height))
                        .position(x: box.size.width / 2, y: box.size.height / 2)
                }
                controls
            }
            .frame(maxWidth: 780)
            .padding(.horizontal, 20).padding(.vertical, 10)

            if !reduceMotion && !demo {
                ShineSweep(complete: celebrated)
                    .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .houseBackground()
        .task(id: brushAction) {
            switch brushAction {
            case .sweep: await animateBrush()
            case .release(let point): await settleCloth(at: point)
            case .idle: break
            }
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced {
                sparkles.removeAll()
                cloth = cloth.resting
            }
        }
        .onChange(of: dragging) { _, active in
            if !active && touched { trace.lift() }
        }
        .task(id: finishing) {
            guard finishing else { return }
            if haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.75)) {
                celebrated = true
            }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 125 : 820))
            if !Task.isCancelled && !cancelled { onComplete() }
        }
        .interactiveDismissDisabled()
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    cancelled = true
                    onCancel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.headline).frame(width: 44, height: 44)
                        .background(Palette.card, in: Circle())
                }
                .disabled(finishing)
                .accessibilityLabel(L("取消擦亮"))
                Text(title).font(.system(.title2, design: .rounded).bold()).lineLimit(2)
                    .foregroundStyle(Palette.coral).minimumScaleFactor(0.68)
                Spacer(minLength: 0)
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.system(.title3, design: .rounded).bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(Palette.colors[0])
            }
            ProgressView(value: progress)
                .progressViewStyle(.linear).tint(Palette.colors[0])
                .accessibilityHidden(true)
            if !textSize.isAccessibilitySize && !saveFailed {
                Text(L("擦掉八成灰尘，就会自动完成")).font(.subheadline)
                    .multilineTextAlignment(.center).foregroundStyle(Palette.muted)
            }
        }
    }

    private func surface(size: CGSize) -> some View {
        ZStack {
            RoomSurface(assets: assets, photo: photo)
            SoiledRoom(assets: assets, customPhoto: photo != nil, dirt: demo ? max(1.5, dirt) : max(1.1, dirt))
                .mask(WipeMask(trace: current))
                .opacity(finishing ? 0 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: finishing)
            if demo {
                RoomGlints(partial: true)
            }
            if !reduceMotion {
                ForEach(sparkles) { item in
                    TapFlash(index: item.id)
                        .position(x: item.point.x * size.width, y: item.point.y * size.height)
                }
            }
            RoomGlints(partial: false)
                .offset(y: celebrated || reduceMotion ? 0 : 10)
                .opacity(celebrated ? 1 : 0)
                .animation(reduceMotion ? nil : .easeIn(duration: 0.16).delay(0.16), value: celebrated)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background {
            ArtImage("Oak").scaledToFill().frame(width: size.width + 16, height: size.height + 16)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: Palette.shadow.opacity(0.32), radius: 10, y: 7)
        }
        .overlay {
            if !finishing && !saveFailed {
                let pose = demo ? ClothPose.sample : (reduceMotion ? cloth.resting : cloth)
                let edge = min(size.width, size.height) * (demo ? 0.35 : 0.26)
                let height = edge * 0.16 * pose.lift
                ArtImage("Cloth").scaledToFit().frame(width: edge, height: edge)
                    .rotationEffect(.degrees(pose.tilt))
                    .shadow(color: .black.opacity(0.30), radius: 5 + height * 0.4, x: -3, y: 6 + height)
                    .position(x: pose.point.x * size.width, y: pose.point.y * size.height - height)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .gesture(wipe(size))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
        .accessibilityHint(saveFailed ? finishLabel : L("擦掉八成灰尘，就会自动完成"))
        .accessibilityAction(named: Text(finishLabel)) { complete() }
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                attribution?.disabled(saveFailed).fixedSize()
                finishButton.fixedSize()
            }
            VStack(spacing: 8) {
                attribution?.disabled(saveFailed)
                finishButton
            }
        }
        .disabled(finishing || choosingPerson)
        .shineCard(8)
    }

    private var finishButton: some View {
        Button(action: complete) {
            Label(finishLabel, systemImage: "checkmark.circle.fill")
                .font(.headline).foregroundStyle(.white)
                .padding(.horizontal, 20).frame(minHeight: 50)
                .background(Color.mintInk, in: Capsule())
        }
        .accessibilityIdentifier("wipe.done")
    }

    private func wipe(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                guard !finishing, !demo, !cancelled, !saveFailed, !choosingPerson,
                      size.width > 0, size.height > 0 else { return }
                if !touched { touched = true; trace.lift() }
                let point = CGPoint(x: value.location.x / size.width, y: value.location.y / size.height)
                let held = ClothPose.held(at: point)
                cloth = reduceMotion ? held.resting : held
                brush(point)
            }
            .onEnded { _ in
                if touched { trace.lift() }
            }
    }

    private func brush(_ point: CGPoint) {
        trace.drag(to: point)
        if !reduceMotion {
            let last = sparkles.last?.point ?? CGPoint(x: -1, y: -1)
            if hypot(point.x - last.x, point.y - last.y) > 0.042 {
                let index = (sparkles.last?.id ?? 0) + 1
                sparkles.append(FingerSpark(id: index, point: point))
                if sparkles.count > 14 { sparkles.removeFirst() }
            }
        }
        if trace.ready { complete() }
    }

    private func complete() {
        guard !demo, !finishing, !cancelled, !choosingPerson else { return }
        guard onSave() else {
            saveFailed = true
            touched = true
            return
        }
        saveFailed = false
        finishing = true
    }

    @MainActor private func settleCloth(at point: CGPoint) async {
        guard cloth != cloth.resting else { return }
        for step in BrushMotion.release(at: point) {
            guard !Task.isCancelled, brushAction == .release(point) else { return }
            withAnimation(.easeInOut(duration: step.seconds)) { cloth = step.pose }
            do { try await Task.sleep(for: .seconds(step.seconds)) } catch { return }
        }
    }

    @MainActor private func animateBrush() async {
        let delay = BrushMotion.startDelay(reduceMotion: reduceMotion,
                                           hasAttribution: attribution != nil, from: cloth)
        if delay > .zero {
            do { try await Task.sleep(for: delay) } catch { return }
        }
        let action = BrushAction.sweep(reduced: reduceMotion)
        guard !Task.isCancelled, brushAction == action else { return }
        if reduceMotion { complete(); return }
        trace.lift()
        let origin = cloth
        let clock = ContinuousClock()
        let start = clock.now
        let interval = BrushMotion.frameInterval
        for tick in 1...BrushMotion.lastFrame {
            guard !Task.isCancelled, brushAction == action else { return }
            let frame = BrushMotion.automatic(frame: tick, from: origin)
            withAnimation(.linear(duration: interval)) { cloth = frame.pose }
            do {
                let deadline = start.advanced(by: .seconds(Double(tick) * interval))
                try await clock.sleep(until: deadline, tolerance: nil)
            } catch { return }
            guard !Task.isCancelled, brushAction == action else { return }
            if frame.wiping { brush(frame.pose.point) }
        }
        if !Task.isCancelled, brushAction == action { complete() }
    }
}

private struct FingerSpark: Identifiable {
    let id: Int
    let point: CGPoint
}

private struct TapFlash: View {
    let index: Int
    @State private var risen = false

    var body: some View {
        Image(systemName: "sparkle").resizable().scaledToFit().foregroundStyle(.white)
            .frame(width: 20, height: 25)
            .shadow(color: Color.yellow.opacity(0.75), radius: 3)
            .scaleEffect(risen ? 0.2 : 1)
            .opacity(risen ? 0 : 1)
            .offset(x: CGFloat(index % 3 - 1) * 23, y: risen ? -54 : -23)
            .onAppear {
                withAnimation(.easeOut(duration: 0.46)) { risen = true }
            }
    }
}

private struct ShineSweep: View {
    let complete: Bool

    var body: some View {
        GeometryReader { box in
            let width = box.size.width
            let height = box.size.height
            LinearGradient(colors: [.clear, .white.opacity(0.13), .white.opacity(0.54), .white.opacity(0.2), .clear],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: width * 0.6, height: height * 1.4)
                .rotationEffect(.degrees(17))
                .position(x: width * (complete ? 2 : -1), y: height / 2)
            ForEach(0..<22, id: \.self) { i in
                let diameter = CGFloat(11 + (17 * i) % 43)
                let start = height * CGFloat(73 + (19 * i) % 35) / 100
                let end = -height * CGFloat(1 + (11 * i) % 20) / 100
                let x = width * CGFloat(5 + (31 * i) % 92) / 100
                Circle().fill(.white.opacity(0.28))
                    .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
                    .overlay(alignment: .topLeading) {
                        Circle().fill(.white).frame(width: diameter * 0.2)
                            .offset(x: diameter * 0.2, y: diameter * 0.16)
                    }
                    .frame(width: diameter, height: diameter)
                    .opacity(complete ? 0.96 : 0)
                    .position(x: x, y: complete ? end : start)
            }
        }
    }
}
