import Foundation
import UserNotifications

enum Reminders {
    struct Notice {
        let id: String
        let date: Date
        let title: String
        let body: String
        let route: String

        var isSummary: Bool { id.hasPrefix(Reminders.dailyPrefix) }
    }

    private static let prefix = "dustshine.reminder."
    private static let dailyPrefix = prefix + "daily."
    private static let queue = Coordinator()
    private static let defaults = UserDefaults(suiteName: "group.com.hgsldswk.dustshine") ?? .standard

    static func deliveryIDs(_ identifiers: [String], in store: UserDefaults) -> Set<String> {
        let key = "dustshine.deliveredSummaries"
        let previous = store.stringArray(forKey: key) ?? []
        let all = Set(previous).union(identifiers.filter { $0.hasPrefix(dailyPrefix) })
        let recent = Array(all.sorted().suffix(3))
        if recent != previous { store.set(recent, forKey: key) }
        return all
    }

    static func noteDelivery(_ identifier: String) {
        _ = deliveryIDs([identifier], in: defaults)
    }

    private struct Slot {
        let id: String
        let date: Date
        let chore: Chore?

        static func earlier(_ a: Slot, _ b: Slot) -> Bool {
            if a.date != b.date { return a.date < b.date }
            if (a.chore == nil) != (b.chore == nil) { return a.chore != nil }
            return a.id < b.id
        }
    }

    private static func select(_ house: House, from now: Date, limit: Int, delivered: Set<String>,
                               calendar: Calendar) -> (slots: [Slot], deferred: Bool) {
        let settings = house.settings
        let tasks = house.chores.compactMap { chore -> Slot? in
            guard chore.reminder else { return nil }
            let due = chore.effectiveDue
            guard due > now else { return nil }
            let fire = Date(timeIntervalSince1970: ceil(due.timeIntervalSince1970))
            return Slot(id: prefix + "task.\(chore.id.uuidString).\(Int(fire.timeIntervalSince1970))",
                        date: fire, chore: chore)
        }
        guard limit > 0 else { return ([], !tasks.isEmpty) }
        var summaries: [Slot] = []
        if settings.daily {
            let today = calendar.startOfDay(for: now)
            for offset in 0...(limit + delivered.count) {
                guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                      let fire = calendar.date(bySettingHour: settings.hour, minute: settings.minute, second: 0, of: day),
                      calendar.isDate(fire, inSameDayAs: day), fire > now else { continue }
                let id = dailyPrefix + String(format: "%04d-%02d-%02d", calendar.component(.year, from: fire),
                                              calendar.component(.month, from: fire), calendar.component(.day, from: fire))
                guard !delivered.contains(id) else { continue }
                summaries.append(Slot(id: id, date: fire, chore: nil))
                if summaries.count == limit { break }
            }
        }
        var selected = Array(summaries.prefix(1))
        let remaining = (tasks + Array(summaries.dropFirst())).sorted(by: Slot.earlier)
        selected.append(contentsOf: remaining.prefix(limit - selected.count))
        let deferred = selected.filter { $0.chore != nil }.count < tasks.count
        return (selected.sorted(by: Slot.earlier), deferred)
    }

    static func hasDeferredTasks(_ house: House, from now: Date) -> Bool {
        guard house.chores.contains(where: \.reminder) else { return false }
        return select(house, from: now, limit: 63, delivered: deliveryIDs([], in: defaults), calendar: house.calendar).deferred
    }

    static func plan(_ house: House, from now: Date, limit: Int = 63, delivered: Set<String> = [],
                     calendar: Calendar? = nil) -> [Notice] {
        let selection = select(house, from: now, limit: limit, delivered: delivered, calendar: calendar ?? house.calendar)
        return selection.slots.map { slot in
            if let chore = slot.chore {
                let room = house.rooms.first { $0.id == chore.roomID }
                let title = [room?.title, chore.title].compactMap { $0 }.joined(separator: " · ")
                return Notice(id: slot.id, date: slot.date, title: title, body: L("这件家务到期了，抽空打扫一下吧。"),
                              route: "dustshine://room/" + chore.roomID.uuidString)
            }
            let due = house.due(at: slot.date)
            let body = due.isEmpty ? L("今天没有要做的") : due.prefix(3).map(\.title).joined(separator: " · ")
            return Notice(id: slot.id, date: slot.date, title: LF("今天该做 %d 件", due.count),
                          body: body, route: "dustshine://today")
        }
    }

    static func trigger(for notice: Notice) -> UNCalendarNotificationTrigger {
        var calendar = HouseCalendar.current
        if !notice.isSummary { calendar.timeZone = .gmt }
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: notice.date)
        parts.calendar = calendar
        if !notice.isSummary { parts.timeZone = calendar.timeZone }
        return UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
    }

    static func schedule(_ house: House) async {
        await queue.enqueue(house)
    }

    private actor Coordinator {
        var pending: House?
        var busy = false

        func enqueue(_ house: House) async {
            pending = house
            guard !busy else { return }
            busy = true
            defer { busy = false }
            while let next = pending {
                pending = nil
                await Reminders.apply(next)
                if pending == nil, let latest = try? Storage.load(), latest != next {
                    pending = latest
                }
            }
        }
    }

    private static func apply(_ house: House) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        let allowed = status == .authorized || status == .provisional || status == .ephemeral
        let old = await center.pendingNotificationRequests()
        let delivered = await center.deliveredNotifications()
        let seen = deliveryIDs(delivered.map { $0.request.identifier }, in: defaults)
        guard let live = try? Storage.load(), live == house else { return }
        let notices = allowed ? plan(house, from: Date(), delivered: seen) : []
        let ids = Set(notices.map(\.id))
        let existing = Dictionary(uniqueKeysWithValues: old.map { ($0.identifier, $0) })
        let stale = existing.keys.filter { $0.hasPrefix(prefix) && !ids.contains($0) }
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(stale)) }

        for notice in notices {
            if let request = existing[notice.id], request.content.title == notice.title,
               request.content.body == notice.body, request.content.userInfo["route"] as? String == notice.route,
               let existingTrigger = request.trigger as? UNCalendarNotificationTrigger,
               existingTrigger.nextTriggerDate() == notice.date { continue }
            let trigger = Self.trigger(for: notice)
            guard notice.isSummary || trigger.nextTriggerDate() == notice.date else { continue }
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            content.sound = .default
            content.userInfo = ["route": notice.route]
            try? await center.add(UNNotificationRequest(identifier: notice.id, content: content, trigger: trigger))
        }
    }
}
