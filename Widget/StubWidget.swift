import SwiftUI
import WidgetKit

struct ReceiptEntry: TimelineEntry {
    var date: Date
    var day: WidgetSnapshot.Day?
}

struct ReceiptProvider: TimelineProvider {
    func placeholder(in context: Context) -> ReceiptEntry {
        ReceiptEntry(date: .now, day: .init(completed: 2, total: 5, titles: Array(repeating: "••••••••", count: 3)))
    }

    func getSnapshot(in context: Context, completion: @escaping (ReceiptEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entries()[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ReceiptEntry>) -> Void) {
        completion(Timeline(entries: entries(), policy: .atEnd))
    }

    private func entries() -> [ReceiptEntry] {
        guard let url = WidgetSnapshot.url, let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return [ReceiptEntry(date: .now, day: nil)]
        }
        return snapshot.timeline(from: .now).map { date in
            ReceiptEntry(date: date, day: snapshot.days[WidgetSnapshot.key(date)] ?? .init())
        }
    }
}

@main
struct StubWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: ReceiptProvider()) { entry in
            WidgetContent(entry: entry)
                .containerBackground(for: .widget) { Color(red: 0.97, green: 0.96, blue: 0.93) }
                .widgetURL(URL(string: "stub-receipt://today"))
        }
        .configurationDisplayName("widget.title")
        .description("widget.description")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct WidgetContent: View {
    @Environment(\.widgetFamily) private var family
    let entry: ReceiptEntry
    var body: some View {
        WidgetPaper(family: family, date: entry.date, day: entry.day)
    }
}
