import SwiftUI

extension Part {
    var title: LocalizedStringKey {
        switch self {
        case .morning: "part.morning"
        case .afternoon: "part.afternoon"
        case .evening: "part.evening"
        }
    }
    var icon: String {
        switch self {
        case .morning: "sunrise"
        case .afternoon: "sun.max"
        case .evening: "moon"
        }
    }
}

/// The whole receipt. `interactive == false` renders a static copy for print / export.
struct ReceiptView: View {
    @Environment(Store.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var date: Date
    var style: PaperStyle
    var interactive = true

    @FocusState private var addFocus: Part?
    @State private var stampIn = false
    @State private var shake = 0.0

    private var day: Day { store.day(date) }
    private var total: Int { day.items.count }
    private var done: Int { day.items.filter(\.isDone).count }
    private var percent: Int { total == 0 ? 0 : Int((Double(done) / Double(total) * 100).rounded(.down)) }
    private var allDone: Bool { total > 0 && done == total }

    private var stamp: String {
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d.%02d.%02d", c.year!, c.month!, c.day!)
    }
    private var serial: String { stamp.replacingOccurrences(of: ".", with: "") + String(format: "%03d", store.number(date)) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ForEach(Part.allCases) { part in
                Group {
                    if day.torn.contains(part) {
                        TornStub(part: part, count: store.items(date, part).count, style: style, interactive: interactive) {
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { store.untear(part, date: date) }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    } else {
                        PartBlock(part: part, date: date, style: style, interactive: interactive,
                                  emptyDay: total == 0, addFocus: $addFocus) { tear(part) }
                            .transition(reduceMotion ? .opacity : .tear(style.paper))
                            .zIndex(1)
                    }
                }
            }
            footer
        }
        .padding(.vertical, 22)
        .frame(width: 380)
        .background {
            ZStack {
                style.paper
                PaperGrain(ink: style.ink)
                VStack { stripes; Spacer(); stripes }.padding(.vertical, 8)
            }
            .clipShape(Serrated())
            .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.12), radius: 18, y: 10)
        }
        .foregroundStyle(style.ink)
        .environment(\.colorScheme, .light) // paper is always light, even in Dark Mode
        .modifier(Shake(amount: shake))
        .onAppear { withTransaction(Transaction(animation: nil)) { stampIn = allDone } }
        .onChange(of: allDone) { _, now in
            guard interactive else { stampIn = now; return }
            if now { slamStamp() } else { withAnimation(.easeOut(duration: 0.2)) { stampIn = false } }
        }
        .onChange(of: app.addRequest) { _, req in
            guard interactive, let req else { return }
            if day.torn.contains(req.part) {
                withAnimation(.spring) { store.untear(req.part, date: date) }
            }
            DispatchQueue.main.async { addFocus = req.part }
        }
    }

    private var stripes: some View {
        HStack(spacing: 0) {
            style.dot(.afternoon).opacity(0.5)
            style.dot(.morning).opacity(0.5)
        }
        .frame(height: 2).padding(.horizontal, 26)
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(systemName: "list.bullet.rectangle.portrait").font(.system(size: 14)).foregroundStyle(style.faint)
            Text("receipt.title").font(.receipt(9, .medium)).tracking(3).foregroundStyle(style.faint)
            Text(stamp).font(.receipt(34, .bold))
                .background(alignment: .bottom) { style.highlight.frame(height: 13).padding(.horizontal, -4).offset(y: -5) }
            HStack(spacing: 8) {
                Text(date.formatted(.dateTime.weekday(.wide)).uppercased())
                Text("·")
                Text(verbatim: String(format: "No.%03d", store.number(date)))
            }
            .font(.receipt(9)).tracking(2).foregroundStyle(style.faint)
        }
        .padding(.top, 14).padding(.bottom, 16)
        .frame(maxWidth: .infinity)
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
                Text(verbatim: "\(percent)%").font(.receipt(34, .bold))
                    .contentTransition(.numericText(value: Double(percent)))
                    .background(alignment: .bottom) { style.highlight.frame(height: 12).offset(y: -5) }
            }
            VStack(spacing: 5) {
                stat("total.tasks", total)
                stat("total.completed", done)
                stat("total.remaining", total - done)
                stat("total.completion", percent, suffix: "%")
            }
            .font(.receipt(10)).foregroundStyle(style.faint)
            Rectangle().frame(height: 2)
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

    private func tear(_ part: Part) {
        Sound.shared.play(.tear)
        haptic(.generic)
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeIn(duration: 0.8)) {
            store.tear(part, date: date)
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

private struct PartBlock: View {
    @Environment(Store.self) private var store
    var part: Part
    var date: Date
    var style: PaperStyle
    var interactive: Bool
    var emptyDay: Bool
    var addFocus: FocusState<Part?>.Binding
    var onTear: () -> Void

    @State private var pull: CGFloat = 0
    @State private var armed = false

    private var items: [TodoItem] { store.items(date, part) }
    private var complete: Bool { !items.isEmpty && items.allSatisfy(\.isDone) }
    private let threshold: CGFloat = 90

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: part.icon).font(.system(size: 10, weight: .semibold))
                Text(part.title).font(.receipt(11, .bold)).tracking(2).fixedSize()
                Wavy().stroke(style.faint, lineWidth: 0.8).frame(height: 6)
                Text(verbatim: "\(items.filter(\.isDone).count)/\(items.count)").font(.receipt(10)).foregroundStyle(style.faint)
                    .contentTransition(.numericText())
            }
            .padding(.bottom, 2)
            .accessibilityElement(children: .combine)

            ForEach(items) { item in
                TaskRow(item: item, date: date, style: style, interactive: interactive)
                    .transition(.asymmetric(insertion: .push(from: .top).combined(with: .opacity), removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .leading))))
            }
            if emptyDay && part == .morning && interactive {
                Text("hint.empty").font(.receipt(10)).foregroundStyle(style.faint).italic()
            }
            if interactive { AddRow(part: part, date: date, style: style, focus: addFocus) }
        }
        .padding(.horizontal, 26).padding(.top, 14).padding(.bottom, 10)
        .overlay(alignment: .bottom) { perforation.alignmentGuide(.bottom) { $0[VerticalAlignment.center] } }
        .padding(.bottom, 10)
        .offset(y: pull)
        .rotationEffect(.degrees(Double(pull) / 14), anchor: .topLeading)
        .gesture(complete && interactive ? tearDrag : nil)
    }

    private var tearDrag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { v in
                let y = max(0, v.translation.height)
                pull = y < threshold ? y * 0.5 : threshold * 0.5 + (y - threshold) * 0.15 // rubber band
                if (y >= threshold) != armed { armed = y >= threshold; haptic(.alignment) }
            }
            .onEnded { v in
                if v.translation.height >= threshold { pull = 0; armed = false; onTear() }
                else { withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { pull = 0 }; armed = false }
            }
    }

    private var perforation: some View {
        HStack(spacing: 6) {
            if complete && interactive {
                Button(action: onTear) {
                    HStack(spacing: 4) {
                        Image(systemName: "scissors")
                            .symbolEffect(.wiggle.byLayer, options: .repeat(.periodic(delay: 1.6)), isActive: !armed)
                        Text("tear.action")
                    }
                    .font(.receipt(9, .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(style.highlight, in: .capsule)
                }
                .buttonStyle(.plain)
                .help(Text("tear.help"))
                .transition(.scale.combined(with: .opacity))
            } else {
                Image(systemName: "scissors").font(.system(size: 8)).foregroundStyle(style.faint)
            }
            DashedRule(color: style.faint)
        }
        .frame(height: 18)
        .padding(.leading, 18).padding(.trailing, 26)
        .animation(.spring(response: 0.3), value: complete)
    }
}

extension AnyTransition {
    static func tear(_ paper: Color) -> AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .move(edge: .top)),
                    removal: .modifier(active: TearFall(p: 1, paper: paper), identity: TearFall(p: 0, paper: paper)))
    }
}

/// The section peels off its top edge, curls toward the viewer and drops out of the window.
private struct TearFall: ViewModifier, Animatable {
    var p: Double
    var paper: Color
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }

    func body(content: Content) -> some View {
        content
            .background(paper.opacity(p > 0.001 ? 1 : 0))
            .clipShape(Serrated(depth: 5 * p, tooth: 10))
            .shadow(color: .black.opacity(0.28 * p), radius: 12 * p, y: 8 * p)
            .rotation3DEffect(.degrees(-48 * p), axis: (x: 1, y: 0.2, z: 0), anchor: .top, perspective: 0.45)
            .rotationEffect(.degrees(-11 * p), anchor: .topTrailing)
            .offset(x: -36 * p, y: 520 * p * p)
            .opacity(1 - pow(p, 4))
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
    var part: Part
    var count: Int
    var style: PaperStyle
    var interactive: Bool
    var restore: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "scissors").font(.system(size: 9))
            Text("torn.stub \(Text(part.title)) \(count)").font(.receipt(9)).tracking(1.5)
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
    @Environment(Store.self) private var store
    var item: TodoItem
    var date: Date
    var style: PaperStyle
    var interactive: Bool

    @State private var hovering = false
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: item.minutes.map(clock) ?? "")
                .font(.receipt(10)).foregroundStyle(style.faint).frame(width: 38, alignment: .leading)
            Button(action: toggle) { dot }
                .buttonStyle(.plain)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .help(Text(item.isDone ? "row.undone" : "row.done"))
            title.frame(maxWidth: .infinity, alignment: .leading)
            if let doneAt = item.doneAt, !editing {
                Text(verbatim: clock(doneAt))
                    .font(.receipt(10)).foregroundStyle(style.faint)
                    .transition(.opacity.combined(with: .offset(x: 6)))
            }
            if interactive && hovering && !editing {
                Button { withAnimation(.snappy) { store.delete(item.id, date: date) } } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(style.faint)
                        .frame(width: 14, height: 14).contentShape(.rect)
                }
                .buttonStyle(.plain).help(Text("row.delete"))
                .transition(.opacity)
            }
        }
        .padding(.vertical, 2).padding(.horizontal, 6)
        .background(style.ink.opacity(hovering && interactive ? 0.05 : 0), in: .rect(cornerRadius: 4))
        .padding(.horizontal, -6)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .contextMenu { if interactive { menu } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: item.editText))
        .accessibilityValue(Text(item.isDone ? "row.state.done" : "row.state.open"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text(item.isDone ? "row.undone" : "row.done"), toggle)
        .accessibilityAction(named: Text("row.edit"), beginEdit)
        .accessibilityAction(named: Text("row.delete")) { store.delete(item.id, date: date) }
    }

    private var dot: some View {
        let c = style.dot(item.part)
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
                    .mask(alignment: .leading) { Rectangle().scaleEffect(x: item.isDone ? 1 : 0, anchor: .leading) }
            }
            .font(.receipt(12))
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(.rect)
            .onTapGesture(count: 2) { if interactive { beginEdit() } }
        }
    }

    @ViewBuilder private var menu: some View {
        Button(item.isDone ? "row.undone" : "row.done", action: toggle)
        Button("row.edit", action: beginEdit)
        Menu("row.move") {
            ForEach(Part.allCases.filter { $0 != item.part }) { p in
                Button(p.title) { withAnimation(.snappy) { store.move(item.id, to: p, date: date) } }
            }
        }
        Divider()
        Button("row.delete", role: .destructive) { withAnimation(.snappy) { store.delete(item.id, date: date) } }
    }

    private func toggle() {
        if !item.isDone { Sound.shared.play(.tick); haptic(.alignment) }
        withAnimation(.easeOut(duration: 0.35)) { store.toggle(item.id, date: date) }
    }

    private func beginEdit() {
        draft = item.editText
        editing = true
        DispatchQueue.main.async { focused = true }
    }

    private func commit() {
        guard editing else { return }
        editing = false
        if draft != item.editText { withAnimation(.snappy) { store.update(item.id, text: draft, date: date) } }
    }
}

private struct AddRow: View {
    @Environment(Store.self) private var store
    var part: Part
    var date: Date
    var style: PaperStyle
    var focus: FocusState<Part?>.Binding
    @State private var text = ""
    @State private var rejected = 0.0

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Spacer().frame(width: 38)
            Image(systemName: "plus").font(.system(size: 8, weight: .bold)).foregroundStyle(style.faint)
                .frame(width: 18)
            TextField("", text: $text, prompt: Text("add.prompt").foregroundStyle(style.faint))
                .textFieldStyle(.plain).font(.receipt(12))
                .focused(focus, equals: part)
                .onSubmit(submit)
                .onExitCommand { text = ""; focus.wrappedValue = nil }
        }
        .modifier(Shake(amount: rejected))
        .accessibilityLabel(Text("add.label \(Text(part.title))"))
    }

    private func submit() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { focus.wrappedValue = nil; return }
        var added: TodoItem?
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { added = store.add(text, date: date, part: part) }
        if added != nil {
            Sound.shared.play(.tick)
            text = ""
            // Keep the cursor here for rapid entry even if the line landed in another section.
            DispatchQueue.main.async { focus.wrappedValue = part }
        } else {
            withAnimation(.linear(duration: 0.3)) { rejected += 1 }
        }
    }
}
