import Foundation

enum DatePlacementPeriod: Equatable {
    case year(Int)
    case month(Date)
    case week(Date)
    case day(Date)

    var pageRef: PageRef {
        switch self {
        case .year(let year):
            let december = DateComponents(calendar: Calendar.current,
                                          year: year, month: 12, day: 1).date ?? Date()
            return .month(december)
        case .month(let date): return .month(date)
        case .week(let date): return .week(date)
        case .day(let date): return .day(date)
        }
    }

    /// The date from which an open task should be visible. This is the start
    /// of the selected period, rather than the deadline stamped by its page.
    var periodStart: Date {
        let calendar = Calendar.current
        switch self {
        case .year(let year):
            return calendar.date(from: DateComponents(year: year, month: 1, day: 1))
                ?? calendar.startOfDay(for: Date())
        case .month(let date):
            return calendar.dateInterval(of: .month, for: date)?.start
                ?? calendar.startOfDay(for: date)
        case .week(let date):
            return PageRef.week(date).interval?.start
                ?? calendar.startOfDay(for: date)
        case .day(let date):
            return calendar.startOfDay(for: date)
        }
    }

    var label: String {
        switch self {
        case .year(let year): return "year \(year)"
        case .month(let date): return date.formatted(.dateTime.month(.wide).year()).lowercased()
        case .week(let date): return PageRef.week(date).title
        case .day(let date): return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year()).lowercased()
        }
    }
}

/// ISO weeks intersecting a selected month, including cross-year weeks.
struct DatePlacementWeek: Identifiable, Equatable {
    let key: String
    let start: Date
    let end: Date
    var id: String { key }
    var title: String {
        let last = end.addingTimeInterval(-1)
        return "w\(key.components(separatedBy: "-W").last ?? key) · "
            + start.formatted(.dateTime.day().month(.abbreviated)).lowercased() + "–"
            + last.formatted(.dateTime.day().month(.abbreviated)).lowercased()
    }
}

enum DatePlacementCalendar {
    /// A broad period whose end exceeds the project ceiling resolves to the
    /// ceiling day, so the chosen placement and the stored deadline agree.
    static func clamped(_ selection: PageRef?, latestDate: Date?) -> PageRef? {
        guard let selection, let latestDate, let deadline = selection.deadline,
              deadline > Calendar.current.startOfDay(for: latestDate) else { return selection }
        return .day(latestDate)
    }

    static func weeks(year: Int, month: Int, latestDate: Date? = nil) -> [DatePlacementWeek] {
        let calendar = Calendar.current
        guard let anchor = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let month = calendar.dateInterval(of: .month, for: anchor) else { return [] }
        var result: [DatePlacementWeek] = []
        var seen = Set<String>()
        var cursor = month.start
        while cursor < month.end {
            let ref = PageRef.week(cursor)
            if seen.insert(ref.key).inserted, let interval = ref.interval,
               latestDate.map({ interval.start <= calendar.startOfDay(for: $0) }) ?? true {
                result.append(DatePlacementWeek(key: ref.key, start: interval.start, end: interval.end))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    static func days(year: Int, month: Int, week: DatePlacementWeek,
                     latestDate: Date? = nil) -> [Date] {
        let calendar = Calendar.current
        guard let anchor = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let month = calendar.dateInterval(of: .month, for: anchor) else { return [] }
        var cursor = max(month.start, week.start)
        let end = min(month.end, week.end)
        var result: [Date] = []
        while cursor < end {
            if latestDate.map({ cursor <= calendar.startOfDay(for: $0) }) ?? true { result.append(cursor) }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }
}

extension DatePlacementPeriod {
    /// The period a time page stands for. A December page reads as a month:
    /// a year choice only lives as long as the control that made it.
    init?(ref: PageRef) {
        guard let date = ref.anchorDate else { return nil }
        switch ref.kind {
        case .day: self = .day(date)
        case .week: self = .week(date)
        case .month: self = .month(date)
        default: return nil
        }
    }
}

// MARK: - The date row

/// One literal day in the date row: `today`, `tomorrow`, `Wed 4`.
struct DateRowChip: Identifiable, Equatable {
    enum Unavailable: Equatable {
        /// Later than the project this task belongs to.
        case afterProjectEnd
        /// The page the entry already lives on; moving there isn't a move.
        case alreadyHere

        var spoken: String {
            switch self {
            case .afterProjectEnd: return "after the project ends"
            case .alreadyHere: return "already here"
            }
        }
    }

    let day: Date
    let label: String
    let spokenDate: String
    let unavailable: Unavailable?
    var id: Date { day }
}

/// What the date row says under itself, when a chip alone doesn't say it.
struct DateRowMeaning: Equatable {
    let text: String
    /// A correction rather than a reading (pull-back, already here).
    let isWarning: Bool
}

/// The rules behind the date row shared by Quick Catch, migration and
/// "Add subtask": which days are offered, which chip a selection lights up,
/// what the trailing chip reads, and the one line of meaning under the row.
/// Labels use fixed English names so the row reads the same as the rest of
/// dian's copy.
enum DateRowRules {
    /// today, tomorrow and the next three (spec D1).
    static let literalDayCount = 5

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = format
        // dian writes in lowercase, and so do its days and months.
        f.weekdaySymbols = f.weekdaySymbols.map { $0.lowercased() }
        f.shortWeekdaySymbols = f.shortWeekdaySymbols.map { $0.lowercased() }
        f.monthSymbols = f.monthSymbols.map { $0.lowercased() }
        f.shortMonthSymbols = f.shortMonthSymbols.map { $0.lowercased() }
        return f
    }
    private static let weekdayDay = formatter("EEE d")
    private static let weekdayDayMonth = formatter("EEE d MMM")
    private static let dayMonth = formatter("d MMM")
    private static let monthName = formatter("MMMM")
    private static let monthYear = formatter("MMMM yyyy")
    private static let spokenDay = formatter("EEEE d MMMM")

    static func chips(today: Date, ceiling: Date? = nil,
                      excludedHome: PageRef? = nil) -> [DateRowChip] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: today)
        let limit = ceiling.map { calendar.startOfDay(for: $0) }
        return (0..<literalDayCount).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let label = offset == 0 ? "today" : offset == 1 ? "tomorrow" : weekdayDay.string(from: day)
            let unavailable: DateRowChip.Unavailable?
            if excludedHome == .day(day) {
                unavailable = .alreadyHere
            } else if let limit, day > limit {
                unavailable = .afterProjectEnd
            } else {
                unavailable = nil
            }
            return DateRowChip(day: day, label: label,
                               spokenDate: spokenDay.string(from: day), unavailable: unavailable)
        }
    }

    /// The literal chip a selection lights up, if it is one of the offered
    /// days. Anything else is shown by the trailing chip instead. Evaluated
    /// against the current day, so yesterday's "tomorrow" reads as `today`.
    static func literalDay(for selection: DatePlacementPeriod?, today: Date) -> Date? {
        guard case .day(let date)? = selection else { return nil }
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let start = calendar.startOfDay(for: today)
        guard let offset = calendar.dateComponents([.day], from: start, to: day).day,
              (0..<literalDayCount).contains(offset) else { return nil }
        return day
    }

    /// The trailing chip: `pick…` unless a value outside the literal days is
    /// chosen, which it then shows (`Sat 14 Nov`, `w46`, `December`, `2027`).
    static func trailingLabel(for selection: DatePlacementPeriod?, today: Date) -> String {
        guard let selection, literalDay(for: selection, today: today) == nil else { return "pick…" }
        return pickedLabel(selection, today: today)
    }

    static func pickedLabel(_ period: DatePlacementPeriod, today: Date) -> String {
        switch period {
        case .day(let date):
            return weekdayDayMonth.string(from: date)
        case .week(let date):
            let key = PageRef.week(date).key
            let number = Int(key.components(separatedBy: "-W").last ?? "") ?? 0
            return "w\(number)"
        case .month(let date):
            let calendar = Calendar.current
            return calendar.component(.year, from: date) == calendar.component(.year, from: today)
                ? monthName.string(from: date) : monthYear.string(from: date)
        case .year(let year):
            return String(year)
        }
    }

    /// VoiceOver for the trailing chip.
    static func trailingSpokenLabel(for selection: DatePlacementPeriod?, today: Date) -> String {
        guard let selection, literalDay(for: selection, today: today) == nil else {
            return "pick a day, week, month or year"
        }
        switch selection {
        case .day(let date):
            return "picked: \(spokenDay.string(from: date))"
        case .week(let date):
            let due = selection.pageRef.deadline.map { spokenDay.string(from: $0) } ?? ""
            return "picked: week \(pickedLabel(.week(date), today: today).dropFirst()), due \(due)"
        case .month:
            let due = selection.pageRef.deadline.map { spokenDay.string(from: $0) } ?? ""
            return "picked: \(pickedLabel(selection, today: today)), due \(due)"
        case .year(let year):
            return "picked: \(year), due by the end of \(year)"
        }
    }

    /// Where a selection actually lands. A subtask can't be owed after its
    /// project ends, so a period running past the ceiling lands on its final
    /// day: the same rule `VaultStore.migrate` and Quick Catch apply.
    static func landing(_ selection: DatePlacementPeriod, ceiling: Date?) -> PageRef {
        let requested = selection.pageRef
        guard let ceiling, let deadline = requested.deadline,
              deadline > Calendar.current.startOfDay(for: ceiling) else { return requested }
        return .day(ceiling)
    }

    /// The faint line under the row, only when the chip doesn't already say
    /// it: a week, month or year's real deadline, a project pull-back, or a
    /// destination that is where the entry already lives.
    static func meaning(for selection: DatePlacementPeriod?, ceiling: Date? = nil,
                        excludedHome: PageRef? = nil) -> DateRowMeaning? {
        guard let selection else { return nil }
        let landing = landing(selection, ceiling: ceiling)
        if let excludedHome, landing == excludedHome {
            return DateRowMeaning(text: "already here; choose another page", isWarning: true)
        }
        if landing != selection.pageRef, let ceiling {
            return DateRowMeaning(
                text: "its project ends \(weekdayDayMonth.string(from: ceiling)); this lands there",
                isWarning: true)
        }
        switch selection {
        case .day:
            return nil
        case .week:
            return selection.pageRef.deadline.map {
                DateRowMeaning(text: "due by \(weekdayDayMonth.string(from: $0))", isWarning: false)
            }
        case .month:
            return selection.pageRef.deadline.map {
                DateRowMeaning(text: "due by \(dayMonth.string(from: $0))", isWarning: false)
            }
        case .year(let year):
            return DateRowMeaning(text: "due by the end of \(year)", isWarning: false)
        }
    }

    /// A day as VoiceOver should read it: "Monday 2 November".
    static func spokenDay(_ date: Date) -> String { spokenDay.string(from: date) }

    /// Details' read-only *when* line, worded like the date row the
    /// placement was chosen with: "due Mon 2 Nov", "on Mon 2 Nov",
    /// "w45 · due by Sun 8 Nov", "November · due by 30 Nov",
    /// "caught · not due yet". `undatedName` names an area's page; `due`
    /// is the stored deadline, used for a legacy project-page subtask.
    static func placementLine(home: PageRef, kind: EntryKind, due: Date? = nil,
                              undatedName: String? = nil, today: Date) -> String {
        let isTask = kind == .task
        switch home.kind {
        case .day:
            guard let day = home.anchorDate else { return home.title }
            return (isTask ? "due " : "on ") + weekdayDayMonth.string(from: day)
        case .week:
            guard let anchor = home.anchorDate else { return home.title }
            let label = pickedLabel(.week(anchor), today: today)
            guard isTask, let deadline = home.deadline else { return label }
            return "\(label) · due by \(weekdayDayMonth.string(from: deadline))"
        case .month:
            guard let anchor = home.anchorDate else { return home.title }
            let label = pickedLabel(.month(anchor), today: today)
            guard isTask, let deadline = home.deadline else { return label }
            return "\(label) · due by \(dayMonth.string(from: deadline))"
        case .inbox:
            return isTask ? "caught · not due yet" : "caught"
        case .area:
            let name = undatedName ?? home.title
            return isTask ? "\(name) · not due yet" : name
        case .project:
            guard isTask, let due else { return "on its project page" }
            return "with its project · due by \(dayMonth.string(from: due))"
        case .note:
            return home.title
        }
    }

    /// Migration's starting point: today, or tomorrow for something that
    /// already lives on today. Moving to the same page isn't a move.
    static func defaultMigrationSelection(today: Date, home: PageRef) -> DatePlacementPeriod {
        let start = Calendar.current.startOfDay(for: today)
        guard home == .day(start) else { return .day(start) }
        return .day(start.adding(1, .day))
    }

    /// A migration draft may stay open across midnight. If its destination is
    /// now in the past, point the unsaved suggestion at the new today instead
    /// of letting a move land straight back in overdue.
    static func repointedAfterDayTurn(_ selection: DatePlacementPeriod,
                                      today: Date) -> DatePlacementPeriod {
        let start = Calendar.current.startOfDay(for: today)
        guard let deadline = selection.pageRef.deadline,
              Calendar.current.startOfDay(for: deadline) < start else { return selection }
        return .day(start)
    }
}

// MARK: - One-line titles

/// A capture or rewrite title is one Markdown line, but on iOS a vertical
/// text field inserts a newline on Return instead of submitting. This reads a
/// title change: a single newline typed into otherwise unchanged text is the
/// Return key, and so is a trailing newline that arrives with the keyboard
/// autocorrecting the last word ("teh" → "the\n"). Any other newline was
/// pasted and becomes a space.
enum OneLineTitleEdit: Equatable {
    case unchanged
    /// Return was pressed. The title without the newline.
    case returnKey(String)
    /// Newlines arrived by paste. The title with each run of them as a space.
    case flattened(String)

    static func interpret(old: String, new: String) -> OneLineTitleEdit {
        guard new.contains(where: \.isNewline) else { return .unchanged }
        if new.count == old.count + 1,
           let index = new.firstIndex(where: \.isNewline) {
            var withoutReturn = new
            withoutReturn.remove(at: index)
            if withoutReturn == old { return .returnKey(old) }
        }
        if let corrected = autocorrectedReturn(old: old, new: new) { return .returnKey(corrected) }
        let flattened = new.split(whereSeparator: \.isNewline).joined(separator: " ")
        return .flattened(flattened)
    }

    /// Return also accepts a pending autocorrection in the same keystroke, so
    /// the field reports the corrected word and the newline together. Only
    /// the last word may change, and only by a couple of letters, so a pasted
    /// line ending in a newline isn't mistaken for Return.
    private static func autocorrectedReturn(old: String, new: String) -> String? {
        guard !old.contains(where: \.isNewline),
              let lastOld = old.last, !lastOld.isWhitespace,
              let lastNew = new.last, lastNew.isNewline else { return nil }
        let body = String(new.dropLast())
        guard !body.contains(where: \.isNewline) else { return nil }
        let oldWordStart = old.lastIndex(where: \.isWhitespace).map { old.index(after: $0) } ?? old.startIndex
        let prefix = old[..<oldWordStart]
        guard body.hasPrefix(prefix) else { return nil }
        let oldWord = old[oldWordStart...]
        let newWord = body.dropFirst(prefix.count)
        guard !newWord.isEmpty, !newWord.contains(where: \.isWhitespace),
              newWord.count <= oldWord.count + 2 else { return nil }
        return body
    }
}
