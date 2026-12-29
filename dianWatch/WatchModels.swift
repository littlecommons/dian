import Foundation

struct WatchTodayPackage: Codable, Equatable {
    static let currentSchema = 2

    var schema: Int
    var generatedAt: Date
    var horizonStart: String
    var horizonEnd: String
    var defaultCatchKind: String
    var overdue: [WatchEntrySnapshot]
    var days: [WatchDaySnapshot]
    var periods: [WatchPeriodSnapshot]? = nil

    func day(on date: Date) -> WatchDaySnapshot? {
        let key = WatchDateKey.day(date)
        return days.first { $0.day == key }
    }

    func period(kind: String, on date: Date) -> WatchPeriodSnapshot? {
        let key = kind == "week" ? WatchDateKey.week(date) : WatchDateKey.month(date)
        return periods?.first { $0.kind == kind && $0.key == key }
    }

    func isOutsideHorizon(on date: Date) -> Bool {
        let key = WatchDateKey.day(date)
        return key < horizonStart || key > horizonEnd
    }
}

struct WatchDaySnapshot: Codable, Equatable, Identifiable {
    var day: String
    var entries: [WatchEntrySnapshot]
    var projects: [WatchProjectSnapshot]
    var openTasks: [WatchEntrySnapshot]? = nil

    var id: String { day }
}

struct WatchPeriodSnapshot: Codable, Equatable, Identifiable {
    var kind: String
    var key: String
    var startDay: String
    var endDay: String
    var days: [WatchPeriodDaySnapshot]

    var id: String { "\(kind)/\(key)" }
}

struct WatchPeriodDaySnapshot: Codable, Equatable, Identifiable {
    var day: String
    var entries: [WatchEntrySnapshot]

    var id: String { day }
}

struct WatchEntrySnapshot: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var detail: String
    var kind: String
    var state: String
    var home: String
    var due: Date?
    var startMinute: Int?
    var durationMinutes: Int?

    var isOutstanding: Bool { state == "open" }
    var isTimed: Bool { startMinute != nil }

    var symbol: String {
        switch (kind, state) {
        case (_, "done"): return "checkmark.circle.fill"
        case (_, "irrelevant"): return "minus.circle"
        case ("event", _): return "circle"
        case ("note", _): return "note.text"
        default: return "circle.dotted"
        }
    }

    var timeLabel: String? {
        guard let startMinute else { return nil }
        let calendar = Calendar.current
        let date = calendar.date(bySettingHour: startMinute / 60,
                                 minute: startMinute % 60,
                                 second: 0,
                                 of: Date()) ?? Date()
        let start = date.formatted(.dateTime.hour().minute()).lowercased()
        guard let durationMinutes else { return start }
        return "\(start) · \(durationMinutes)m"
    }
}

struct WatchProjectSnapshot: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var state: String
    var start: Date?
    var due: Date?
    var completion: Double

    var spanLabel: String {
        switch (start, due) {
        case let (start?, due?):
            return "\(start.formatted(.dateTime.day().month(.abbreviated)).lowercased()) → \(due.formatted(.dateTime.day().month(.abbreviated)).lowercased())"
        case let (start?, nil):
            return "from \(start.formatted(.dateTime.day().month(.abbreviated)).lowercased())"
        case let (nil, due?):
            return "by \(due.formatted(.dateTime.day().month(.abbreviated)).lowercased())"
        case (nil, nil):
            return state
        }
    }
}

enum WatchCatchKind: String, Codable, CaseIterable, Identifiable {
    case task, event, note

    var id: String { rawValue }
    var label: String { rawValue.lowercased() }
    var symbol: String {
        switch self {
        case .task: return "circle.dotted"
        case .event: return "circle"
        case .note: return "note.text"
        }
    }
}

struct WatchOutboxItem: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case text, audio }

    var id: String
    var kind: Kind
    var createdAt: Date
    var title: String?
    var entryKind: WatchCatchKind?
    var filename: String?
}

enum WatchDateKey {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM"
        return formatter
    }()

    static func day(_ date: Date) -> String { formatter.string(from: date) }
    static func date(fromDay key: String) -> Date? { formatter.date(from: key) }

    static func month(_ date: Date) -> String { monthFormatter.string(from: date) }

    static func week(_ date: Date) -> String {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "%04d-W%02d",
                      components.yearForWeekOfYear ?? 0,
                      components.weekOfYear ?? 0)
    }
}
