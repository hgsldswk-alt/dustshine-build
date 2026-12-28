import BackgroundTasks
import Combine
import SwiftUI
import UIKit
import UserNotifications

final class NoticeRouter: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate, ObservableObject {
    @Published var route: URL?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        Reminders.noteDelivery(response.notification.request.identifier)
        if let link = response.notification.request.content.userInfo["route"] as? String {
            await MainActor.run { route = URL(string: link) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        Reminders.noteDelivery(notification.request.identifier)
        return [.banner, .sound]
    }
}

@main
@MainActor
struct DustShineApp: App {
    @UIApplicationDelegateAdaptor(NoticeRouter.self) private var router
    @StateObject private var store = HouseStore()
    @Environment(\.scenePhase) private var phase

    init() {
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [.foregroundColor: UIColor(Palette.coral)]
        bar.titleTextAttributes = [.foregroundColor: UIColor(Palette.ink)]
    }

    var body: some Scene {
        WindowGroup {
            HouseRoot()
                .environmentObject(store)
                .environment(\.calendar, store.calendar)
                .tint(store.accent)
                .task {
                    await ArtCache.preload(["Linen", "Broom", "Oak", "Cloth"])
                }
                .task { await store.listenForPurchases() }
                .onChange(of: phase, initial: true) { _, value in
                    guard !store.isDemo else { return }
                    if value == .active {
                        store.activate()
                        Task { await store.refreshEntitlements() }
                    } else if value == .background {
                        Maintenance.schedule()
                        store.makeSnapshot()
                    }
                }
                .onReceive(router.$route.compactMap { $0 }) { url in
                    store.open(url)
                    DispatchQueue.main.async { router.route = nil }
                }
                .onOpenURL { store.open($0) }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    store.activate()
                }
                .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
                    if phase == .active { store.reload() }
                }
        }
        .backgroundTask(.appRefresh(Maintenance.identifier)) {
            if !ProcessInfo.processInfo.arguments.contains("-demo") { await Maintenance.run() }
        }
    }
}

private struct HouseRoot: View {
    @EnvironmentObject private var store: HouseStore
    @Environment(\.horizontalSizeClass) private var width
    @State private var shownClean: Bool?
    @State private var wipePresented = false
    @AppStorage("dustshine.timer.v1") private var session: Data?
    private var labels: [(String,String)] {
        [(L("我家"),"house.fill"), (L("今天"),"checkmark.circle.fill"),
         (L("统计"),"chart.bar.fill"), (L("设置"),"gearshape.fill")]
    }
    var body: some View {
        Group {
            switch store.demo {
            case "add": RoomEditor(original: nil)
            case "wipe":
                if let item = store.house.rooms.first, let chore = store.house.worst(in: item.id, at: store.now) {
                    FinishFlow(request: WipeRequest(chores: [chore], room: item, date: nil), preview: true)
                }
            case "share":
                if let room = store.house.rooms.first, let chore = store.house.worst(in: room.id, at: store.now) {
                    ShareScreen(content: .comparison(Comparison(room: room, task: chore.title, days: chore.ageDays(at: store.now), dirt: chore.dirt(at: store.now))))
                }
            case "cleanup": NavigationStack { CleanupView() }
            case "paywall": PaywallView()
            case "widgets": WidgetGuide(isPro: true, unlock: {})
            case "report": ShareScreen(content: .report(store.now))
            default: tabs
            }
        }
        .sheet(item: $store.panel, onDismiss: {
            if let pending = store.afterTimer {
                store.afterTimer = nil
                store.finish(pending.chores, sessionID: pending.id)
            }
            store.resumeDeferredTimer()
        }) { panel in
            panelContent(panel).tint(store.accent).modifier(ProblemAlert())
                .sheet(isPresented: $store.unlockInSheet) { PaywallView() }
        }
        .fullScreenCover(item: $store.wiping, onDismiss: {
            wipePresented = false
            store.resumeDeferredTimer()
        }) { request in
            FinishFlow(request: request).modifier(ProblemAlert())
                .onAppear { wipePresented = true }
                .sheet(isPresented: $store.unlockInSheet) { PaywallView() }
        }
        .modifier(ProblemAlert(root: true))
    }

    @ViewBuilder private func panelContent(_ panel: Panel) -> some View {
        switch panel {
        case .room(let item): RoomEditor(original: item)
        case .chore(let item, let creating): ChoreEditor(item: item, creating: creating)
        case .person(let item): PersonEditor(original: item)
        case .timer(let chores):
            TimerView(chores: chores) { sessionID, ids in
                store.afterTimer = (sessionID, ids.compactMap { store.chore($0) })
            }
        case .guide:
            WidgetGuide(isPro: store.isPro) { store.panel = .paywall }
        case .share(let comparison): ShareScreen(content: .comparison(comparison))
        case .report(let date): ShareScreen(content: .report(date))
        case .paywall: PaywallView()
        }
    }

    @ViewBuilder private var tabs: some View {
        if width == .regular {
            NavigationSplitView {
                List {
                    ForEach(labels.indices, id: \.self) { index in
                        Button { store.tab = index } label: {
                            Label(labels[index].0, systemImage: labels[index].1)
                                .font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                        }
                        .listRowBackground(index == store.tab ? store.accent.opacity(0.12) : Color.clear)
                    }
                }.scrollContentBackground(.hidden).houseBackground()
                    .navigationTitle(L("擦亮小屋"))
            } detail: { page(store.tab).id(store.tab) }
            .navigationSplitViewStyle(.balanced)
        } else {
            TabView(selection: $store.tab) {
                ForEach(labels.indices, id: \.self) { index in
                    page(index).tabItem { Label(labels[index].0, systemImage: labels[index].1) }.tag(index)
                }
            }
        }
    }

    @ViewBuilder private func page(_ tab: Int) -> some View {
        Group {
            switch tab {
            case 0:
                NavigationStack(path: $store.homePath) {
                    HomeView(shownClean: $shownClean, wipePresented: wipePresented)
                        .navigationDestination(for: UUID.self) { RoomDetail(id: $0) }
                }
            case 1: NavigationStack { TodayView() }
            case 2: NavigationStack { StatsView() }
            default: NavigationStack { SettingsView() }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.receipt.isEmpty {
                ReceiptView()
            } else if !store.isDemo && session != nil && TimerSession.hasCurrent {
                Button { store.panel = .timer([]) } label: {
                    Label(L("返回打扫计时"), systemImage: "hourglass").font(.headline)
                }.shineCard(12).padding(.bottom, 4)
            }
        }
    }
}

private struct ProblemAlert: ViewModifier {
    @EnvironmentObject private var store: HouseStore
    var root = false
    func body(content: Content) -> some View {
        content.alert(L("提示"), isPresented: Binding(get: {
            store.problem != nil && (!root || (store.panel == nil && store.wiping == nil))
        }, set: { if !$0 { store.problem = nil } })) {
            Button(L("好")) { store.problem = nil }
        } message: { Text(store.problem ?? "") }
    }
}

private struct FinishFlow: View {
    @EnvironmentObject private var store: HouseStore
    let request: WipeRequest
    var preview = false
    @State private var selected: UUID?
    @State private var changed = false
    @State private var choosingPerson = false
    @State private var prepared: UUID?
    @State private var photo: UIImage?
    @State private var submission: (date: Date, person: UUID?)?
    private var personID: UUID? {
        if let submission { return submission.person }
        return changed ? selected : (store.house.lastPersonID ?? request.chores.first?.assignee)
    }
    private var attribution: AnyView? {
        guard store.isPro, !store.house.people.isEmpty else { return nil }
        let person = store.person(personID)
        return AnyView(Button { choosingPerson = true } label: {
            Label(person.map { $0.emoji + " " + $0.name } ?? L("谁打扫的？"), systemImage: "chevron.up.chevron.down")
                .font(.headline).padding(8)
        })
    }

    private func save() -> Bool {
        guard !preview else { return false }
        let attempt = submission ?? (date: request.date ?? (store.isDemo ? store.now : Date()), person: personID)
        submission = attempt
        return store.record(request, at: attempt.date, personID: attempt.person)
    }

    var body: some View {
        let assets = RoomAssets(request.room.template, compact: false)
        Group {
            if prepared == request.id {
                WipeView(assets: assets, photo: photo,
                         dirt: request.chores.first?.dirt(at: store.now) ?? 1,
                         automatic: store.house.settings.automatic, haptics: store.house.settings.haptics,
                         demo: preview, choosingPerson: $choosingPerson, onSave: save,
                         onComplete: { store.wiping = nil }, onCancel: { store.cancelWipe() }, attribution: attribution)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).houseBackground()
            }
        }
        .task(id: request.id) {
            let image = await ArtCache.photo(store.isDemo ? nil : request.room.photo)
            guard !Task.isCancelled else { return }
            await ArtCache.preload(assets.names(for: image) + ["Cloth", "Oak"])
            guard !Task.isCancelled else { return }
            photo = image
            prepared = request.id
        }
        .confirmationDialog(L("谁打扫的？"), isPresented: $choosingPerson, titleVisibility: .visible) {
            Button(L("不记名")) { selected = nil; changed = true }
            ForEach(store.house.people) { p in
                Button(p.emoji + " " + p.name) { selected = p.id; changed = true }
            }
            Button(L("取消"), role: .cancel) {}
        }
    }
}

private struct ReceiptView: View {
    @EnvironmentObject private var store: HouseStore
    var body: some View {
        HStack(spacing: 16) {
            Label(LF("+%d 擦亮点", store.receipt.count * 10), systemImage: "sparkles").font(.subheadline.bold())
            Spacer()
            Button(L("撤销")) { store.undo(store.receipt) }.accessibilityIdentifier("receipt.undo")
            if let first = store.receipt.first, let item = store.comparison(first) {
                Button { store.panel = .share(item) } label: {
                    Label(L("分享对比"), systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                }
            }
            Button { store.receipt = [] } label: { Image(systemName: "xmark") }.accessibilityLabel(L("关闭"))
        }.shineCard().padding(.horizontal).padding(.bottom, 5)
    }
}
