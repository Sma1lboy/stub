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

struct TodoItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var minutes: Int?
    var part: Part
    var doneAt: Date?
    var created = Date()

    var isDone: Bool { doneAt != nil }
    /// Text shown when editing — round-trips through `parseEntry`.
    var editText: String { minutes.map { "\(clock($0)) \(title)" } ?? title }
}

struct Day: Codable, Equatable {
    var items: [TodoItem] = []
    var torn: Set<Part> = []
}

func clock(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
func clock(_ date: Date) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
    return clock((c.hour ?? 0) * 60 + (c.minute ?? 0))
}

/// "9:30 Run 5km" → (570, "Run 5km"). Accepts `:` `：` `.` separators; a leading time only.
func parseEntry(_ raw: String) -> (minutes: Int?, title: String) {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if let m = text.firstMatch(of: /^(\d{1,2})[:：.](\d{2})\s+(.+)$/),
       let h = Int(m.1), let mm = Int(m.2), h < 24, mm < 60 {
        return (h * 60 + mm, String(m.3).trimmingCharacters(in: .whitespaces))
    }
    return (nil, text)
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

@Observable
final class Store {
    private(set) var days: [String: Day] = [:]
    /// Set to a value when loading found a damaged file (it was moved aside, not overwritten).
    private(set) var recoveredFile: URL?
    @ObservationIgnored var undoManager: UndoManager?
    @ObservationIgnored private let url: URL?

    /// `url == nil` → in-memory (tests, previews).
    init(url: URL? = Store.defaultURL) {
        self.url = url
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            days = try JSONDecoder.stub.decode([String: Day].self, from: Data(contentsOf: url))
        } catch {
            // Never overwrite data we couldn't read: move it aside and start fresh.
            let backup = url.deletingPathExtension()
                .appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            recoveredFile = backup
        }
    }

    static var defaultURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stub", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("receipts.json")
    }

    // MARK: Reading

    func day(_ date: Date) -> Day { days[dayKey(date)] ?? Day() }

    func items(_ date: Date, _ part: Part) -> [TodoItem] {
        day(date).items.filter { $0.part == part }.sorted {
            switch ($0.minutes, $1.minutes) {
            case let (a?, b?) where a != b: a < b
            case (_?, nil): true
            case (nil, _?): false
            default: $0.created < $1.created
            }
        }
    }

    /// Receipt serial: how many non-empty receipts exist up to and including this day.
    func number(_ date: Date) -> Int {
        let key = dayKey(date)
        return days.filter { $0.key < key && !$0.value.items.isEmpty }.count + 1
    }

    /// The latest earlier day that still has unfinished items.
    func leftovers(before date: Date) -> (key: String, items: [TodoItem])? {
        let key = dayKey(date)
        return days.filter { $0.key < key }
            .sorted { $0.key > $1.key }
            .lazy.map { ($0.key, $0.value.items.filter { !$0.isDone }) }
            .first { !$0.1.isEmpty }
    }

    // MARK: Writing — every change goes through `mutate` so it's undoable and saved.

    private func mutate(_ actionKey: String.LocalizationValue, _ body: () -> Void) {
        let before = days
        body()
        guard days != before else { return }
        registerUndo(restoring: before, name: String(localized: actionKey))
        saveNow()
    }

    private func registerUndo(restoring snapshot: [String: Day], name: String) {
        undoManager?.registerUndo(withTarget: self) { store in
            let current = store.days
            store.days = snapshot
            store.registerUndo(restoring: current, name: name)
            store.saveNow()
        }
        undoManager?.setActionName(name)
    }

    private func edit(_ date: Date, _ f: (inout Day) -> Void) {
        let key = dayKey(date)
        var d = days[key] ?? Day()
        f(&d)
        days[key] = d.items.isEmpty ? nil : d
    }

    @discardableResult
    func add(_ raw: String, date: Date, part: Part) -> TodoItem? {
        let (minutes, title) = parseEntry(raw)
        guard !title.isEmpty else { return nil }
        let item = TodoItem(title: title, minutes: minutes, part: minutes.map(Part.of) ?? part)
        mutate("undo.add") {
            edit(date) {
                $0.items.append(item)
                $0.torn.remove(item.part) // a new line re-opens a torn section
            }
        }
        return item
    }

    func toggle(_ id: UUID, date: Date) {
        mutate("undo.toggle") {
            edit(date) { d in
                guard let i = d.items.firstIndex(where: { $0.id == id }) else { return }
                d.items[i].doneAt = d.items[i].isDone ? nil : .now
            }
        }
    }

    /// Empty text deletes the item.
    func update(_ id: UUID, text raw: String, date: Date) {
        let (minutes, title) = parseEntry(raw)
        guard !title.isEmpty else { return delete(id, date: date) }
        mutate("undo.edit") {
            edit(date) { d in
                guard let i = d.items.firstIndex(where: { $0.id == id }) else { return }
                d.items[i].title = title
                if minutes != d.items[i].minutes {
                    d.items[i].minutes = minutes
                    if let minutes { d.items[i].part = .of(minutes: minutes) }
                }
            }
        }
    }

    func move(_ id: UUID, to part: Part, date: Date) {
        mutate("undo.move") {
            edit(date) { d in
                guard let i = d.items.firstIndex(where: { $0.id == id }) else { return }
                d.items[i].part = part
                d.torn.remove(part)
            }
        }
    }

    func delete(_ id: UUID, date: Date) {
        mutate("undo.delete") { edit(date) { $0.items.removeAll { $0.id == id } } }
    }

    func tear(_ part: Part, date: Date) {
        mutate("undo.tear") { edit(date) { $0.torn.insert(part) } }
    }

    func untear(_ part: Part, date: Date) {
        mutate("undo.untear") { edit(date) { $0.torn.remove(part) } }
    }

    /// Moves unfinished items from `key` to `date`, keeping their time and section.
    func carryOver(from key: String, to date: Date) {
        mutate("undo.carry") {
            guard var old = days[key] else { return }
            let moving = old.items.filter { !$0.isDone }
            old.items.removeAll { !$0.isDone }
            days[key] = old.items.isEmpty ? nil : old
            edit(date) { d in
                for var item in moving {
                    item.id = UUID(); item.created = .now
                    d.items.append(item)
                    d.torn.remove(item.part)
                }
            }
        }
    }

    /// In-memory sample day for screenshots / UI checks (`-demo` launch argument). Never touches disk.
    static func demo() -> Store {
        let s = Store(url: nil), today = Date.now
        let yday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        for line in ["6:30 Morning run, 5 km", "8:45 Stand-up notes", "9:30 Review PRD comments", "13:00 Sprint review & demo",
                     "15:30 Write the test plan for release 2.4", "Reply to design feedback", "18:30 Dinner with Sam", "21:00 Read 20 pages"] {
            s.add(line, date: today, part: .afternoon)
        }
        for item in s.day(today).items.prefix(4) { s.toggle(item.id, date: today) }
        s.add("10:00 Call the bank", date: yday, part: .morning)
        return s
    }

    // MARK: Persistence

    func saveNow() {
        guard let url else { return }
        do {
            try JSONEncoder.stub.encode(days).write(to: url, options: .atomic)
        } catch {
            NSLog("Stub: save failed: \(error)")
        }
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
