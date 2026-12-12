import SwiftUI

extension View {
    /// Hide anything above this view's top edge, so paper prints out of (and rips off at) the window top.
    func belowSlot() -> some View {
        mask(alignment: .top) { Rectangle().padding(.horizontal, -80).padding(.bottom, -400) }
    }
}

/// Paper feeding out of the slot in line steps, like a thermal printer.
struct PrintOut: ViewModifier, Animatable {
    var p: Double
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }
    func body(content: Content) -> some View {
        let fed = p >= 1 ? 1 : (p * 30).rounded(.down) / 30
        return content.visualEffect { c, proxy in c.offset(y: -(1 - fed) * (proxy.size.height + 24)) }
    }
}

/// Paper ripped off at the slot: a small jerk up, then it swings and drops away.
struct RipAway: ViewModifier, Animatable {
    var p: Double
    var animatableData: Double {
        get { p }
        set { p = newValue }
    }
    func body(content: Content) -> some View {
        let jerk = min(p / 0.12, 1)
        let fall = max(0, (p - 0.12) / 0.88)
        return content
            .rotationEffect(.degrees(-3 * jerk + 9 * fall), anchor: .topLeading)
            .offset(x: 30 * fall, y: -6 * jerk + 1100 * fall * fall)
            .opacity(1 - pow(fall, 3))
    }
}

extension AnyTransition {
    static var printOut: AnyTransition {
        .modifier(active: PrintOut(p: 0), identity: PrintOut(p: 1)).animation(.linear(duration: 0.9))
    }
    static var ripAway: AnyTransition {
        .modifier(active: RipAway(p: 1), identity: RipAway(p: 0)).animation(.easeIn(duration: 0.7))
    }
    static var receiptSwap: AnyTransition { .asymmetric(insertion: .printOut, removal: .ripAway) }
}

/// Menu bar receipt: click the icon and today's receipt prints out under the menu bar.
struct MenuBarReceipt: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("paper") private var paper = PaperStyle.thermal
    @State private var printed = false
    @Environment(Store.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                ZStack(alignment: .top) {
                    if printed {
                        ReceiptView(scope: .day(store.today), style: paper)
                            .id(store.today)
                            .transition(reduceMotion ? .opacity : .printOut)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 200, alignment: .top)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
            .belowSlot()
            HStack {
                Button("menubar.open") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Spacer()
                Button("menubar.quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless).controlSize(.small)
            .padding(.horizontal, 14).padding(.vertical, 8)
        }
        .padding(.top, 10)
        .frame(width: 430, height: 620)
        .background(GridBackground())
        .onAppear {
            store.refreshDay()
            guard !printed else { return }
            if !reduceMotion { Sound.shared.play(.print) }
            withAnimation { printed = true }
        }
        .onDisappear { printed = false } // next open prints a fresh copy
    }
}
