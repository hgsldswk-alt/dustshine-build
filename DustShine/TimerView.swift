import ActivityKit
import SwiftUI
import UserNotifications

struct TimerSession: Codable {
    private static let key = "dustshine.timer.v1"
    static let silentKey = "dustshine.timer.silent"
    private static var demo: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }
    let id: UUID
    let chores: [Chore]
    var total: Int
    var held: Int
    var deadline: Date?
    var started = false

    init(_ chores: [Chore]) {
        id = UUID()
        self.chores = chores
        let seconds = max(60, chores.reduce(0) { $0 + $1.minutes * 60 })
        total = seconds
        held = seconds
    }

    var title: String {
        if chores.count == 1, let item = chores.first { return item.title }
        return LF("一起打扫 %d 件", chores.count)
    }

    func remaining(at now: Date) -> Int {
        guard let deadline else { return held }
        return max(0, min(total, Int(ceil(deadline.timeIntervalSince(now)))))
    }

    func alarmDelay(at now: Date) -> TimeInterval? {
        guard let deadline, deadline > now else { return nil }
        return deadline.timeIntervalSince(now)
    }

    mutating func toggle(at now: Date) {
        let rest = remaining(at: now)
        guard rest > 0 else { return }
        started = true
        if deadline == nil {
            deadline = now.addingTimeInterval(Double(rest))
        } else {
            held = rest
            deadline = nil
        }
    }

    mutating func extend(at now: Date) {
        total += 300
        if let end = deadline { deadline = max(end, now).addingTimeInterval(300) }
        else { held += 300 }
    }

    static var current: TimerSession? {
        guard !demo, let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static var hasCurrent: Bool { current != nil }

    @MainActor func save() {
        guard !Self.demo, let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
        UserDefaults.standard.removeObject(forKey: Self.silentKey)
        TimerBridge.update(self)
    }

    @MainActor static func clear(matching id: UUID) {
        guard current?.id == id else { return }
        clear()
    }

    @MainActor static func clear() {
        guard !demo else { return }
        UserDefaults.standard.removeObject(forKey: key)
        UserDefaults.standard.removeObject(forKey: silentKey)
        TimerBridge.update(nil)
    }
}

@MainActor
private enum TimerBridge {
    private static var pending: Task<Void, Never>?
    private static let alertID = "dustshine.timer.alert"

    static func update(_ session: TimerSession?) {
        let previous = pending
        previous?.cancel()
        pending = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await updateActivity(session)
            guard !Task.isCancelled else { return }
            let hasAlarm = await updateAlarm(session)
            if !Task.isCancelled, !hasAlarm, let session {
                UserDefaults.standard.set(session.id.uuidString, forKey: TimerSession.silentKey)
            }
        }
    }

    private static func updateActivity(_ session: TimerSession?) async {
        let running = Activity<CleaningAttributes>.activities
        let match = running.first { $0.attributes.sessionID == session?.id }
        for old in running where old.id != match?.id {
            await old.end(nil, dismissalPolicy: .immediate)
        }
        guard let session else { return }
        let state = CleaningAttributes.ContentState(deadline: session.deadline,
                                                    seconds: session.remaining(at: Date()), total: session.total)
        let content = ActivityContent(state: state, staleDate: session.deadline)
        if let match {
            await match.update(content)
        } else if ActivityAuthorizationInfo().areActivitiesEnabled && state.seconds > 0 {
            let attributes = CleaningAttributes(sessionID: session.id, title: String(session.title.prefix(96)))
            _ = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        }
    }

    private static func updateAlarm(_ session: TimerSession?) async -> Bool {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [alertID])
        center.removeDeliveredNotifications(withIdentifiers: [alertID])
        guard let session, session.deadline != nil else { return true }
        var settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined, !Task.isCancelled {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
            settings = await center.notificationSettings()
        }
        let status = settings.authorizationStatus
        guard !Task.isCancelled, status == .authorized || status == .provisional || status == .ephemeral,
              let seconds = session.alarmDelay(at: Date()) else { return false }
        let content = UNMutableNotificationContent()
        content.title = L("时间到")
        content.body = session.title
        content.sound = .default
        content.userInfo = ["route": "dustshine://timer"]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: alertID, content: content, trigger: trigger))
            return status != .provisional && settings.soundSetting == .enabled
        } catch {
            return false
        }
    }
}

struct TimerView: View {
    let chores: [Chore]
    let onComplete: (UUID, [UUID]) -> Void
    @EnvironmentObject private var store: HouseStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @State private var session: TimerSession
    @State private var replace: Bool
    @State private var stopping = false
    @State private var changed = false
    @AppStorage(TimerSession.silentKey) private var silentID = ""

    init(chores: [Chore], onComplete: @escaping (UUID, [UUID]) -> Void) {
        self.chores = chores
        self.onComplete = onComplete
        let current = TimerSession.current ?? TimerSession(chores)
        _session = State(initialValue: current)
        _replace = State(initialValue: !chores.isEmpty && Set(current.chores.map(\.id)) != Set(chores.map(\.id)))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    Text(session.title).font(.title.bold()).foregroundStyle(Palette.coral)
                        .multilineTextAlignment(.center)
                    if silentID == session.id.uuidString, session.deadline != nil {
                        Label(L("本次计时无法响铃，倒计时仍会继续。"), systemImage: "bell.slash")
                            .font(.subheadline).foregroundStyle(Palette.muted)
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        let seconds = session.remaining(at: tick.date)
                        VStack(spacing: 23) {
                            clock(seconds)
                            controls(seconds)
                        }
                    }
                    if session.chores.count > 1 { tasks }
                    if session.started {
                        Button(L("停止计时"), role: .destructive) { stopping = true }
                    }
                }
                .padding(20).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .houseBackground()
            .foregroundStyle(Palette.ink)
            .navigationTitle(L("打扫计时")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(session.started && !store.isDemo ? L("收起") : L("关闭")) { dismiss() }
                }
            }
            .alert(L("已有计时，换成这组家务吗？"), isPresented: $replace) {
                Button(L("继续原计时"), role: .cancel) {}
                Button(L("替换计时"), role: .destructive) {
                    TimerSession.clear(matching: session.id)
                    session = TimerSession(chores)
                }
            }
            .alert(L("停止计时？此操作不会记为完成。"), isPresented: $stopping) {
                Button(L("取消"), role: .cancel) {}
                Button(L("停止计时"), role: .destructive) {
                    TimerSession.clear(matching: session.id)
                    dismiss()
                }
            }
            .alert(L("这些家务已完成或已移除。"), isPresented: $changed) {
                Button(L("好")) { dismiss() }
            }
        }
    }

    private func clock(_ seconds: Int) -> some View {
        let fraction = CGFloat(seconds) / CGFloat(max(1, session.total))
        let text = String(format: "%02d:%02d", seconds / 60, seconds % 60)
        let running = session.deadline != nil && seconds > 0
        let sweep = seconds.isMultiple(of: 2) && running && !reduceMotion
        return ZStack {
            Circle().fill(Palette.card).shadow(color: Palette.shadow.opacity(0.19), radius: 12, y: 7)
            Circle().fill(LinearGradient(colors: [Palette.foam, Palette.pool],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Circle().strokeBorder(Palette.rim.opacity(0.65), lineWidth: 1) }
                .shadow(color: Palette.shadow.opacity(0.17), radius: 4, y: 3)
                .padding(15)
            Circle().stroke(Palette.pool, lineWidth: 12)
            Circle().trim(from: 0, to: fraction)
                .stroke(store.accent, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .shadow(color: store.accent.opacity(0.25), radius: 3, y: 2)
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: seconds)
            VStack(spacing: 5) {
                ArtImage(seconds == 0 ? "Cloth" : "Broom").scaledToFit().frame(width: 42, height: 42)
                    .rotationEffect(.degrees(sweep ? -10 : 0))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.85), value: sweep)
                Text(verbatim: text)
                    .font(.system(size: 57, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Palette.color(0))
                Text(caption(seconds)).font(.headline).foregroundStyle(Palette.color(0))
            }
            .lineLimit(1).minimumScaleFactor(0.42).padding(30)
        }
        .aspectRatio(1, contentMode: .fit).frame(maxWidth: 262).padding(8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption(seconds)).accessibilityValue(text)
    }

    private func caption(_ seconds: Int) -> String {
        if !session.started { return L("预计用时") }
        if seconds == 0 { return L("时间到") }
        return session.deadline == nil ? L("已暂停") : L("还剩")
    }

    private func controls(_ seconds: Int) -> some View {
        let layout = type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 14) {
            layout {
                if seconds > 0 {
                    Button { session.toggle(at: Date()); session.save() } label: {
                        let text = session.started ? L("继续") : L("开始计时")
                        Label(session.deadline == nil ? text : L("暂停"),
                              systemImage: session.deadline == nil ? "play.fill" : "pause.fill")
                            .frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.borderedProminent).tint(store.fill).foregroundStyle(.white)
                }
                Button {
                    session.extend(at: Date())
                    if session.started { session.save() }
                } label: {
                    Label(L("加 5 分钟"), systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.bordered).foregroundStyle(store.accent)
            }
            if session.started {
                Button { finish() } label: {
                    Label(L("做完了"), systemImage: "sparkles")
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.borderedProminent).tint(store.fill).foregroundStyle(.white)
            }
        }
        .font(.headline).buttonBorderShape(.capsule)
    }

    private var tasks: some View {
        LazyVStack(spacing: 14) {
            ForEach(session.chores) { chore in
                HStack {
                    if let room = store.room(chore.roomID) {
                        RoomCover(room: room, dirt: chore.dirt(at: store.now), small: true)
                            .frame(width: 58, height: 39).clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    Text(chore.title)
                    Spacer()
                    Text(LF("%d 分钟", chore.minutes)).font(.subheadline).foregroundStyle(Palette.muted)
                }
            }
        }.shineCard()
    }

    private func finish() {
        guard store.reload() else { return }
        let ids = session.chores.filter { item in
            guard let current = store.chore(item.id) else { return false }
            return abs(current.lastDone.timeIntervalSince(item.lastDone)) < 0.001
        }.map(\.id)
        guard !ids.isEmpty else { changed = true; return }
        onComplete(session.id, ids)
        dismiss()
    }
}
