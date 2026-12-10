import XCTest
@testable import Stub

final class StubTests: XCTestCase {
    func testParseEntry() {
        XCTAssertEqual(parseEntry("9:30 Run 5km").minutes, 570)
        XCTAssertEqual(parseEntry("21：05 读书").title, "读书")
        XCTAssertNil(parseEntry("25:00 nope").minutes)
        XCTAssertNil(parseEntry("3.5km run").minutes)
        XCTAssertEqual(parseEntry("  just text ").title, "just text")
    }

    func testDayKeyRoundTrip() {
        let d = gregorian.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23))!
        XCTAssertEqual(dayKey(d), "2026-03-07")
        XCTAssertEqual(dayKey(dayFromKey("2026-03-07")!), "2026-03-07")
    }

    func testFlow() {
        let s = Store(url: nil), d = Date.now
        let a = s.add("19:00 Dinner", date: d, part: .morning)!
        XCTAssertEqual(a.part, .evening, "time wins over the section it was typed in")
        XCTAssertNil(s.add("   ", date: d, part: .morning))
        s.toggle(a.id, date: d)
        s.tear(.evening, date: d)
        XCTAssertTrue(s.day(d).torn.contains(.evening))
        s.add("20:00 Read", date: d, part: .morning)
        XCTAssertFalse(s.day(d).torn.contains(.evening), "new line re-opens a torn section")
        s.update(a.id, text: "", date: d)
        XCTAssertEqual(s.day(d).items.count, 1, "empty edit deletes")
    }

    func testCarryOverAndUndo() {
        let s = Store(url: nil), um = UndoManager()
        s.undoManager = um
        let today = Date.now, yday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        let done = s.add("a", date: yday, part: .morning)!
        s.add("b", date: yday, part: .afternoon)
        s.toggle(done.id, date: yday)
        let left = s.leftovers(before: today)!
        XCTAssertEqual(left.items.map(\.title), ["b"])
        s.carryOver(from: left.key, to: today)
        XCTAssertEqual(s.day(today).items.map(\.title), ["b"])
        XCTAssertEqual(s.day(yday).items.map(\.title), ["a"])
        XCTAssertNil(s.leftovers(before: today))
        um.undo()
        XCTAssertTrue(s.day(today).items.isEmpty)
        um.redo()
        XCTAssertEqual(s.day(today).items.count, 1)
    }

    func testPersistenceAndCorruptFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stub-\(UUID()).json")
        let s = Store(url: url)
        s.add("09:00 persisted", date: .now, part: .morning)
        s.saveNow()
        XCTAssertEqual(Store(url: url).day(.now).items.first?.title, "persisted")
        try Data("garbage".utf8).write(to: url)
        let r = Store(url: url)
        XCTAssertNotNil(r.recoveredFile)
        XCTAssertEqual(try String(contentsOf: r.recoveredFile!, encoding: .utf8), "garbage")
    }
}
