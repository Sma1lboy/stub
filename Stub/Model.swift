import Foundation
import Observation

enum Part: String, Codable, CaseIterable, Identifiable {
    case morning, afternoon, evening
    var id: String { rawValue }

    static func of(minutes: Int) -> Part {
        minutes < 12 * 60 ? .morning : minutes < 18 * 60 ? .afternoon : .evening
    }

    static func current(_ now: Date = .now) -> Part {
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        return of(minutes: (c.hour ?? 0) * 60 + (c.minute ?? 0))
    }
}

enum Repeat: String, Codable, CaseIterable, Identifiable {
    case daily, weekdays, weekly, monthly
    var id: String { rawValue }
}

struct TodoItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var notes = ""
    /// Day key ("yyyy-MM-dd"). nil = no date yet: it sits in the Inbox, or in its list.
    var date: String?
    var minutes: Int?
    /// Which third of the day's receipt it's printed in.
    var part: Part = .morning
    var list: UUID?
    var repeats: Repeat?
    var doneAt: Date?
    var created = Date()
    /// For a repeating task that was checked off: the copy that check created, so un-checking can take it back.
    var spawned: UUID?

    var isDone: Bool { doneAt != nil }
    /// Text shown when editing inline — round-trips through `parseEntry` (date, list and repeat are kept as they are).
    var editText: String { minutes.map { "\(clock($0)) \(title)" } ?? title }
}

struct TodoList: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var name: String
}

/// Everything on disk, as one value: undo snapshots and saves are whole-value.
struct Archive: Codable, Equatable {
    var version = 2
    var items: [TodoItem] = []
    var lists: [TodoList] = []
    /// Sections the user tore off a day's receipt, per day key.
    var torn: [String: Set<Part>] = [:]
}

/// Where a new line goes when it doesn't say otherwise.
struct Target: Equatable {
    var date: String?
    var part: Part = .morning
    var list: UUID?
}

func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
func clock(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    return clock((c.hour ?? 0) * 60 + (c.minute ?? 0))
}

/// Fixed Gregorian calendar so keys don't change with the user's calendar setting (Japanese era, Buddhist…).
let gregorian: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = .current
    return c
}()

func dayFromKey(_ key: String) -> Date? {
    let p = key.split(separator: "-").compactMap { Int($0) }
    guard p.count == 3 else { return nil }
    return gregorian.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
}

func dayKey(_ date: Date) -> String {
    let c = gregorian.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}

func addDays(_ key: String, _ n: Int) -> String {
    dayKey(gregorian.date(byAdding: .day, value: n, to: dayFromKey(key) ?? .now)!)
}

@Observable
final class Store {
    private(set) var data = Archive()
    /// Set when loading found a damaged file (it was moved aside, not overwritten).
    private(set) var recoveredFile: URL?
    @ObservationIgnored var undoManager: UndoManager?
    @ObservationIgnored private let url: URL?

    var items: [TodoItem] { data.items }
    var lists: [TodoList] { data.lists }

    /// `url == nil` → in-memory (tests, previews).
    init(url: URL? = Store.defaultURL) {
        self.url = url
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let raw = try Data(contentsOf: url)
            if let archive = try? JSONDecoder.stub.decode(Archive.self, from: raw) {
                data = archive
            } else {
                data = try Self.migrate(JSONDecoder.stub.decode([String: V1Day].self, from: raw))
                // Keep the old file next to the new one until the user is sure nothing was lost.
                try? FileManager.default.copyItem(at: url, to: url.deletingPathExtension().appendingPathExtension("v1-backup.json"))
            }
        } catch {
            // Never overwrite data we couldn't read: move it aside and start fresh.
            let backup = url.deletingPathExtension()
                .appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            recoveredFile = backup
        }
        Notifier.sync(data.items)
    }

    static var defaultURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stub", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("receipts.json")
    }

    // MARK: Reading

    func item(_ id: UUID) -> TodoItem? { data.items.first { $0.id == id } }
    func list(_ id: UUID?) -> TodoList? { id.flatMap { id in data.lists.first { $0.id == id } } }
    func torn(_ key: String) -> Set<Part> { data.torn[key] ?? [] }

    static func byTime(_ a: TodoItem, _ b: TodoItem) -> Bool {
        switch (a.minutes, b.minutes) {
        case let (x?, y?) where x != y: x < y
        case (_?, nil): true
        case (nil, _?): false
        default: a.created < b.created
        }
    }

    static func byDate(_ a: TodoItem, _ b: TodoItem) -> Bool {
        a.date != b.date ? (a.date ?? "") < (b.date ?? "") : byTime(a, b)
    }

    /// Done items stay on undated views until the day they were done ends, so a check doesn't make a line vanish.
    private func visible(_ i: TodoItem) -> Bool { !i.isDone || i.doneAt.map(Calendar.current.isDateInToday) == true }

    func day(_ key: String) -> [TodoItem] { data.items.filter { $0.date == key } }
    func day(_ key: String, _ part: Part) -> [TodoItem] { day(key).filter { $0.part == part }.sorted(by: Self.byTime) }

    /// Unfinished tasks dated before `key` — shown at the top of Today.
    func overdue(before key: String) -> [TodoItem] {
        data.items.filter { !$0.isDone && ($0.date.map { $0 < key } ?? false) }.sorted(by: Self.byDate)
    }

    var inbox: [TodoItem] { data.items.filter { $0.date == nil && $0.list == nil && visible($0) }.sorted { $0.created < $1.created } }

    func upcoming(after key: String) -> [TodoItem] {
        data.items.filter { !$0.isDone && ($0.date.map { $0 > key } ?? false) }.sorted(by: Self.byDate)
    }

    func items(in list: UUID) -> [TodoItem] { data.items.filter { $0.list == list && visible($0) }.sorted(by: Self.byDate) }

    var logbook: [TodoItem] { data.items.filter(\.isDone).sorted { $0.doneAt! > $1.doneAt! } }

    func search(_ q: String) -> [TodoItem] {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return data.items.filter { $0.title.localizedStandardContains(q) || $0.notes.localizedStandardContains(q) }
            .sorted { ($0.isDone ? 1 : 0, $0.date ?? "~") < ($1.isDone ? 1 : 0, $1.date ?? "~") }
    }

    /// Receipt serial: how many days before this one had anything on them, plus one.
    func number(_ key: String) -> Int { Set(data.items.compactMap(\.date).filter { $0 < key }).count + 1 }

    func listNamed(_ name: String) -> TodoList? { data.lists.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame } }

    // MARK: Writing — every change goes through `mutate` so it's undoable and saved.

    private func mutate(_ actionKey: String.LocalizationValue, _ body: () -> Void) {
        let before = data
        body()
        guard data != before else { return }
        registerUndo(restoring: before, name: String(localized: actionKey))
        saveNow()
    }

    private func registerUndo(restoring snapshot: Archive, name: String) {
        undoManager?.registerUndo(withTarget: self) { store in
            let current = store.data
            store.data = snapshot
            store.registerUndo(restoring: current, name: name)
            store.saveNow()
        }
        undoManager?.setActionName(name)
    }

    private func change(_ id: UUID, _ f: (inout TodoItem) -> Void) {
        guard let i = data.items.firstIndex(where: { $0.id == id }) else { return }
        f(&data.items[i])
        if let d = data.items[i].date { data.torn[d]?.remove(data.items[i].part) } // a changed line re-opens its torn section
    }

    @discardableResult
    func add(_ raw: String, to target: Target, today: Date = .now) -> TodoItem? {
        let e = parseEntry(raw, today: today)
        guard !e.title.isEmpty else { return nil }
        let list = e.listName.flatMap(listNamed)
        var item = TodoItem(title: e.title, date: e.date ?? target.date, minutes: e.minutes,
                            part: e.minutes.map(Part.of) ?? target.part, list: list?.id ?? target.list, repeats: e.repeats)
        if let name = e.listName, list == nil { item.title += " #\(name)" } // not a list we know: leave the text alone
        mutate("undo.add") {
            data.items.append(item)
            if let d = item.date { data.torn[d]?.remove(item.part) }
        }
        return item
    }

    /// Checking off a repeating task prints its next occurrence; un-checking takes that copy back if it's untouched.
    func toggle(_ id: UUID, today: Date = .now) { mutate("undo.toggle") { flip(id, today: today) } }

    private func flip(_ id: UUID, today: Date) {
            guard let i = data.items.firstIndex(where: { $0.id == id }) else { return }
            if data.items[i].isDone {
                data.items[i].doneAt = nil
                if let s = data.items[i].spawned { data.items.removeAll { $0.id == s && !$0.isDone } }
                data.items[i].spawned = nil
            } else {
                data.items[i].doneAt = .now
                if let r = data.items[i].repeats {
                    var next = data.items[i]
                    next.id = UUID(); next.created = .now; next.doneAt = nil; next.spawned = nil
                    next.date = r.next(after: data.items[i].date ?? dayKey(today), today: today)
                    data.items[i].spawned = next.id
                    data.items.append(next)
                }
            }
    }

    /// Inline edit. Empty text deletes. Words like 明天 / #工作 / 每周 change the date, list or repeat.
    func update(_ id: UUID, text raw: String, today: Date = .now) {
        let e = parseEntry(raw, today: today)
        guard !e.title.isEmpty else { return delete(id) }
        mutate("undo.edit") {
            change(id) { item in
                item.title = e.title
                if e.minutes != item.minutes {
                    item.minutes = e.minutes
                    if let m = e.minutes { item.part = .of(minutes: m) }
                }
                if let d = e.date { item.date = d }
                if let r = e.repeats { item.repeats = r }
                if let name = e.listName {
                    if let l = listNamed(name) { item.list = l.id } else { item.title += " #\(name)" }
                }
            }
        }
    }

    /// Detail panel save: one undo step for everything changed there.
    func replace(_ new: TodoItem) {
        guard !new.title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        mutate("undo.edit") {
            change(new.id) { item in
                item = new
                if item.date == nil { item.repeats = nil }
            }
        }
    }

    func setDate(_ id: UUID, _ key: String?) {
        mutate("undo.move") { change(id) { $0.date = key; if key == nil { $0.repeats = nil } } }
    }

    func setPart(_ id: UUID, _ part: Part) { mutate("undo.move") { change(id) { $0.part = part } } }
    func setList(_ id: UUID, _ list: UUID?) { mutate("undo.move") { change(id) { $0.list = list } } }

    func moveAll(_ ids: [UUID], to key: String) {
        mutate("undo.move") { for id in ids { change(id) { $0.date = key } } }
    }

    func delete(_ id: UUID) { mutate("undo.delete") { data.items.removeAll { $0.id == id } } }

    /// Cutting a section off checks off whatever in it is still open — one undo step for both.
    func tear(_ part: Part, day key: String, today: Date = .now) {
        mutate("undo.tear") {
            for id in day(key, part).filter({ !$0.isDone }).map(\.id) { flip(id, today: today) }
            data.torn[key, default: []].insert(part)
        }
    }
    func untear(_ part: Part, day key: String) { mutate("undo.untear") { data.torn[key]?.remove(part) } }

    @discardableResult
    func addList(_ name: String) -> TodoList? {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        if let existing = listNamed(name) { return existing }
        let l = TodoList(name: name)
        mutate("undo.list") { data.lists.append(l) }
        return l
    }

    func renameList(_ id: UUID, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        mutate("undo.list") { if let i = data.lists.firstIndex(where: { $0.id == id }) { data.lists[i].name = name } }
    }

    /// The list goes; its tasks stay, without a list (dated ones stay on their days, the rest go to the Inbox).
    func deleteList(_ id: UUID) {
        mutate("undo.list") {
            data.lists.removeAll { $0.id == id }
            for i in data.items.indices where data.items[i].list == id { data.items[i].list = nil }
        }
    }

    // MARK: Persistence

    func saveNow() {
        guard let url else { return }
        do {
            try JSONEncoder.stub.encode(data).write(to: url, options: .atomic)
        } catch {
            NSLog("Stub: save failed: \(error)")
        }
        Notifier.sync(data.items)
    }

    // MARK: v1 file (1.0: one bucket of items per day, "later" for undated)

    struct V1Item: Codable {
        var id: UUID, title: String, minutes: Int?, part: Part, doneAt: Date?, created: Date
    }
    struct V1Day: Codable { var items: [V1Item], torn: Set<Part> }

    static func migrate(_ v1: [String: V1Day]) -> Archive {
        var a = Archive()
        for (key, day) in v1 {
            let date = dayFromKey(key) == nil ? nil : key
            a.items += day.items.map {
                TodoItem(id: $0.id, title: $0.title, date: date, minutes: $0.minutes, part: $0.part, doneAt: $0.doneAt, created: $0.created)
            }
            if let date, !day.torn.isEmpty { a.torn[date] = day.torn }
        }
        return a
    }

    /// In-memory sample data for screenshots / UI checks (`-demo` launch argument). Never touches disk.
    static func demo() -> Store {
        let s = Store(url: nil), today = dayKey(.now)
        for line in ["6:30 Morning run, 5 km", "8:45 Stand-up notes", "9:30 Review PRD comments", "13:00 Sprint review & demo",
                     "15:30 Write the test plan for release 2.4", "Reply to design feedback", "18:30 Dinner with Sam", "21:00 Read 20 pages"] {
            s.add(line, to: Target(date: today, part: .afternoon))
        }
        for item in s.day(today).prefix(4) { s.toggle(item.id) }
        s.add("10:00 Call the bank", to: Target(date: addDays(today, -1)))
        let work = s.addList("Work")!
        s.addList("Home")
        s.add("Draft Q1 roadmap", to: Target(list: work.id))
        s.add("Ship 2.4 #Work", to: Target(date: addDays(today, 3)))
        s.add("每周 周五 17:00 Weekly review #Work", to: Target())
        s.add("明天 9:00 Dentist", to: Target())
        s.add("Mom's birthday", to: Target(date: addDays(today, 5)))
        s.add("Renew passport", to: Target())
        s.add("Plan the spring trip", to: Target())
        return s
    }
}

extension JSONEncoder {
    static let stub: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()
}

extension JSONDecoder {
    static let stub: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
