import SwiftUI
import UniformTypeIdentifiers

@Observable
final class AppState {
    var scope: Scope = .day(dayKey(.now))
    var query = ""
    var showBox = false {
        didSet { if !showBox { weekly = false; selectedSlip = nil } }
    }
    var weekly = false
    var selectedSlip: String?

    func navigate(_ direction: Int, store: Store) {
        guard showBox else { shift(direction); return }
        let days = receiptKeys(store: store)
        let key = selectedSlip ?? store.today
        let start = weekly ? Slip.monday(key) : key
        if let next = direction < 0 ? days.last(where: { $0 < start }) : days.first(where: { $0 > start }) {
            selectedSlip = next
        }
    }
    /// ⌘N: bumped to ask the visible receipt to focus its add row.
    var addRequest: UUID?
    /// ⇧⌘N: bumped to ask the window to show the new-list prompt.
    var newListRequest: UUID?

    var date: Date { if case .day(let k) = scope, let d = dayFromKey(k) { d } else { .now } }
    var isToday: Bool { scope == .day(dayKey(.now)) }
    var isDay: Bool { scope.isDay }

    func shift(_ days: Int) { scope = .day(addDays(dayKey(date), days)) }
    func goToday() { scope = .day(dayKey(.now)) }
    func requestAdd() { addRequest = UUID() }
}

// Exercise the Sonoma fallback on newer development machines without loading user data.
let demoSonoma = CommandLine.arguments.contains("-demo") && CommandLine.arguments.contains("-sonoma")

@main
enum StubMain {
    @MainActor static func main() {
        if #available(macOS 15, *), !demoSonoma {
            StubApp<PlainReceipt>.main()
        } else {
            StubApp<SonomaReceipt>.main()
        }
    }
}

// SceneBuilder cannot switch between two window styles at runtime.
@MainActor private protocol ReceiptWindow {
    associatedtype Body: Scene
    static func make() -> Body
}

@available(macOS 15, *)
private enum PlainReceipt: ReceiptWindow {
    static func make() -> some Scene {
        Window("Stub", id: "main") { ContentView() }
            .windowStyle(.plain)
            .defaultWindowPlacement { content, context in
                // Hang from the top-right corner of the screen, like a receipt pinned there.
                let size = content.sizeThatFits(.unspecified)
                let v = context.defaultDisplay.visibleRect
                return WindowPlacement(CGPoint(x: v.maxX - size.width - 12, y: v.minY + 4), size: size)
            }
    }
}

private enum SonomaReceipt: ReceiptWindow {
    static func make() -> some Scene {
        Window("Stub", id: "main") { ContentView() }
            .windowStyle(.hiddenTitleBar)
            .defaultPosition(.topTrailing)
    }
}

private struct StubApp<Receipt: ReceiptWindow>: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var store = Store.running
    @State private var app = AppState()
    @AppStorage("paper") private var paper = PaperStyle.thermal
    @AppStorage("menuBar") private var menuBar = true

    @AppStorage("pinned") private var pinned = false
    @AppStorage("progress") private var progress = true
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Receipt.make().environment(store).environment(app)
        .windowResizability(.contentSize)
        .onChange(of: store.today) { old, key in
            if app.scope == .day(old) { app.scope = .day(key) }
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("update.menu") { Updates.updater.checkForUpdates() }
            }
            CommandGroup(replacing: .newItem) {
                Button("menu.new") { app.showBox = false; app.requestAdd() }.keyboardShortcut("n")
                Button("menu.newlist") { app.showBox = false; app.newListRequest = UUID() }.keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandMenu("menu.go") {
                Button("scope.inbox") { go(.inbox) }.keyboardShortcut("1")
                Button("scope.today") { go(.day(dayKey(.now))) }.keyboardShortcut("2")
                Button("scope.upcoming") { go(.upcoming) }.keyboardShortcut("3")
                Button("scope.logbook") { go(.logbook) }.keyboardShortcut("4")
                Button("journal.title") {
                    openWindow(id: "main")
                    app.showBox = true
                }
                Toggle("window.pin", isOn: $pinned)
                Button("scope.search") { go(.search) }.keyboardShortcut("f")
                if !store.lists.isEmpty {
                    Divider()
                    ForEach(store.lists) { l in Button(l.name) { go(.list(l.id)) } }
                }
                Divider()
                Button("menu.prev") { withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { app.navigate(-1, store: store) } }
                    .keyboardShortcut("[").disabled(!app.isDay && !app.showBox)
                Button("menu.next") { withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { app.navigate(1, store: store) } }
                    .keyboardShortcut("]").disabled(!app.isDay && !app.showBox)
                Button("menu.today") { go(.day(dayKey(.now))) }.keyboardShortcut("t").disabled(app.isToday && !app.showBox)
            }
            CommandGroup(replacing: .printItem) {
                Button("menu.print") { Exporter.print(store: store, app: app, style: paper) }.keyboardShortcut("p")
            }
            CommandGroup(after: .importExport) {
                Button("menu.export") { Exporter.save(store: store, app: app, style: paper) }.keyboardShortcut("e", modifiers: [.command, .shift])
                Button("menu.copy") { Exporter.copy(store: store, app: app, style: paper) }.keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }

        Settings {
            SettingsView().environment(store).environment(app)
        }

        MenuBarExtra(isInserted: $menuBar) {
            MenuBarReceipt().environment(store).environment(app)
        } label: {
            Image(systemName: "list.clipboard")
            if progress {
                let balance = store.balance
                if balance.total > 0 { Text(verbatim: "\(balance.done)/\(balance.total)") }
            }
        }
        .menuBarExtraStyle(.window)
    }

    private func go(_ scope: Scope) {
        app.showBox = false
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { app.scope = scope }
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
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage("paper") private var paper = PaperStyle.thermal
    @State private var showRecovered = false
    @AppStorage("pinned") private var pinned = false
    @State private var listPrompt: ListPrompt?
    @State private var listName = ""
    @State private var confirmDelete: TodoList?
    @FocusState private var searchFocused: Bool
    @State private var hovering = false

    private enum ListPrompt: Identifiable {
        case new, rename(TodoList)
        var id: String { if case .rename(let l) = self { l.id.uuidString } else { "new" } }
    }

    /// Borderless and headless: the window itself is invisible — only the paper shows, torn at both ends.
    /// Fully transparent areas let clicks through to whatever is behind.
    var body: some View {
        dialogs(lifecycle(ZStack {
            main.opacity(app.showBox ? 0 : 1).disabled(app.showBox).allowsHitTesting(!app.showBox).accessibilityHidden(app.showBox)
            if app.showBox {
                ReceiptBox().frame(width: 452, height: Self.height).receiptBackground()
                    .transition(reduceMotion ? .opacity : .receiptSwap)
            }
        }.animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.48), value: app.showBox)))
            .background(WindowLevel(pinned: pinned))
            .onOpenURL { url in
                guard url.scheme == "stub-receipt", url.host == "today" else { return }
                store.refreshDay()
                app.showBox = false
                app.goToday()
            }
            .overlay(alignment: .bottom) {
                if store.saveFailed { Button("journal.retry") { store.saveNow() }.padding() }
            }
    }

    private var main: some View {
        VStack(spacing: 0) {
            ScrollView {
                ZStack(alignment: .top) {
                    ReceiptView(scope: app.scope, style: paper, topInset: 26)
                        .id(app.isDay ? "day" : "\(app.scope)") // another day melts in on the same paper
                        .transition(reduceMotion ? .opacity : .receiptSwap)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .padding(.bottom, 40) // room for the paper's drop shadow
            }
            .scrollIndicators(.never)
            .belowSlot()
        }
        .overlay(alignment: .top) { controls }
        .onHover { h in withAnimation(.easeOut(duration: 0.2)) { hovering = h } }
        .frame(width: 452, height: Self.height)
        .receiptBackground()
    }

    private func lifecycle(_ v: some View) -> some View {
        v.onAppear {
            store.undoManager = undoManager
            showRecovered = store.recoveredFile != nil
            // `-demoSwap`: flip to the next day after 2 s, for recording the rip/print motion.
            if CommandLine.arguments.contains("-demoSwap") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { withAnimation { app.shift(1) } }
            }
        }
        .onChange(of: undoManager) { _, um in store.undoManager = um }
        .onChange(of: app.scope) { old, scope in
            if scope == .search { DispatchQueue.main.async { searchFocused = true } }
            // Old receipt rips off at the top, the new one prints out. Day to day just melts, silently.
            guard !reduceMotion, !(old.isDay && scope.isDay) else { return }
            Sound.shared.play(.tear)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Sound.shared.play(.print) }
        }
        .onChange(of: store.lists) { _, lists in
            // The list being shown was deleted (or undone away): fall back to Today.
            if case .list(let id) = app.scope, !lists.contains(where: { $0.id == id }) { app.goToday() }
        }
        .onChange(of: app.newListRequest) { listName = ""; listPrompt = .new }

    }

    private func dialogs(_ v: some View) -> some View {
        v.alert("recovered.title", isPresented: $showRecovered) {
            Button("recovered.reveal") { if let u = store.recoveredFile { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
            Button("common.ok", role: .cancel) {}
        } message: {
            Text("recovered.message")
        }
        .alert(listPromptTitle, isPresented: Binding(get: { listPrompt != nil }, set: { if !$0 { listPrompt = nil } }),
               presenting: listPrompt) { prompt in
            TextField("lists.name", text: $listName)
            Button("common.ok") {
                switch prompt {
                case .new: if let l = store.addList(listName) { app.scope = .list(l.id) }
                case .rename(let l): store.renameList(l.id, listName)
                }
            }
            Button("common.cancel", role: .cancel) {}
        }
        .confirmationDialog(Text("lists.delete.title \(confirmDelete?.name ?? "")"), isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("lists.delete.action", role: .destructive) { if let l = confirmDelete { store.deleteList(l.id) } }
        } message: {
            Text("lists.delete.message")
        }
    }

    private var listPromptTitle: Text {
        if case .rename = listPrompt { Text("lists.rename.title") } else { Text("lists.new.title") }
    }

    static var height: CGFloat { min(980, (NSScreen.main?.visibleFrame.height ?? 900) - 24) }

    private func scopeTitle(_ s: Scope) -> Text {
        switch s {
        case .day: app.isToday ? Text("scope.today") : Text(verbatim: app.date.formatted(.dateTime.month(.abbreviated).day().weekday(.abbreviated)))
        case .inbox: Text("scope.inbox")
        case .upcoming: Text("scope.upcoming")
        case .list(let id): Text(verbatim: store.list(id)?.name ?? "")
        case .logbook: Text("scope.logbook")
        case .search: Text("scope.search")
        }
    }

    /// No title bar: a row of tabs is printed along the paper's top margin. Settings and close show on hover;
    /// the whole strip doubles as the window's drag handle.
    private var controls: some View {
        @Bindable var app = app
        return HStack(spacing: 4) {
            tab(.inbox, "scope.inbox")
            if app.isDay {
                HStack(spacing: 0) {
                    slotButton("chevron.left", "menu.prev") { app.shift(-1) }
                    tabLabel(app.scope, selected: true).onTapGesture { go(.day(dayKey(.now))) }
                        .help(Text("menu.today"))
                    slotButton("chevron.right", "menu.next") { app.shift(1) }
                }
                .background(paper.highlight, in: .capsule)
            } else {
                tab(.day(dayKey(.now)), "scope.today")
            }
            tab(.upcoming, "scope.upcoming")
            listsMenu
            tab(.logbook, "scope.logbook")
            if app.scope == .search {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .semibold))
                    TextField("", text: $app.query, prompt: Text("search.prompt").foregroundStyle(paper.faint))
                        .textFieldStyle(.plain).font(.system(size: 11))
                        .focused($searchFocused)
                        .onExitCommand { app.query = ""; app.goToday() }
                }
                .padding(.horizontal, 7).frame(height: 20)
                .background(paper.highlight, in: .capsule)
            } else {
                tab(.search, "scope.search")
                Spacer(minLength: 4)
            }
            slotButton("archivebox", "journal.title") { app.showBox = true }
            slotButton(pinned ? "pin.fill" : "pin", pinned ? "window.unpin" : "window.pin") { pinned.toggle() }
                .opacity(hovering || pinned ? 1 : 0.55)
            Group {
                SettingsLink { Image(systemName: "gearshape").font(.system(size: 11)) }
                    .buttonStyle(.plain).help(Text("slot.settings"))
                slotButton("xmark", "slot.close") { dismissWindow(id: "main") }
            }
            .opacity(hovering ? 1 : 0)
        }
        .foregroundStyle(paper.ink.opacity(0.75))
        .environment(\.colorScheme, .light) // sits on paper, which is always light
        .padding(.horizontal, 16).frame(width: 380, height: 30)
        .receiptDragHandle()
        .animation(.snappy, value: app.scope)
        .padding(.top, 20)
    }

    /// Selected tab: icon + name on a highlighter swipe. Others: icon only, name in the tooltip.
    private func tabLabel(_ s: Scope, selected: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: s.icon).font(.system(size: 10, weight: .semibold))
            if selected { scopeTitle(s).font(.system(size: 11, weight: .semibold)).lineLimit(1).fixedSize() }
        }
        .padding(.horizontal, selected ? 7 : 5).frame(height: 20)
        .contentShape(.capsule)
    }

    private func tab(_ s: Scope, _ name: LocalizedStringKey) -> some View {
        let on = app.scope == s
        return tabLabel(s, selected: on)
            .background(on ? paper.highlight : .clear, in: .capsule)
            .onTapGesture { go(s) }
            .help(Text(name))
            .accessibilityElement().accessibilityLabel(Text(name))
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { go(s) }
    }

    private var listsMenu: some View {
        let current: TodoList? = if case .list(let id) = app.scope { store.list(id) } else { nil }
        return Menu {
            ForEach(store.lists) { l in
                Button { go(.list(l.id)) } label: { Label(l.name, systemImage: "list.bullet") }
            }
            Button { listName = ""; listPrompt = .new } label: { Label("menu.newlist", systemImage: "plus") }
            if let l = current {
                Divider()
                Button("lists.rename") { listName = l.name; listPrompt = .rename(l) }
                Button("lists.delete", role: .destructive) { confirmDelete = l }
            }
        } label: {
            HStack(spacing: 3) {
                tabLabel(current.map { .list($0.id) } ?? .list(UUID()), selected: current != nil)
                    .padding(.trailing, -4)
                Image(systemName: "chevron.down").font(.system(size: 6, weight: .bold)).opacity(0.6).padding(.trailing, 5)
            }
            .background(current != nil ? paper.highlight : .clear, in: .capsule)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize()
        .help(Text("menu.lists"))
    }

    private func go(_ s: Scope) { withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { app.scope = s } }

    private func slotButton(_ icon: String, _ help: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.spring(response: 0.5, dampingFraction: 0.86), action) } label: {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).frame(width: 18, height: 18).contentShape(.rect)
        }
        .buttonStyle(.plain).help(Text(help)).accessibilityLabel(Text(help))
    }
}

struct SettingsView: View {
    @Environment(Store.self) private var store
    @AppStorage("paper") private var paper = PaperStyle.thermal
    @AppStorage("sounds") private var sounds = true
    @AppStorage("menuBar") private var menuBar = true
    @AppStorage("progress") private var progress = true
    @AppStorage("reminders") private var reminders = true

    var body: some View {
        Form {
            Picker("settings.paper", selection: $paper) {
                ForEach(PaperStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            LaunchSetting()
            Toggle("settings.sounds", isOn: $sounds)
            Toggle("settings.menubar", isOn: $menuBar)
            if menuBar { Toggle("settings.progress", isOn: $progress) }
            Toggle("settings.reminders", isOn: $reminders)
                .onChange(of: reminders) { Notifier.sync(store.items) }
            UpdateSection()
            FeedbackSection()
        }
        .formStyle(.grouped)
        .frame(width: 380, height: min(630, ContentView.height - 48))
    }
}

// MARK: Print / export

@MainActor
enum Exporter {
    static func image(store: Store, app: AppState, style: PaperStyle) -> NSImage? {
        _ = PaperTexture.image(style) // ImageRenderer renders one frame; the texture must already exist
        if app.showBox {
            let renderer = ImageRenderer(content: app.ticket(store: store, style: style).padding(12))
            renderer.scale = 2
            return renderer.nsImage
        }
        let view = ReceiptView(scope: app.scope, style: style, interactive: false)
            .environment(store).environment(app)
            .padding(32)
            .environment(\.colorScheme, .light)
        let r = ImageRenderer(content: view)
        r.scale = 2
        return r.nsImage
    }

    static func save(store: Store, app: AppState, style: PaperStyle) {
        guard let img = image(store: store, app: app, style: style) else { return NSSound.beep() }
        let key = app.showBox ? app.ticket(store: store, style: style).report.start : dayKey(app.date)
        saveImage(img, name: "Stub-\(key)" + (app.showBox && app.weekly ? "-week" : ""))
    }

    static func saveImage(_ img: NSImage, name: String) {
        guard let tiff = img.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return NSSound.beep() }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = name + ".png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try png.write(to: url) } catch { NSAlert(error: error).runModal() }
    }

    static func copy(store: Store, app: AppState, style: PaperStyle) {
        guard let img = image(store: store, app: app, style: style) else { return NSSound.beep() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
        Sound.shared.play(.tick)
    }

    static func print(store: Store, app: AppState, style: PaperStyle) {
        guard let img = image(store: store, app: app, style: style) else { return NSSound.beep() }
        printImage(img)
    }

    static func printImage(_ img: NSImage) {
        let view = NSImageView(frame: NSRect(origin: .zero, size: img.size))
        view.image = img
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = false
        NSPrintOperation(view: view, printInfo: info).run()
    }
}

extension View {
    @ViewBuilder func receiptBackground() -> some View {
        if #available(macOS 15, *), !demoSonoma {
            containerBackground(.clear, for: .window)
        } else {
            ignoresSafeArea(.container, edges: .top)
                .background(SonomaWindowBackground())
        }
    }

    @ViewBuilder func receiptDragHandle() -> some View {
        if #available(macOS 15, *), !demoSonoma {
            background(Color.white.opacity(0.001)).gesture(WindowDragGesture())
        } else {
            background(SonomaDragHandle())
        }
    }
}

// Keep a titled window so text fields can become first responder on Sonoma.
private struct SonomaWindowBackground: NSViewRepresentable {
    final class Background: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.titlebarAppearsTransparent = true
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = true
            }
        }
    }

    func makeNSView(context: Context) -> Background { Background() }
    func updateNSView(_ view: Background, context: Context) {}
}

// Behind the controls so tab clicks and text selection still reach SwiftUI.
private struct SonomaDragHandle: NSViewRepresentable {
    final class Handle: NSView {
        private var anchor = NSPoint.zero

        override func mouseDown(with event: NSEvent) { anchor = event.locationInWindow }

        override func mouseDragged(with event: NSEvent) {
            guard let window else { return }
            let cursor = window.convertPoint(toScreen: event.locationInWindow)
            window.setFrameOrigin(NSPoint(x: cursor.x - anchor.x, y: cursor.y - anchor.y))
        }
    }

    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}
