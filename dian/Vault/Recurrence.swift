//
//  Recurrence.swift
//  dian
//
//  Recurring entries — but deliberately not automatic.
//
//  A recurring template never writes itself onto a page. The page just says
//  "there are 3 recurring tasks for today" and you add them by hand, copying
//  each one out exactly, the same way migration works. A repeating task you
//  can't be bothered to write out is a repeating task you don't actually do.
//

import Foundation

// MARK: - Rule

struct Recurrence: Hashable {
    enum Frequency: String, CaseIterable, Identifiable, Codable {
        case daily, weekly, monthly, yearly
        var id: String { rawValue }
        var label: String { rawValue.lowercased() }

        /// Daily belongs to habits, not recurring tasks — offering both made it
        /// impossible to know which feature to reach for. Kept in the enum so
        /// older vaults still load; never offered.
        static var selectable: [Frequency] { [.weekly, .monthly, .yearly] }
        var unit: String {
            switch self {
            case .daily:   return "day"
            case .weekly:  return "week"
            case .monthly: return "month"
            case .yearly:  return "year"
            }
        }
    }

    var frequency: Frequency = .weekly
    /// Every N days/weeks/months/years.
    var interval: Int = 1
    /// Weekly: which weekdays (1 = Sunday … 7 = Saturday).
    var weekdays: Set<Int> = []
    /// Monthly: which days of the month ("every 2nd of the month").
    var monthDays: Set<Int> = []
    /// Monthly: "the 2nd Wednesday". Ordinal -1 means last.
    var ordinal: Int?
    var ordinalWeekday: Int?
    /// Yearly: which month (1–12).
    var month: Int?

    var startDate: Date = Date()
    var endDate: Date?

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }

    // MARK: Does it fire?

    /// True when an occurrence falls on this exact day.
    func occurs(onDay date: Date) -> Bool {
        let day = calendar.startOfDay(for: date)
        guard day >= calendar.startOfDay(for: startDate) else { return false }
        if let endDate, day > calendar.startOfDay(for: endDate) { return false }
        let step = max(1, interval)

        switch frequency {
        case .daily:
            let days = calendar.dateComponents([.day],
                                               from: calendar.startOfDay(for: startDate),
                                               to: day).day ?? 0
            return days % step == 0

        case .weekly:
            let weekday = calendar.component(.weekday, from: day)
            let wanted = weekdays.isEmpty
                ? [calendar.component(.weekday, from: startDate)]
                : Array(weekdays)
            guard wanted.contains(weekday) else { return false }
            return weeksBetween(startDate, day) % step == 0

        case .monthly:
            guard monthsBetween(startDate, day) % step == 0 else { return false }
            if let ordinal, let ordinalWeekday {
                return matchesOrdinalWeekday(day, ordinal: ordinal, weekday: ordinalWeekday)
            }
            let dayOfMonth = calendar.component(.day, from: day)
            let wanted = monthDays.isEmpty
                ? [calendar.component(.day, from: startDate)]
                : Array(monthDays)
            // A 31st in a 30-day month lands on the last day instead of vanishing.
            if wanted.contains(dayOfMonth) { return true }
            let lastDay = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
            return dayOfMonth == lastDay && wanted.contains { $0 > lastDay }

        case .yearly:
            let comps = calendar.dateComponents([.month, .day], from: day)
            let startComps = calendar.dateComponents([.month, .day], from: startDate)
            let wantedMonth = month ?? startComps.month
            guard comps.month == wantedMonth else { return false }
            let wantedDay = monthDays.first ?? startComps.day ?? 1
            guard comps.day == wantedDay else { return false }
            let years = calendar.dateComponents([.year], from: startDate, to: day).year ?? 0
            return years % step == 0
        }
    }

    /// True when an occurrence belongs to this week (for week-scoped templates).
    func occurs(inWeek date: Date) -> Bool {
        guard let span = PageRef.week(date).interval else { return false }
        guard span.end > calendar.startOfDay(for: startDate) else { return false }
        if let endDate, span.start > endDate { return false }
        let step = max(1, interval)

        switch frequency {
        case .weekly: return weeksBetween(startDate, span.start) % step == 0
        case .daily:  return true
        // A monthly or yearly thing scoped to a week fires in the week that
        // contains its day.
        default:
            var cursor = span.start
            while cursor < span.end {
                if occurs(onDay: cursor) { return true }
                cursor = cursor.addingTimeInterval(86_400)
            }
            return false
        }
    }

    /// True when an occurrence belongs to this month (for month-scoped templates).
    func occurs(inMonth date: Date) -> Bool {
        guard let span = PageRef.month(date).interval else { return false }
        guard span.end > calendar.startOfDay(for: startDate) else { return false }
        if let endDate, span.start > endDate { return false }
        let step = max(1, interval)

        switch frequency {
        case .monthly: return monthsBetween(startDate, span.start) % step == 0
        case .daily, .weekly: return true
        case .yearly:
            let wantedMonth = month ?? calendar.component(.month, from: startDate)
            guard calendar.component(.month, from: span.start) == wantedMonth else { return false }
            let years = calendar.dateComponents([.year], from: startDate, to: span.start).year ?? 0
            return years % step == 0
        }
    }

    // MARK: Helpers

    private func weeksBetween(_ from: Date, _ to: Date) -> Int {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = .current
        let a = iso.dateInterval(of: .weekOfYear, for: from)?.start ?? from
        let b = iso.dateInterval(of: .weekOfYear, for: to)?.start ?? to
        return abs(iso.dateComponents([.weekOfYear], from: a, to: b).weekOfYear ?? 0)
    }

    private func monthsBetween(_ from: Date, _ to: Date) -> Int {
        abs(calendar.dateComponents([.month],
                                    from: from.startOfMonth,
                                    to: to.startOfMonth).month ?? 0)
    }

    private func matchesOrdinalWeekday(_ day: Date, ordinal: Int, weekday: Int) -> Bool {
        guard calendar.component(.weekday, from: day) == weekday else { return false }
        if ordinal == -1 {
            // Last one of the month: no same weekday exists a week later.
            guard let nextWeek = calendar.date(byAdding: .day, value: 7, to: day) else { return false }
            return calendar.component(.month, from: nextWeek) != calendar.component(.month, from: day)
        }
        let which = (calendar.component(.day, from: day) - 1) / 7 + 1
        return which == ordinal
    }

    // MARK: Display

    var summary: String {
        let step = max(1, interval)
        let every = step == 1 ? "every" : "every \(step)"

        switch frequency {
        case .daily:
            return step == 1 ? "every day" : "every \(step) days"

        case .weekly:
            if weekdays.isEmpty { return step == 1 ? "every week" : "\(every) weeks" }
            let names = weekdays.sorted().compactMap { Recurrence.weekdayName($0) }
            return "\(every == "every" ? "every" : every + " weeks on") " + names.joined(separator: ", ")

        case .monthly:
            if let ordinal, let ordinalWeekday {
                let name = Recurrence.weekdayName(ordinalWeekday) ?? ""
                let place = ordinal == -1 ? "last" : Recurrence.ordinalWord(ordinal)
                return "\(every) month on the \(place) \(name)"
            }
            if monthDays.isEmpty { return step == 1 ? "every month" : "\(every) months" }
            let days = monthDays.sorted().map { Recurrence.ordinalWord($0) }
            return "\(every) month on the " + days.joined(separator: ", ")

        case .yearly:
            return step == 1 ? "every year" : "\(every) years"
        }
    }

    static func weekdayName(_ weekday: Int) -> String? {
        let symbols = Calendar.current.standaloneWeekdaySymbols
        guard weekday >= 1, weekday <= symbols.count else { return nil }
        return symbols[weekday - 1]
    }

    static func shortWeekdayName(_ weekday: Int) -> String {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        guard weekday >= 1, weekday <= symbols.count else { return "" }
        return symbols[weekday - 1]
    }

    static func ordinalWord(_ n: Int) -> String {
        let suffix: String
        switch (n % 10, n % 100) {
        case (1, 11), (1, _) where n % 100 != 11: suffix = "st"
        case (2, 12): suffix = "nd"
        case (2, _) where n % 100 != 12: suffix = "nd"
        case (3, 13): suffix = "rd"
        case (3, _) where n % 100 != 13: suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    // MARK: Codec

    /// Compact, space-free form for the metadata comment.
    func encoded() -> String {
        var parts = ["f:\(frequency.rawValue)", "i:\(interval)"]
        if !weekdays.isEmpty { parts.append("wd:" + weekdays.sorted().map(String.init).joined(separator: ".")) }
        if !monthDays.isEmpty { parts.append("md:" + monthDays.sorted().map(String.init).joined(separator: ".")) }
        if let ordinal, let ordinalWeekday { parts.append("ow:\(ordinal).\(ordinalWeekday)") }
        if let month { parts.append("mo:\(month)") }
        parts.append("s:\(DateKey.day(startDate))")
        if let endDate { parts.append("e:\(DateKey.day(endDate))") }
        return parts.joined(separator: ";")
    }

    init() {}

    init(encoded: String) {
        for part in encoded.split(separator: ";") {
            let kv = part.split(separator: ":", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let value = String(kv[1])
            switch kv[0] {
            case "f":  frequency = Frequency(rawValue: value) ?? .weekly
            case "i":  interval = Int(value) ?? 1
            case "wd": weekdays = Set(value.split(separator: ".").compactMap { Int($0) })
            case "md": monthDays = Set(value.split(separator: ".").compactMap { Int($0) })
            case "ow":
                let pair = value.split(separator: ".").compactMap { Int($0) }
                if pair.count == 2 { ordinal = pair[0]; ordinalWeekday = pair[1] }
            case "mo": month = Int(value)
            case "s":  startDate = DateKey.date(fromDay: value) ?? Date()
            case "e":  endDate = DateKey.date(fromDay: value)
            default:   break
            }
        }
    }
}

// MARK: - Template

/// The recurring thing itself: what to write, how often, and onto which kind
/// of page it goes.
struct RecurringTemplate: Identifiable, Hashable {
    enum Scope: String, CaseIterable, Identifiable, Codable {
        case day, week, month
        var id: String { rawValue }
        var label: String { rawValue.lowercased() }

        var pageKind: PageRef.Kind {
            switch self {
            case .day:   return .day
            case .week:  return .week
            case .month: return .month
            }
        }

        var noun: String {
            switch self {
            case .day:   return "today"
            case .week:  return "this week"
            case .month: return "this month"
            }
        }
    }

    var id: String
    var title: String = ""
    var detail: String = ""
    var kind: EntryKind = .task
    var scope: Scope = .day
    var rule = Recurrence()
    var importance: Int?
    var flexibility: Int?
    var areaId: String?
    var projectId: String?
    var isPaused: Bool = false

    init(id: String = Entry.newID(), title: String = "") {
        self.id = id
        self.title = title
    }

    /// Why this template isn't allowed, if it isn't.
    ///
    /// The rule keeps recurring tasks and habits from describing the same
    /// thing: anything daily is a habit, and a once-a-week occasion is a weekly
    /// habit with a day on it. That leaves recurring tasks owning the two cases
    /// habits can't express — several named days a week, and rhythms slower
    /// than weekly.
    var validationProblem: String? {
        switch rule.frequency {
        case .daily:
            return "daily things are habits, not recurring tasks. make it a daily habit instead."
        case .weekly where rule.interval <= 1:
            if rule.weekdays.count < 2 {
                return "a weekly recurring task needs two or more days. once a week is a weekly habit — and a weekly habit can carry a day and a time."
            }
            return nil
        default:
            return nil
        }
    }

    var isValid: Bool { validationProblem == nil }

    /// Does this template want an entry on that page?
    func fires(on ref: PageRef) -> Bool {
        guard !isPaused, isValid,
              ref.kind == scope.pageKind, let anchor = ref.anchorDate else { return false }
        switch scope {
        case .day:   return rule.occurs(onDay: anchor)
        case .week:  return rule.occurs(inWeek: anchor)
        case .month: return rule.occurs(inMonth: anchor)
        }
    }

    /// The entry this template would create — before the user rewrites it.
    func makeEntry(on ref: PageRef, title: String) -> Entry {
        var entry = Entry(kind: kind, title: title)
        entry.detail = detail
        entry.importance = importance
        entry.flexibility = flexibility
        entry.areaId = areaId
        entry.projectId = projectId
        entry.recurringId = id
        if kind == .event { entry.date = ref.anchorDate }
        return entry
    }

    // MARK: Codec (recurring.md)

    func encode() -> String {
        var meta = ["id=\(id)",
                    "kind=\(kind.rawValue)",
                    "scope=\(scope.rawValue)",
                    "rule=\(rule.encoded())"]
        if let importance { meta.append("imp=\(importance)") }
        if let flexibility { meta.append("flex=\(flexibility)") }
        if let areaId { meta.append("area=\(areaId)") }
        if let projectId { meta.append("proj=\(projectId)") }
        if isPaused { meta.append("paused=true") }
        if !detail.isEmpty {
            meta.append("detail=\(detail.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "\n", with: "%0A"))")
        }
        return "- \(title.isEmpty ? "(untitled)" : title) <!--dian.recur \(meta.joined(separator: " "))-->"
    }

    init?(line: String) {
        var work = line.trimmingCharacters(in: .whitespaces)
        guard work.hasPrefix("- ") else { return nil }
        work = String(work.dropFirst(2))

        guard let openRange = work.range(of: "<!--dian.recur "),
              let closeRange = work.range(of: "-->", range: openRange.upperBound..<work.endIndex)
        else { return nil }

        var meta: [String: String] = [:]
        for pair in work[openRange.upperBound..<closeRange.lowerBound].split(separator: " ") {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            meta[String(pair[pair.startIndex..<eq])] = String(pair[pair.index(after: eq)...])
        }

        self.id = meta["id"] ?? Entry.newID()
        self.title = String(work[work.startIndex..<openRange.lowerBound])
            .trimmingCharacters(in: .whitespaces)
        self.kind = meta["kind"].flatMap(EntryKind.init(rawValue:)) ?? .task
        self.scope = meta["scope"].flatMap(Scope.init(rawValue:)) ?? .day
        self.rule = Recurrence(encoded: meta["rule"] ?? "")
        self.importance = meta["imp"].flatMap(Int.init)
        self.flexibility = meta["flex"].flatMap(Int.init)
        self.areaId = meta["area"]
        self.projectId = meta["proj"]
        self.isPaused = meta["paused"] == "true"
        self.detail = (meta["detail"] ?? "")
            .replacingOccurrences(of: "%0A", with: "\n")
            .replacingOccurrences(of: "%20", with: " ")
    }
}
