import Foundation

/// A slip contains only what was printed. Notes never go into an export.
struct Slip: Codable, Equatable {
    struct Line: Codable, Equatable, Identifiable {
        let id: UUID
        let title: String
        let time: Int?
        let finished: Bool
        var carried: Bool?
    }
    let day: String
    let lines: [Line]
    var done: Int { lines.filter(\.finished).count }
    var carried: Int { lines.filter { $0.carried == true }.count }

    static func monday(_ key: String) -> String {
        let weekday = gregorian.component(.weekday, from: dayFromKey(key) ?? .now)
        return addDays(key, -((weekday + 5) % 7))
    }
}

extension Store {
    /// A completion belongs to the day it happened, including Inbox and late work.
    /// A task still open at midnight also appears on its originally scheduled slip.
    func slips(through end: String) -> [String: Slip] {
        var result = data.journal ?? [:]
        var groups = [String: [TodoItem]]()
        for item in items {
            let finished = item.doneAt.map(dayKey)
            if let due = item.date, due <= end, result[due] == nil, finished.map({ $0 > due }) ?? true {
                groups[due, default: []].append(item)
            }
            if let finished, finished <= end, result[finished] == nil {
                groups[finished, default: []].append(item)
            }
        }
        let sectionIDs = sections.map(\.id)
        let known = Set(sectionIDs)
        for (key, group) in groups {
            // A manual position is meaningful only within its section.
            let ordered = sectionIDs.flatMap { section in
                group.filter { $0.section == section }.sorted(by: Store.byTime)
            } + group.filter { !known.contains($0.section) }.sorted(by: Store.byTime)
            let lines = ordered.map {
                Slip.Line(id: $0.id, title: $0.title, time: $0.minutes, finished: $0.doneAt.map(dayKey) == key)
            }
            result[key] = Slip(day: key, lines: lines)
        }
        return result.filter { $0.key <= end }
    }

    /// Use the closing balance after carry so a reschedule cannot earn a completion stamp.
    var balance: (done: Int, total: Int, carried: Int) {
        if let slip = data.journal?[today] { return (slip.done, slip.lines.count, slip.carried) }
        let tasks = day(today)
        return (tasks.filter(\.isDone).count, tasks.count, 0)
    }

    func pending(on slip: Slip) -> [UUID] {
        let ids = Set(slip.lines.filter { !$0.finished }.map(\.id))
        return items.filter { ids.contains($0.id) && !$0.isDone && $0.date == slip.day }.map(\.id)
    }
}

struct Report {
    let start: String
    let weekly: Bool
    let days: [Slip]
    var end: String { weekly ? addDays(start, 6) : start }
    var done: Int { days.reduce(0) { $0 + $1.done } }
    var total: Int { days.reduce(0) { $0 + $1.lines.count } }

    init(start: String, weekly: Bool, slips: [String: Slip]) {
        self.start = start
        self.weekly = weekly
        if !weekly {
            days = [slips[start] ?? Slip(day: start, lines: [])]
            return
        }
        // A carried task can appear on multiple daily slips. Only its last state counts.
        var seen = Set<UUID>()
        days = (0..<7).reversed().map { offset in
            let key = addDays(start, offset)
            let lines = (slips[key]?.lines ?? []).filter { seen.insert($0.id).inserted }
            return Slip(day: key, lines: lines)
        }.reversed()
    }
}
