import XCTest
import SwiftUI
@testable import Stub

/// Wednesday 2026-12-09, 10:00 — fixed so date words resolve the same way every run.
private let wed = gregorian.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 10))!

final class ParseTests: XCTestCase {
    func p(_ s: String) -> Entry { parseEntry(s, today: wed) }

    func testTimes() {
        XCTAssertEqual(p("9:30 Run 5km").minutes, 570)
        XCTAssertEqual(p("21：05 读书").title, "读书")
        XCTAssertEqual(p("9.30 standup").minutes, 570)
        XCTAssertEqual(p("Dentist 3pm").minutes, 15 * 60)
        XCTAssertEqual(p("下午3点 开会").minutes, 15 * 60)
        XCTAssertEqual(p("晚上8点半 健身").minutes, 20 * 60 + 30)
        XCTAssertNil(p("25:00 nope").minutes)
        XCTAssertNil(p("3.5km run").minutes)
        XCTAssertEqual(p("Read chapter 2.10").title, "Read chapter 2.10", "a dot time only counts at the start")
        XCTAssertEqual(p("eat 1/2 pizza").title, "eat 1/2 pizza", "words in the middle are text")
        XCTAssertEqual(p("Read 20 pages").minutes, nil)
    }

    func testDates() {
        XCTAssertEqual(p("明天 开会").date, "2026-12-10")
        XCTAssertEqual(p("明天开会"), Entry(title: "开会", date: "2026-12-10"), "glued Chinese date word")
        XCTAssertEqual(p("明天的计划").title, "明天的计划")
        XCTAssertEqual(p("明天下午3点开会"), Entry(title: "开会", minutes: 15 * 60, date: "2026-12-10"))
        XCTAssertEqual(p("周五 交报告").date, "2026-12-11")
        XCTAssertEqual(p("周三 x").date, "2026-12-09", "this weekday counts today")
        XCTAssertEqual(p("下周一 x").date, "2026-12-14")
        XCTAssertEqual(p("下周三 x").date, "2026-12-16")
        XCTAssertEqual(p("report friday").date, "2026-12-11")
        XCTAssertEqual(p("12/20 party").date, "2026-12-20")
        XCTAssertEqual(p("1/3 party").date, "2027-01-03", "a passed month/day means next year")
        XCTAssertEqual(p("12月25日 圣诞").date, "2026-12-25")
        XCTAssertNil(p("2/30 x").date)
        XCTAssertEqual(p("明天").title, "明天", "never eats the whole line")
    }

    func testRepeatAndList() {
        let e = p("每天 8点 吃维生素")
        XCTAssertEqual(e, Entry(title: "吃维生素", minutes: 8 * 60, date: "2026-12-09", repeats: .daily))
        XCTAssertEqual(p("周五 交报告 #工作").listName, "工作")
        XCTAssertEqual(Repeat.daily.next(after: "2026-12-09", today: wed), "2026-12-10")
        XCTAssertEqual(Repeat.daily.next(after: "2026-12-01", today: wed), "2026-12-10", "an overdue daily comes back tomorrow")
        XCTAssertEqual(Repeat.weekdays.next(after: "2026-12-11", today: wed), "2026-12-14", "Friday → Monday")
        XCTAssertEqual(Repeat.weekly.next(after: "2026-12-11", today: wed), "2026-12-18")
        XCTAssertEqual(Repeat.monthly.next(after: "2026-12-31", today: wed), "2027-01-31")
    }
}

final class StoreTests: XCTestCase {
    let today = "2026-12-09"

    func testAddLandsWhereTheLineSays() {
        let s = Store(url: nil)
        let work = s.addList("工作")!
        let a = s.add("19:00 Dinner", to: Target(date: today, section: DaySection.morningID), today: wed)!
        XCTAssertEqual(a.section, DaySection.morningID, "section from add row wins; time does not auto-place")
        XCTAssertEqual(a.minutes, 19 * 60)
        let b = s.add("明天 交报告 #工作", to: Target(date: today), today: wed)!
        XCTAssertEqual(b.date, "2026-12-10")
        XCTAssertEqual(b.list, work.id)
        XCTAssertEqual(b.section, s.sections[0].id)
        let c = s.add("Buy milk #nosuchlist", to: Target(), today: wed)!
        XCTAssertEqual(c.title, "Buy milk #nosuchlist", "unknown #tags stay text")
        XCTAssertNil(s.add("   ", to: Target()))
    }

    func testViews() {
        let s = Store(url: nil)
        let work = s.addList("Work")!
        s.add("old thing", to: Target(date: "2026-12-07"), today: wed)
        s.add("today thing", to: Target(date: today), today: wed)
        s.add("idea", to: Target(), today: wed)
        s.add("roadmap", to: Target(list: work.id), today: wed)
        s.add("ship", to: Target(date: "2026-12-12", list: work.id), today: wed)
        XCTAssertEqual(s.overdue(before: today).map(\.title), ["old thing"])
        XCTAssertEqual(s.inbox.map(\.title), ["idea"], "Inbox = no date and no list")
        XCTAssertEqual(s.upcoming(after: today).map(\.title), ["ship"])
        XCTAssertEqual(s.items(in: work.id).map(\.title), ["roadmap", "ship"])
        XCTAssertEqual(s.search("SHIP").map(\.title), ["ship"])
        XCTAssertEqual(s.number(today), 2, "one earlier day had tasks")
    }

    func testRepeatingToggleAndUndoCheck() {
        let s = Store(url: nil)
        let r = s.add("每天 8点 vitamins", to: Target(), today: wed)!
        s.toggle(r.id, today: wed)
        let next = s.items.first { $0.id != r.id }!
        XCTAssertEqual(next.date, "2026-12-10")
        XCTAssertNil(next.doneAt)
        XCTAssertEqual(next.repeats, .daily)
        s.toggle(r.id, today: wed)
        XCTAssertEqual(s.items.count, 1, "un-checking takes the untouched copy back")
    }

    func testListsAndDetail() {
        let s = Store(url: nil)
        let l = s.addList("Home")!
        XCTAssertEqual(s.addList("home")?.id, l.id, "same name, any case → same list")
        let t = s.add("fix sink", to: Target(list: l.id), today: wed)!
        var edited = t
        edited.notes = "washer is 1/2 inch"; edited.date = today; edited.minutes = 14 * 60; edited.section = DaySection.afternoonID
        s.replace(edited)
        XCTAssertEqual(s.item(t.id)?.notes, "washer is 1/2 inch")
        XCTAssertEqual(s.item(t.id)?.section, DaySection.afternoonID)
        s.deleteList(l.id)
        XCTAssertTrue(s.lists.isEmpty)
        XCTAssertNil(s.item(t.id)?.list, "tasks outlive their list")
        XCTAssertEqual(s.item(t.id)?.date, today)
    }

    func testUndoTearAndInlineEdit() {
        let s = Store(url: nil), um = UndoManager()
        let a = s.add("9:00 a", to: Target(date: today), today: wed)!
        s.toggle(a.id, today: wed)
        s.tear(DaySection.morningID, day: today)
        XCTAssertTrue(s.torn(today).contains(DaySection.morningID))
        s.add("10:00 b", to: Target(date: today), today: wed)
        XCTAssertFalse(s.torn(today).contains(DaySection.morningID), "a new line re-opens a torn section")
        // Attach undo only now: with no run loop turning, every change so far would be one undo group.
        s.undoManager = um
        s.update(a.id, text: "明天 a2", today: wed)
        XCTAssertEqual(s.item(a.id)?.date, "2026-12-10")
        XCTAssertEqual(s.item(a.id)?.title, "a2")
        um.undo()
        XCTAssertEqual(s.item(a.id)?.date, today)
        s.update(a.id, text: "")
        XCTAssertNil(s.item(a.id), "empty edit deletes")
    }

    func testCuttingSectionFinishesItsOpenTasks() {
        let s = Store(url: nil), um = UndoManager()
        let a = s.add("19:00 a", to: Target(date: today, section: DaySection.eveningID), today: wed)!
        let b = s.add("20:00 b 每天", to: Target(date: today, section: DaySection.eveningID), today: wed)!
        s.undoManager = um
        s.tear(DaySection.eveningID, day: today, today: wed)
        XCTAssertTrue(s.torn(today).contains(DaySection.eveningID))
        XCTAssertTrue(s.item(a.id)!.isDone && s.item(b.id)!.isDone)
        XCTAssertEqual(s.items.count, 3, "the daily one prints its next occurrence")
        um.undo()
        XCTAssertFalse(s.torn(today).contains(DaySection.eveningID))
        XCTAssertFalse(s.item(a.id)!.isDone || s.item(b.id)!.isDone, "one undo puts it all back")
        XCTAssertEqual(s.items.count, 2)
    }

    func testPersistenceMigrationAndCorruptFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stub-\(UUID()).json")
        // A 1.0 file: one bucket per day plus "later".
        let id = UUID()
        let v1 = """
        {"2026-12-08":{"items":[{"id":"\(id)","title":"old","minutes":540,"part":"morning","created":"2026-12-08T09:00:00Z"}],"torn":["evening"]},
         "later":{"items":[{"id":"\(UUID())","title":"someday","part":"morning","created":"2026-12-08T09:00:00Z"}],"torn":[]}}
        """
        try Data(v1.utf8).write(to: url)
        let s = Store(url: url)
        XCTAssertNil(s.recoveredFile)
        XCTAssertEqual(s.sections.map(\.id), [DaySection.morningID, DaySection.afternoonID, DaySection.eveningID])
        XCTAssertEqual(s.item(id)?.date, "2026-12-08")
        XCTAssertEqual(s.item(id)?.section, DaySection.morningID)
        XCTAssertEqual(s.inbox.map(\.title), ["someday"])
        XCTAssertEqual(s.torn("2026-12-08"), [DaySection.eveningID])
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.deletingPathExtension().appendingPathExtension("v1-backup.json").path))

        s.add("persisted", to: Target(), today: wed)
        XCTAssertEqual(Store(url: url).inbox.count, 2, "saved as v3 and read back")

        try Data("garbage".utf8).write(to: url)
        let r = Store(url: url)
        XCTAssertNotNil(r.recoveredFile)
        XCTAssertEqual(try String(contentsOf: r.recoveredFile!, encoding: .utf8), "garbage")
    }

    func testMigrationFromV2ArchiveWithoutSections() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stub-v2-\(UUID()).json")
        let morningID = UUID(), afternoonID = UUID(), eveningID = UUID()
        let v2 = """
        {
          "version": 2,
          "items": [
            {"id":"\(morningID)","title":"m","notes":"","date":"2026-12-09","minutes":540,"part":"morning","created":"2026-12-09T09:00:00Z"},
            {"id":"\(afternoonID)","title":"a","notes":"","date":"2026-12-09","minutes":840,"part":"afternoon","created":"2026-12-09T09:00:00Z"},
            {"id":"\(eveningID)","title":"e","notes":"","date":"2026-12-09","minutes":1200,"part":"evening","created":"2026-12-09T09:00:00Z"}
          ],
          "lists": [],
          "torn": {"2026-12-09": ["afternoon"]}
        }
        """
        try Data(v2.utf8).write(to: url)
        let s = Store(url: url)
        XCTAssertNil(s.recoveredFile)
        XCTAssertEqual(s.sections.map(\.id), [DaySection.morningID, DaySection.afternoonID, DaySection.eveningID])
        XCTAssertEqual(s.sections.map(\.icon), ["sunrise", "sun.max", "moon"])
        XCTAssertEqual(s.item(morningID)?.section, DaySection.morningID)
        XCTAssertEqual(s.item(afternoonID)?.section, DaySection.afternoonID)
        XCTAssertEqual(s.item(eveningID)?.section, DaySection.eveningID)
        XCTAssertEqual(s.torn("2026-12-09"), [DaySection.afternoonID])

        // Custom section persists across reload.
        let custom = s.addSection("Stub 1.2")!
        let reloaded = Store(url: url)
        XCTAssertEqual(reloaded.sections.last, custom)
        XCTAssertEqual(reloaded.item(afternoonID)?.section, DaySection.afternoonID)
    }

    func testSectionAddRenameReorderDeleteWithTasks() {
        let s = Store(url: nil), um = UndoManager()
        let project = s.addSection("  Project A  ")!
        XCTAssertEqual(project.name, "Project A")
        XCTAssertEqual(project.icon, "bookmark")
        XCTAssertNil(s.addSection("   "))
        XCTAssertEqual(s.sections.count, 4)

        // Rename & ignore blank rename
        s.renameSection(project.id, "Deep Work")
        XCTAssertEqual(s.section(project.id)?.name, "Deep Work")
        s.renameSection(project.id, "   ")
        XCTAssertEqual(s.section(project.id)?.name, "Deep Work")

        // Reorder to top
        s.moveSection(project.id, to: 0)
        XCTAssertEqual(s.sections.first?.id, project.id)

        // Put a task in morning (now index 1) and tear Deep Work (index 0)
        let tMorning = s.add("Morning task", to: Target(date: today, section: DaySection.morningID), today: wed)!
        let tProject = s.add("Project task", to: Target(date: today, section: project.id), today: wed)!
        s.tear(project.id, day: today, today: wed)
        XCTAssertTrue(s.torn(today).contains(project.id))

        // Delete morning → tasks move into first remaining section (project) and re-open it
        s.undoManager = um
        s.deleteSection(DaySection.morningID)
        XCTAssertNil(s.section(DaySection.morningID))
        XCTAssertEqual(s.item(tMorning.id)?.section, project.id)
        XCTAssertFalse(s.torn(today).contains(project.id), "moving tasks into a torn section re-opens it")

        // Undo puts morning and its task back in one step
        um.undo()
        XCTAssertNotNil(s.section(DaySection.morningID))
        XCTAssertEqual(s.item(tMorning.id)?.section, DaySection.morningID)
        XCTAssertTrue(s.torn(today).contains(project.id))

        // Deleting the first section moves its tasks into the new first remaining section (morning)
        s.deleteSection(project.id)
        XCTAssertEqual(s.sections.first?.id, DaySection.morningID)
        XCTAssertEqual(s.item(tProject.id)?.section, DaySection.morningID)
        XCTAssertFalse(s.torn(today).contains(project.id))

        // Cannot delete the last remaining section
        s.deleteSection(DaySection.afternoonID)
        s.deleteSection(DaySection.eveningID)
        XCTAssertEqual(s.sections.count, 1)
        s.deleteSection(DaySection.morningID)
        XCTAssertEqual(s.sections.count, 1, "the last section cannot be deleted")
    }

    func testNewTaskPlacementWithoutTimeAutoPlacement() {
        let s = Store(url: nil)
        let custom = s.addSection("Launch")!
        s.moveSection(custom.id, to: 0)
        let second = s.sections[1]

        // Adding with a late evening time from the second section stays in the second section
        let timed = s.add("21:30 Night deploy", to: Target(date: today, section: second.id), today: wed)!
        XCTAssertEqual(timed.section, second.id)
        XCTAssertEqual(timed.minutes, 21 * 60 + 30)

        // Inline time edit does not move the task to another section
        s.update(timed.id, text: "8:00 Morning deploy", today: wed)
        XCTAssertEqual(s.item(timed.id)?.minutes, 8 * 60)
        XCTAssertEqual(s.item(timed.id)?.section, second.id)

        // Adding without a section target (Inbox / Upcoming / List / default Target) goes to the first section
        let fromInbox = s.add("19:00 Call", to: Target(), today: wed)!
        let fromDateOnly = s.add("14:00 Sync", to: Target(date: today), today: wed)!
        XCTAssertEqual(fromInbox.section, custom.id)
        XCTAssertEqual(fromDateOnly.section, custom.id)
    }

    func testDayKeyRoundTrip() {
        let d = gregorian.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23))!
        XCTAssertEqual(dayKey(d), "2026-03-07")
        XCTAssertEqual(dayKey(dayFromKey("2026-03-07")!), "2026-03-07")
        XCTAssertEqual(addDays("2026-12-31", 1), "2027-01-01")
    }
}

/// Renders the rip/print motion at fixed progress points as test attachments (motion-*) for eyeballing.
@MainActor
final class MotionFrames: XCTestCase {
    func testRenderFrames() {
        let store = Store.demo()
        _ = PaperTexture.image(.thermal)
        for p in [0.0, 0.3, 0.6, 1.0] {
            let receipt = ReceiptView(scope: .day(dayKey(.now)), style: .thermal, interactive: false).environment(store).environment(AppState())
            let view = VStack(spacing: 0) {
                ZStack(alignment: .top) {
                    receipt.modifier(PrintOut(p: p))
                    receipt.modifier(RipAway(p: p)).opacity(0.9)
                }
                .belowSlot()
            }
            .frame(width: 500, height: 900, alignment: .top).background(GridBackground()).clipped()
            let r = ImageRenderer(content: view)
            XCTAssertNotNil(r.cgImage)
            if let img = r.nsImage {
                let att = XCTAttachment(image: img)
                att.name = "motion-\(Int(p * 100))"
                att.lifetime = .keepAlways
                add(att)
            }
        }
    }

    /// Every view renders without crashing, as attachments (scope-*) for a look.
    func testRenderScopes() {
        let store = Store.demo(), app = AppState()
        _ = PaperTexture.image(.thermal)
        let work = store.listNamed("Work")!
        for (name, scope) in [("today", Scope.day(dayKey(.now))), ("inbox", .inbox), ("upcoming", .upcoming),
                              ("list", .list(work.id)), ("logbook", .logbook)] {
            let r = ImageRenderer(content: ReceiptView(scope: scope, style: .thermal, interactive: true)
                .environment(store).environment(app).padding(20).background(Color(white: 0.9)))
            r.scale = 1
            XCTAssertNotNil(r.nsImage, name)
            if let img = r.nsImage {
                let att = XCTAttachment(image: img)
                att.name = "scope-\(name)"
                att.lifetime = .keepAlways
                add(att)
            }
        }
    }
}
