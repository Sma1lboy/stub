import SwiftUI
import ServiceManagement
import Combine

struct WindowLevel: NSViewRepresentable {
    let pinned: Bool
    final class Anchor: NSView {
        var pinned = false { didSet { apply() } }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }
        func apply() {
            let level: NSWindow.Level = pinned ? .floating : .normal
            if window?.level != level { window?.level = level }
        }
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ nsView: Anchor, context: Context) { nsView.pinned = pinned }
}

// Keep the day boundary alive even with only the menu extra running.
@MainActor
extension Store {
    static let running: Store = {
        let demo = CommandLine.arguments.contains("-demo")
        let store = demo ? Store.demo() : Store()
        store.syncWidget()
        let notifications = NotificationCenter.default
        let events = [
            notifications.publisher(for: .NSCalendarDayChanged),
            notifications.publisher(for: .NSSystemTimeZoneDidChange),
            notifications.publisher(for: NSApplication.didBecomeActiveNotification),
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
        ]
        dayObserver = Publishers.MergeMany(events).receive(on: RunLoop.main).sink { event in
            let previous = store.today
            store.refreshDay()
            if previous != store.today || event.name == NSWorkspace.didWakeNotification { store.syncWidget() }
            if !demo && (event.name == .NSSystemTimeZoneDidChange || event.name == NSWorkspace.didWakeNotification) {
                Notifier.sync(store.items)
            }
        }
        return store
    }()
    private static var dayObserver: AnyCancellable?
}

/// The system is the source of truth, including changes made outside Stub.
struct LaunchSetting: View {
    @State private var status = SMAppService.mainApp.status
    @State private var failure: String?

    var body: some View {
        Toggle("settings.login", isOn: Binding(get: {
            status == .enabled || status == .requiresApproval
        }, set: { enabled in
            do {
                if enabled { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
                failure = nil
            } catch { failure = error.localizedDescription }
            status = SMAppService.mainApp.status
        }))
        .disabled(CommandLine.arguments.contains("-demo"))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
        }
        if status == .requiresApproval {
            Button("settings.approve") { SMAppService.openSystemSettingsLoginItems() }
        }
        if let failure { Text(verbatim: failure).font(.caption).foregroundStyle(.secondary) }
    }
}
