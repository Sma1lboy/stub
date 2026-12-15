import XCTest
import SwiftUI
import WidgetKit
@testable import Stub

final class WidgetTests: XCTestCase {
    func testSnapshotMatchesTodayAndExcludesPrivateDetails() throws {
        let store = Store(url: nil)
        let key = store.today
        let first = store.add("9:30 call", to: Target(date: key))!
        var next = store.add("17:00 walk", to: Target(date: key))!
        next.notes = "secret note"
        store.replace(next)
        store.toggle(first.id)
        store.add("secret inbox", to: Target())
        store.add("secret past", to: Target(date: addDays(key, -1)))
        store.add("book", to: Target(date: addDays(key, 1)))
        let snapshot = store.widgetSnapshot()
        XCTAssertEqual(snapshot.days[key], .init(completed: 1, total: 2, titles: ["walk"]))
        XCTAssertEqual(snapshot.days[addDays(key, 1)]?.titles, ["book"])
        let bytes = try JSONEncoder().encode(snapshot)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("secret"))
        XCTAssertEqual(try JSONDecoder().decode(WidgetSnapshot.self, from: bytes), snapshot)
    }

    func testSnapshotFollowsCustomSectionOrder() {
        let store = Store(url: nil)
        let key = store.today
        let project = store.addSection("Project X")!
        store.add("morning task", to: Target(date: key, section: DaySection.morningID))
        store.add("project task", to: Target(date: key, section: project.id))
        XCTAssertEqual(store.widgetSnapshot().days[key]?.titles, ["morning task", "project task"])
        store.moveSection(project.id, to: 0)
        XCTAssertEqual(store.widgetSnapshot().days[key]?.titles, ["project task", "morning task"])
    }

    func testTimelineCoversClosedAppAndNewYear() {
        let date = dayFromKey("2026-12-31")!.addingTimeInterval(3600)
        let timeline = WidgetSnapshot().timeline(from: date)
        XCTAssertEqual(timeline.count, 8)
        XCTAssertEqual(timeline[0], date)
        XCTAssertEqual(WidgetSnapshot.key(timeline[1]), "2027-01-01")
        XCTAssertEqual(timeline.last, dayFromKey("2027-01-07"))
    }

    func testPackagedExtensionUsesHostGroup() throws {
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widget = try XCTUnwrap(Bundle(url: plugIns.appendingPathComponent("StubWidget.appex")))
        let group = try XCTUnwrap(Bundle.main.infoDictionary?["StubGroup"] as? String)
        XCTAssertEqual(widget.infoDictionary?["StubGroup"] as? String, group)
        XCTAssertEqual(widget.bundleIdentifier, Bundle.main.bundleIdentifier! + ".widget")
    }
}

@MainActor
final class ReceiptImages: XCTestCase {
    func testWidgetSizesAndLongWeeklyExport() throws {
        let today = dayKey(.now)
        let day = WidgetSnapshot.Day(completed: 3, total: 15, titles: Array(repeating: "Schedule a design review for next week", count: 8))
        for (family, width, height) in [(WidgetFamily.systemSmall, 130, 130), (.systemMedium, 306, 130), (.systemLarge, 306, 305)] {
            let view = WidgetPaper(family: family, date: .now, day: day)
                .frame(width: CGFloat(width), height: CGFloat(height)).padding().background(.white)
            let image = try XCTUnwrap(ImageRenderer(content: view).nsImage)
            let attachment = XCTAttachment(image: image)
            attachment.name = "widget-\(family)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let store = Store(url: nil)
        for i in 1...48 { store.add("Task \(i)", to: Target(date: today)) }
        let report = Report(start: Slip.monday(today), weekly: true, slips: store.slips(through: today))
        let image = try XCTUnwrap(ImageRenderer(content: ReportPaper(report: report, style: .kraft, current: true)).nsImage)
        XCTAssertGreaterThan(image.size.height, 1200)
    }
}
