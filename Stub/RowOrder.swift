import SwiftUI

struct RowSlot: Equatable {
    let target: Target
    let anchor: UUID?
    let frame: CGRect
}

struct RowSlots: PreferenceKey {
    static let defaultValue: [RowSlot] = []
    static func reduce(value: inout [RowSlot], nextValue: () -> [RowSlot]) { value += nextValue() }
}

@Observable final class ReceiptDrag {
    var slots: [RowSlot] = []
    var destination: RowSlot?
    var source: UUID?

    func slot(at point: CGPoint, source: TodoItem, scope: Scope) -> RowSlot? {
        let candidates = slots.filter { scope.isDay || source.date == $0.target.date }
        return candidates.filter {
            $0.frame.insetBy(dx: -24, dy: -14).contains(point)
        }.min { abs($0.frame.minY - point.y) < abs($1.frame.minY - point.y) }
    }

    func reset() {
        destination = nil
        source = nil
    }
}

extension View {
    @ViewBuilder
    func insertionPoint(_ target: Target?, before id: UUID?) -> some View {
        if let target {
            background {
                GeometryReader { proxy in
                    Color.clear.preference(key: RowSlots.self, value: [
                        RowSlot(target: target, anchor: id, frame: proxy.frame(in: .named("receipt")))
                    ])
                }
            }
        } else { self }
    }
}

struct RowGrip: View {
    @Environment(ReceiptDrag.self) private var drag
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduce
    @GestureState private var holding = false
    let item: TodoItem
    let scope: Scope
    let hovering: Bool
    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 9, weight: .semibold))
            .opacity(drag.source == item.id || (hovering && drag.source == nil) ? 1 : 0)
            .frame(width: 18, height: 18)
            .contentShape(Rectangle()).help(Text("row.drag"))
            .highPriorityGesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("receipt"))
                .updating($holding) { _, active, _ in active = true }
                .onChanged { value in
                    drag.source = item.id
                    drag.destination = drag.slot(at: value.location, source: item, scope: scope)
                }
                .onEnded { value in
                    defer { drag.reset() }
                    guard let slot = drag.slot(at: value.location, source: item, scope: scope) else { return }
                    withAnimation(reduce ? nil : .snappy) {
                        store.reorder(item.id, in: scope, target: slot.target, before: slot.anchor)
                    }
                })
            .onChange(of: holding) { if !holding && drag.source == item.id { drag.reset() } }
            .onDisappear { if drag.source == item.id { drag.reset() } }
    }
}

struct LineFeed: ViewModifier, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }
    func body(content: Content) -> some View {
        let step = (min(1, max(0, progress)) * 10).rounded(.down) / 10
        content.offset(y: (step - 1) * 12)
            .mask(alignment: .top) { Rectangle().padding(.horizontal, -26).scaleEffect(x: 1, y: step, anchor: .top) }
    }
}
