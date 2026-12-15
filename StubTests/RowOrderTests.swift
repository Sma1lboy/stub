import XCTest
@testable import Stub

final class RowOrderTests: XCTestCase {
    private let key = "2026-12-11"

    private func slot(_ target: Target, _ item: TodoItem?, _ y: CGFloat, _ height: CGFloat = 20) -> RowSlot {
        RowSlot(target: target, anchor: item?.id, frame: CGRect(x: 26, y: y, width: 328, height: height))
    }

    func testDownOneRowAcrossWrappedTitleAndBackUp() {
        let store = Store(url: nil)
        let target = Target(date: key)
        let a = store.add("a", to: target)!
        let b = store.add("b", to: target)!
        let c = store.add("c", to: target)!
        let drag = ReceiptDrag()
        drag.slots = [slot(target, a, 10), slot(target, b, 39, 54), slot(target, c, 102), slot(target, nil, 131)]
        for y in [40, 66, 92] {
            let dest = drag.slot(at: CGPoint(x: 13, y: y), source: a, scope: .day(key))
            XCTAssertEqual(dest?.anchor, c.id)
        }
        let down = drag.slot(at: CGPoint(x: 14, y: 66), source: a, scope: .day(key))!
        store.reorder(a.id, in: .day(key), target: down.target, before: down.anchor)
        XCTAssertEqual(store.day(key, DaySection.morningID).map(\.id), [b.id, a.id, c.id])
        drag.slots = [slot(target, b, 10, 54), slot(target, a, 73), slot(target, c, 102), slot(target, nil, 131)]
        XCTAssertEqual(drag.slot(at: CGPoint(x: 13, y: 36), source: a, scope: .day(key))?.anchor, b.id)
        XCTAssertEqual(drag.slot(at: CGPoint(x: 13, y: 112), source: a, scope: .day(key)), drag.slots.last)
        XCTAssertNil(drag.slot(at: CGPoint(x: 13, y: 82), source: a, scope: .day(key)))
        XCTAssertNil(drag.slot(at: CGPoint(x: 500, y: 112), source: a, scope: .day(key)))
    }

    func testCrossSectionAndUnrelatedDate() {
        let morning = Target(date: key, section: DaySection.morningID)
        let evening = Target(date: key, section: DaySection.eveningID)
        let item = TodoItem(title: "a", date: key, section: DaySection.morningID)
        let other = TodoItem(title: "b", date: key, section: DaySection.eveningID)
        let drag = ReceiptDrag()
        drag.slots = [slot(morning, item, 0), slot(morning, nil, 29), slot(evening, other, 110), slot(evening, nil, 139)]
        XCTAssertEqual(drag.slot(at: CGPoint(x: 16, y: 120), source: item, scope: .day(key))?.anchor, other.id)
        XCTAssertEqual(drag.slot(at: CGPoint(x: 16, y: 150), source: item, scope: .day(key)), drag.slots.last)
        drag.slots.append(slot(Target(date: addDays(key, 1)), nil, 210))
        XCTAssertNil(drag.slot(at: CGPoint(x: 16, y: 220), source: item, scope: .upcoming))
    }
}
