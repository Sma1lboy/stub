import SwiftUI
import UserNotifications

/// Everything about one task. Edits stay local and are saved as one undo step when the panel closes.
struct TaskDetail: View {
    @Environment(Store.self) private var store
    private let original: TodoItem
    @State private var draft: TodoItem

    init(item: TodoItem) {
        original = item
        _draft = State(initialValue: item)
    }

    private var hasDate: Binding<Bool> {
        Binding(get: { draft.date != nil }, set: { on in
            draft.date = on ? (draft.date ?? dayKey(.now)) : nil
            if !on { draft.repeats = nil }
        })
    }

    private var date: Binding<Date> {
        Binding(get: { draft.date.flatMap(dayFromKey) ?? .now }, set: { draft.date = dayKey($0) })
    }

    private var hasTime: Binding<Bool> {
        Binding(get: { draft.minutes != nil }, set: { on in
            draft.minutes = on ? (draft.minutes ?? 9 * 60) : nil
        })
    }

    private var time: Binding<Date> {
        Binding(get: {
            let m = draft.minutes ?? 9 * 60
            return gregorian.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: .now) ?? .now
        }, set: {
            let c = gregorian.dateComponents([.hour, .minute], from: $0)
            draft.minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        })
    }

    var body: some View {
        Form {
            TextField("detail.title", text: $draft.title)
            Section {
                Toggle("detail.date", isOn: hasDate)
                if draft.date != nil {
                    DatePicker("detail.date", selection: date, displayedComponents: .date).labelsHidden()
                    if store.sections.count > 1 {
                        Picker("detail.section", selection: $draft.section) {
                            ForEach(store.sections) { Text(verbatim: $0.name).tag($0.id) }
                        }
                    }
                    Toggle("detail.time", isOn: hasTime)
                    if draft.minutes != nil {
                        DatePicker("detail.time", selection: time, displayedComponents: .hourAndMinute).labelsHidden()
                    }
                    Picker("detail.repeat", selection: $draft.repeats) {
                        Text("detail.repeat.none").tag(Repeat?.none)
                        ForEach(Repeat.allCases) { Text($0.title).tag(Repeat?.some($0)) }
                    }
                }
            }
            Picker("detail.list", selection: $draft.list) {
                Text("row.list.none").tag(UUID?.none)
                ForEach(store.lists) { Text(verbatim: $0.name).tag(UUID?.some($0.id)) }
            }
            Section("detail.notes") {
                TextEditor(text: $draft.notes).font(.body).frame(minHeight: 70)
            }
        }
        .formStyle(.grouped)
        .frame(width: 320)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear { if draft != original { store.replace(draft) } }
    }
}

// MARK: Reminders

/// Local notifications at each unfinished task's date + time. Rebuilt from scratch after every save:
/// macOS keeps at most 64 pending requests, so only the nearest 60 are scheduled.
enum Notifier {
    static var enabled: Bool { UserDefaults.standard.object(forKey: "reminders") as? Bool ?? true }

    static func sync(_ items: [TodoItem]) {
        // Unit tests run the app as their host; leave the real notification center alone there.
        guard NSClassFromString("XCTestCase") == nil else { return }
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let due = enabled ? items.compactMap { i -> (TodoItem, Date)? in
            guard !i.isDone, let m = i.minutes, let d = i.date.flatMap(dayFromKey),
                  let at = gregorian.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: d), at > now else { return nil }
            return (i, at)
        }.sorted { $0.1 < $1.1 }.prefix(60) : []
        guard !due.isEmpty else { return center.removeAllPendingNotificationRequests() }
        let requests = due.map { item, at in
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.notes.isEmpty ? clock(item.minutes!) : item.notes
            content.sound = .default
            let when = gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: at)
            return UNNotificationRequest(identifier: item.id.uuidString, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false))
        }
        // Asks once; after that macOS answers from the user's earlier choice without showing anything.
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            center.removeAllPendingNotificationRequests()
            for r in requests { center.add(r) }
        }
    }
}

/// Shows reminders as banners even while Stub is the active app.
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        _ = Updates.controller // starts Sparkle's scheduled checks
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
