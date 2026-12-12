import SwiftUI

struct ReceiptBox: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("paper") private var paper = PaperStyle.thermal
    @State private var weekly = false
    @State private var selected: String?
    @State private var copied = false
    @State private var moved = false
    @State private var confirming = false

    var body: some View {
        let slips = store.slips(through: store.today)
        let key = selected ?? store.today
        let start = weekly ? Slip.monday(key) : key
        let keys = Set((Array(slips.keys) + [store.today]).map { weekly ? Slip.monday($0) : $0 }).sorted()
        let report = Report(start: start, weekly: weekly, slips: slips)
        let pending = weekly ? 0 : store.pending(on: report.days[0]).count
        let saved = store.data.journal?[key] != nil
        let current = report.end >= store.today && (weekly || !saved)
        let ticket = ReportPaper(report: report, style: paper, current: current)
        VStack(spacing: 12) {
            HStack {
                Label("journal.title", systemImage: "archivebox").font(.headline)
                Spacer()
                Picker("journal.title", selection: $weekly) {
                    Text("journal.daily").tag(false)
                    Text("journal.weekly").tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 175)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .keyboardShortcut(.cancelAction).buttonStyle(.plain).accessibilityLabel(Text("slot.close"))
            }
            HStack {
                let earlier = keys.last { $0 < start }
                let later = keys.first { $0 > start }
                Button { selected = earlier } label: { Image(systemName: "chevron.left") }
                    .disabled(earlier == nil).accessibilityLabel(Text("journal.previous"))
                Menu {
                    ForEach(keys.reversed(), id: \.self) { day in
                        Button { selected = day } label: { Text(verbatim: day) }
                    }
                } label: { Text(verbatim: weekly ? "\(start) – \(report.end)" : start) }
                .frame(width: 215)
                Button { selected = later } label: { Image(systemName: "chevron.right") }
                    .disabled(later == nil).accessibilityLabel(Text("journal.next"))
                Button { selected = nil } label: { Text("scope.today") }.help(Text("journal.return"))
            }
            ScrollView {
                ticket.shadow(color: .black.opacity(0.12), radius: 7, y: 4).padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
            }.id(start + String(weekly)).background(.black.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            Text(weekly ? "journal.week" : "journal.history").font(.caption).foregroundStyle(.secondary)
            if store.saveFailed {
                Button("journal.retry") { store.saveNow() }
            } else if !weekly, report.total > 0 {
                if key == store.today && saved && pending > 0 {
                    Button("journal.recarry") { store.settle(key, carry: true) }
                } else if key == store.today && !saved {
                    Button("journal.close") {
                        if pending > 0 { confirming = true } else { store.settle(key, carry: false) }
                    }.buttonStyle(.borderedProminent)
                    .confirmationDialog("journal.remaining \(pending)", isPresented: $confirming, titleVisibility: .visible) {
                        Button("journal.carry") { store.settle(key, carry: true) }
                        Button("journal.keep") { store.settle(key, carry: false) }
                        Button("common.cancel", role: .cancel) {}
                    }
                } else if key < store.today && pending > 0 {
                    Button("journal.late") { store.settle(key, carry: true); moved = true }
                } else {
                    Label(moved ? "journal.added" : "journal.closed", systemImage: "checkmark.seal").foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(copied ? "journal.copied" : "journal.copy") {
                    if let image = render(ticket) {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.writeObjects([image])
                    }
                }
                Button("journal.export") {
                    if let image = render(ticket) { Exporter.saveImage(image, name: "Stub-\(start)-\(report.end)") }
                }
                Button("menu.print") { if let image = render(ticket) { Exporter.printImage(image) } }
            }.disabled(report.total == 0)
        }
        .padding(16).frame(width: 464, height: min(720, ContentView.height - 36))
        .onChange(of: start) { moved = false; copied = false }
        .onChange(of: weekly) { moved = false; copied = false }
        .onChange(of: store.data) { copied = false }
    }

    private func render(_ ticket: ReportPaper) -> NSImage? {
        let renderer = ImageRenderer(content: ticket.padding(12))
        renderer.scale = 2
        guard let image = renderer.nsImage else { NSSound.beep(); return nil }
        return image
    }
}

struct ReportPaper: View {
    let report: Report
    let style: PaperStyle
    let current: Bool

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: report.weekly ? "calendar" : "list.clipboard").font(.title3)
            Text(report.weekly ? "journal.weekly" : "journal.daily").tracking(3)
            Text(verbatim: report.weekly ? "\(report.start) – \(shortDay(report.end))" : report.start)
                .font(.receipt(report.weekly ? 22 : 30, .bold))
                .background(alignment: .bottom) { style.highlight.frame(height: 10) }
            Text(current ? "journal.live" : "journal.closed").foregroundStyle(style.faint)
            if report.weekly {
                HStack(alignment: .bottom, spacing: 9) {
                    ForEach(report.days, id: \.day) { day in
                        VStack(spacing: 5) {
                            Text(verbatim: "\(day.done)")
                            Rectangle().fill(day.done > 0 ? style.ink : style.faint)
                                .frame(width: 20, height: max(1, 42 * CGFloat(day.done) / CGFloat(max(1, report.days.map(\.done).max() ?? 1))))
                            Text(verbatim: shortDay(day.day)).font(.receipt(9))
                        }.frame(maxWidth: .infinity)
                    }
                }
            }
            DashedRule(color: style.faint)
            if report.total == 0 { Text("journal.empty").foregroundStyle(style.faint) }
            ForEach(report.days.filter { !$0.lines.isEmpty }, id: \.day) { day in
                if report.weekly {
                    HStack {
                        Text(verbatim: day.day).bold()
                        Wavy().stroke(style.faint, lineWidth: 0.8).frame(height: 6)
                        Text(verbatim: "\(day.done)/\(day.lines.count)")
                    }.padding(.top, 4)
                }
                ForEach(day.lines) { line in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: line.finished ? "checkmark.circle.fill" : line.carried == true ? "arrow.right.circle" : "circle")
                        Text(verbatim: line.title).strikethrough(line.finished).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        if let time = line.time { Text(verbatim: clock(time)).font(.receipt(10)) }
                    }.foregroundStyle(line.finished ? style.ink.opacity(0.62) : style.ink)
                }
            }
            let carried = report.days.reduce(0) { $0 + $1.carried }
            if carried > 0 { Text("journal.carriedcount \(carried)").font(.receipt(11)) }
            Rectangle().frame(height: 2)
            HStack {
                Text("total.done \(report.done) \(report.total)").bold()
                Spacer()
                Text(verbatim: report.total == 0 ? "—" : "\(100 * report.done / report.total)%")
                    .font(.receipt(28, .bold)).background(alignment: .bottom) { style.highlight.frame(height: 10) }
            }
            Barcode(code: report.start.replacingOccurrences(of: "-", with: "") + (report.weekly ? "W" : "D"), ink: style.ink)
                .padding(.horizontal, 24)
            Text("receipt.motto").tracking(3).font(.receipt(9)).foregroundStyle(style.faint)
        }
        .font(.receipt(12)).foregroundStyle(style.ink)
        .padding(26).frame(width: 380).fixedSize(horizontal: false, vertical: true)
        .background(style.paper).overlay { PaperTextureView(style: style).allowsHitTesting(false) }
        .clipShape(Serrated()).environment(\.colorScheme, .light)
    }
}
