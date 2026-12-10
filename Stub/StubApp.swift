import SwiftUI
import UniformTypeIdentifiers

struct AddRequest: Equatable {
    var part: Part
    var id = UUID()
}

@Observable
final class AppState {
    var date = Date.now
    var addRequest: AddRequest?
    var isToday: Bool { Calendar.current.isDateInToday(date) }

    func shift(_ days: Int) { date = Calendar.current.date(byAdding: .day, value: days, to: date) ?? date }
    func requestAdd() { addRequest = AddRequest(part: isToday ? .current() : .morning) }
}

@main
struct StubApp: App {
    @State private var store = CommandLine.arguments.contains("-demo") ? Store.demo() : Store()
    @State private var app = AppState()
    @AppStorage("paper") private var paper = PaperStyle.thermal

    var body: some Scene {
        Window("Stub", id: "main") {
            ContentView()
                .environment(store)
                .environment(app)
        }
        .defaultSize(width: 560, height: 900)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("menu.new") { app.requestAdd() }.keyboardShortcut("n")
            }
            CommandMenu("menu.day") {
                Button("menu.prev") { go(-1) }.keyboardShortcut("[")
                Button("menu.next") { go(1) }.keyboardShortcut("]")
                Button("menu.today") { go(nil) }.keyboardShortcut("t").disabled(app.isToday)
                Divider()
                Picker("menu.paper", selection: $paper) {
                    ForEach(PaperStyle.allCases) { Text($0.title).tag($0) }
                }
            }
            CommandGroup(replacing: .printItem) {
                Button("menu.print") { Exporter.print(store: store, date: app.date, style: paper) }.keyboardShortcut("p")
            }
            CommandGroup(after: .importExport) {
                Button("menu.export") { Exporter.save(store: store, date: app.date, style: paper) }.keyboardShortcut("e", modifiers: [.command, .shift])
                Button("menu.copy") { Exporter.copy(store: store, date: app.date, style: paper) }.keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView()
        }
    }

    private func go(_ delta: Int?) {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) {
            if let delta { app.shift(delta) } else { app.date = .now }
        }
    }
}

extension PaperStyle {
    var title: LocalizedStringKey { self == .thermal ? "paper.thermal" : "paper.kraft" }
}

struct ContentView: View {
    @Environment(Store.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.undoManager) private var undoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("paper") private var paper = PaperStyle.thermal
    @State private var showRecovered = false
    @State private var today = dayKey(.now)

    var body: some View {
        ZStack {
            GridBackground().ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                    nav
                    carryBanner
                    ReceiptView(date: app.date, style: paper)
                        .id(dayKey(app.date))
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .move(edge: .top).combined(with: .opacity),
                            removal: .opacity.combined(with: .scale(scale: 0.97))))
                }
                .padding(.horizontal, 40).padding(.top, 8).padding(.bottom, 60)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
        }
        .frame(minWidth: 460, minHeight: 560)
        .onAppear {
            store.undoManager = undoManager
            showRecovered = store.recoveredFile != nil
        }
        .onChange(of: undoManager) { _, um in store.undoManager = um }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            // Midnight rolled over: follow it if the user was looking at "today".
            if dayKey(app.date) == today { withAnimation { app.date = .now } }
            today = dayKey(.now)
        }
        .alert("recovered.title", isPresented: $showRecovered) {
            Button("recovered.reveal") { if let u = store.recoveredFile { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
            Button("common.ok", role: .cancel) {}
        } message: {
            Text("recovered.message")
        }
    }

    private var nav: some View {
        HStack(spacing: 14) {
            navButton("chevron.left", "menu.prev") { app.shift(-1) }
            Text(app.date.formatted(.dateTime.month(.wide).day().weekday(.abbreviated)))
                .font(.system(size: 13, weight: .medium))
                .contentTransition(.numericText())
                .frame(minWidth: 140)
            navButton("chevron.right", "menu.next") { app.shift(1) }
            if !app.isToday {
                Button("menu.today") { withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { app.date = .now } }
                    .buttonStyle(.bordered).controlSize(.small)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .foregroundStyle(.secondary)
        .animation(.snappy, value: app.isToday)
        .padding(.top, 4)
    }

    private func navButton(_ icon: String, _ help: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.spring(response: 0.5, dampingFraction: 0.86), action) } label: {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: 26, height: 26).contentShape(.rect)
        }
        .buttonStyle(.plain).help(Text(help)).accessibilityLabel(Text(help))
    }

    @ViewBuilder private var carryBanner: some View {
        if app.isToday, let left = store.leftovers(before: app.date) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.uturn.down")
                Text("carry.banner \(dayLabel(left.key)) \(left.items.count)")
                Spacer(minLength: 8)
                Button("carry.action") {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { store.carryOver(from: left.key, to: app.date) }
                }
                .buttonStyle(.borderedProminent).controlSize(.small)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .frame(width: 380)
            .background(.regularMaterial, in: .rect(cornerRadius: 10))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func dayLabel(_ key: String) -> String {
        guard let d = dayFromKey(key) else { return key }
        if Calendar.current.isDateInYesterday(d) { return String(localized: "carry.yesterday") }
        return d.formatted(.dateTime.month(.abbreviated).day())
    }
}

struct SettingsView: View {
    @AppStorage("paper") private var paper = PaperStyle.thermal
    @AppStorage("sounds") private var sounds = true

    var body: some View {
        Form {
            Picker("settings.paper", selection: $paper) {
                ForEach(PaperStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Toggle("settings.sounds", isOn: $sounds)
        }
        .formStyle(.grouped)
        .frame(width: 380)
        .fixedSize()
    }
}

// MARK: Print / export

@MainActor
enum Exporter {
    static func image(store: Store, date: Date, style: PaperStyle) -> NSImage? {
        let view = ReceiptView(date: date, style: style, interactive: false)
            .environment(store).environment(AppState())
            .padding(32)
            .environment(\.colorScheme, .light)
        let r = ImageRenderer(content: view)
        r.scale = 2
        return r.nsImage
    }

    static func save(store: Store, date: Date, style: PaperStyle) {
        guard let img = image(store: store, date: date, style: style),
              let tiff = img.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return NSSound.beep() }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Stub-\(dayKey(date)).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try png.write(to: url) } catch { NSAlert(error: error).runModal() }
    }

    static func copy(store: Store, date: Date, style: PaperStyle) {
        guard let img = image(store: store, date: date, style: style) else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
        Sound.shared.play(.tick)
    }

    static func print(store: Store, date: Date, style: PaperStyle) {
        guard let img = image(store: store, date: date, style: style) else { return NSSound.beep() }
        let view = NSImageView(frame: NSRect(origin: .zero, size: img.size))
        view.image = img
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = false
        NSPrintOperation(view: view, printInfo: info).run()
    }
}
