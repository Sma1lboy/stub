import Foundation
import Observation

struct DaySection: Codable, Identifiable, Equatable, Hashable {
    static let morningID = "morning"
    static let afternoonID = "afternoon"
    static let eveningID = "evening"

    var id: String
    var name: String

    init(id: String = UUID().uuidString, name: String) {
        self.id = id
        self.name = name
    }

    var icon: String {
        switch id {
        case Self.morningID: "sunrise"
        case Self.afternoonID: "sun.max"
        case Self.eveningID: "moon"
        default: "bookmark"
        }
    }

    static func defaults() -> [DaySection] {
        [
            DaySection(id: morningID, name: String(localized: "part.morning")),
            DaySection(id: afternoonID, name: String(localized: "part.afternoon")),
            DaySection(id: eveningID, name: String(localized: "part.evening")),
        ]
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
    /// Which section of the day's receipt it's printed in (`DaySection.id`).
    var section: String = DaySection.morningID
    var list: UUID?
    var repeats: Repeat?
    var doneAt: Date?
    var created = Date()
    /// For a repeating task that was checked off: the copy that check created, so un-checking can take it back.
    var spawned: UUID?
    var position: Int?
    var listPosition: Int?
    var upcomingPosition: Int?

    var isDone: Bool { doneAt != nil }
    /// Text shown when editing inline — round-trips through `parseEntry` (date, list and repeat are kept as they are).
    var editText: String { minutes.map { "\(clock($0)) \(title)" } ?? title }

    private enum CodingKeys: String, CodingKey {
        case id, title, notes, date, minutes, section, part, list, repeats, doneAt, created, spawned, position, listPosition, upcomingPosition
    }

    init(id: UUID = UUID(), title: String, notes: String = "", date: String? = nil, minutes: Int? = nil,
         section: String = DaySection.morningID, list: UUID? = nil, repeats: Repeat? = nil,
         doneAt: Date? = nil, created: Date = Date(), spawned: UUID? = nil,
         position: Int? = nil, listPosition: Int? = nil, upcomingPosition: Int? = nil) {
        self.id = id
        self.title = title
        self.notes = notes
        self.date = date
        self.minutes = minutes
        self.section = section
        self.list = list
        self.repeats = repeats
        self.doneAt = doneAt
        self.created = created
        self.spawned = spawned
        self.position = position
        self.listPosition = listPosition
        self.upcomingPosition = upcomingPosition
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        date = try c.decodeIfPresent(String.self, forKey: .date)
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes)
        section = try c.decodeIfPresent(String.self, forKey: .section)
            ?? c.decodeIfPresent(String.self, forKey: .part)
            ?? DaySection.morningID
        list = try c.decodeIfPresent(UUID.self, forKey: .list)
        repeats = try c.decodeIfPresent(Repeat.self, forKey: .repeats)
        doneAt = try c.decodeIfPresent(Date.self, forKey: .doneAt)
        created = try c.decode(Date.self, forKey: .created)
        spawned = try c.decodeIfPresent(UUID.self, forKey: .spawned)
        position = try c.decodeIfPresent(Int.self, forKey: .position)
        listPosition = try c.decodeIfPresent(Int.self, forKey: .listPosition)
        upcomingPosition = try c.decodeIfPresent(Int.self, forKey: .upcomingPosition)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(notes, forKey: .notes)
        try c.encodeIfPresent(date, forKey: .date)
        try c.encodeIfPresent(minutes, forKey: .minutes)
        try c.encode(section, forKey: .section)
        try c.encodeIfPresent(list, forKey: .list)
        try c.encodeIfPresent(repeats, forKey: .repeats)
        try c.encodeIfPresent(doneAt, forKey: .doneAt)
        try c.encode(created, forKey: .created)
        try c.encodeIfPresent(spawned, forKey: .spawned)
        try c.encodeIfPresent(position, forKey: .position)
        try c.encodeIfPresent(listPosition, forKey: .listPosition)
        try c.encodeIfPresent(upcomingPosition, forKey: .upcomingPosition)
    }
}

struct TodoList: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var name: String
}

/// Everything on disk, as one value: undo snapshots and saves are whole-value.
struct Archive: Codable, Equatable {
    var version = 3
    var journal: [String: Slip]?
    var items: [TodoItem] = []
    var lists: [TodoList] = []
    var sections: [DaySection] = DaySection.defaults()
    /// Sections the user tore off a day's receipt, per day key.
    var torn: [String: Set<String>] = [:]

    private enum CodingKeys: String, CodingKey {
        case version, journal, items, lists, sections, torn
    }

    init(version: Int = 3, journal: [String: Slip]? = nil, items: [TodoItem] = [],
         lists: [TodoList] = [], sections: [DaySection] = DaySection.defaults(),
         torn: [String: Set<String>] = [:]) {
        self.version = version
        self.journal = journal
        self.items = items
        self.lists = lists
        self.sections = sections.isEmpty ? DaySection.defaults() : sections
        self.torn = torn
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        _ = try c.decode(Int.self, forKey: .version)
        version = 3
        journal = try c.decodeIfPresent([String: Slip].self, forKey: .journal)
        items = try c.decode([TodoItem].self, forKey: .items)
        lists = try c.decodeIfPresent([TodoList].self, forKey: .lists) ?? []
        let decodedSections = try c.decodeIfPresent([DaySection].self, forKey: .sections) ?? []
        sections = decodedSections.isEmpty ? DaySection.defaults() : decodedSections
        torn = try c.decodeIfPresent([String: Set<String>].self, forKey: .torn) ?? [:]
        let valid = Set(sections.map(\.id))
        if let first = sections.first?.id {
            for i in items.indices where !valid.contains(items[i].section) {
                items[i].section = first
            }
            for key in Array(torn.keys) {
                torn[key] = torn[key]?.intersection(valid)
                if torn[key]?.isEmpty == true { torn.removeValue(forKey: key) }
            }
        }
    }
}

/// Where a new line goes when it doesn't say otherwise.
struct Target: Equatable {
    var date: String?
    var section: String? = nil
    var list: UUID?
}

func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
func clock(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    return clock((c.hour ?? 0) * 60 + (c.minute ?? 0))
}

/// Fixed Gregorian calendar so keys don't change with the user's calendar setting (Japanese era, Buddhist…).
var gregorian: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = .current
    return c
}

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

    private(set) var today: String
    private(set) var saveFailed = false
    @ObservationIgnored private let now: () -> Date

    var items: [TodoItem] { data.items }
    var lists: [TodoList] { data.lists }
    var sections: [DaySection] { data.sections }
    var defaultSectionID: String { data.sections.first?.id ?? DaySection.morningID }

    /// `url == nil` → in-memory (tests, previews).
    init(url: URL? = Store.defaultURL, now: @escaping () -> Date = { .now }) {
        self.now = now
        self.today = dayKey(now())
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
        refreshDay(force: true)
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
    func section(_ id: String) -> DaySection? { data.sections.first { $0.id == id } }
    func torn(_ key: String) -> Set<String> { data.torn[key] ?? [] }

    static func byTime(_ a: TodoItem, _ b: TodoItem) -> Bool {
        if a.position != b.position { return (a.position ?? .max) < (b.position ?? .max) }
        return chronological(a, b)
    }

    private static func chronological(_ a: TodoItem, _ b: TodoItem) -> Bool {
        switch (a.minutes, b.minutes) {
        case let (x?, y?) where x != y: x < y
        case (_?, nil): true
        case (nil, _?): false
        default: a.created < b.created
        }
    }

    private static func sortedBy(_ key: KeyPath<TodoItem, Int?>) -> (TodoItem, TodoItem) -> Bool {
        { a, b in
            if a.date != b.date { return (a.date ?? "") < (b.date ?? "") }
            let first = a[keyPath: key] ?? .max, second = b[keyPath: key] ?? .max
            return first == second ? chronological(a, b) : first < second
        }
    }

    static func byDate(_ a: TodoItem, _ b: TodoItem) -> Bool {
        a.date != b.date ? (a.date ?? "") < (b.date ?? "") : byTime(a, b)
    }

    /// Done items stay on undated views until the day they were done ends, so a check doesn't make a line vanish.
    private func visible(_ i: TodoItem) -> Bool { !i.isDone || i.doneAt.map(dayKey) == today }

    func day(_ key: String) -> [TodoItem] { data.items.filter { $0.date == key } }
    func day(_ key: String, _ section: String) -> [TodoItem] { day(key).filter { $0.section == section }.sorted(by: Self.byTime) }

    /// Unfinished tasks dated before `key` — shown at the top of Today.
    func overdue(before key: String) -> [TodoItem] {
        data.items.filter { !$0.isDone && ($0.date.map { $0 < key } ?? false) }.sorted(by: Self.byDate)
    }

    var inbox: [TodoItem] { data.items.filter { $0.date == nil && $0.list == nil && visible($0) }.sorted { ($0.position ?? .max, $0.created) < ($1.position ?? .max, $1.created) } }

    func upcoming(after key: String) -> [TodoItem] {
        data.items.filter { !$0.isDone && ($0.date.map { $0 > key } ?? false) }.sorted(by: Self.sortedBy(\.upcomingPosition))
    }

    func items(in list: UUID) -> [TodoItem] { data.items.filter { $0.list == list && visible($0) }.sorted(by: Self.sortedBy(\.listPosition)) }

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

    private func mutate(_ actionKey: String.LocalizationValue, automatic: Bool = false, _ body: () -> Void) {
        if !automatic { refreshDay() }
        let before = data
        body()
        guard data != before else { return }
        // A close before bedtime is provisional. Keep carried lines, but include
        // later additions and corrections until the local date changes.
        if !automatic, let closed = data.journal?[today] {
            data.journal?[today] = nil
            let updated = slips(through: today)[today]?.lines ?? []
            var fresh = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
            let retained = closed.lines.compactMap { line in
                fresh.removeValue(forKey: line.id) ?? (line.carried == true ? line : nil)
            }
            data.journal?[today] = Slip(day: today, lines: retained + updated.filter { fresh[$0.id] != nil })
        }
        if !automatic { registerUndo(restoring: before, name: String(localized: actionKey)) }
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
        let old = data.items[i]
        f(&data.items[i])
        if old.date != data.items[i].date || old.list != data.items[i].list {
            data.items[i].listPosition = nil
        }
        if old.date != data.items[i].date { data.items[i].upcomingPosition = nil }
        if old.date != data.items[i].date || old.section != data.items[i].section || (old.date == nil && old.list != data.items[i].list) {
            data.items[i].position = nil
        }
        if let d = data.items[i].date { data.torn[d]?.remove(data.items[i].section) } // a changed line re-opens its torn section
    }

    @discardableResult
    func add(_ raw: String, to target: Target, today: Date = .now) -> TodoItem? {
        let e = parseEntry(raw, today: today)
        guard !e.title.isEmpty else { return nil }
        let list = e.listName.flatMap(listNamed)
        let section = target.section.flatMap { id in data.sections.contains { $0.id == id } ? id : nil } ?? defaultSectionID
        var item = TodoItem(title: e.title, date: e.date ?? target.date, minutes: e.minutes,
                            section: section, list: list?.id ?? target.list, repeats: e.repeats)
        if let name = e.listName, list == nil { item.title += " #\(name)" } // not a list we know: leave the text alone
        mutate("undo.add") {
            data.items.append(item)
            if let d = item.date { data.torn[d]?.remove(item.section) }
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
                data.items[i].doneAt = today
                if let r = data.items[i].repeats {
                    var next = data.items[i]
                    next.id = UUID(); next.created = .now; next.doneAt = nil; next.spawned = nil; next.position = nil; next.listPosition = nil; next.upcomingPosition = nil
                    next.date = r.next(after: data.items[i].date ?? dayKey(today), today: today)
                    data.items[i].spawned = next.id
                    data.items.append(next)
                    if let key = next.date { data.torn[key]?.remove(next.section) }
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
            let section = data.sections.contains(where: { $0.id == new.section }) ? new.section : defaultSectionID
            change(new.id) { item in
                item = new
                item.section = section
                if item.date == nil { item.repeats = nil }
            }
        }
    }

    func setDate(_ id: UUID, _ key: String?) {
        mutate("undo.move") { change(id) { $0.date = key; if key == nil { $0.repeats = nil } } }
    }

    func setSection(_ id: UUID, _ section: String) {
        guard data.sections.contains(where: { $0.id == section }) else { return }
        mutate("undo.move") { change(id) { $0.section = section } }
    }
    func setList(_ id: UUID, _ list: UUID?) { mutate("undo.move") { change(id) { $0.list = list } } }

    func moveAll(_ ids: [UUID], to key: String) {
        mutate("undo.move") { for id in ids { change(id) { $0.date = key } } }
    }

    func delete(_ id: UUID) { mutate("undo.delete") { data.items.removeAll { $0.id == id } } }

    /// Cutting a section off checks off whatever in it is still open — one undo step for both.
    func tear(_ section: String, day key: String, today: Date = .now) {
        mutate("undo.tear") {
            for id in day(key, section).filter({ !$0.isDone }).map(\.id) { flip(id, today: today) }
            data.torn[key, default: []].insert(section)
        }
    }
    func untear(_ section: String, day key: String) { mutate("undo.untear") { data.torn[key]?.remove(section) } }

    @discardableResult
    func addSection(_ name: String) -> DaySection? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let s = DaySection(name: name)
        mutate("undo.section") { data.sections.append(s) }
        return s
    }

    func renameSection(_ id: String, _ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        mutate("undo.section") {
            if let i = data.sections.firstIndex(where: { $0.id == id }) { data.sections[i].name = name }
        }
    }

    func moveSection(_ id: String, to index: Int) {
        guard let from = data.sections.firstIndex(where: { $0.id == id }) else { return }
        let target = max(0, min(data.sections.count - 1, index))
        guard from != target else { return }
        mutate("undo.section") {
            let sec = data.sections.remove(at: from)
            data.sections.insert(sec, at: target)
        }
    }

    /// The last section cannot be deleted. Tasks in a deleted section move into the first remaining section.
    func deleteSection(_ id: String) {
        guard data.sections.count > 1,
              let idx = data.sections.firstIndex(where: { $0.id == id }) else { return }
        let fallback = data.sections[idx == 0 ? 1 : 0].id
        mutate("undo.section") {
            data.sections.remove(at: idx)
            for i in data.items.indices where data.items[i].section == id {
                data.items[i].section = fallback
                data.items[i].position = nil
                if let d = data.items[i].date { data.torn[d]?.remove(fallback) }
            }
            for key in Array(data.torn.keys) {
                data.torn[key]?.remove(id)
                if data.torn[key]?.isEmpty == true { data.torn.removeValue(forKey: key) }
            }
        }
    }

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

    /// Archive only populated dates. No loop over missed days, even after a long shutdown.
    func refreshDay(force: Bool = false) {
        let key = dayKey(now())
        guard force || key != today else { return }
        if key != today {
            // An undo snapshot from yesterday must not erase newly sealed receipts.
            undoManager?.removeAllActions(withTarget: self)
            today = key
        }
        let past = slips(through: addDays(key, -1))
        guard past.keys.contains(where: { data.journal?[$0] == nil }) else { return }
        mutate("undo.settle", automatic: true) {
            data.journal = (data.journal ?? [:]).merging(past) { saved, _ in saved }
        }
    }

    /// Close and carry is one transaction. Re-check the live IDs to avoid moving a rescheduled task.
    func settle(_ day: String, carry: Bool) {
        refreshDay()
        guard day <= today, let slip = slips(through: today)[day], !slip.lines.isEmpty else { return }
        let ids = carry ? pending(on: slip) : []
        let destination = day == today ? addDays(today, 1) : today
        mutate("undo.settle") {
            let moving = Set(ids)
            let lines = slip.lines.map { original in
                var line = original
                if day == today && moving.contains(line.id) { line.carried = true }
                return line
            }
            if data.journal == nil { data.journal = [:] }
            if day == today || data.journal?[day] == nil {
                data.journal?[day] = Slip(day: day, lines: lines)
            }
            for id in ids { change(id) { $0.date = destination } }
        }
    }

    /// Manual order is local to a date. Preserve reminder times when moving between sections.
    func reorder(_ id: UUID, in scope: Scope, target: Target, before anchor: UUID?) {
        guard let source = item(id), anchor != id else { return }
        var group: [TodoItem]
        var section = source.section
        var field = \TodoItem.position
        switch scope {
        case .day(let key):
            guard target.date == key, source.date == key else { return }
            section = target.section ?? defaultSectionID
            guard data.sections.contains(where: { $0.id == section }) else { return }
            group = day(key, section)
        case .inbox:
            guard inbox.contains(where: { $0.id == id }) else { return }
            group = inbox
        case .list(let list):
            guard source.list == list, source.date == target.date else { return }
            field = \TodoItem.listPosition
            group = items(in: list).filter { $0.date == target.date }
        case .upcoming:
            guard source.date == target.date, let key = target.date, key > today, !source.isDone else { return }
            field = \TodoItem.upcomingPosition
            group = upcoming(after: today).filter { $0.date == key }
        default: return
        }
        var order = group.map(\.id).filter { $0 != id }
        if let anchor, !order.contains(anchor) { return }
        order.insert(id, at: anchor.flatMap { order.firstIndex(of: $0) } ?? order.count)
        guard order != group.map(\.id) else { return }
        let positions = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        mutate("undo.move") {
            change(id) { $0.section = section }
            for i in data.items.indices {
                if let n = positions[data.items[i].id] { data.items[i][keyPath: field] = n }
            }
        }
    }

    // MARK: Persistence

    func saveNow() {
        guard let url else { return }
        do {
            try JSONEncoder.stub.encode(data).write(to: url, options: .atomic)
            saveFailed = false
            if url == Self.defaultURL { syncWidget() }
        } catch {
            saveFailed = true
            NSLog("Stub: save failed: \(error)")
        }
        Notifier.sync(data.items)
    }

    // MARK: v1 file (1.0: one bucket of items per day, "later" for undated)

    struct V1Item: Codable {
        var id: UUID, title: String, minutes: Int?, part: String, doneAt: Date?, created: Date
    }
    struct V1Day: Codable { var items: [V1Item], torn: Set<String> }

    static func migrate(_ v1: [String: V1Day]) -> Archive {
        var a = Archive()
        let valid = Set(a.sections.map(\.id))
        let fallback = a.sections[0].id
        for (key, day) in v1 {
            let date = dayFromKey(key) == nil ? nil : key
            a.items += day.items.map {
                let sec = valid.contains($0.part) ? $0.part : fallback
                return TodoItem(id: $0.id, title: $0.title, date: date, minutes: $0.minutes, section: sec, doneAt: $0.doneAt, created: $0.created)
            }
            if let date, !day.torn.isEmpty {
                let torn = day.torn.intersection(valid)
                if !torn.isEmpty { a.torn[date] = torn }
            }
        }
        return a
    }

    /// In-memory sample data for screenshots / UI checks (`-demo` launch argument). Never touches disk.
    static func demo() -> Store {
        let s = Store(url: nil), today = dayKey(.now)
        let project = s.addSection("Stub 1.2")!
        for (line, section) in [
            ("6:30 Morning run, 5 km", DaySection.morningID),
            ("8:45 Stand-up notes", DaySection.morningID),
            ("13:00 Sprint review & demo", DaySection.afternoonID),
            ("15:30 Write the test plan for release 2.4", DaySection.afternoonID),
            ("18:30 Dinner with Sam", DaySection.eveningID),
            ("21:00 Read 20 pages", DaySection.eveningID),
            ("9:30 Review PRD comments", project.id),
            ("Reply to design feedback", project.id),
        ] {
            s.add(line, to: Target(date: today, section: section))
        }
        for item in s.day(today).prefix(3) { s.toggle(item.id) }
        if let first = s.day(today, project.id).first { s.toggle(first.id) }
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
