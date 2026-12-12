import SwiftUI

struct ReceiptBox: View {
    @Environment(Store.self) private var store
    @Environment(AppState.self) private var app
    @AppStorage("paper") private var paper = PaperStyle.thermal
    @State private var copied = false
    @State private var moved = false
    @State private var confirming = false

    var body: some View {
        let ticket = app.ticket(store: store, style: paper)
        let report = ticket.report
        let start = report.start
        let keys = app.receiptKeys(store: store)
        ScrollView {
            VStack(spacing: 14) {
                toolbar(report, keys)
                DashedRule(color: paper.faint)
                ticket.contents
                actions(report)
                Text(report.weekly ? "journal.week" : "journal.history")
                    .font(.receipt(10)).foregroundStyle(paper.ink.opacity(0.62)).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 26).padding(.vertical, 22)
            .frame(width: 380)
            .background(paper.paper)
            .overlay { PaperTextureView(style: paper).allowsHitTesting(false) }
            .clipShape(Serrated())
            .shadow(color: .black.opacity(0.12), radius: 18, y: 10)
            .padding(.top, 8).padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
        .id(start + String(report.weekly))
        .transition(.opacity)
        .scrollIndicators(.never).belowSlot()
        .buttonStyle(.plain).font(.receipt(11, .semibold))
        .foregroundStyle(paper.ink).environment(\.colorScheme, .light)
        .onChange(of: start) { reset() }
        .onChange(of: report.weekly) { reset() }
        .onChange(of: store.data) { copied = false; confirming = false }
    }

    private func reset() { moved = false; copied = false; confirming = false }

    private func toolbar(_ report: Report, _ keys: [String]) -> some View {
        let earlier = keys.last { $0 < report.start }
        let later = keys.first { $0 > report.start }
        return VStack(spacing: 14) {
            HStack(spacing: 5) {
                Button { app.showBox = false } label: {
                    Label("journal.title", systemImage: "chevron.left").labelStyle(.titleAndIcon)
                }.keyboardShortcut(.cancelAction).help(Text("journal.back"))
                Spacer(minLength: 8)
                tab(false, "journal.daily")
                tab(true, "journal.weekly")
                Spacer(minLength: 8)
                Button("scope.today") { app.selectedSlip = nil }.help(Text("journal.return"))
            }
            .frame(height: 24)
            HStack {
                icon("chevron.left", "journal.previous") { app.selectedSlip = earlier }
                    .disabled(earlier == nil).opacity(earlier == nil ? 0.25 : 1)
                Spacer()
                Menu {
                    ForEach(keys.reversed(), id: \.self) { day in
                        Button { app.selectedSlip = day } label: { Text(verbatim: day) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: report.heading).font(.receipt(report.weekly ? 19 : 29, .bold))
                            .background(alignment: .bottom) { paper.highlight.frame(height: 10) }
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    }
                }
                .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                Spacer()
                icon("chevron.right", "journal.next") { app.selectedSlip = later }
                    .disabled(later == nil).opacity(later == nil ? 0.25 : 1)
            }
        }
        .receiptDragHandle()
    }

    private func tab(_ weekly: Bool, _ text: LocalizedStringKey) -> some View {
        Button { app.weekly = weekly } label: {
            Text(text).padding(.vertical, 4).padding(.horizontal, 7)
                .background(app.weekly == weekly ? paper.highlight : Color.clear, in: Capsule())
        }.accessibilityAddTraits(app.weekly == weekly ? .isSelected : [])
    }

    private func icon(_ name: String, _ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }.help(Text(title)).accessibilityLabel(Text(title))
    }

    @ViewBuilder private func actions(_ report: Report) -> some View {
        let key = report.start
        let pending = store.pending(on: report.days[0]).count
        let saved = store.data.journal?[key] != nil
        if confirming && !report.weekly && pending > 0 && key == store.today {
            Text("journal.remaining \(pending)")
            VStack(spacing: 12) {
                Button("journal.carry") { store.settle(key, carry: true); confirming = false }
                    .padding(5).background(paper.highlight, in: Capsule())
                Button("journal.keep") { store.settle(key, carry: false); confirming = false }
                Button("common.cancel") { confirming = false }.foregroundStyle(paper.faint)
            }
        }
        DashedRule(color: paper.faint)
        HStack(spacing: 12) {
            if !report.weekly && report.total > 0 && !confirming {
                if key == store.today && !saved {
                    Button("journal.close") {
                        if pending > 0 { confirming = true } else { store.settle(key, carry: false) }
                    }.padding(.horizontal, 9).padding(.vertical, 5).background(paper.highlight, in: Capsule())
                } else if pending > 0 {
                    Button(key == store.today ? "journal.recarry" : "journal.late") {
                        store.settle(key, carry: true); moved = true
                    }.padding(.horizontal, 8).padding(.vertical, 5).background(paper.highlight, in: Capsule())
                } else {
                    Label(moved ? "journal.added" : "journal.closed", systemImage: "checkmark.seal").foregroundStyle(paper.stamp)
                }
            } else {
                Image(systemName: "scissors").foregroundStyle(paper.faint)
            }
            Spacer(minLength: 2)
            Group {
                icon(copied ? "checkmark" : "doc.on.doc", copied ? "journal.copied" : "journal.copy") {
                    if let image = Exporter.image(store: store, app: app, style: paper) {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.writeObjects([image])
                    }
                }
                icon("square.and.arrow.down", "journal.export") { Exporter.save(store: store, app: app, style: paper) }
                icon("printer", "menu.print") { Exporter.print(store: store, app: app, style: paper) }
            }.disabled(report.total == 0)
        }
    }
}

extension Report {
    var heading: String {
        let stamp = start.replacingOccurrences(of: "-", with: ".")
        return weekly ? "\(stamp) – \(shortDay(end))" : stamp
    }
}

extension AppState {
    func receiptKeys(store: Store) -> [String] {
        let days = Array(store.slips(through: store.today).keys) + [store.today]
        return Set(days.map { weekly ? Slip.monday($0) : $0 }).sorted()
    }

    func ticket(store: Store, style: PaperStyle) -> ReportPaper {
        let day = selectedSlip ?? store.today
        let report = Report(start: weekly ? Slip.monday(day) : day, weekly: weekly, slips: store.slips(through: store.today))
        let current = report.end >= store.today && (weekly || store.data.journal?[day] == nil)
        return ReportPaper(report: report, style: style, current: current)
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
            Text(verbatim: report.heading)
                .font(.receipt(report.weekly ? 22 : 30, .bold))
                .background(alignment: .bottom) { style.highlight.frame(height: 10) }
            contents
        }
        .padding(26).frame(width: 380).fixedSize(horizontal: false, vertical: true)
        .background(style.paper).overlay { PaperTextureView(style: style).allowsHitTesting(false) }
        .clipShape(Serrated()).environment(\.colorScheme, .light)
    }

    var contents: some View {
        VStack(spacing: 12) {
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
    }
}
