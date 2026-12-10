import Foundation

/// What a quick-add line asks for. `date` is a day key ("yyyy-MM-dd").
struct Entry: Equatable {
    var title: String
    var minutes: Int?
    var date: String?
    var repeats: Repeat?
    var listName: String?
}

/// Quick-add grammar: `明天 9:30 开会`, `周五 交报告 #工作`, `每天 8点 吃维生素`, `Dentist tomorrow 3pm`.
/// Dates, times, repeats and `#list` are only read from the start or the end of the line, so numbers in the
/// middle stay text ("eat 1/2 pizza"). Chinese date/time words may be glued to the text ("明天开会").
func parseEntry(_ raw: String, today: Date = .now) -> Entry {
    var e = Entry(title: "")
    var words = splitGluedPrefix(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        .split(whereSeparator: \.isWhitespace).map(String.init)

    func take(_ w: String, leading: Bool) -> Bool {
        if e.minutes == nil, let m = parseTime(w, allowDot: leading) { e.minutes = m; return true }
        if e.date == nil, let d = parseDate(w, today: today) { e.date = d; return true }
        if e.repeats == nil, let r = Repeat(word: w) { e.repeats = r; return true }
        if e.listName == nil, w.count > 1, w.hasPrefix("#") || w.hasPrefix("＃") { e.listName = String(w.dropFirst()); return true }
        return false
    }
    while words.count > 1, take(words[0], leading: true) { words.removeFirst() }
    while words.count > 1, take(words[words.count - 1], leading: false) { words.removeLast() }

    e.title = words.joined(separator: " ")
    if e.repeats != nil, e.date == nil { e.date = dayKey(today) } // a repeat needs a first day
    return e
}

private let gluedPrefix = /^(大后天|后天|明天|今天|下?(?:周|星期|礼拜)[一二三四五六日天]|\d{1,2}月\d{1,2}[日号]|\d{1,2}[:：]\d{2}|(?:上午|早上|中午|下午|晚上)?\d{1,2}点(?:半|\d{1,2}分?)?|每天|工作日|每周|每月)/

/// "明天下午3点开会" → "明天 下午3点 开会". Stops before "的" so "明天的计划" stays one phrase.
private func splitGluedPrefix(_ text: String) -> String {
    var rest = Substring(text), parts: [Substring] = []
    while let m = rest.prefixMatch(of: gluedPrefix), m.0.count < rest.count {
        let after = rest.dropFirst(m.0.count)
        if after.first == "的" { break }
        parts.append(m.0)
        rest = after.drop(while: \.isWhitespace)
    }
    return (parts + [rest]).joined(separator: " ")
}

/// 9:30 · 21：05 · 9.30 (leading only) · 3pm · 10:15am · 9点 · 9点半 · 下午3点 · 晚上8点15分
func parseTime(_ w: String, allowDot: Bool = true) -> Int? {
    let s = w.lowercased()
    func ok(_ h: Int, _ m: Int) -> Int? { (0..<24).contains(h) && (0..<60).contains(m) ? h * 60 + m : nil }
    if let m = s.wholeMatch(of: /(\d{1,2})[:：](\d{2})/) { return ok(Int(m.1)!, Int(m.2)!) }
    if allowDot, let m = s.wholeMatch(of: /(\d{1,2})\.(\d{2})/) { return ok(Int(m.1)!, Int(m.2)!) }
    if let m = s.wholeMatch(of: /(\d{1,2})(?::(\d{2}))?(am|pm)/) {
        let h = Int(m.1)!, mm = m.2.flatMap { Int($0) } ?? 0
        guard (1...12).contains(h) else { return nil }
        return ok(h % 12 + (m.3 == "pm" ? 12 : 0), mm)
    }
    if let m = s.wholeMatch(of: /(上午|早上|中午|下午|晚上)?(\d{1,2})点(半|(\d{1,2})分?)?/) {
        var h = Int(m.2)!
        let mm = m.3 == "半" ? 30 : m.4.flatMap { Int($0) } ?? 0
        switch m.1 {
        case "下午", "晚上": if h < 12 { h += 12 }
        case "中午": if h < 11 { h += 12 }
        default: break
        }
        return ok(h, mm)
    }
    return nil
}

private let zhWeekday: [Character: Int] = ["日": 7, "天": 7, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6]
private let enWeekday: [String: Int] = [
    "mon": 1, "monday": 1, "tue": 2, "tues": 2, "tuesday": 2, "wed": 3, "wednesday": 3, "thu": 4, "thur": 4, "thurs": 4,
    "thursday": 4, "fri": 5, "friday": 5, "sat": 6, "saturday": 6, "sun": 7, "sunday": 7,
]

/// 今天/明天/后天/大后天 · today/tomorrow/tmr · 周五 星期五 礼拜五 · 下周一 · fri/friday · 12/20 · 12月20日 · 2026-12-20
func parseDate(_ w: String, today: Date) -> String? {
    let t0 = gregorian.startOfDay(for: today)
    func plus(_ n: Int) -> String { dayKey(gregorian.date(byAdding: .day, value: n, to: t0)!) }
    // ISO weekday of today: Monday = 1 … Sunday = 7.
    let isoToday = (gregorian.component(.weekday, from: t0) + 5) % 7 + 1
    func weekday(_ target: Int, nextWeek: Bool) -> String {
        nextWeek ? plus(8 - isoToday + target - 1) : plus((target - isoToday + 7) % 7)
    }
    func ymd(_ y: Int, _ m: Int, _ d: Int) -> String? {
        guard let date = gregorian.date(from: DateComponents(year: y, month: m, day: d)),
              gregorian.component(.month, from: date) == m else { return nil } // rejects 2/30
        return dayKey(date)
    }

    let l = w.lowercased()
    switch l {
    case "今天", "today", "tod": return plus(0)
    case "明天", "tomorrow", "tmr": return plus(1)
    case "后天": return plus(2)
    case "大后天": return plus(3)
    default: break
    }
    if let m = w.wholeMatch(of: /(下)?(?:周|星期|礼拜)([一二三四五六日天])/), let t = zhWeekday[m.2.first!] {
        return weekday(t, nextWeek: m.1 != nil)
    }
    if let t = enWeekday[l] { return weekday(t, nextWeek: false) }
    if let m = w.wholeMatch(of: /(\d{4})[-\/](\d{1,2})[-\/](\d{1,2})/) { return ymd(Int(m.1)!, Int(m.2)!, Int(m.3)!) }
    if let m = w.wholeMatch(of: /(\d{1,2})\/(\d{1,2})/) ?? w.wholeMatch(of: /(\d{1,2})月(\d{1,2})[日号]?/) {
        // A month/day without a year means the next time it comes round.
        let y = gregorian.component(.year, from: t0)
        guard let key = ymd(y, Int(m.1)!, Int(m.2)!) else { return nil }
        return key < dayKey(t0) ? ymd(y + 1, Int(m.1)!, Int(m.2)!) : key
    }
    return nil
}

extension Repeat {
    init?(word: String) {
        switch word.lowercased() {
        case "每天", "daily", "everyday": self = .daily
        case "工作日", "weekdays": self = .weekdays
        case "每周", "weekly": self = .weekly
        case "每月", "monthly": self = .monthly
        default: return nil
        }
    }

    /// The first occurrence after `key` that is also after today, so an overdue daily task comes back tomorrow, not yesterday.
    func next(after key: String, today: Date = .now) -> String {
        var d = dayFromKey(key) ?? gregorian.startOfDay(for: today)
        let todayKey = dayKey(today)
        repeat {
            switch self {
            case .daily: d = gregorian.date(byAdding: .day, value: 1, to: d)!
            case .weekly: d = gregorian.date(byAdding: .day, value: 7, to: d)!
            case .monthly: d = gregorian.date(byAdding: .month, value: 1, to: d)!
            case .weekdays:
                repeat { d = gregorian.date(byAdding: .day, value: 1, to: d)! } while gregorian.isDateInWeekend(d)
            }
        } while dayKey(d) <= todayKey
        return dayKey(d)
    }
}
