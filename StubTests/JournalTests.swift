import XCTest
@testable import Stub

final class JournalTests: XCTestCase {
    let monday = "2026-12-28"
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")

    func testCatchUpAfterShutdownIsIdempotent() throws {
        var now = dayFromKey(monday)!
        let store = Store(url: url, now: { now })
        let first = store.add("call", to: Target(date: monday))!
        store.add("pay", to: Target(date: "2027-01-01"))
        store.add("later", to: Target(date: "2027-02-01"))
        now = dayFromKey("2027-01-04")!
        let reopened = Store(url: url, now: { now })
        XCTAssertEqual(reopened.data.journal?.count, 2)
        XCTAssertEqual(reopened.overdue(before: reopened.today).count, 2)
        reopened.settle(monday, carry: true)
        reopened.settle(monday, carry: true)
        XCTAssertEqual(reopened.item(first.id)?.date, "2027-01-04")
        reopened.update(first.id, text: "changed")
        let again = Store(url: url, now: { now })
        XCTAssertEqual(again.data.journal?[monday]?.lines.first?.title, "call")
        XCTAssertEqual(again.data, reopened.data)
    }

    func testCarryThenCompleteAndWeeklyTotals() {
        var now = dayFromKey(monday)!
        let store = Store(url: url, now: { now })
        let task = store.add("每天 9:00 药", to: Target(), today: now)!
        store.settle(monday, carry: true)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.item(task.id)?.minutes, 540)
        now = dayFromKey(addDays(monday, 1))!
        store.refreshDay()
        store.toggle(task.id, today: now)
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items.last?.date, addDays(monday, 2))
        let inbox = store.add("idea", to: Target())!
        store.toggle(inbox.id, today: now)
        let report = Report(start: monday, weekly: true, slips: store.slips(through: store.today))
        XCTAssertEqual(report.days.count, 7)
        XCTAssertEqual(report.total, 2)
        XCTAssertEqual(report.done, 2)
        XCTAssertEqual(report.days[1].done, 2)
        XCTAssertEqual(Slip.monday("2027-01-03"), monday)
        XCTAssertEqual(report.end, "2027-01-03")
    }

    func testCloseThenMoreWorkBeforeSleep() {
        var now = dayFromKey(monday)!
        let store = Store(url: url, now: { now })
        let old = store.add("old", to: Target(date: monday))!
        store.settle(monday, carry: true)
        let late = store.add("extra", to: Target(date: monday))!
        store.toggle(late.id, today: now)
        now = dayFromKey(addDays(monday, 3))!
        store.refreshDay()
        store.refreshDay()
        let receipt = store.data.journal?[monday]
        XCTAssertEqual(receipt?.lines.count, 2)
        XCTAssertEqual(receipt?.done, 1)
        XCTAssertEqual(store.item(old.id)?.date, addDays(monday, 1))
        XCTAssertEqual(Store(url: url, now: { now }).data.journal?[monday], receipt)
    }

    func testReorderRestartUndoAndEmptyDestination() {
        let now = dayFromKey(monday)!
        let store = Store(url: url, now: { now })
        let target = Target(date: monday)
        let one = store.add("8:00 a", to: target)!
        let two = store.add("9:00 b", to: target)!
        store.reorder(two.id, in: .day(monday), target: target, before: one.id)
        XCTAssertEqual(Store(url: url, now: { now }).day(monday, DaySection.morningID).first?.id, two.id)
        let undo = UndoManager()
        store.undoManager = undo
        store.reorder(one.id, in: .day(monday), target: Target(date: monday, section: DaySection.eveningID), before: nil)
        XCTAssertEqual(store.day(monday, DaySection.eveningID).first?.minutes, 480)
        undo.undo()
        XCTAssertEqual(store.day(monday, DaySection.morningID).map(\.id), [two.id, one.id])
        undo.redo()
        XCTAssertEqual(store.day(monday, DaySection.eveningID).first?.id, one.id)
    }

    func testSettleIsOneUndoStepAndSkipsRescheduled() {
        let now = dayFromKey(monday)!
        let store = Store(url: nil, now: { now })
        let item = store.add("work", to: Target(date: monday))!
        let undo = UndoManager()
        store.undoManager = undo
        store.settle(monday, carry: true)
        undo.undo()
        XCTAssertNil(store.data.journal)
        XCTAssertEqual(store.item(item.id)?.date, monday)
        undo.redo()
        let later = addDays(monday, 4)
        store.setDate(item.id, later)
        store.settle(monday, carry: true)
        XCTAssertEqual(store.item(item.id)?.date, later)
    }
}

extension JournalTests {
    func testMovingPendingTasksDoesNotCountAsFinishingThem() {
        let now = dayFromKey(monday)!
        let store = Store(url: url, now: { now })
        let a = store.add("9:00 a", to: Target(date: monday))!
        let b = store.add("10:00 b", to: Target(date: monday))!
        store.toggle(a.id, today: now)
        store.settle(monday, carry: true)
        let again = Store(url: url, now: { now })
        XCTAssertEqual(again.balance.done, 1)
        XCTAssertEqual(again.balance.total, 2)
        XCTAssertEqual(again.balance.carried, 1)
        XCTAssertEqual(again.data.journal?[monday]?.lines.map(\.id), [a.id, b.id])
        XCTAssertEqual(again.widgetSnapshot().days[monday], .init(completed: 1, total: 2, carried: 1))
        again.setDate(b.id, monday)
        XCTAssertEqual(again.balance.carried, 0)
        XCTAssertEqual(again.widgetSnapshot().days[monday]?.titles, ["b"])
    }
}

extension JournalTests {
    func testBoxNavigationLeavesOriginalScopeIntact() {
        let now = dayFromKey(monday)!
        let store = Store(url: nil, now: { now })
        let older = addDays(monday, -9)
        store.add("first", to: Target(date: older))
        store.add("second", to: Target(date: monday))
        let app = AppState()
        app.scope = .inbox
        app.showBox = true
        app.navigate(-1, store: store)
        XCTAssertEqual(app.selectedSlip, older)
        app.weekly = true
        XCTAssertEqual(app.ticket(store: store, style: .thermal).report.start, Slip.monday(older))
        app.navigate(1, store: store)
        XCTAssertEqual(app.selectedSlip, monday)
        app.showBox = false
        XCTAssertNil(app.selectedSlip)
        XCTAssertFalse(app.weekly)
        XCTAssertEqual(app.scope, .inbox)
    }
}

extension JournalTests {
    func testSlipRespectsSectionOrderBeforeManualPosition() {
        let now = dayFromKey(monday)!
        let store = Store(url: nil, now: { now })
        let first = store.add("9:00 first", to: Target(date: monday, section: DaySection.morningID))!
        let second = store.add("14:00 second", to: Target(date: monday, section: DaySection.afternoonID))!
        let third = store.add("21:00 third", to: Target(date: monday, section: DaySection.eveningID))!
        store.reorder(third.id, in: .day(monday), target: Target(date: monday, section: DaySection.afternoonID), before: second.id)
        let slip = store.slips(through: monday)[monday]
        XCTAssertEqual(slip?.lines.map(\.title), ["first", "third", "second"])
        _ = first
    }
}
