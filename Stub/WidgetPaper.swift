import SwiftUI
import WidgetKit

struct WidgetPaper: View {
    let family: WidgetFamily
    @Environment(\.showsWidgetContainerBackground) private var paper
    var date: Date
    var day: WidgetSnapshot.Day?

    var body: some View {
        let limit = family == .systemLarge ? 8 : 3
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(verbatim: String(WidgetSnapshot.key(date).suffix(5)).replacingOccurrences(of: "-", with: "/"))
                    .font(.system(.headline, design: .monospaced))
                    .background(alignment: .bottom) { Color.yellow.opacity(0.65).frame(height: 7) }
                Spacer()
                if let day { Text(verbatim: "\(day.completed)/\(day.total)").bold().monospacedDigit() }
            }
            Rectangle().frame(height: 1)
            if let day {
                if day.titles.isEmpty {
                    Spacer()
                    if day.carried > 0 {
                        Text("journal.carriedcount \(day.carried)").font(.caption.bold())
                    } else {
                        Label(day.total > 0 ? "stamp.done" : "widget.empty",
                              systemImage: day.total > 0 ? "checkmark.seal" : "sunrise").font(.caption.bold())
                    }
                } else {
                    ForEach(Array(day.titles.prefix(limit).enumerated()), id: \.offset) { _, title in
                        HStack(spacing: 6) {
                            Circle().stroke(lineWidth: 1).frame(width: 7, height: 7)
                            Text(verbatim: title).lineLimit(1).privacySensitive()
                        }
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.secondary.opacity(0.2))
                            Capsule().frame(width: proxy.size.width * CGFloat(day.completed) / CGFloat(max(1, day.total)))
                        }
                    }.frame(height: 4)
                    if day.total - day.completed - day.carried > limit { Text(verbatim: "+\(day.total - day.completed - day.carried - limit)") }
                }
            } else {
                Spacer()
                Text("widget.start")
                Spacer()
            }
        }
        .font(.system(size: 12, weight: .medium, design: .monospaced))
        .foregroundStyle(paper ? Color(red: 0.2, green: 0.21, blue: 0.24) : Color.primary)
    }
}
