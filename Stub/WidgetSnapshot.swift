import Foundation

/// Only the fields displayed on the desktop cross the sandbox boundary.
struct WidgetSnapshot: Codable, Equatable {
    struct Day: Codable, Equatable {
        var completed = 0
        var total = 0
        var titles: [String] = []
        var carried = 0
    }
    static let kind = "StubToday"
    static var url: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "StubGroup") as? String else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("today.json")
    }

    var days: [String: Day] = [:]

    static func key(_ date: Date) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    func timeline(from now: Date) -> [Date] {
        let calendar = Calendar(identifier: .gregorian)
        let midnight = calendar.startOfDay(for: now)
        return [now] + (1...7).compactMap { calendar.date(byAdding: .day, value: $0, to: midnight) }
    }
}
