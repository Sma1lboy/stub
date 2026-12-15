import SwiftUI

extension Repeat {
    var title: LocalizedStringKey {
        switch self {
        case .daily: "repeat.daily"
        case .weekdays: "repeat.weekdays"
        case .weekly: "repeat.weekly"
        case .monthly: "repeat.monthly"
        }
    }
}

/// Which receipt is printed. A day is the receipt for one date; the rest are views over every task.
enum Scope: Hashable {
    case day(String), inbox, upcoming, list(UUID), logbook, search

    var icon: String {
        switch self {
        case .day: "calendar"
        case .inbox: "tray"
        case .upcoming: "calendar.badge.clock"
        case .list: "list.bullet"
        case .logbook: "checkmark.circle"
        case .search: "magnifyingglass"
        }
    }
}

/// "12/09" for a day key.
func shortDay(_ key: String) -> String {
    let p = key.split(separator: "-")
    return p.count == 3 ? "\(p[1])/\(p[2])" : key
}

/// "今天" / "明天" / "星期五" for the coming week, a short date beyond it.
func dayLabel(_ key: String, today: String = dayKey(.now)) -> String {
    guard let d = dayFromKey(key) else { return key }
    if key == today { return String(localized: "day.today") }
    if key == addDays(today, 1) { return String(localized: "day.tomorrow") }
    if key == addDays(today, -1) { return String(localized: "day.yesterday") }
    let gap = (gregorian.dateComponents([.day], from: dayFromKey(today) ?? .now, to: d).day ?? 99)
    if (2..<7).contains(gap) { return d.formatted(.dateTime.weekday(.wide)) }
    return d.formatted(.dateTime.month(.abbreviated).day().weekday(.abbreviated))
}

/// "明天 · 12/10" within a week; beyond that the label already carries the date.
func groupTitle(_ key: String, today: String = dayKey(.now)) -> String {
    let near = (dayFromKey(key).map { gregorian.dateComponents([.day], from: dayFromKey(today) ?? .now, to: $0).day ?? 99 }) ?? 99
    return abs(near) < 7 ? "\(dayLabel(key, today: today)) · \(shortDay(key))" : dayLabel(key, today: today)
}

/// One printed section of a receipt.
private struct Block: Identifiable {
    var id: String
    var title: Text
    var icon: String
    var items: [TodoItem]
    var add: Target?            // nil: no "add a line" row
    var section: DaySection? = nil // day sections can be torn off, renamed, reordered, deleted
    var showDate = false        // left column shows the date instead of the time
    var overdue = false
}

/// The whole receipt. `interactive == false` renders a static copy for print / export.
extension Scope {
    var isDay: Bool { if case .day = self { true } else { false } }
}

struct ReceiptView: View {
    @Environment(Store.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var scope: Scope
    var style: PaperStyle
    var interactive = true
    /// Blank paper above the header, for the tab row printed there in the main window.
    var topInset: CGFloat = 0

    @FocusState private var addFocus: String?
    @FocusState private var addSectionFocused: Bool
    @State private var addingSection = false
    @State private var newSectionName = ""
    @State private var rowDrag = ReceiptDrag()
    @State private var stampIn = false
    @State private var shownScope: Scope?
    @State private var gaps: [CGRect] = []
    @State private var shake = 0.0

    private var today: String { store.today }
    private var dayKeyValue: String? { if case .day(let k) = scope { k } else { nil } }

    private var blocks: [Block] {
        switch scope {
        case .day(let k):
            var b: [Block] = []
            let late = k == today ? store.overdue(before: k) : []
            if !late.isEmpty {
                b.append(Block(id: "overdue", title: Text("block.overdue"), icon: "exclamationmark.circle", items: late,
                               add: nil, showDate: true, overdue: true))
            }
            for sec in store.sections {
                b.append(Block(id: sec.id, title: Text(verbatim: sec.name), icon: sec.icon, items: store.day(k, sec.id),
                               add: Target(date: k, section: sec.id), section: sec))
            }
            return b
        case .inbox:
            return [Block(id: "inbox", title: Text("scope.inbox"), icon: "tray", items: store.inbox, add: Target())]
        case .upcoming:
            let all = store.upcoming(after: today)
            var b = (1...7).map { i -> Block in
                let k = addDays(today, i)
                return Block(id: k, title: Text(verbatim: groupTitle(k)), icon: "calendar",
                             items: all.filter { $0.date == k }, add: Target(date: k))
            }
            let horizon = addDays(today, 7)
            for k in Set(all.compactMap(\.date).filter { $0 > horizon }).sorted() {
                b.append(Block(id: k, title: Text(verbatim: groupTitle(k)), icon: "calendar",
                               items: all.filter { $0.date == k }, add: Target(date: k)))
            }
            return b
        case .list(let id):
            let all = store.items(in: id)
            var b = [Block(id: "undated", title: Text("block.undated"), icon: "tray", items: all.filter { $0.date == nil },
                           add: Target(list: id))]
            for k in Set(all.compactMap(\.date)).sorted() {
                b.append(Block(id: k, title: Text(verbatim: groupTitle(k)), icon: "calendar",
                               items: all.filter { $0.date == k }, add: Target(date: k, list: id)))
            }
            return b
        case .logbook:
            let all = store.logbook
            var seen: [String] = []
            for i in all { let k = dayKey(i.doneAt!); if !seen.contains(k) { seen.append(k) } }
            return seen.prefix(60).map { k in
                Block(id: k, title: Text(verbatim: groupTitle(k)), icon: "checkmark",
                      items: all.filter { dayKey($0.doneAt!) == k }, add: nil)
            }
        case .search:
            return [Block(id: "search", title: Text("block.results"), icon: "magnifyingglass",
                          items: store.search(app.query), add: nil, showDate: true)]
        }
    }

    /// What the footer totals count: the day's own tasks, or what's printed on this receipt.
    private var counted: [TodoItem] {
        if let k = dayKeyValue { return store.day(k) }
        return blocks.flatMap(\.items)
    }
    private var closed: Slip? { dayKeyValue == today ? store.data.journal?[today] : nil }
    private var total: Int { closed?.lines.count ?? counted.count }
    private var done: Int { closed?.done ?? counted.filter(\.isDone).count }
    private var percent: Int { total == 0 ? 0 : Int((Double(done) / Double(total) * 100).rounded(.down)) }
    private var allDone: Bool { dayKeyValue != nil && total > 0 && done == total }

    private var stamp: String {
        let d = dayKeyValue.flatMap(dayFromKey) ?? .now
        let c = gregorian.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d.%02d.%02d", c.year!, c.month!, c.day!)
    }
    private var serial: String {
        let code: String = switch scope {
        case .day(let k): String(format: "%03d", store.number(k))
        case .inbox: "IN"
        case .upcoming: "UP"
        case .list: "LS"
        case .logbook: "LB"
        case .search: "SR"
        }
        return stamp.replacingOccurrences(of: ".", with: "") + code
    }

    var body: some View {
        ZStack(alignment: .top) {
        VStack(spacing: 0) {
            header
            ForEach(blocks) { block in
                Group {
                    if let sec = block.section, let k = dayKeyValue, store.torn(k).contains(sec.id) {
                        TornStub(title: Text(verbatim: sec.name), count: block.items.count, style: style, interactive: interactive) {
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { store.untear(sec.id, day: k) }
                        }
                        .contextMenu { if interactive { tornSectionMenu(sec) } }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    } else {
                        SectionBlock(block: block, scope: scope, style: style, interactive: interactive,
                                     hint: dayKeyValue != nil && total == 0 && block.section?.id == store.sections.first?.id,
                                     addFocus: $addFocus,
                                     onTear: { if let sec = block.section { tear(sec.id) } },
                                     onAddSection: beginAddSection)
                        .transition(reduceMotion ? .opacity : .tear(style))
                        .zIndex(1)
                    }
                }
            }
            if interactive && dayKeyValue != nil && addingSection {
                HStack(spacing: 6) {
                    Image(systemName: "bookmark").font(.system(size: 10, weight: .semibold))
                    TextField("", text: $newSectionName, prompt: Text("section.name").foregroundStyle(style.faint))
                        .textFieldStyle(.plain).font(.receipt(11, .bold))
                        .focused($addSectionFocused)
                        .onSubmit(commitAddSection)
                        .onExitCommand(perform: cancelAddSection)
                        .onChange(of: addSectionFocused) { _, focused in if !focused && addingSection { commitAddSection() } }
                }
                .foregroundStyle(style.ink)
                .padding(.horizontal, 26).padding(.top, 14).padding(.bottom, 10)
                .overlay(alignment: .bottom) { DashedRule(color: style.faint).padding(.horizontal, 26) }
                .transition(.opacity)
            }
            if blocks.allSatisfy({ $0.items.isEmpty && $0.add == nil }) {
                Text(scope == .search ? "empty.search" : "empty.view").font(.receipt(10)).italic()
                    .foregroundStyle(style.faint).padding(.vertical, 18)
            }
            footer
        }
        .id(scope)
        .transition(reduceMotion ? .opacity : .melt)
        }
        .padding(.vertical, 22)
        .frame(width: 380)
        .environment(rowDrag)
        .coordinateSpace(.named("receipt"))
        .onPreferenceChange(RowSlots.self) { rowDrag.slots = $0 }
        .overlay(alignment: .topLeading) {
            if let slot = rowDrag.destination {
                Capsule().fill(style.accentCool).frame(width: slot.frame.width, height: 2)
                    .offset(x: slot.frame.minX, y: slot.frame.minY - 5).allowsHitTesting(false)
            }
        }
        .onPreferenceChange(GapKey.self) { gaps = $0 }
        .background {
            ZStack {
                style.paper
                VStack { stripes; Spacer(); stripes }.padding(.vertical, 8)
            }
            .mask { GapMask(gaps: gaps) }
            .clipShape(Serrated())
            .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.12), radius: 18, y: 10)
        }
        // Over the content too, so the printed ink is broken up by the paper's fibres.
        .overlay { PaperTextureView(style: style).mask { GapMask(gaps: gaps) }.clipShape(Serrated()).allowsHitTesting(false) }
        .foregroundStyle(style.ink)
        .environment(\.colorScheme, .light) // paper is always light, even in Dark Mode
        .modifier(Shake(amount: shake))
        .onAppear { withTransaction(Transaction(animation: nil)) { stampIn = allDone; shownScope = scope } }
        .onChange(of: scope) { withTransaction(Transaction(animation: nil)) { stampIn = allDone; shownScope = scope } }
        .onChange(of: allDone) { _, now in
            // A different day melted in: its stamp is just there, no slam.
            guard interactive, shownScope == scope else { shownScope = scope; stampIn = now; return }
            if now { slamStamp() } else { withAnimation(.easeOut(duration: 0.2)) { stampIn = false } }
        }
        .onChange(of: app.addRequest) { _, req in
            guard interactive, req != nil else { return }
            focusFirstAddRow()
        }
    }

    /// ⌘N: day receipt → the first section; anywhere else → the first section you can write in.
    private func focusFirstAddRow() {
        var id = blocks.first { $0.add != nil }?.id
        if let k = dayKeyValue, let first = store.sections.first {
            if store.torn(k).contains(first.id) { withAnimation(.spring) { store.untear(first.id, day: k) } }
            id = first.id
        }
        DispatchQueue.main.async { addFocus = id }
    }

    private func beginAddSection() {
        newSectionName = ""
        withAnimation(.snappy) { addingSection = true }
        DispatchQueue.main.async { addSectionFocused = true }
    }

    private func commitAddSection() {
        guard addingSection else { return }
        let name = newSectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        addingSection = false
        newSectionName = ""
        guard !name.isEmpty else { return }
        withAnimation(.snappy) {
            if let sec = store.addSection(name) {
                DispatchQueue.main.async { addFocus = sec.id }
            }
        }
    }

    private func cancelAddSection() {
        addingSection = false
        newSectionName = ""
    }

    @ViewBuilder private func tornSectionMenu(_ sec: DaySection) -> some View {
        let index = store.sections.firstIndex { $0.id == sec.id }
        Button("section.up") {
            if let index, index > 0 { withAnimation(.snappy) { store.moveSection(sec.id, to: index - 1) } }
        }.disabled((index ?? 0) == 0)
        Button("section.down") {
            if let index, index + 1 < store.sections.count { withAnimation(.snappy) { store.moveSection(sec.id, to: index + 1) } }
        }.disabled(index == nil || (index! + 1) >= store.sections.count)
        Divider()
        Button("section.new", action: beginAddSection)
        Divider()
        Button("section.delete", role: .destructive) {
            withAnimation(.snappy) { store.deleteSection(sec.id) }
        }.disabled(store.sections.count <= 1)
    }

    private var stripes: some View {
        HStack(spacing: 0) {
            style.accentCool.opacity(0.5)
            style.accentWarm.opacity(0.5)
        }
        .frame(height: 2).padding(.horizontal, 26)
    }

    private var kind: LocalizedStringKey {
        switch scope {
        case .day: "receipt.day"
        case .inbox: "receipt.inbox"
        case .upcoming: "receipt.upcoming"
        case .list: "receipt.list"
        case .logbook: "receipt.logbook"
        case .search: "receipt.search"
        }
    }

    private var headline: Text {
        switch scope {
        case .day: Text(verbatim: stamp)
        case .inbox: Text("scope.inbox")
        case .upcoming: Text("scope.upcoming")
        case .list(let id): Text(verbatim: store.list(id)?.name ?? "")
        case .logbook: Text("scope.logbook")
        case .search: Text(verbatim: app.query.isEmpty ? "…" : "“\(app.query)”")
        }
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(systemName: scope.icon).font(.system(size: 14)).foregroundStyle(style.faint)
            Text(kind).font(.receipt(9, .medium)).tracking(3).foregroundStyle(style.faint)
            headline.font(.receipt(dayKeyValue != nil ? 34 : 28, .bold))
                .lineLimit(2).multilineTextAlignment(.center)
                .background(alignment: .bottom) { style.highlight.frame(height: 13).padding(.horizontal, -4).offset(y: -5) }
                .padding(.horizontal, 26)
            HStack(spacing: 8) {
                if let k = dayKeyValue, let d = dayFromKey(k) {
                    Text(d.formatted(.dateTime.weekday(.wide)).uppercased())
                    Text(verbatim: "·")
                    Text(verbatim: String(format: "No.%03d", store.number(k)))
                } else if scope == .logbook {
                    Text("header.done \(counted.count)")
                } else {
                    Text("header.open \(counted.filter { !$0.isDone }.count)")
                }
            }
            .font(.receipt(9)).tracking(2).foregroundStyle(style.faint)
        }
        .padding(.top, 14 + topInset).padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .overlay {
            if interactive && topInset > 0 { ReceiptWindowHandle() }
        }
        .overlay(alignment: .bottom) { DashedRule(color: style.faint).padding(.horizontal, 26) }
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Rectangle().frame(height: 2).padding(.top, 6)
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("total.title").font(.receipt(13, .bold)).tracking(2)
                    Text("total.done \(done) \(total)").font(.receipt(9)).foregroundStyle(style.faint)
                }
                Spacer()
                Text(verbatim: scope == .logbook ? "\(total)" : "\(percent)%").font(.receipt(34, .bold))
                    .contentTransition(.numericText(value: Double(percent)))
                    .background(alignment: .bottom) { style.highlight.frame(height: 12).offset(y: -5) }
            }
            if dayKeyValue != nil {
                VStack(spacing: 5) {
                    stat("total.tasks", total)
                    stat("total.completed", done)
                    let carried = closed?.carried ?? 0
                    stat("total.remaining", total - done - carried)
                    if carried > 0 { stat("journal.carried", carried) }
                    stat("total.completion", percent, suffix: "%")
                }
                .font(.receipt(10)).foregroundStyle(style.faint)
            }
            Rectangle().frame(height: 2)
            if interactive && dayKeyValue == today && topInset > 0 && total > 0 {
                Button { app.showBox = true } label: {
                    Label(closed == nil ? "journal.close" : "journal.closed", systemImage: "archivebox")
                        .font(.receipt(11, .semibold)).padding(.vertical, 4).padding(.horizontal, 12)
                        .background(style.highlight, in: Capsule())
                }.buttonStyle(.plain)
            }
            Barcode(code: serial, ink: style.ink).padding(.horizontal, 26).padding(.top, 8)
            Text(verbatim: serial).font(.receipt(9)).tracking(3).foregroundStyle(style.faint)
            Text("receipt.motto").font(.receipt(9)).tracking(3).foregroundStyle(style.faint).padding(.top, 4)
        }
        .padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 14)
        .animation(.snappy, value: percent)
        .overlay(alignment: .topTrailing) {
            let shown = stampIn || (!interactive && allDone)
            StampMark(date: stamp, color: style.stamp)
                .scaleEffect(shown ? 1 : (reduceMotion ? 1 : 2.6))
                .opacity(shown ? 1 : 0)
                .offset(x: -40, y: 74)
                .allowsHitTesting(false)
        }
    }

    private func stat(_ key: LocalizedStringKey, _ value: Int, suffix: String = "") -> some View {
        HStack(spacing: 6) {
            Text(key).tracking(1.5)
            Line().stroke(style.faint, style: StrokeStyle(lineWidth: 1, dash: [1, 3])).frame(height: 1)
            Text(verbatim: "\(value)\(suffix)").contentTransition(.numericText(value: Double(value)))
        }
    }

    private func tear(_ section: String) {
        guard let k = dayKeyValue else { return }
        Sound.shared.play(.tear)
        haptic(.generic)
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeIn(duration: 0.8)) {
            store.tear(section, day: k)
        }
    }

    private func slamStamp() {
        guard !reduceMotion else { withAnimation { stampIn = true }; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard allDone else { return } // un-checked during the wind-up
            withAnimation(.spring(response: 0.22, dampingFraction: 0.62)) { stampIn = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                guard allDone else { return }
                Sound.shared.play(.stamp)
                haptic(.levelChange)
                withAnimation(.linear(duration: 0.3)) { shake += 1 }
            }
        }
    }
}

// MARK: Section

private struct SectionBlock: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(Store.self) private var store
    var block: Block
    var scope: Scope
    var style: PaperStyle
    var interactive: Bool
    var hint: Bool
    var addFocus: FocusState<String?>.Binding
    var onTear: () -> Void
    var onAddSection: () -> Void

    @State private var pull: CGFloat = 0
    @State private var armed = false
    @State private var cut: CGFloat = 0
    @State private var ruleWidth: CGFloat = 300
    @State private var editingSection = false
    @State private var sectionDraft = ""
    @State private var headerHover = false
    @FocusState private var sectionFocused: Bool

    private var items: [TodoItem] { block.items }
    private var insertion: AnyTransition {
        reduce ? .opacity : .modifier(active: LineFeed(progress: 0), identity: LineFeed(progress: 1))
    }
    private var complete: Bool { block.section != nil && !items.isEmpty && items.allSatisfy(\.isDone) }
    private let threshold: CGFloat = 90

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionHeader

            ForEach(items) { item in
                TaskRow(item: item, scope: scope, style: style, interactive: interactive,
                        showDate: block.showDate, overdue: block.overdue, target: block.add, siblings: items)
                    .insertionPoint(interactive ? block.add : nil, before: item.id)
                    .transition(.asymmetric(insertion: insertion, removal: .opacity))
            }
            if hint && interactive {
                Text("hint.empty").font(.receipt(10)).foregroundStyle(style.faint).italic()
                    .fixedSize(horizontal: false, vertical: true)
            }
            if interactive, let target = block.add {
                AddRow(id: block.id, target: target, scope: scope, style: style, focus: addFocus)
                    .insertionPoint(target, before: nil)
            }
        }
        .padding(.horizontal, 26).padding(.top, 14).padding(.bottom, 10)
        .overlay(alignment: .bottom) { perforation.alignmentGuide(.bottom) { $0[VerticalAlignment.center] } }
        .padding(.bottom, 10)
        // Tell the receipt where to tear gaps above and below this section.
        .background { GeometryReader { g in
            // Perforations sit 10pt above each section's bottom edge: split the paper along them.
            Color.clear.preference(key: GapKey.self, value: loose ? [g.frame(in: .named("receipt")).offsetBy(dx: 0, dy: -10)] : [])
        } }
        // Its own strip of paper, so it reads as a separate piece once the gaps open.
        .background {
            ZStack { style.paper; PaperTextureView(style: style) }
                .clipShape(Serrated(depth: 3, tooth: 7))
                .padding(.top, Gap.half - 10).padding(.bottom, Gap.half + 10)
                .shadow(color: .black.opacity(0.22), radius: 6, y: 3)
                .opacity(loose ? 1 : 0)
        }
        // The cut starts at the left, so that end sags and curls away first.
        .rotation3DEffect(.degrees(loose ? 4 + 10 * progress : 0), axis: (x: 1, y: 0.6, z: 0),
                          anchor: .topTrailing, perspective: 0.5)
        .rotationEffect(.degrees(loose ? -0.8 - 1.5 * progress : 0), anchor: .topTrailing)
        .offset(y: pull)
        .rotationEffect(.degrees(Double(pull) / 14), anchor: .topLeading)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: loose)
        .gesture(complete && interactive && !editingSection ? tearDrag : nil)
        .onAppear {
            // `-demoCut`: freeze the afternoon section a third of the way through a cut, for screenshots.
            if interactive, block.id == DaySection.afternoonID, CommandLine.arguments.contains("-demoCut") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { cut = ruleWidth * 0.35 }
            }
        }
    }

    private var sectionHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: block.icon).font(.system(size: 10, weight: .semibold))
            if editingSection {
                TextField("", text: $sectionDraft)
                    .textFieldStyle(.plain).font(.receipt(11, .bold))
                    .focused($sectionFocused)
                    .onSubmit(commitRename)
                    .onExitCommand { editingSection = false }
                    .onChange(of: sectionFocused) { _, focused in
                        if !focused && editingSection { commitRename() }
                    }
                    .onDisappear(perform: commitRename)
            } else {
                block.title.font(.receipt(11, .bold)).tracking(2).lineLimit(1).layoutPriority(1)
                    .onTapGesture(count: 2) { if interactive, block.section != nil { beginRename() } }
                Wavy().stroke(style.faint, lineWidth: 0.8).frame(height: 6).frame(minWidth: 12)
            }
            if interactive && headerHover && !editingSection, let sec = block.section {
                Menu {
                    sectionMenu(sec)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(style.faint)
                        .frame(width: 16, height: 14)
                        .contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .fixedSize()
                .help(Text("section.more"))
                .accessibilityLabel(Text("section.more"))
            }
            if block.overdue && interactive {
                Button {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { store.moveAll(items.map(\.id), to: dayKey(.now)) }
                } label: {
                    Text("overdue.all").font(.receipt(9, .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(style.highlight, in: .capsule)
                }
                .buttonStyle(.plain)
            } else {
                Text(verbatim: block.section != nil ? "\(items.filter(\.isDone).count)/\(items.count)" : "\(items.count)")
                    .font(.receipt(10)).foregroundStyle(style.faint)
                    .contentTransition(.numericText())
                    .fixedSize()
            }
        }
        .foregroundStyle(block.overdue ? style.stamp : style.ink)
        .padding(.bottom, 2)
        .contentShape(Rectangle())
        .onHover { h in if interactive && block.section != nil { withAnimation(.easeOut(duration: 0.12)) { headerHover = h } } }
        .contextMenu { if interactive, let sec = block.section { sectionMenu(sec) } }
        .accessibilityElement(children: editingSection ? .contain : .combine)
    }

    @ViewBuilder private func sectionMenu(_ sec: DaySection) -> some View {
        let index = store.sections.firstIndex { $0.id == sec.id }
        Button("section.rename", action: beginRename)
        Divider()
        Button("section.up") {
            if let index, index > 0 { withAnimation(.snappy) { store.moveSection(sec.id, to: index - 1) } }
        }.disabled((index ?? 0) == 0)
        Button("section.down") {
            if let index, index + 1 < store.sections.count { withAnimation(.snappy) { store.moveSection(sec.id, to: index + 1) } }
        }.disabled(index == nil || (index! + 1) >= store.sections.count)
        Divider()
        Button("section.new", action: onAddSection)
        Divider()
        Button("section.delete", role: .destructive) {
            withAnimation(.snappy) { store.deleteSection(sec.id) }
        }.disabled(store.sections.count <= 1)
    }

    private func beginRename() {
        guard let sec = block.section else { return }
        sectionDraft = sec.name
        editingSection = true
        DispatchQueue.main.async { sectionFocused = true }
    }

    private func commitRename() {
        guard editingSection else { return }
        editingSection = false
        guard let sec = block.section else { return }
        let name = sectionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty && name != sec.name {
            withAnimation(.snappy) { store.renameSection(sec.id, name) }
        }
    }

    /// Held by the scissors or being pulled down: the section is coming loose from the receipt.
    private var loose: Bool { cut > 0 || pull > 0 }
    private var progress: Double { min(1, Double(cut / max(ruleWidth, 1))) }

    private var tearDrag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                guard v.startLocation.x > 24 else { return }
                let y = max(0, v.translation.height)
                pull = y < threshold ? y * 0.5 : threshold * 0.5 + (y - threshold) * 0.15 // rubber band
                if (y >= threshold) != armed { armed = y >= threshold; haptic(.alignment) }
            }
            .onEnded { v in
                guard v.startLocation.x > 24 else { return }
                if v.translation.height >= threshold { pull = 0; armed = false; onTear() }
                else { withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { pull = 0 }; armed = false }
            }
    }

    /// Hold the scissors and drag them along the perforation. The paper resists: the blades move at
    /// about half the pointer's speed. Cut to the end and the section comes off (open tasks count as done).
    private var cutDrag: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                let d = max(0, v.translation.width) * 0.5
                let next = min(d, ruleWidth + 4)
                if (next >= ruleWidth * 0.95) != (cut >= ruleWidth * 0.95) { haptic(.alignment) }
                if Int(next / 24) != Int(cut / 24) { Sound.shared.play(.tick) } // snip, snip
                cut = next
            }
            .onEnded { _ in
                if cut >= ruleWidth * 0.95 {
                    withAnimation(.easeOut(duration: 0.12)) { cut = ruleWidth }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { cut = 0; onTear() }
                } else {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.55)) { cut = 0 }
                }
            }
    }

    private var perforation: some View {
        let cuttable = interactive && block.section != nil && !items.isEmpty
        return HStack(spacing: 6) {
            Image(systemName: "scissors")
                .font(.system(size: cuttable ? 11 : 8, weight: cuttable ? .semibold : .regular))
                .foregroundStyle(cuttable && (complete || cut > 0) ? style.ink : style.faint)
                .scaleEffect(cut > 0 ? 1.2 : 1)
                .scissorsHint(active: complete && cut == 0)
                .frame(width: 18, height: 18).contentShape(.rect)
                .offset(x: cut)
                .gesture(cuttable ? cutDrag : nil)
                .help(cuttable ? Text("tear.help") : Text(verbatim: ""))
                .accessibilityLabel(Text("tear.action"))
                .accessibilityAction { if cuttable { onTear() } }
                .zIndex(1)
            DashedRule(color: style.faint)
                .overlay(alignment: .leading) {
                    // The cut so far: a ragged slit where the perforation was.
                    Serrated(depth: 1.2, tooth: 4).fill(style.ink.opacity(0.55))
                        .frame(width: max(0, cut - 6), height: 3)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width + 24 } action: { ruleWidth = $0 }
        }
        .frame(height: 18)
        .padding(.leading, 2) // the perforation runs edge to edge; the scissors sit on the paper's left edge
        .animation(.spring(response: 0.3), value: complete)
    }
}

private extension View {
    @ViewBuilder func scissorsHint(active: Bool) -> some View {
        if #available(macOS 15, *), !demoSonoma {
            symbolEffect(.wiggle.byLayer, options: .repeat(.periodic(delay: 1.6)), isActive: active)
        } else {
            self
        }
    }
}

extension AnyTransition {
    /// Ink blurs and fades out while the new ink condenses in; the paper underneath stays put.
    static var melt: AnyTransition {
        .modifier(active: Melt(p: 1), identity: Melt(p: 0))
    }

    static func tear(_ paper: PaperStyle) -> AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .move(edge: .top)),
                    removal: .modifier(active: TearFall(p: 1, paper: paper), identity: TearFall(p: 0, paper: paper)))
    }
}

/// The section peels off its top edge, curls toward the viewer and drops out of the window.
private struct TearFall: ViewModifier, Animatable {
    var p: Double
    var paper: PaperStyle
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }

    func body(content: Content) -> some View {
        content
            .background { ZStack { paper.paper; PaperTextureView(style: paper) }.opacity(p > 0.001 ? 1 : 0) }
            .clipShape(Serrated(depth: 5 * p, tooth: 10))
            .shadow(color: .black.opacity(0.28 * p), radius: 12 * p, y: 8 * p)
            .rotation3DEffect(.degrees(-48 * p), axis: (x: 1, y: 0.2, z: 0), anchor: .top, perspective: 0.45)
            .rotationEffect(.degrees(-11 * p), anchor: .topTrailing)
            .offset(x: -36 * p, y: 520 * p * p)
            .opacity(1 - pow(p, 4))
    }
}

// MARK: Gaps

/// Frames (in the receipt's space) of sections that are coming loose.
private struct GapKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

private enum Gap { static let half: CGFloat = 5 }

/// The receipt's paper with a ragged slit torn across it above and below each loose section.
private struct GapMask: View {
    var gaps: [CGRect]
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            ctx.blendMode = .destinationOut
            var rng = SplitMix(seed: 11)
            for r in gaps {
                for y in [r.minY, r.maxY] {
                    var p = Path()
                    let step: CGFloat = 6
                    p.move(to: CGPoint(x: -1, y: y - Gap.half))
                    for x in stride(from: CGFloat(0), through: size.width + step, by: step) {
                        p.addLine(to: CGPoint(x: x, y: y - Gap.half + .random(in: -1.5...1.5, using: &rng)))
                    }
                    for x in stride(from: size.width + step, through: 0, by: -step) {
                        p.addLine(to: CGPoint(x: x, y: y + Gap.half + .random(in: -1.5...1.5, using: &rng)))
                    }
                    p.closeSubpath()
                    ctx.fill(p, with: .color(.black))
                }
            }
        }
    }
}

private struct Melt: ViewModifier, Animatable {
    var p: Double
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }
    func body(content: Content) -> some View {
        content.blur(radius: 7 * p).opacity(1 - p)
            .scaleEffect(x: 1, y: 1 + 0.03 * p, anchor: .top) // runs a little, like wet ink
    }
}

private struct Shake: GeometryEffect {
    var amount: Double
    var animatableData: Double {
        get { amount }
        set { amount = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 0, y: sin(amount * .pi * 6) * 3 * (1 - amount.truncatingRemainder(dividingBy: 1))))
    }
}

private struct TornStub: View {
    var title: Text
    var count: Int
    var style: PaperStyle
    var interactive: Bool
    var restore: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "scissors").font(.system(size: 9))
            Text("torn.stub \(title) \(count)").font(.receipt(9)).tracking(1.5)
            Spacer()
            if interactive {
                Button("torn.restore", action: restore)
                    .buttonStyle(.plain).font(.receipt(9, .semibold)).underline()
                    .help(Text("torn.restore.help"))
            }
        }
        .foregroundStyle(style.faint)
        .padding(.horizontal, 26).padding(.vertical, 10)
        .overlay(alignment: .bottom) { DashedRule(color: style.faint.opacity(0.6)).padding(.horizontal, 26) }
    }
}

private struct StampMark: View {
    var date: String
    var color: Color
    var body: some View {
        VStack(spacing: 1) {
            Text("stamp.done").font(.receipt(19, .heavy)).tracking(2)
            Text(verbatim: date).font(.receipt(8, .semibold)).tracking(2)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 2.5))
        .padding(3)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(lineWidth: 1))
        .foregroundStyle(color)
        .mask(PaperGrain(ink: .black).colorInvert().opacity(0.9).background(.white.opacity(0.75)))
        .rotationEffect(.degrees(-14))
        .blendMode(.multiply)
        .accessibilityLabel(Text("stamp.done"))
    }
}

// MARK: Rows

private struct TaskRow: View {
    @Environment(ReceiptDrag.self) private var drag
    @Environment(Store.self) private var store
    var item: TodoItem
    var scope: Scope
    var style: PaperStyle
    var interactive: Bool
    var showDate: Bool
    var overdue: Bool
    var target: Target?
    var siblings: [TodoItem]

    @State private var hovering = false
    @State private var editing = false
    @State private var draft = ""
    @State private var showDetail = false
    @FocusState private var focused: Bool

    private var leftColumn: String {
        if showDate { return item.date.map(shortDay) ?? "" }
        return item.minutes.map(clock) ?? ""
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: leftColumn)
                .font(.receipt(10)).foregroundStyle(overdue ? style.stamp : style.faint).frame(width: 38, alignment: .leading)
            Button(action: toggle) { dot }
                .buttonStyle(.plain)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .help(Text(item.isDone ? "row.undone" : "row.done"))
            VStack(alignment: .leading, spacing: 2) {
                title
                if !editing { meta }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let doneAt = item.doneAt, !editing {
                Text(verbatim: clock(doneAt))
                    .font(.receipt(10)).foregroundStyle(style.faint)
                    .transition(.opacity.combined(with: .offset(x: 6)))
            }
        }
        .padding(.vertical, 2).padding(.trailing, 22).padding(.leading, 24)
        .contentShape(Rectangle())
        .overlay(alignment: .leading) {
            if interactive && !editing && target != nil {
                RowGrip(item: item, scope: scope, hovering: hovering)
                    .foregroundStyle(style.ink.opacity(0.9))
            }
        }
        .overlay(alignment: .trailing) {
            if interactive && hovering && !editing && drag.source == nil {
                Button { withAnimation(.snappy) { store.delete(item.id) } } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(style.faint)
                        .frame(width: 14, height: 14).contentShape(.rect)
                }
                .buttonStyle(.plain).help(Text("row.delete"))
                .padding(.trailing, 4).transition(.opacity)
            }
        }
        .background(style.ink.opacity(hovering && interactive ? 0.05 : 0), in: .rect(cornerRadius: 4))
        // Track both gutters so moving from the title onto the grip keeps the row hovered.
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .padding(.leading, -24).padding(.trailing, -22)
        .opacity(drag.source == item.id ? 0.45 : 1)
        .contextMenu { if interactive { menu } }
        .popover(isPresented: $showDetail, arrowEdge: .leading) { TaskDetail(item: item).environment(store) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: item.editText))
        .accessibilityValue(Text(item.isDone ? "row.state.done" : "row.state.open"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text(item.isDone ? "row.undone" : "row.done"), toggle)
        .accessibilityAction(named: Text("row.edit"), beginEdit)
        .accessibilityAction(named: Text("row.detail")) { showDetail = true }
        .accessibilityAction(named: Text("row.delete")) { store.delete(item.id) }
    }

    /// Small print under the title: repeat, list (when not already in that list), notes.
    @ViewBuilder private var meta: some View {
        let listName: String? = {
            if case .list(let id) = scope, id == item.list { return nil }
            return store.list(item.list)?.name
        }()
        let timeOnDated = showDate ? item.minutes.map(clock) : nil
        if item.repeats != nil || listName != nil || !item.notes.isEmpty || timeOnDated != nil {
            HStack(spacing: 8) {
                if let t = timeOnDated { Text(verbatim: t) }
                if let r = item.repeats { Label { Text(r.title) } icon: { Image(systemName: "repeat") } }
                if let listName { Text(verbatim: "#\(listName)") }
                if !item.notes.isEmpty { Image(systemName: "text.alignleft") }
            }
            .labelStyle(.titleAndIcon)
            .font(.receipt(9)).foregroundStyle(style.faint)
        }
    }

    private var dot: some View {
        let c = style.dot(for: item.section, in: store.sections)
        return ZStack {
            Circle().stroke(c, lineWidth: 1.2).frame(width: 8, height: 8)
            Circle().fill(c).frame(width: 8, height: 8).scaleEffect(item.isDone ? 1 : 0.01)
        }
        .frame(width: 18, height: 18).contentShape(.rect)
        .animation(.spring(response: 0.3, dampingFraction: 0.45), value: item.isDone)
    }

    @ViewBuilder private var title: some View {
        if editing {
            TextField("", text: $draft, axis: .vertical)
                .textFieldStyle(.plain).font(.receipt(12))
                .focused($focused)
                .onSubmit(commit)
                .onExitCommand { editing = false }
                .onChange(of: focused) { _, f in if !f && editing { commit() } }
                .onDisappear(perform: commit)
        } else {
            ZStack(alignment: .leading) {
                Text(item.title).foregroundStyle(item.isDone ? style.faint : style.ink)
                // Strike-through is wiped in left → right with a mask so it reads as "drawn".
                Text(item.title).foregroundStyle(.clear).strikethrough(color: style.ink.opacity(0.8))
                    .mask(alignment: .leading) {
                        Rectangle().scaleEffect(x: item.isDone ? 1 : 0, anchor: .leading)
                    }
            }
            .font(.receipt(12))
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(.rect)
            .onTapGesture(count: 2) { if interactive { beginEdit() } }
        }
    }

    @ViewBuilder private var menu: some View {
        let today = dayKey(.now)
        Button(item.isDone ? "row.undone" : "row.done", action: toggle)
        Button("row.edit", action: beginEdit)
        Button("row.detail") { showDetail = true }
        if let target, let index = siblings.firstIndex(where: { $0.id == item.id }) {
            Button("row.earlier") {
                if index > 0 { store.reorder(item.id, in: scope, target: target, before: siblings[index - 1].id) }
            }.disabled(index == 0)
            Button("row.later") {
                let after = siblings.dropFirst(index + 2).first?.id
                store.reorder(item.id, in: scope, target: target, before: after)
            }.disabled(index + 1 == siblings.count)
        }
        Divider()
        Menu("row.date") {
            Button("day.today") { move(today) }
            Button("day.tomorrow") { move(addDays(today, 1)) }
            Button("row.date.nextweek") { move(parseDate("下周一", today: .now)) }
            if let d = item.date { Button("row.postpone") { move(addDays(d, 1)) } }
            Divider()
            Button("row.date.pick") { showDetail = true }
            Button("row.date.none") { move(nil) }
        }
        if item.date != nil, store.sections.count > 1 {
            Menu("row.move") {
                ForEach(store.sections.filter { $0.id != item.section }) { sec in
                    Button(sec.name) { withAnimation(.snappy) { store.setSection(item.id, sec.id) } }
                }
            }
        }
        Menu("row.list") {
            Button("row.list.none") { withAnimation(.snappy) { store.setList(item.id, nil) } }.disabled(item.list == nil)
            ForEach(store.lists) { l in
                Button(l.name) { withAnimation(.snappy) { store.setList(item.id, l.id) } }.disabled(item.list == l.id)
            }
        }
        Divider()
        Button("row.delete", role: .destructive) { withAnimation(.snappy) { store.delete(item.id) } }
    }

    private func move(_ key: String?) { withAnimation(.snappy) { store.setDate(item.id, key) } }

    private func toggle() {
        if !item.isDone { Sound.shared.play(.tick); haptic(.alignment) }
        withAnimation(.easeOut(duration: 0.35)) { store.toggle(item.id) }
    }

    private func beginEdit() {
        draft = item.editText
        editing = true
        DispatchQueue.main.async { focused = true }
    }

    private func commit() {
        guard editing else { return }
        editing = false
        if draft != item.editText { withAnimation(.snappy) { store.update(item.id, text: draft) } }
    }
}

private struct AddRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(Store.self) private var store
    var id: String
    var target: Target
    var scope: Scope
    var style: PaperStyle
    var focus: FocusState<String?>.Binding
    @State private var text = ""
    @State private var rejected = 0.0
    @State private var landed: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Spacer().frame(width: 38)
                Button {
                    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { focus.wrappedValue = id }
                    else { submit() }
                } label: {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        .foregroundStyle(text.isEmpty ? style.faint : style.ink)
                        .frame(width: 18, height: 18)
                        .background(text.isEmpty ? Color.clear : style.highlight, in: Circle())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(Text("menu.new")).accessibilityLabel(Text("menu.new"))
                TextField("", text: $text, prompt: Text("add.prompt").foregroundStyle(style.faint))
                    .textFieldStyle(.plain).font(.receipt(12))
                    .focused(focus, equals: id)
                    .onSubmit(submit)
                    .onExitCommand { text = ""; focus.wrappedValue = nil }
            }
            if let landed {
                Text("add.landed \(landed)").font(.receipt(9)).foregroundStyle(style.faint)
                    .padding(.leading, 66)
                    .transition(.opacity)
            }
        }
        .modifier(Shake(amount: rejected))
        .accessibilityLabel(Text("add.prompt"))
    }

    private func submit() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { focus.wrappedValue = nil; return }
        var added: TodoItem?
        withAnimation(reduce ? .easeOut(duration: 0.12) : .easeOut(duration: 0.28)) { added = store.add(text, to: target) }
        guard let added else { return withAnimation(.linear(duration: 0.3)) { rejected += 1 } }
        if !reduce { Sound.shared.play(.line) }
        text = ""
        // The line said a different day or list than this section: say where it went, since it won't show up here.
        if added.date != target.date || added.list != target.list {
            let place = added.date.map { dayLabel($0) } ?? store.list(added.list)?.name ?? String(localized: "scope.inbox")
            withAnimation { landed = place }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation { if landed == place { landed = nil } } }
        }
        // Keep the cursor here for rapid entry.
        DispatchQueue.main.async { focus.wrappedValue = id }
    }
}
