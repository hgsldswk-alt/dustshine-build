import Foundation

enum HouseCalendar {
    static var current: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func days(from start: Date, to end: Date, calendar: Calendar = current) -> Int {
        let first = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        return max(0, calendar.dateComponents([.day], from: first, to: last).day ?? 0)
    }
}

enum Cycle: Codable, Hashable {
    case daily, weekly(Int), days(Int), monthly, months(Int), yearly

    var title: String {
        switch self {
        case .daily: return L("每天")
        case .weekly(let n): return LF("每周 %d 次", n)
        case .days(let n): return n == 1 ? L("每天") : LF("每 %d 天", n)
        case .monthly: return L("每月")
        case .months(let n): return n == 1 ? L("每月") : LF("每 %d 个月", n)
        case .yearly: return L("每年")
        }
    }

    var valid: Bool {
        switch self {
        case .weekly(let n): return (1...7).contains(n)
        case .days(let n): return (1...365).contains(n)
        case .months(let n): return (1...24).contains(n)
        default: return true
        }
    }

    func next(after date: Date, calendar: Calendar = HouseCalendar.current) -> Date {
        guard valid else { return .distantFuture }
        func adding(_ unit: Calendar.Component, _ n: Int) -> Date {
            calendar.date(byAdding: unit, value: n, to: date) ?? .distantFuture
        }
        switch self {
        case .daily: return adding(.day, 1)
        case .days(let n): return adding(.day, n)
        case .monthly: return adding(.month, 1)
        case .months(let n): return adding(.month, n)
        case .yearly: return adding(.year, 1)
        case .weekly(let n):
            let start = adding(.day, 7 / n)
            let end = adding(.day, 7 / n + 1)
            return start.addingTimeInterval(end.timeIntervalSince(start) * Double(7 % n) / Double(n))
        }
    }

    func dirt(since date: Date, at now: Date, calendar: Calendar = HouseCalendar.current) -> Double {
        let period = next(after: date, calendar: calendar).timeIntervalSince(date)
        return max(0, now.timeIntervalSince(date)) / max(1, period)
    }
}

struct Room: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var template: String
    var photo: String?
    var decoration = 0

    var title: String { RoomTemplate.roomTitle(name) }
}

struct Chore: Identifiable, Codable, Hashable {
    var id = UUID()
    var roomID: UUID
    var name: String
    var icon: String
    var cycle: Cycle
    var minutes: Int
    var assignee: UUID?
    var reminder = false
    var lastDone: Date
    var snoozedUntil: Date?

    var title: String { RoomTemplate.choreTitle(name) }
    var dueDate: Date { cycle.next(after: lastDone) }
    var effectiveDue: Date { max(dueDate, snoozedUntil ?? .distantPast) }
    func ageDays(at date: Date) -> Int { HouseCalendar.days(from: lastDone, to: date) }
    func dirt(at date: Date) -> Double { cycle.dirt(since: lastDone, at: date) }
}

struct Person: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var emoji: String
    var color: Int
}

struct Preferences: Codable, Equatable {
    var theme = 0
    var monday = true
    var daily = false
    var hour = 9
    var minute = 0
    var automatic = false
    var haptics = true
}

struct CleanLog: Identifiable, Codable, Hashable {
    var id = UUID()
    var roomID: UUID
    var choreID: UUID
    var personID: UUID?
    var date: Date
    var previous: Date
    var previousSnooze: Date?
    var roomName: String
    var choreName: String
    var personName: String?
    var minutes: Int
    var cycle: Cycle
    var dirt: Double

    var roomTitle: String { RoomTemplate.roomTitle(roomName) }
    var choreTitle: String { RoomTemplate.choreTitle(choreName) }
}

struct CleanPlan: Codable, Equatable {
    var start: Date
    var days: [[UUID]]
    var done: Set<UUID> = []

    var total: Int { days.reduce(0) { $0 + $1.count } }
    var progress: Double { total > 0 ? Double(done.count) / Double(total) : 0 }
}

struct House: Codable, Equatable {
    var version = 1
    var rooms: [Room] = []
    var chores: [Chore] = []
    var people: [Person] = []
    var logs: [CleanLog] = []
    var settings = Preferences()
    var plan: CleanPlan?
    var lastPersonID: UUID?
    var points: Int { logs.count * 10 }
    static let decorationCosts = [0, 30, 80, 150, 300]

    private static let freeRoomLimit = 3

    func canAddRoom(pro: Bool) -> Bool { pro || rooms.count < Self.freeRoomLimit }

    func isReadOnly(_ id: UUID, pro: Bool) -> Bool {
        guard !pro, let index = rooms.firstIndex(where: { $0.id == id }) else { return false }
        return index >= Self.freeRoomLimit
    }

    func unlockedDecoration(_ index: Int) -> Bool {
        Self.decorationCosts.indices.contains(index) && points >= Self.decorationCosts[index]
    }

    var calendar: Calendar {
        var cal = HouseCalendar.current
        cal.firstWeekday = settings.monday ? 2 : 1
        return cal
    }

    private func ranked(_ items: [Chore], at date: Date) -> [Chore] {
        items.map { ($0, $0.dirt(at: date)) }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    func due(at date: Date) -> [Chore] {
        ranked(chores.filter { $0.effectiveDue <= date }, at: date)
    }

    func worst(in roomID: UUID, at date: Date) -> Chore? {
        chores.filter { $0.roomID == roomID }.max { $0.dirt(at: date) < $1.dirt(at: date) }
    }

    func nextChore(in roomID: UUID, at date: Date) -> Chore? {
        let items = chores.filter { $0.roomID == roomID }
        let active = items.filter { ($0.snoozedUntil ?? .distantPast) <= date }
        return active.max { $0.dirt(at: date) < $1.dirt(at: date) }
            ?? items.min { $0.effectiveDue < $1.effectiveDue }
    }

    func cleanliness(at date: Date) -> Int {
        guard !rooms.isEmpty else { return 100 }
        var scores: [UUID: Double] = [:]
        for chore in chores {
            scores[chore.roomID] = max(scores[chore.roomID] ?? 0, min(1, chore.dirt(at: date)))
        }
        let average = scores.values.reduce(0, +) / Double(rooms.count)
        return Int((100 * max(0, 1 - average)).rounded())
    }

    func pick(minutes: Int, at date: Date) -> [Chore] {
        var budget = minutes
        var result: [Chore] = []
        for chore in due(at: date) where chore.minutes <= budget {
            result.append(chore)
            budget -= chore.minutes
            if result.count == 3 { break }
        }
        return result
    }

    mutating func startPlan(days: Int, at date: Date) {
        guard [3, 7, 14].contains(days), !chores.isEmpty else { return }
        var schedule = Array(repeating: [UUID](), count: days)
        var durations = Array(repeating: 0, count: days)
        for chore in ranked(chores, at: date) {
            let index = durations.indices.min { durations[$0] < durations[$1] } ?? 0
            schedule[index].append(chore.id)
            durations[index] += chore.minutes
        }
        plan = CleanPlan(start: date, days: schedule)
    }

    @discardableResult
    mutating func finish(_ id: UUID, at date: Date, personID: UUID?) -> CleanLog? {
        guard let index = chores.firstIndex(where: { $0.id == id }),
              let room = rooms.first(where: { $0.id == chores[index].roomID }),
              !logs.contains(where: { $0.choreID == id && $0.date == date }) else { return nil }
        let chore = chores[index]
        let person = people.first { $0.id == personID }
        let advances = date >= chore.lastDone
        var previous = chore.lastDone
        if !advances {
            previous = logs.lazy.filter { $0.choreID == id && $0.date < date }.map(\.date).max() ?? date
            if let next = successor(of: id, after: date), logs[next].previous <= date {
                previous = logs[next].previous
                adjust(next, previous: date)
            }
        }
        let log = CleanLog(roomID: room.id, choreID: id, personID: person?.id, date: date,
                           previous: previous, previousSnooze: advances ? chore.snoozedUntil : nil,
                           roomName: room.name, choreName: chore.name, personName: person?.name,
                           minutes: chore.minutes, cycle: chore.cycle,
                           dirt: chore.cycle.dirt(since: previous, at: date))
        logs.append(log)
        if advances {
            chores[index].lastDone = date
            chores[index].snoozedUntil = nil
        }
        if let person { lastPersonID = person.id }
        updatePlan(id)
        return log
    }

    private func successor(of id: UUID, after date: Date) -> Int? {
        logs.indices.filter { logs[$0].choreID == id && logs[$0].date > date }
            .min { logs[$0].date < logs[$1].date }
    }

    private mutating func adjust(_ index: Int, previous: Date) {
        var log = logs[index]
        log.previous = previous
        log.dirt = log.cycle.dirt(since: previous, at: log.date)
        logs[index] = log
    }

    private mutating func updatePlan(_ id: UUID) {
        guard let current = plan, current.days.contains(where: { $0.contains(id) }) else { return }
        if logs.contains(where: { $0.choreID == id && $0.date >= current.start }) {
            plan?.done.insert(id)
        } else {
            plan?.done.remove(id)
        }
    }

    mutating func undo(_ id: UUID) {
        guard let index = logs.firstIndex(where: { $0.id == id }) else { return }
        let log = logs.remove(at: index)
        if let next = successor(of: log.choreID, after: log.date), logs[next].previous == log.date {
            adjust(next, previous: log.previous)
            if logs[next].previousSnooze == nil { logs[next].previousSnooze = log.previousSnooze }
        }
        if let i = chores.firstIndex(where: { $0.id == log.choreID }), chores[i].lastDone == log.date {
            chores[i].lastDone = log.previous
            if chores[i].snoozedUntil == nil { chores[i].snoozedUntil = log.previousSnooze }
        }
        if lastPersonID == log.personID {
            let known = Set(people.map(\.id))
            lastPersonID = logs.reversed().compactMap(\.personID).first { known.contains($0) }
        }
        updatePlan(log.choreID)
    }

    mutating func removeRoom(_ id: UUID) {
        rooms.removeAll { $0.id == id }
        for chore in chores where chore.roomID == id { removeChore(chore.id) }
    }

    mutating func removeChore(_ id: UUID) {
        chores.removeAll { $0.id == id }
        guard var current = plan else { return }
        current.days = current.days.map { $0.filter { $0 != id } }
        current.done.remove(id)
        plan = current.total > 0 ? current : nil
    }

    mutating func removePerson(_ id: UUID) {
        people.removeAll { $0.id == id }
        for index in chores.indices where chores[index].assignee == id { chores[index].assignee = nil }
        if lastPersonID == id { lastPersonID = nil }
    }
}
