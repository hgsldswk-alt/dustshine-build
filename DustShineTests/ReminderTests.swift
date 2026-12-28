import Foundation
import UserNotifications
import XCTest
@testable import DustShine

final class ReminderTests: XCTestCase {
    private let room = Room(name: "Den", template: "living")

    private func fixture(_ deadlines: [Date]) -> House {
        let chores = deadlines.enumerated().map { index, due in
            Chore(roomID: room.id, name: "Dust \(index)", icon: "wind", cycle: .daily, minutes: 2,
                  reminder: true, lastDone: due.addingTimeInterval(-7 * 86400), snoozedUntil: due)
        }
        var house = House(rooms: [room], chores: chores)
        house.settings.daily = true
        return house
    }

    private func calendar(_ offset: Int) throws -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: offset * 3600))
        return result
    }

    func testAll57TasksBeforeNextSummaryFit() throws {
        let cal = try calendar(0)
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 10)))
        let deadlines = (1...57).map { now.addingTimeInterval(Double($0 * 60)) }
        let list = Reminders.plan(fixture(deadlines), from: now, calendar: cal)
        XCTAssertEqual(list.count, 63)
        XCTAssertEqual(list.prefix(57).map(\.date), deadlines)
        XCTAssertEqual(list.filter(\.isSummary).count, 6)
    }

    func testPinOnlyNextSummaryThenMergeByTime() throws {
        let cal = try calendar(0)
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 8)))
        let soon = now.addingTimeInterval(60)
        let far = now.addingTimeInterval(86400 * 30)
        let house = fixture([far, soon])
        let list = Reminders.plan(house, from: now, limit: 3, calendar: cal)
        XCTAssertEqual(list.map(\.date), [soon, now.addingTimeInterval(3600), now.addingTimeInterval(90000)])
        XCTAssertEqual(list.map(\.isSummary), [false, true, true])
        let pinned = Reminders.plan(house, from: now, limit: 1, calendar: cal)
        XCTAssertEqual(pinned.map(\.date), [now.addingTimeInterval(3600)])
    }

    func testFullQueueDropsOnlyLastTaskAndWarns() throws {
        let cal = HouseCalendar.current
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: 10)))
        let dates = (1...63).map { now.addingTimeInterval(Double($0 * 60)) }
        var house = fixture(Array(dates.reversed()))
        let list = Reminders.plan(house, from: now)
        XCTAssertEqual(list.filter { !$0.isSummary }.map(\.date), Array(dates.prefix(62)))
        XCTAssertEqual(list.filter(\.isSummary).count, 1)
        XCTAssertTrue(Reminders.hasDeferredTasks(house, from: now))
        house.settings.daily = false
        XCTAssertEqual(Reminders.plan(house, from: now).map(\.date), dates)
        XCTAssertFalse(Reminders.hasDeferredTasks(house, from: now))
    }

    func testWestboundClockChangeSkipsDeliveredLocalDateEvenAfterClearingCenter() throws {
        let east = try calendar(8)
        let west = try calendar(7)
        let now = try XCTUnwrap(east.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 8)))
        let house = fixture([])
        let first = try XCTUnwrap(Reminders.plan(house, from: now, limit: 1, calendar: east).first)
        let afterTrip = first.date.addingTimeInterval(600)
        let shifted = try XCTUnwrap(Reminders.plan(house, from: afterTrip, limit: 1, calendar: west).first)
        XCTAssertEqual(first.id, "dustshine.reminder.daily.2026-01-02")
        XCTAssertEqual(shifted.id, first.id)
        XCTAssertEqual(shifted.date, first.date.addingTimeInterval(3600))
        let suite = "ReminderTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let seen = Reminders.deliveryIDs([first.id, "dustshine.timer"], in: defaults)
        XCTAssertEqual(seen, Set([first.id]))
        let remembered = Reminders.deliveryIDs([], in: defaults)
        XCTAssertEqual(remembered, seen)
        let list = Reminders.plan(house, from: afterTrip, limit: 2, delivered: remembered, calendar: west)
        XCTAssertEqual(list.map(\.id), ["dustshine.reminder.daily.2026-01-03", "dustshine.reminder.daily.2026-01-04"])
        XCTAssertTrue(list.allSatisfy { west.component(.hour, from: $0.date) == 9 })
    }

    func testFallBackUsesSecondOneThirtyAsUTC() throws {
        var la = Calendar(identifier: .gregorian)
        la.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let start = try XCTUnwrap(la.date(from: DateComponents(year: 2026, month: 10, day: 28, hour: 14)))
        let due = Cycle.weekly(2).next(after: start, calendar: la)
        var house = fixture([due])
        house.settings.daily = false
        let item = try XCTUnwrap(Reminders.plan(house, from: start).first)
        let trigger = Reminders.trigger(for: item)
        let parts = trigger.dateComponents
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(parts.timeZone?.secondsFromGMT(for: due), 0)
        XCTAssertEqual(parts.hour, 9)
        XCTAssertEqual(parts.minute, 30)
        XCTAssertEqual(parts.date, due)
    }
}
