//
//  PromptSchedule.swift
//  dian
//
//  Which rituals are owed, and when. Pure logic, deliberately kept out of the
//  view layer so the headless harness can exercise it — the ordering rules and
//  the grace windows are exactly the kind of thing that looks right in source
//  and is wrong in practice.
//

import Foundation

// MARK: - What's due

struct JournalPrompt: Identifiable, Hashable {
    enum Phase: String {
        case opening, closing

        var verb: String { self == .opening ? "open" : "close" }
    }

    var phase: Phase
    var ref: PageRef

    var id: String { "\(phase.rawValue)-\(ref.raw)" }

    /// Wider scopes sort first.
    var depth: Int {
        switch ref.kind {
        case .month: return 0
        case .week:  return 1
        default:     return 2
        }
    }

    var title: String {
        let noun: String
        switch ref.kind {
        case .month: noun = "month"
        case .week:  noun = "week"
        default:     noun = "day"
        }
        return phase == .opening ? "open the \(noun)" : "close the \(noun)"
    }
}

/// Works out which rituals are due. Completion lives in the vault's synced
/// ritual ledger; UserDefaults is read only once to migrate older installs.
enum PromptSchedule {
    private static let seenKey = "seenJournalPrompts"

    /// Read the old device-local history so VaultStore can transfer it into
    /// the synced ledger. It is cleared only after rituals.md reaches disk.
    static func legacySeenIDs() -> [String] {
        (UserDefaults.standard.string(forKey: seenKey) ?? "")
            .split(separator: "|")
            .map(String.init)
    }

    static func clearLegacySeenIDs() {
        UserDefaults.standard.removeObject(forKey: seenKey)
    }

    /// The rituals' day runs from 4 am to 4 am, local time. Up late, you're
    /// still in the day you're living: the next one isn't opened yet, and this
    /// one can still be closed. Only the rituals wait. Pages, due dates, habits
    /// and widgets keep the calendar's midnight.
    static let dayStartHour = 4

    /// Before 4 am, the day before.
    static func ritualDay(for date: Date) -> Date {
        let cal = Calendar.current
        let day = cal.startOfDay(for: date)
        guard isSmallHours(date) else { return day }
        return cal.date(byAdding: .day, value: -1, to: day) ?? day
    }

    /// When the rituals' day next turns, for an app that's already open.
    static func nextDayStart(after date: Date) -> Date? {
        Calendar.current.nextDate(after: date,
                                  matching: DateComponents(hour: dayStartHour, minute: 0, second: 0),
                                  matchingPolicy: .nextTime)
    }

    private static func isSmallHours(_ date: Date) -> Bool {
        Calendar.current.component(.hour, from: date) < dayStartHour
    }

    /// Everything owed right now, in the order it should be faced.
    ///
    /// A month's opening isn't tied to the 1st — it's tied to the month. If you
    /// don't open the app until the 3rd, August still needs opening, and the
    /// prompt waits for you rather than being silently skipped. Same for weeks.
    /// Days are the exception: a day's own opening only makes sense on that day,
    /// which is why missed days surface as *overdue tasks* instead.
    ///
    /// Order is close-then-open: finish what ended before starting what's
    /// current, widest scope first. So a first launch in August reads "close
    /// July → open August → open this week → open today".
    ///
    /// Nothing opens before 4 am, not even a month or week you missed.
    static func due(on date: Date,
                    settings: VaultSettings,
                    seenIDs: Set<String> = []) -> [JournalPrompt] {
        let day = ritualDay(for: date)
        var prompts: [JournalPrompt] = []

        if settings.reviewEnabled {
            // A reflection written months late isn't a reflection, so closings
            // for finished periods are offered within a grace window and then
            // let go. The page stays writable by hand either way.
            if let month = pendingClosing(.month, on: day, graceDays: 7,
                                          seenIDs: seenIDs) { prompts.append(month) }
            if let week = pendingClosing(.week, on: day, graceDays: 3,
                                         seenIDs: seenIDs) { prompts.append(week) }
        }

        if settings.openingEnabled, !isSmallHours(date) {
            for ref in [PageRef.month(day), PageRef.week(day), PageRef.day(day)] {
                let candidate = JournalPrompt(phase: .opening, ref: ref)
                if !seenIDs.contains(candidate.id) { prompts.append(candidate) }
            }
        }

        // Today's own closing waits for the hour you asked for.
        if settings.reviewEnabled, isPastReviewHour(date, settings: settings) {
            let candidate = JournalPrompt(phase: .closing, ref: .day(day))
            if !seenIDs.contains(candidate.id) { prompts.append(candidate) }
        }

        return prompts
    }

    /// The closing owed for a month or week: this period if it ends today,
    /// otherwise the one just gone if we're still within its grace window.
    private static func pendingClosing(_ kind: PageRef.Kind,
                                      on date: Date,
                                      graceDays: Int,
                                      seenIDs: Set<String>) -> JournalPrompt? {
        let cal = Calendar.current
        var candidates: [PageRef] = []

        let endsToday = kind == .month ? isLastDayOfMonth(date) : isLastDayOfWeek(date)
        if endsToday {
            candidates.append(kind == .month ? .month(date) : .week(date))
        }

        // The period just gone, if its end is still recent enough to reflect on.
        let previous = kind == .month ? date.adding(-1, .month) : date.adding(-7, .day)
        let previousRef = kind == .month ? PageRef.month(previous) : PageRef.week(previous)
        if let end = previousRef.interval?.end.addingTimeInterval(-1) {
            let elapsed = cal.dateComponents([.day],
                                             from: cal.startOfDay(for: end),
                                             to: cal.startOfDay(for: date)).day ?? 0
            if elapsed > 0, elapsed <= graceDays { candidates.append(previousRef) }
        }

        for ref in candidates {
            let candidate = JournalPrompt(phase: .closing, ref: ref)
            if !seenIDs.contains(candidate.id) { return candidate }
        }
        return nil
    }

    /// Hours before 4 am belong to the night after: Monday at 1 am closes
    /// Monday, once Monday has happened.
    private static func isPastReviewHour(_ date: Date, settings: VaultSettings) -> Bool {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: ritualDay(for: date)) - 1
        let scheduled = settings.reviewMinuteByWeekday[safe: weekday] ?? -1
        guard scheduled >= 0 else { return false }
        let comps = cal.dateComponents([.hour, .minute], from: date)
        func sinceDayStart(_ minute: Int) -> Int {
            minute < dayStartHour * 60 ? minute + 1440 : minute
        }
        return sinceDayStart((comps.hour ?? 0) * 60 + (comps.minute ?? 0)) >= sinceDayStart(scheduled)
    }

    // MARK: Boundaries

    static func isFirstDayOfMonth(_ date: Date) -> Bool {
        Calendar.current.component(.day, from: date) == 1
    }

    static func isLastDayOfMonth(_ date: Date) -> Bool {
        let cal = Calendar.current
        guard let range = cal.range(of: .day, in: .month, for: date) else { return false }
        return cal.component(.day, from: date) == range.count
    }

    static func isFirstDayOfWeek(_ date: Date) -> Bool {
        guard let start = PageRef.week(date).interval?.start else { return false }
        return Calendar.current.isDate(start, inSameDayAs: date)
    }

    static func isLastDayOfWeek(_ date: Date) -> Bool {
        guard let end = PageRef.week(date).interval?.end else { return false }
        let last = end.addingTimeInterval(-1)
        return Calendar.current.isDate(last, inSameDayAs: date)
    }
}
