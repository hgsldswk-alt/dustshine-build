import XCTest
@testable import DustShine

final class SessionTests: XCTestCase {
    private let room = Room(name: "Bath", template: "bathroom")
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    private func chore(minutes: Int, last: Date) -> Chore {
        Chore(roomID: room.id, name: "Tub", icon: "bathtub.fill", cycle: .daily,
              minutes: minutes, reminder: true, lastDone: last)
    }

    func testColdReadFailureDoesNotReplaceRemindersAndRecoveryReschedulesOnce() async {
        await MainActor.run {
            let store = HouseStore(load: { throw StorageFailure.invalid })
            var submitted: [House] = []
            let refresh = { submitted.append(store.house) }
            XCTAssertFalse(store.reload(using: { throw StorageFailure.unavailable },
                                        reschedule: true, onRefresh: refresh))
            XCTAssertTrue(submitted.isEmpty)
            var recovered = House()
            recovered.settings.daily = true
            XCTAssertTrue(store.reload(using: { recovered }, onRefresh: refresh))
            XCTAssertEqual(submitted, [recovered])
            XCTAssertTrue(store.reload(using: { recovered }, onRefresh: refresh))
            XCTAssertEqual(submitted.count, 1)
            XCTAssertFalse(store.reload(using: { throw StorageFailure.invalid },
                                        reschedule: true, onRefresh: refresh))
            XCTAssertEqual(store.house, recovered)
            XCTAssertEqual(submitted.count, 1)
            XCTAssertTrue(store.reload(using: { House() }, reschedule: true, onRefresh: refresh))
            XCTAssertEqual(submitted, [recovered, House()])
        }
    }

    func testUnverifiedEntitlementCannotGrantOrOverrideVerifiedPurchase() {
        var state = EntitlementState.absent
        state.includeUnverified()
        XCTAssertEqual(state, .unverified)
        state.includeVerified(revoked: true)
        state.includeUnverified()
        XCTAssertEqual(state, .revoked)
        state.includeVerified(revoked: false)
        state.includeUnverified()
        XCTAssertEqual(state, .unlocked)
    }

    func testVerificationFailureLeavesCachedAccessUntouched() async {
        await MainActor.run {
            let store = HouseStore(load: { House() })
            let cached = Access.isPro
            store.applyEntitlement(.unverified)
            XCTAssertEqual(store.isPro, cached)
            XCTAssertEqual(Access.isPro, cached)
            XCTAssertEqual(store.purchaseStatus, .verificationFailed)
        }
    }

    func testSingleTimerDoesNotCountDownUntilStarted() {
        var timer = TimerSession([chore(minutes: 3, last: start)])
        XCTAssertNil(timer.deadline)
        XCTAssertFalse(timer.started)
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(300)), 180)
        timer.extend(at: start)
        XCTAssertEqual(timer.total, 480)
        timer.toggle(at: start)
        XCTAssertTrue(timer.started)
        XCTAssertEqual(timer.deadline, start.addingTimeInterval(480))
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(-5)), 480)
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(1.2)), 479)
    }

    func testGroupTimerSurvivesPauseRelaunchAndResume() throws {
        var timer = TimerSession([chore(minutes: 3, last: start), chore(minutes: 2, last: start)])
        XCTAssertEqual(timer.total, 300)
        timer.toggle(at: start)
        timer.toggle(at: start.addingTimeInterval(50))
        XCTAssertNil(timer.deadline)
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(900)), 250)
        timer.extend(at: start.addingTimeInterval(900))
        let data = try JSONEncoder().encode(timer)
        var restored = try JSONDecoder().decode(TimerSession.self, from: data)
        XCTAssertEqual(restored.id, timer.id)
        XCTAssertEqual(restored.chores, timer.chores)
        restored.toggle(at: start.addingTimeInterval(900))
        XCTAssertEqual(restored.deadline, start.addingTimeInterval(1450))
        XCTAssertEqual(restored.remaining(at: start.addingTimeInterval(1450)), 0)
    }

    func testOvertimeAndAddingTimeAfterExpiry() {
        var timer = TimerSession([chore(minutes: 1, last: start)])
        timer.toggle(at: start)
        timer.extend(at: start.addingTimeInterval(30))
        XCTAssertEqual(timer.deadline, start.addingTimeInterval(360))
        let later = start.addingTimeInterval(900)
        XCTAssertEqual(timer.remaining(at: later), 0)
        timer.toggle(at: later)
        XCTAssertEqual(timer.remaining(at: later), 0)
        timer.extend(at: later)
        XCTAssertEqual(timer.remaining(at: later), 300)
    }

    func testAlarmUsesRemainingTimeAfterAuthorization() {
        var timer = TimerSession([chore(minutes: 1, last: start)])
        XCTAssertNil(timer.alarmDelay(at: start))
        timer.toggle(at: start)
        XCTAssertEqual(timer.alarmDelay(at: start.addingTimeInterval(15.25)), 44.75)
        XCTAssertEqual(timer.alarmDelay(at: start.addingTimeInterval(59.75)), 0.25)
        XCTAssertNil(timer.alarmDelay(at: start.addingTimeInterval(60)))
        XCTAssertNil(timer.alarmDelay(at: start.addingTimeInterval(90)))
        timer.toggle(at: start.addingTimeInterval(20))
        XCTAssertNil(timer.alarmDelay(at: start.addingTimeInterval(25)))
    }

    func testChoreRemindersFollowSnoozeAndMoveAfterCompletion() throws {
        var house = House()
        house.rooms = [room]
        var item = chore(minutes: 1, last: start)
        item.snoozedUntil = item.dueDate.addingTimeInterval(3600)
        house.chores = [item]
        let notice = try XCTUnwrap(Reminders.plan(house, from: start).first)
        XCTAssertEqual(notice.date, item.snoozedUntil)
        XCTAssertEqual(notice.route, "dustshine://room/" + room.id.uuidString)
        XCTAssertTrue(Reminders.plan(house, from: notice.date).isEmpty)
        house.finish(item.id, at: notice.date, personID: nil)
        let next = try XCTUnwrap(Reminders.plan(house, from: notice.date).first)
        XCTAssertEqual(next.date, house.chores[0].dueDate)
        XCTAssertNotEqual(next.id, notice.id)
        house.chores[0].reminder = false
        XCTAssertTrue(Reminders.plan(house, from: start).isEmpty)
    }

    func testDailySummariesProjectDueCountsAtScheduledLocalTime() throws {
        var house = House()
        house.rooms = [room]
        let cal = house.calendar
        let morning = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 8)))
        var item = chore(minutes: 2, last: morning)
        item.reminder = false
        house.chores = [item]
        house.settings.daily = true
        house.settings.hour = 9
        house.settings.minute = 15
        let list = Reminders.plan(house, from: morning, limit: 2)
        XCTAssertEqual(list.count, 2)
        let first = try XCTUnwrap(list.first)
        let second = try XCTUnwrap(list.last)
        XCTAssertEqual(cal.component(.hour, from: first.date), 9)
        XCTAssertEqual(cal.component(.minute, from: first.date), 15)
        XCTAssertEqual(first.title, LF("今天该做 %d 件", 0))
        XCTAssertEqual(second.title, LF("今天该做 %d 件", 1))
        XCTAssertEqual(Reminders.plan(house, from: first.date, limit: 1).first?.id, second.id)
    }

    func testReminderCapacityReservesTimerAndIncludesBothKinds() {
        var house = House()
        house.settings.daily = true
        house.rooms = [room]
        house.chores = (0..<100).map { i in chore(minutes: 1, last: start.addingTimeInterval(Double(i))) }
        let list = Reminders.plan(house, from: start)
        XCTAssertEqual(list.count, 63)
        XCTAssertEqual(Set(list.map(\.id)).count, list.count)
        XCTAssertEqual(list.map(\.date), list.map(\.date).sorted())
        XCTAssertTrue(list.contains { $0.route == "dustshine://today" })
        XCTAssertTrue(list.contains { $0.route.contains("/room/") })
        XCTAssertTrue(Reminders.plan(house, from: start, limit: 0).isEmpty)
    }

    func testWidgetRejectsStaleTapsAndCreditsLastPerson() {
        var house = House()
        house.rooms = [room]
        let person = Person(name: "A", emoji: "🐱", color: 1)
        house.people = [person]
        house.lastPersonID = person.id
        let item = chore(minutes: 2, last: start)
        house.chores = [item]
        let version = CompleteChore.token(item)
        XCTAssertTrue(CompleteChore.record(item.id, version: version, in: &house, at: item.dueDate))
        XCTAssertFalse(CompleteChore.record(item.id, version: version, in: &house,
                                            at: item.dueDate.addingTimeInterval(1)))
        XCTAssertEqual(house.logs.count, 1)
        XCTAssertEqual(house.logs.first?.personID, person.id)
    }

    func testWidgetRejectsRemovedAndPostponedItems() {
        var house = House()
        house.rooms = [room]
        let item = chore(minutes: 2, last: start)
        let version = CompleteChore.token(item)
        XCTAssertFalse(CompleteChore.record(item.id, version: version, in: &house, at: item.dueDate))
        house.chores = [item]
        house.chores[0].snoozedUntil = item.dueDate.addingTimeInterval(600)
        XCTAssertFalse(CompleteChore.record(item.id, version: version, in: &house, at: item.dueDate))
        XCTAssertTrue(house.logs.isEmpty)
    }
}
