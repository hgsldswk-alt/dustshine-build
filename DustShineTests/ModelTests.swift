import Foundation
import XCTest
@testable import DustShine

final class ModelTests: XCTestCase {
    private func calendar(_ zone: String = "UTC") throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return calendar
    }

    private func day(_ cal: Calendar, _ y: Int, _ m: Int, _ d: Int, _ hour: Int = 10) throws -> Date {
        try XCTUnwrap(cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour)))
    }

    private func fixture(_ last: Date) -> House {
        let room = Room(name: "Den", template: "living")
        let chore = Chore(roomID: room.id, name: "Vacuum", icon: "wind", cycle: .days(4),
                          minutes: 5, lastDone: last)
        return House(rooms: [room], chores: [chore], people: [Person(name: "Kai", emoji: "🐱", color: 0)])
    }

    func testCalendarMonthClampsAndCrossesDecember() throws {
        let cal = try calendar()
        let jan = try day(cal, 2024, 1, 31)
        let feb = try day(cal, 2024, 2, 29)
        XCTAssertEqual(Cycle.monthly.next(after: jan, calendar: cal), feb)
        XCTAssertEqual(Cycle.monthly.dirt(since: jan, at: feb, calendar: cal), 1)
        let nov = try day(cal, 2024, 11, 30)
        let next = try day(cal, 2025, 2, 28)
        XCTAssertEqual(Cycle.months(3).next(after: nov, calendar: cal), next)
    }

    func testLeapYearAndDirtThresholds() throws {
        let cal = try calendar()
        let leap = try day(cal, 2024, 2, 29)
        XCTAssertEqual(Cycle.yearly.next(after: leap, calendar: cal), try day(cal, 2025, 2, 28))
        let cycle = Cycle.days(2)
        XCTAssertEqual(cycle.dirt(since: leap, at: leap.addingTimeInterval(-1), calendar: cal), 0)
        XCTAssertEqual(cycle.dirt(since: leap, at: leap, calendar: cal), 0)
        XCTAssertEqual(cycle.dirt(since: leap, at: try day(cal, 2024, 3, 1), calendar: cal), 0.5)
        XCTAssertEqual(cycle.dirt(since: leap, at: try day(cal, 2024, 3, 2), calendar: cal), 1)
        XCTAssertEqual(cycle.dirt(since: leap, at: try day(cal, 2024, 3, 3), calendar: cal), 1.5)
    }

    func testTwiceWeeklyIsThreeAndAHalfDays() throws {
        let cal = try calendar()
        let start = try day(cal, 2026, 12, 30, 8)
        XCTAssertEqual(Cycle.weekly(2).next(after: start, calendar: cal), try day(cal, 2027, 1, 2, 20))
        XCTAssertEqual(Cycle.weekly(7).next(after: start, calendar: cal), try day(cal, 2026, 12, 31, 8))
        XCTAssertFalse(Cycle.weekly(0).valid)
        XCTAssertFalse(Cycle.months(25).valid)
        XCTAssertFalse(Cycle.days(366).valid)
    }

    func testDaylightSavingUsesWallTimeNotFixedSeconds() throws {
        let la = try calendar("America/Los_Angeles")
        for (month, date, hours) in [(3, 7, 23), (10, 31, 25)] {
            let from = try day(la, 2026, month, date)
            let due = Cycle.daily.next(after: from, calendar: la)
            XCTAssertEqual(la.component(.hour, from: due), 10)
            XCTAssertEqual(due.timeIntervalSince(from), Double(hours * 3600))
            XCTAssertEqual(Cycle.daily.dirt(since: from, at: due, calendar: la), 1)
            XCTAssertEqual(Cycle.weekly(7).next(after: from, calendar: la), due)
        }
    }

    func testElapsedCalendarDaysDependOnTimeZone() throws {
        let utc = try calendar()
        let tokyo = try calendar("Asia/Tokyo")
        let early = try day(utc, 2026, 12, 31, 14)
        let late = try day(utc, 2026, 12, 31, 16)
        XCTAssertEqual(HouseCalendar.days(from: early, to: late, calendar: utc), 0)
        XCTAssertEqual(HouseCalendar.days(from: early, to: late, calendar: tokyo), 1)
    }

    func testBackfillSplitsGapAndUndoRejoinsHistory() throws {
        let cal = HouseCalendar.current
        let start = try day(cal, 2026, 1, 1)
        let middle = try day(cal, 2026, 1, 5)
        let end = try day(cal, 2026, 1, 9)
        var house = fixture(start)
        let id = house.chores[0].id
        let recent = try XCTUnwrap(house.finish(id, at: end, personID: nil))
        XCTAssertEqual(recent.dirt, 2)
        let backfill = try XCTUnwrap(house.finish(id, at: middle, personID: nil))
        XCTAssertEqual(house.chores.first?.lastDone, end)
        XCTAssertEqual(house.logs.first?.previous, middle)
        XCTAssertEqual(house.logs.first?.dirt, 1)
        XCTAssertEqual(backfill.previous, start)
        XCTAssertNil(house.finish(id, at: middle, personID: nil))
        XCTAssertEqual(house.points, 20)
        house.undo(backfill.id)
        XCTAssertEqual(house.logs, [recent])
        house.undo(recent.id)
        XCTAssertEqual(house.chores.first?.lastDone, start)
        XCTAssertEqual(house.points, 0)
    }

    func testUndoMostRecentKeepsBackfillAsCurrent() throws {
        let cal = HouseCalendar.current
        let start = try day(cal, 2026, 12, 20)
        let older = try day(cal, 2026, 12, 28)
        let later = try day(cal, 2027, 1, 1)
        var house = fixture(start)
        let id = house.chores[0].id
        let log = try XCTUnwrap(house.finish(id, at: later, personID: nil))
        house.finish(id, at: older, personID: nil)
        house.undo(log.id)
        XCTAssertEqual(house.chores.first?.lastDone, older)
        XCTAssertEqual(house.due(at: later).count, 1)
    }

    func testSnoozePreservesDirtAndReturnsOnUndo() throws {
        let cal = HouseCalendar.current
        let start = try day(cal, 2026, 1, 1)
        let due = try day(cal, 2026, 1, 5)
        let later = try day(cal, 2026, 1, 8)
        var house = fixture(start)
        house.chores[0].snoozedUntil = later
        let chore = house.chores[0]
        XCTAssertTrue(house.due(at: due).isEmpty)
        XCTAssertEqual(house.due(at: later), [chore])
        XCTAssertEqual(house.worst(in: chore.roomID, at: due)?.dirt(at: due), 1)
        XCTAssertEqual(house.cleanliness(at: due), 0)
        let member = house.people[0].id
        let log = try XCTUnwrap(house.finish(chore.id, at: due, personID: member))
        XCTAssertNil(house.chores[0].snoozedUntil)
        XCTAssertEqual(house.lastPersonID, member)
        XCTAssertEqual(house.cleanliness(at: due), 100)
        house.undo(log.id)
        XCTAssertEqual(house.chores.first, chore)
        XCTAssertNil(house.lastPersonID)
    }

    func testBothUndoOrdersRestoreSnoozeAndReminder() throws {
        let cal = HouseCalendar.current
        let start = try day(cal, 2026, 1, 1)
        let snooze = try day(cal, 2026, 1, 10)
        let now = try day(cal, 2026, 1, 5)
        for earlierFirst in [true, false] {
            var house = fixture(start)
            house.chores[0].cycle = .daily
            house.chores[0].reminder = true
            house.chores[0].snoozedUntil = snooze
            let item = house.chores[0]
            let a = try XCTUnwrap(house.finish(item.id, at: day(cal, 2026, 1, 3), personID: nil))
            let b = try XCTUnwrap(house.finish(item.id, at: day(cal, 2026, 1, 4), personID: nil))
            house.undo(earlierFirst ? a.id : b.id)
            house.undo(earlierFirst ? b.id : a.id)
            XCTAssertEqual(house.chores, [item])
            XCTAssertTrue(house.due(at: now).isEmpty)
            XCTAssertEqual(Reminders.plan(house, from: now).first?.date, snooze)
        }
    }

    func testUndoKeepsMoreRecentSnooze() throws {
        let cal = HouseCalendar.current
        var house = fixture(try day(cal, 2026, 1, 1))
        let id = house.chores[0].id
        house.chores[0].snoozedUntil = try day(cal, 2026, 1, 10)
        let a = try XCTUnwrap(house.finish(id, at: day(cal, 2026, 1, 3), personID: nil))
        let revised = try day(cal, 2026, 1, 8)
        house.chores[0].snoozedUntil = revised
        let b = try XCTUnwrap(house.finish(id, at: day(cal, 2026, 1, 4), personID: nil))
        house.undo(a.id)
        house.undo(b.id)
        XCTAssertEqual(house.chores[0].snoozedUntil, revised)
    }

    func testStreakAcrossMissingLocalMidnight() throws {
        let cal = try calendar("America/Santiago")
        let fifth = try day(cal, 2026, 9, 5)
        let sixth = try day(cal, 2026, 9, 6)
        var house = fixture(try day(cal, 2026, 9, 1))
        let id = house.chores[0].id
        house.finish(id, at: fifth, personID: nil)
        XCTAssertEqual(house.stats(month: sixth, now: sixth, calendar: cal).streak, 1)
        house.finish(id, at: sixth, personID: nil)
        XCTAssertEqual(house.stats(month: sixth, now: sixth, calendar: cal).streak, 2)
    }

    func testBudgetSkipsExpensiveItemsWithoutReordering() throws {
        let cal = HouseCalendar.current
        let start = try day(cal, 2026, 1, 1)
        let now = try day(cal, 2026, 1, 10)
        var house = fixture(start)
        let room = house.rooms[0].id
        house.chores = [30, 6, 5, 4, 2, 1].enumerated().map { index, duration in
            Chore(roomID: room, name: "Task \(index)", icon: "drop", cycle: .days(index + 1),
                  minutes: duration, lastDone: start)
        }
        house.chores.reverse()
        XCTAssertEqual(house.due(at: now).map(\.minutes), [30, 6, 5, 4, 2, 1])
        XCTAssertEqual(house.pick(minutes: 10, at: now).map(\.minutes), [6, 4])
        XCTAssertEqual(house.pick(minutes: 20, at: now).map(\.minutes), [6, 5, 4])
        XCTAssertEqual(house.pick(minutes: 30, at: now).map(\.minutes), [30])
        XCTAssertTrue(house.pick(minutes: 0, at: now).isEmpty)
    }

    func testCleanupSchedulesOnceAndTracksChecksUndoAndDeletion() throws {
        let now = try day(HouseCalendar.current, 2026, 12, 23)
        var house = House.demo("home", now: now)
        for n in [3, 7, 14] {
            house.startPlan(days: n, at: now)
            let plan = try XCTUnwrap(house.plan)
            XCTAssertEqual(plan.days.count, n)
            XCTAssertEqual(plan.total, house.chores.count)
            XCTAssertEqual(Set(plan.days.joined()), Set(house.chores.map(\.id)))
            XCTAssertEqual(plan.days.first?.first, house.chores.first?.id)
        }
        let id = house.chores[0].id
        let log = try XCTUnwrap(house.finish(id, at: now.addingTimeInterval(1), personID: nil))
        XCTAssertEqual(house.plan?.done, Set([id]))
        house.undo(log.id)
        XCTAssertEqual(house.plan?.progress, 0)
        house.removeRoom(house.rooms[0].id)
        XCTAssertEqual(house.plan?.total, house.chores.count)
        XCTAssertNoThrow(try house.validate())
    }

    func testMonthStatsPreserveDeletedMemberAndStreakAcrossYear() throws {
        let cal = HouseCalendar.current
        let december = try day(cal, 2026, 12, 31)
        let january = try day(cal, 2027, 1, 1)
        let now = try day(cal, 2027, 1, 2)
        var house = fixture(try day(cal, 2026, 12, 1))
        let id = house.chores[0].id
        let person = house.people[0].id
        house.chores[0].assignee = person
        house.finish(id, at: december, personID: person)
        house.finish(id, at: january, personID: person)
        house.removePerson(person)
        XCTAssertNil(house.chores[0].assignee)
        XCTAssertNil(house.lastPersonID)
        let stats = house.stats(month: january, now: now)
        XCTAssertEqual(stats.total, 1)
        XCTAssertEqual(stats.streak, 2)
        XCTAssertEqual(stats.days, [1: 1])
        XCTAssertEqual(stats.people[person], 1)
        XCTAssertEqual(stats.star, "Kai")
        XCTAssertEqual(stats.minutes, 5)
        XCTAssertEqual(stats.mostDone, "Vacuum")
        XCTAssertEqual(house.stats(month: december, now: now).mostDelayed, "Vacuum")
        XCTAssertNoThrow(try house.validate())
    }

    func testTemplatesAndDemoStates() throws {
        let templates = RoomTemplate.all
        XCTAssertGreaterThanOrEqual(templates.count, 10)
        let presets = templates.flatMap(\.presets)
        XCTAssertGreaterThanOrEqual(presets.count, 48)
        XCTAssertEqual(Set(presets.map(\.id)).count, presets.count)
        XCTAssertTrue(presets.allSatisfy { $0.cycle.valid && $0.minutes > 0 && !$0.title.isEmpty })
        XCTAssertTrue(templates.allSatisfy { $0.presets.contains(where: \.selected) })
        let now = try day(HouseCalendar.current, 2026, 12, 23)
        let home = House.demo("home", now: now)
        XCTAssertEqual(home.rooms.first?.template, "kitchen")
        XCTAssertEqual(home.rooms.prefix(4).map(\.template), ["kitchen", "living", "bathroom", "bedroom"])
        XCTAssertEqual(home.cleanliness(at: now), 26)
        XCTAssertEqual(home.due(at: now).count, 6)
        XCTAssertEqual(home.chores.first?.ageDays(at: now), 23)
        XCTAssertEqual(home.pick(minutes: 20, at: now).count, 3)
        XCTAssertNoThrow(try home.validate())
        let clean = House.demo("clean", now: now)
        XCTAssertEqual(clean.cleanliness(at: now), 100)
        XCTAssertTrue(clean.due(at: now).isEmpty)
        let progress = try XCTUnwrap(House.demo("cleanup", now: now).plan?.progress)
        XCTAssertTrue(progress > 0 && progress < 1)
    }

    func testEveryDemoPlanCheckCanBeUndoneAndReapplied() throws {
        let now = try day(HouseCalendar.current, 2026, 12, 23)
        var house = House.demo("cleanup", now: now)
        let plan = try XCTUnwrap(house.plan)
        for id in plan.done {
            let event = try XCTUnwrap(house.logs.last { $0.choreID == id && $0.date >= plan.start })
            house.undo(event.id)
            XCTAssertEqual(house.plan?.done.contains(id), false)
            XCTAssertNotNil(house.finish(id, at: now, personID: event.personID))
            XCTAssertEqual(house.plan?.done, plan.done)
        }
        XCTAssertNoThrow(try house.validate())
    }

    func testFreeRoomsUseLiveCountAndRecoverSlotsAfterDeletion() {
        var house = House()
        for template in RoomTemplate.all.prefix(3) {
            XCTAssertTrue(house.canAddRoom(pro: false))
            house.rooms.append(Room(name: template.name, template: template.id))
        }
        XCTAssertFalse(house.canAddRoom(pro: false))
        XCTAssertTrue(house.canAddRoom(pro: true))
        house.removeRoom(house.rooms[1].id)
        XCTAssertTrue(house.canAddRoom(pro: false))
    }

    func testImportedRoomsStayInOrderAndUnlockAfterPurchaseOrDeletion() {
        var house = House.demo("home", now: Date())
        let ids = house.rooms.map(\.id)
        XCTAssertEqual(ids.filter { !house.isReadOnly($0, pro: false) }, Array(ids.prefix(3)))
        XCTAssertFalse(ids.contains { house.isReadOnly($0, pro: true) })
        house.removeRoom(ids[1])
        XCTAssertFalse(house.isReadOnly(ids[3], pro: false))
        XCTAssertTrue(house.isReadOnly(ids[4], pro: false))
    }

    func testDecorationThresholdsAndUndo() throws {
        let start = try day(HouseCalendar.current, 2026, 1, 1)
        var house = fixture(start)
        let id = house.chores[0].id
        XCTAssertTrue(house.unlockedDecoration(0))
        XCTAssertFalse(house.unlockedDecoration(-1))
        XCTAssertFalse(house.unlockedDecoration(5))
        for n in 1...30 {
            house.finish(id, at: start.addingTimeInterval(Double(n * 86400)), personID: nil)
            XCTAssertEqual(house.unlockedDecoration(1), n >= 3)
            XCTAssertEqual(house.unlockedDecoration(2), n >= 8)
            XCTAssertEqual(house.unlockedDecoration(3), n >= 15)
            XCTAssertEqual(house.unlockedDecoration(4), n >= 30)
        }
        let last = try XCTUnwrap(house.logs.last)
        house.undo(last.id)
        XCTAssertFalse(house.unlockedDecoration(4))
    }

    func testSkippingChangesNextActionButNotTheDustLayer() throws {
        let jan = try day(HouseCalendar.current, 2026, 1, 1)
        let now = try day(HouseCalendar.current, 2026, 1, 14)
        var house = fixture(jan)
        let room = house.rooms[0]
        let other = Chore(roomID: room.id, name: "Table", icon: "sparkles", cycle: .days(8),
                          minutes: 4, lastDone: jan)
        house.chores.append(other)
        XCTAssertEqual(house.nextChore(in: room.id, at: now)?.id, house.chores[0].id)
        house.chores[0].snoozedUntil = now.addingTimeInterval(86400)
        XCTAssertEqual(house.nextChore(in: room.id, at: now)?.id, other.id)
        XCTAssertEqual(house.worst(in: room.id, at: now)?.id, house.chores[0].id)
        XCTAssertEqual(house.due(at: now), [other])
    }
}
