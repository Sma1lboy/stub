import SwiftUI
import UniformTypeIdentifiers

private let rowType = UTType(exportedAs: "me.sma1lboy.stub.receipt-row")

extension View {
    @ViewBuilder
    func insertionPoint(_ target: Target?, before id: UUID?, scope: Scope) -> some View {
        if let target {
            modifier(InsertionPoint(target: target, anchor: id, scope: scope))
        } else { self }
    }
}

struct RowGrip: View {
    let item: TodoItem
    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 9, weight: .semibold)).frame(width: 18, height: 18)
            .contentShape(Rectangle()).help(Text("row.drag"))
            .onDrag {
                let provider = NSItemProvider()
                provider.registerDataRepresentation(forTypeIdentifier: rowType.identifier, visibility: .ownProcess) { finish in
                    finish(Data(item.id.uuidString.utf8), nil)
                    return nil
                }
                return provider
            } preview: {
                Text(verbatim: item.title).font(.receipt(12)).lineLimit(1).padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
            }
    }
}

private struct InsertionPoint: ViewModifier {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduce
    let target: Target
    let anchor: UUID?
    let scope: Scope
    @State private var over = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if over { Capsule().fill(Color.accentColor).frame(height: 2).offset(y: -5).allowsHitTesting(false) }
            }
            .onDrop(of: [rowType], isTargeted: $over) { providers in
                guard let provider = providers.first else { return false }
                provider.loadDataRepresentation(forTypeIdentifier: rowType.identifier) { data, _ in
                    guard let data, let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return }
                    DispatchQueue.main.async {
                        withAnimation(reduce ? nil : .snappy) { store.reorder(id, in: scope, target: target, before: anchor) }
                    }
                }
                return true
            }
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
            .mask(alignment: .top) { Rectangle().scaleEffect(x: 1, y: step, anchor: .top) }
    }
}
