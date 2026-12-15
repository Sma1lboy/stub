import Foundation
import WidgetKit

extension Store {
    func widgetSnapshot() -> WidgetSnapshot {
        var snapshot = WidgetSnapshot()
        let groups = Dictionary(grouping: items.filter { ($0.date ?? "") >= today }, by: { $0.date! })
        let sectionIDs = sections.map(\.id)
        let known = Set(sectionIDs)
        for (day, tasks) in groups {
            let open = tasks.filter { !$0.isDone }
            let titles = (sectionIDs.flatMap { section in
                open.filter { $0.section == section }.sorted(by: Self.byTime)
            } + open.filter { !known.contains($0.section) }.sorted(by: Self.byTime))
                .prefix(8).map { String($0.title.prefix(100)) }
            snapshot.days[day] = .init(completed: tasks.count - open.count, total: tasks.count, titles: titles)
        }
        if data.journal?[today] != nil {
            let counts = balance
            snapshot.days[today] = .init(completed: counts.done, total: counts.total,
                                         titles: snapshot.days[today]?.titles ?? [], carried: counts.carried)
        }
        return snapshot
    }

    func syncWidget() {
        guard !CommandLine.arguments.contains("-demo"), NSClassFromString("XCTestCase") == nil,
              recoveredFile == nil || !items.isEmpty, let destination = WidgetSnapshot.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let snapshot = try encoder.encode(widgetSnapshot())
            guard snapshot != (try? Data(contentsOf: destination)) else { return }
            try snapshot.write(to: destination, options: .atomic)
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.kind)
        } catch {
            NSLog("Stub widget: %@", error.localizedDescription)
        }
    }
}
