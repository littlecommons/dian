//
//  WidgetSnapshot.swift
//  dian
//
//  The home-screen and Lock Screen widgets never open the Markdown vault.
//  The app writes this compact 14-day projection into its App Group, and the
//  widget extension only answers "which day is it, and has an event ended".
//
//  Foundation only, and nothing from the rest of the vault layer: the
//  `dianWidgets` extension compiles this file on its own. The builder that
//  reads the vault is `WidgetSnapshotBuilder.swift`, which only the app (and
//  the harness) compiles.
//
//  What's deliberately absent: notes of any kind (locked or not), entry
//  `detail` text, and anything a widget could write back. Titles are the only
//  free text, and the Lock Screen marks them privacy-sensitive.
//

import Foundation

struct WidgetSnapshot: Codable, Equatable, Sendable {
    static let currentSchema = 1
    /// The Watch's horizon: two weeks of midnights without the app running.
    static let defaultHorizonDays = 14
    /// As many overdue titles as the large widget can show on a quiet day.
    static let overdueSampleLimit = 8
    /// The medium widget's events: today and this many days after it.
    static let eventDaysAhead = 7
    static let openTaskLimit = 2
    /// `<group>/Widgets/today.json`
    static let folderName = "Widgets"
    static let fileName = "today.json"
    /// Info.plist key holding `$(DIAN_APP_GROUP)`, in the app and the extension.
    static let appGroupInfoKey = "DianAppGroup"

    /// Where the app writes and the extension reads, in this build's own
    /// App Group (Debug and Release have separate groups and vaults).
    static func fileURL(bundle: Bundle = .main) -> URL? {
        guard let group = bundle.object(forInfoDictionaryKey: appGroupInfoKey) as? String,
              !group.isEmpty, !group.hasPrefix("$("),
              let container = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return container
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }

    var schema: Int = currentSchema
    var generatedAt: Date
    /// First and last day keys ("2026-11-20") the snapshot answers for.
    var horizonStart: String
    var horizonEnd: String
    /// `AccentChoice.rawValue`; the extension can't read the app's defaults.
    var accent: String
    var days: [WidgetDay]

    // MARK: Which day applies

    func day(for date: Date, calendar: Calendar = .current) -> WidgetDay? {
        let key = WidgetDayKey.string(from: date, calendar: calendar)
        return days.first { $0.day == key }
    }

    /// Past its horizon (or, with a wrong clock, before it): the counts are
    /// no longer the truth for today, so the widget says when it was saved.
    func isStale(at date: Date, calendar: Calendar = .current) -> Bool {
        let key = WidgetDayKey.string(from: date, calendar: calendar)
        return key < horizonStart || key > horizonEnd || day(for: date, calendar: calendar) == nil
    }

    /// The events still to come, by time: today's first, then the next seven
    /// days'. Days without any are left out, and so are events that have ended.
    func comingEvents(at date: Date, calendar: Calendar = .current) -> [WidgetEventDay] {
        (0...Self.eventDaysAhead).compactMap { offset in
            guard let moment = calendar.date(byAdding: .day, value: offset, to: date),
                  let day = day(for: moment, calendar: calendar)
            else { return nil }
            let events = (offset == 0 ? day.remaining(at: date, calendar: calendar) : day.items)
                .filter { $0.kind == .event }
                .enumerated()
                .sorted { ($0.element.startMinute ?? 24 * 60, $0.offset)
                    < ($1.element.startMinute ?? 24 * 60, $1.offset) }
                .map(\.element)
            guard !events.isEmpty else { return nil }
            return WidgetEventDay(day: day.day,
                                  label: offset == 0 ? nil : WidgetDayKey.weekdayDay.string(from: moment),
                                  events: events)
        }
    }

    /// The last day it knows about: what a stale widget shows the counts of.
    var lastKnownDay: WidgetDay? { days.last }

    // MARK: Bytes

    /// One encoding for the file and for "did anything change": sorted keys
    /// and whole-second dates, so an unchanged vault gives identical bytes.
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    func encoded() -> Data? { try? Self.encoder().encode(self) }

    /// Only a snapshot this build understands; anything else (unreadable, a
    /// newer schema) is "no snapshot", never misread as zeros.
    static func decodeCurrent(_ data: Data) -> WidgetSnapshot? {
        guard let snapshot = try? decoder().decode(WidgetSnapshot.self, from: data),
              snapshot.schema == currentSchema
        else { return nil }
        return snapshot
    }

    /// Equal apart from when it was generated. The bridge writes (and spends
    /// WidgetKit's reload budget) only when this is false.
    func hasSameContent(as other: WidgetSnapshot) -> Bool {
        var other = other
        other.generatedAt = generatedAt
        return self == other
    }

    // MARK: Timeline

    /// The moments a widget's content changes on its own: now, each midnight
    /// (tomorrow's counts are precomputed), each timed event's start (it
    /// reads `now`) and end (it drops off), and the midnight after the
    /// horizon (when it turns stale). Sorted, unique, and no later than
    /// `now + hours`. Moments are wall-clock times, so a DST day still drops
    /// an event at the time its row says.
    func timelineDates(from now: Date, hours: Int = 48,
                       calendar: Calendar = .current) -> [Date] {
        let limit = now.addingTimeInterval(TimeInterval(hours) * 3600)
        var dates: Set<Date> = [now]
        let firstMidnight = calendar.startOfDay(for: now)
        var midnight = firstMidnight
        while midnight <= limit {
            if midnight > now { dates.insert(midnight) }
            let key = WidgetDayKey.string(from: midnight, calendar: calendar)
            if let day = days.first(where: { $0.day == key }) {
                for item in day.items {
                    for minute in [item.kind == .event ? item.startMinute : nil, item.endMinute] {
                        guard let minute, minute < 24 * 60,
                              let moment = calendar.date(bySettingHour: minute / 60,
                                                         minute: minute % 60, second: 0,
                                                         of: midnight),
                              moment > now, moment <= limit
                        else { continue }
                        dates.insert(moment)
                    }
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: midnight) else { break }
            midnight = next
        }
        return dates.sorted()
    }
}

struct WidgetDay: Codable, Equatable, Sendable, Identifiable {
    var day: String
    /// The full overdue count as of this day's midnight. Never capped.
    var overdueCount: Int
    /// The most recently missed few, in Today's order. A sample to read;
    /// `overdueCount` is the truth.
    var overdueSample: [WidgetOverdueItem]
    /// The day's outstanding tasks and events, in Today's log order.
    var items: [WidgetItem]
    /// Up to two open tasks visiting the day.
    var openTasks: [WidgetOpenTask]
    /// Outstanding tasks plus events, counted at this day's midnight.
    var leftCount: Int

    var id: String { day }

    /// What's still on the page at a moment of this day: events that have
    /// ended drop off at their end; tasks stay until they're dealt with in dian.
    func remaining(at date: Date, calendar: Calendar = .current) -> [WidgetItem] {
        let minute = WidgetDayKey.minuteOfDay(date, calendar: calendar)
        return items.filter { !$0.hasEnded(atMinute: minute) }
    }

    /// How many more overdue tasks the sample leaves out ("and 9 more").
    var overdueNotShown: Int { max(0, overdueCount - overdueSample.count) }
}

/// One day's events in the medium widget's right column.
struct WidgetEventDay: Equatable, Sendable {
    var day: String
    /// "wed 30"; nil for today, whose date is already the widget's title.
    var label: String?
    var events: [WidgetItem]
}

/// One line of that column.
enum WidgetEventLine: Equatable, Sendable, Identifiable {
    case day(String)
    case event(WidgetItem, day: String)
    /// How many of today's events didn't fit.
    case more(Int)

    var id: String {
        switch self {
        case .day(let label): return "day-\(label)"
        case .event(let item, let day): return "\(day)-\(item.id)"
        case .more: return "more"
        }
    }

    /// Today's events come first, and `+ n more` counts any that don't fit.
    /// Later days only use the lines that are left: they're a look ahead, so
    /// what doesn't fit isn't counted, and a day never shows without an event.
    static func lines(_ days: [WidgetEventDay], limit: Int) -> [WidgetEventLine] {
        var lines: [WidgetEventLine] = []
        for day in days {
            guard let label = day.label else {
                let fit = WidgetDay.fit(day.events, limit: limit)
                lines += fit.shown.map { .event($0, day: day.day) }
                if fit.more > 0 { lines.append(.more(fit.more)) }
                continue
            }
            let free = limit - lines.count - 1
            guard free > 0 else { break }
            lines.append(.day(label))
            lines += day.events.prefix(free).map { .event($0, day: day.day) }
        }
        return lines
    }
}

struct WidgetItem: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case task, event }

    var id: String
    var kind: Kind
    var title: String
    var startMinute: Int?
    var durationMinutes: Int?

    /// The app's own rule (`Entry.timeSpan`): no duration means 30 minutes,
    /// and nothing runs past midnight. Only events end; a task stays.
    var endMinute: Int? {
        guard kind == .event, let startMinute else { return nil }
        return min(startMinute + (durationMinutes ?? 30), 24 * 60)
    }

    func hasEnded(atMinute minute: Int) -> Bool {
        guard let endMinute else { return false }
        return minute >= endMinute
    }

    /// An event that's on right now reads `now` instead of its time.
    func isNow(atMinute minute: Int) -> Bool {
        guard let startMinute, let endMinute else { return false }
        return minute >= startMinute && minute < endMinute
    }

    /// "14:30"
    var timeLabel: String? {
        guard let startMinute else { return nil }
        return String(format: "%02d:%02d", startMinute / 60, startMinute % 60)
    }
}

struct WidgetOverdueItem: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var title: String
    /// Where it was written: "Wed 18", "w46", "Oct".
    var page: String
}

struct WidgetOpenTask: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var title: String
    /// "due Sun 22"
    var due: String
}

/// What a widget shows, decided once from whatever is (or isn't) on disk.
enum WidgetDisplay: Equatable, Sendable {
    /// No file, an unreadable one, or one from a newer schema: never zeros.
    case noSnapshot
    case current(day: WidgetDay, accent: String)
    /// Past the horizon: the last known counts and when they were saved.
    case stale(lastKnown: WidgetDay?, savedAt: Date, accent: String)

    static func resolve(_ data: Data?, at date: Date,
                        calendar: Calendar = .current) -> WidgetDisplay {
        resolve(snapshot: data.flatMap { WidgetSnapshot.decodeCurrent($0) }, at: date, calendar: calendar)
    }

    /// The timeline decodes once and resolves each entry's moment from it.
    static func resolve(snapshot: WidgetSnapshot?, at date: Date,
                        calendar: Calendar = .current) -> WidgetDisplay {
        guard let snapshot else { return .noSnapshot }
        if !snapshot.isStale(at: date, calendar: calendar),
           let day = snapshot.day(for: date, calendar: calendar) {
            return .current(day: day, accent: snapshot.accent)
        }
        return .stale(lastKnown: snapshot.lastKnownDay, savedAt: snapshot.generatedAt,
                      accent: snapshot.accent)
    }

    /// "saved 6 nov · open dian"
    static func staleLabel(savedAt: Date) -> String {
        "saved \(WidgetDayKey.savedFormatter.string(from: savedAt).lowercased()) · open dian"
    }
}

/// Day keys and labels without the rest of the vault layer (the extension
/// can't compile `DateKey`). Same format: gregorian, POSIX, local time zone.
enum WidgetDayKey {
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        // dian writes in lowercase, and so do its days and months.
        f.weekdaySymbols = f.weekdaySymbols.map { $0.lowercased() }
        f.shortWeekdaySymbols = f.shortWeekdaySymbols.map { $0.lowercased() }
        f.monthSymbols = f.monthSymbols.map { $0.lowercased() }
        f.shortMonthSymbols = f.shortMonthSymbols.map { $0.lowercased() }
        return f
    }

    static let weekdayDay = formatter("EEE d")
    static let month = formatter("MMM")
    static let monthYear = formatter("MMM yyyy")
    static let savedFormatter = formatter("d MMM")

    /// "2026-11-20", in the calendar's time zone. Built from components
    /// rather than a shared formatter so the widget's background provider
    /// never mutates shared state.
    static func string(from date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

// MARK: - What a widget says

extension WidgetDay {
    /// Rows that fit in `limit` lines. When everything doesn't fit, the last
    /// line becomes `+ n more`, so the more line never pushes anything off.
    static func fit<T>(_ items: [T], limit: Int) -> (shown: [T], more: Int) {
        let limit = max(1, limit)
        guard items.count > limit else { return (items, 0) }
        let shown = Array(items.prefix(limit - 1))
        return (shown, items.count - shown.count)
    }

    /// The overdue tasks that fit under today's rows. Today always comes
    /// first: `used` is how many of the `limit` lines it already takes (one
    /// at least, since an empty day says so).
    func overdueFilling(limit: Int, used: Int) -> [WidgetOverdueItem] {
        Array(overdueSample.prefix(max(0, limit - max(1, used))))
    }

    /// The Lock Screen line: "12 overdue · 4 left". Both are real counts.
    func lockLine(at date: Date, calendar: Calendar = .current) -> String {
        "\(overdueCount) overdue · \(remaining(at: date, calendar: calendar).count) left"
    }

    /// The Lock Screen rectangle's two rows: the next event, then the first
    /// task; whatever's missing is filled from what's left, in log order.
    func lockRows(at date: Date, calendar: Calendar = .current) -> [WidgetItem] {
        let left = remaining(at: date, calendar: calendar)
        var rows: [WidgetItem] = []
        if let event = left.first(where: { $0.kind == .event }) { rows.append(event) }
        if let task = left.first(where: { $0.kind == .task }) { rows.append(task) }
        for item in left where rows.count < 2 && !rows.contains(item) { rows.append(item) }
        return Array(rows.prefix(2))
    }

    /// VoiceOver for Today: "dian, Friday 20 November. 12 overdue. 4 left
    /// today: Dentist at 14:30, Call the bank, Pay rent, and 1 more."
    /// The overdue titles on the widget are read right after their count.
    func spokenSummary(dateLabel: String, at date: Date, overdue: [WidgetOverdueItem] = [],
                       calendar: Calendar = .current) -> String {
        let left = remaining(at: date, calendar: calendar)
        var text = "dian, \(dateLabel). \(overdueCount) overdue"
        if !overdue.isEmpty {
            text += ": " + overdue.map(\.title).joined(separator: ", ")
            if overdueCount > overdue.count { text += ", and \(overdueCount - overdue.count) more" }
        }
        text += ". "
        guard !left.isEmpty else { return text + "nothing left today." }
        let named = left.prefix(3).map { item -> String in
            guard item.kind == .event, let time = item.timeLabel else { return item.title }
            return "\(item.title) at \(time)"
        }
        text += "\(left.count) left today: " + named.joined(separator: ", ")
        if left.count > named.count { text += ", and \(left.count - named.count) more" }
        return text + "."
    }

    /// VoiceOver for the Overdue circle: "12 overdue tasks in dian."
    static func spokenOverdue(_ count: Int) -> String {
        "\(count) overdue \(count == 1 ? "task" : "tasks") in dian."
    }
}
