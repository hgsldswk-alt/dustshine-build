import SwiftUI
import Combine
import UIKit
import StoreKit
import WidgetKit
import UserNotifications

enum Panel: Identifiable {
    case room(Room?), chore(Chore, Bool), timer([Chore]), share(Comparison), report(Date), paywall, guide, person(Person?)
    var id: String {
        switch self {
        case .room: return "room"
        case .chore: return "chore"
        case .timer: return "timer"
        case .share: return "share"
        case .report: return "report"
        case .paywall: return "paywall"
        case .guide: return "guide"
        case .person: return "person"
        }
    }
}

struct WipeRequest: Identifiable {
    let id = UUID()
    let chores: [Chore]
    let room: Room
    let date: Date?
    var sessionID: UUID? = nil
}

struct Comparison {
    let room: Room
    let days: Int
    let dirt: Double
    let task: String
    init(room: Room, task: String, days: Int, dirt: Double) {
        self.room = room
        self.task = task
        self.days = days
        self.dirt = dirt
    }
}

@MainActor
final class HouseStore: ObservableObject {
    let demo: String?
    var isDemo: Bool { demo != nil }
    @Published private(set) var house = House()
    @Published private(set) var now = Date()
    @Published private(set) var isPro = false
    @Published var panel: Panel?
    @Published var wiping: WipeRequest?
    var afterTimer: (id: UUID, chores: [Chore])?
    var editingDate = false
    private var deferredTimerID: UUID?
    @Published var unlockInSheet = false
    @Published var receipt: [CleanLog] = []
    @Published var problem: String?
    @Published var tab = 0
    @Published var homePath: [UUID] = []
    @Published var product: Product?
    @Published var purchasing = false
    @Published var purchaseStatus: PurchaseStatus?
    @Published var backupNames: [String] = []
    @Published var backupListFailed = false
    @Published private(set) var notificationsDisabled = false
    var entitlementRevision = 0
    private var needsRefresh = false
    private var refreshTask: Task<Void, Never>?
    private var permissionTask: Task<Void, Never>?
    private var snapshotTask: Task<Void, Never>?
    private var receiptTask: Task<Void, Never>?

    var accent: Color { Palette.color(house.settings.theme) }
    var fill: Color { Palette.fills.indices.contains(house.settings.theme) ? Palette.fills[house.settings.theme] : .mintInk }
    var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = .autoupdatingCurrent
        value.firstWeekday = house.settings.monday ? 2 : 1
        return value
    }

    init(load: () throws -> House = Storage.load) {
        let args = ProcessInfo.processInfo.arguments
        demo = args.firstIndex(of: "-demo").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        if let demo {
            now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 10, minute: 15)) ?? Date()
            house = House.demo(demo, now: now)
            isPro = demo != "paywall"
            if demo == "today" { tab = 1 }
            if demo == "stats" { tab = 2 }
        } else {
            isPro = Access.isPro
            reload(using: load)
        }
    }

    func room(_ id: UUID) -> Room? { house.rooms.first { $0.id == id } }
    func chore(_ id: UUID) -> Chore? { house.chores.first { $0.id == id } }
    func person(_ id: UUID?) -> Person? { house.people.first { $0.id == id } }

    func applyEntitlement(_ state: EntitlementState) {
        guard !isDemo else { return }
        entitlementRevision += 1
        guard state != .unverified else {
            purchaseStatus = .verificationFailed
            return
        }
        let unlocked = state == .unlocked
        if purchaseStatus == .verificationFailed || (unlocked && purchaseStatus == .pending) {
            purchaseStatus = nil
        }
        guard isPro != unlocked else { return }
        isPro = unlocked
        Access.isPro = unlocked
        WidgetCenter.shared.reloadAllTimelines()
    }

    @discardableResult
    func reload(using load: () throws -> House = Storage.load, reschedule: Bool = false,
                onRefresh: (() -> Void)? = nil) -> Bool {
        guard !isDemo else { return true }
        do {
            let data = try load()
            if data != house { house = data }
            now = Date()
            if reschedule || needsRefresh {
                needsRefresh = false
                if let onRefresh { onRefresh() } else { refresh() }
            }
            return true
        } catch {
            needsRefresh = true
            refreshTask?.cancel()
            problem = L("无法读取小屋数据，请稍后重试。")
            return false
        }
    }

    func activate() {
        guard !isDemo else { return }
        reload(reschedule: true)
        makeSnapshot()
        permissionTask?.cancel()
        permissionTask = Task { await checkNotifications() }
    }

    func makeSnapshot() {
        guard !isDemo else { return }
        snapshotTask?.cancel()
        snapshotTask = Task {
            do {
                let result = try await Task.detached(priority: .utility) {
                    try Storage.refreshSnapshots()
                }.value
                guard !Task.isCancelled else { return }
                backupNames = result.names
                backupListFailed = false
                if let issue = result.creationError, problem == nil { problem = issue }
            } catch {
                guard !Task.isCancelled else { return }
                backupListFailed = true
                problem = L("无法列出本机备份，请稍后重试。")
            }
        }
    }

    private func refresh() {
        guard !isDemo else { return }
        WidgetCenter.shared.reloadAllTimelines()
        refreshTask?.cancel()
        refreshTask = Task {
            let snapshot = house
            guard !Task.isCancelled else { return }
            await Reminders.schedule(snapshot)
        }
    }

    @discardableResult
    func change(in rooms: [UUID] = [], _ body: (inout House) -> Void) -> Bool {
        change(in: rooms, photo: nil) { data, _ in body(&data) }
    }

    @discardableResult
    func change(in rooms: [UUID], photo: UIImage?, _ body: (inout House, String?) -> Void) -> Bool {
        guard requireWritable(rooms) else { return false }
        var blocked = false
        func apply(_ data: inout House, _ filename: String?) {
            if rooms.contains(where: { data.isReadOnly($0, pro: isPro) }) {
                blocked = true
                return
            }
            body(&data, filename)
        }
        do {
            if isDemo {
                var preview = house
                apply(&preview, nil)
                house = preview
            } else {
                house = try Storage.update(photo: photo, apply)
                now = Date()
                if !blocked { refresh() }
            }
            if blocked { showPaywall(); return false }
            return true
        } catch {
            problem = photo == nil ? L("保存失败，请检查可用空间。") : L("照片保存失败，请重试。")
            return false
        }
    }

    func setting<T>(_ key: WritableKeyPath<Preferences,T>) -> Binding<T> {
        Binding(get: { self.house.settings[keyPath: key] },
                set: { value in self.change { $0.settings[keyPath: key] = value } })
    }

    func allowReminders() async -> Bool {
        guard !isDemo else { return true }
        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
        await checkNotifications()
        if !allowed { problem = L("请在系统设置中允许通知，再开启提醒。") }
        return allowed
    }

    private func checkNotifications() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard !Task.isCancelled else { return }
        notificationsDisabled = status == .denied
    }

    func replace(with backup: Backup, expected: Repository.Revision) async throws {
        guard !isDemo else { return }
        house = try await Task.detached { try Storage.restore(backup, expected: expected) }.value
        TimerSession.clear()
        deferredTimerID = nil
        receipt = []
        homePath = []
        if house.settings.daily || house.chores.contains(where: \.reminder) {
            let center = UNUserNotificationCenter.current()
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
        }
        permissionTask?.cancel()
        await checkNotifications()
        reload(reschedule: true)
        makeSnapshot()
    }

    func addRoom() {
        panel = house.canAddRoom(pro: isPro) ? .room(nil) : .paywall
    }

    func showPaywall() {
        if panel != nil || wiping != nil { unlockInSheet = true }
        else { panel = .paywall }
    }

    func requireWritable(_ rooms: [UUID]) -> Bool {
        guard rooms.contains(where: { house.isReadOnly($0, pro: isPro) }) else { return true }
        showPaywall()
        return false
    }

    func editRoom(_ room: Room) {
        if requireWritable([room.id]) { panel = .room(room) }
    }

    func editChore(_ item: Chore, creating: Bool = false) {
        if requireWritable([item.roomID]) { panel = .chore(item, creating) }
    }

    func startTimer(_ chores: [Chore]) {
        if requireWritable(chores.map(\.roomID)) { panel = .timer(chores) }
    }

    func finish(_ chores: [Chore], date: Date? = nil, sessionID: UUID? = nil) {
        guard let first = chores.first, let room = room(first.roomID),
              requireWritable(chores.map(\.roomID)) else { return }
        wiping = WipeRequest(chores: chores, room: room, date: date, sessionID: sessionID)
    }

    func record(_ request: WipeRequest, at date: Date, personID: UUID?) -> Bool {
        var result: [CleanLog] = []
        let saved = change(in: request.chores.map(\.roomID)) { data in
            for item in request.chores {
                guard let live = data.chores.first(where: { $0.id == item.id }),
                      live.roomID == item.roomID,
                      live.lastDone == item.lastDone || request.date != nil else { continue }
                if let log = data.finish(item.id, at: date, personID: isPro ? personID : nil) { result.append(log) }
            }
        }
        guard saved else { return false }
        guard !result.isEmpty else {
            problem = L("任务已更新，请检查完成记录。")
            return false
        }
        if let id = request.sessionID { TimerSession.clear(matching: id) }
        receipt = result
        receiptTask?.cancel()
        receiptTask = Task {
            try? await Task.sleep(for: .seconds(9))
            if !Task.isCancelled { receipt = [] }
        }
        return true
    }

    func undo(_ logs: [CleanLog]) {
        if change(in: logs.map(\.roomID), { data in
            for log in logs.reversed() { data.undo(log.id) }
        }) {
            receipt = []
            if house.settings.haptics { UISelectionFeedbackGenerator().selectionChanged() }
        }
    }

    func comparison(_ log: CleanLog) -> Comparison? {
        guard let room = room(log.roomID) else { return nil }
        let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: log.previous),
                                          to: calendar.startOfDay(for: log.date)).day ?? 0
        return Comparison(room: room, task: log.choreTitle, days: max(0, age), dirt: log.dirt)
    }

    func cancelWipe() {
        if let sessionID = wiping?.sessionID { deferredTimerID = sessionID }
        wiping = nil
    }

    func resumeDeferredTimer() {
        guard !editingDate, panel == nil, wiping == nil, let id = deferredTimerID else { return }
        deferredTimerID = nil
        if TimerSession.current?.id == id { panel = .timer([]) }
    }

    func open(_ url: URL) {
        guard url.scheme == "dustshine", !isDemo else { return }
        reload()
        switch url.host {
        case "today": tab = 1
        case "timer":
            if case .timer? = panel { return }
            deferredTimerID = TimerSession.current?.id
            resumeDeferredTimer()
        case "room":
            tab = 0
            if let id = UUID(uuidString: url.lastPathComponent), room(id) != nil { homePath = [id] }
        case "unlock": if !isPro { panel = .paywall }
        default: tab = 0; homePath = []
        }
    }
}
