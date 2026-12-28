import Foundation

struct MonthStats: Equatable {
    var days: [Int: Int] = [:]
    var rooms: [UUID: Int] = [:]
    var people: [UUID: Int] = [:]
    var chores: [UUID: Int] = [:]
    var streak = 0
    var total = 0
    var minutes = 0
    var mostDelayed: String?
    var mostDone: String?
    var star: String?
}

extension House {
    func stats(month: Date, now: Date, calendar overrideCalendar: Calendar? = nil) -> MonthStats {
        var result = MonthStats()
        let cal = overrideCalendar ?? calendar
        guard let range = cal.dateInterval(of: .month, for: month), range.start <= now,
              let last = cal.date(byAdding: .day, value: -1, to: range.end) else { return result }
        var delayed: [UUID: Int] = [:]
        var choreNames: [UUID: String] = [:]
        var names: [UUID: String] = [:]
        var active: Set<Date> = []
        for log in logs where log.date <= now && log.date < range.end {
            active.insert(cal.startOfDay(for: log.date))
            guard log.date >= range.start else { continue }
            result.total += 1
            result.minutes += log.minutes
            result.days[cal.component(.day, from: log.date), default: 0] += 1
            result.rooms[log.roomID, default: 0] += 1
            result.chores[log.choreID, default: 0] += 1
            choreNames[log.choreID] = log.choreTitle
            if log.dirt > 1 { delayed[log.choreID, default: 0] += 1 }
            if let id = log.personID {
                result.people[id, default: 0] += 1
                names[id] = log.personName
            }
        }
        if now < range.end {
            for chore in chores where chore.effectiveDue < now {
                delayed[chore.id, default: 0] += 1
                choreNames[chore.id] = chore.title
            }
        }
        for person in people { names[person.id] = person.name }
        func winner(_ counts: [UUID: Int], labels: [UUID: String]) -> String? {
            guard let best = counts.values.max() else { return nil }
            return counts.compactMap { $0.value == best ? labels[$0.key] : nil }.sorted().first
        }
        result.mostDelayed = winner(delayed, labels: choreNames)
        result.mostDone = winner(result.chores, labels: choreNames)
        result.star = winner(result.people, labels: names)
        var cursor = cal.startOfDay(for: min(now, last))
        if now < range.end, !active.contains(cursor),
           let yesterday = cal.date(byAdding: .day, value: -1, to: cursor) {
            cursor = cal.startOfDay(for: yesterday)
        }
        while active.contains(cursor) {
            result.streak += 1
            guard let prior = cal.date(byAdding: .day, value: -1, to: cursor), prior < cursor else { break }
            cursor = cal.startOfDay(for: prior)
        }
        return result
    }

    static func demo(_ name: String, now: Date) -> House {
        var house = House()
        let cal = house.calendar
        func ago(_ days: Int) -> Date {
            cal.date(byAdding: .day, value: -days, to: now) ?? now
        }
        house.people = [
            Person(name: "Mia", emoji: "🐰", color: 0), Person(name: "Kai", emoji: "🦊", color: 2),
            Person(name: "Hana", emoji: "🐼", color: 3)
        ]
        let samples: [(String, [Int])] = [
            ("kitchen", [23, 1, 10]), ("living", name == "home" ? [0, 2, 0] : [0, 0, 0]),
            ("bathroom", [4, 7, 1]), ("bedroom", [3, 2, 1]),
            ("balcony", name == "home" ? [0, 0, 0] : [8, 9, 3]), ("laundry", [2, 2, 4])
        ]
        var events: [(date: Date, id: UUID, person: UUID)] = []
        for (i, sample) in samples.enumerated() {
            guard let template = RoomTemplate.all.first(where: { $0.id == sample.0 }) else { continue }
            let room = Room(name: template.name, template: template.id)
            house.rooms.append(room)
            for (j, preset) in template.presets.prefix(sample.1.count).enumerated() {
                let age = sample.1[j]
                let interval = max(1, Int(preset.cycle.next(after: now).timeIntervalSince(now) / 86400 + 0.5))
                var dates = [age]
                var day = age + interval
                while day <= 36 {
                    if (day + i + j) % 5 != 0 || day < 7 { dates.append(day) }
                    day += interval
                }
                var chore = preset.chore(roomID: room.id, lastDone: ago((dates.last ?? 0) + interval))
                chore.assignee = house.people[(i + j) % 3].id
                house.chores.append(chore)
                for day in dates {
                    let member = [0, 1, 0, 2, 0][(day + i + j) % 5]
                    let date = name == "cleanup" && day == 0 ? now.addingTimeInterval(-60) : ago(day)
                    events.append((date, chore.id, house.people[member].id))
                }
            }
        }
        for event in events.sorted(by: { $0.date < $1.date }) {
            house.finish(event.id, at: event.date, personID: event.person)
        }
        if name == "clean" {
            for chore in house.chores where chore.lastDone < now {
                house.finish(chore.id, at: now, personID: house.people.first?.id)
            }
        } else if name == "cleanup" {
            house.startPlan(days: 7, at: now)
            let scheduled = house.plan?.days.prefix(2).flatMap { $0 } ?? []
            for id in scheduled { house.finish(id, at: now, personID: house.people.first?.id) }
        }
        return house
    }

}
