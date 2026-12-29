//
//  AppleCalendarBridge.swift
//  dian
//
//  Apple Calendar and Reminders, in both directions — but never silently.
//
//  Coming in: nothing from Apple appears in your journal on its own. The day
//  says "you have 3 Apple events", and you write each one out to claim it, the
//  same ritual as a recurring task. Once claimed it's an ordinary dian entry
//  you can rate, describe and schedule; the Apple id is kept only so it isn't
//  offered to you twice.
//
//  Going out: one entry at a time, on request. There's no background sync, so
//  nothing can quietly diverge — an exported event is a copy you asked for.
//

import Foundation
import Observation
import EventKit

@Observable
final class AppleCalendarBridge {
    static let shared = AppleCalendarBridge()

    /// Everything mirrored in, keyed by day for cheap lookup.
    private(set) var mirrored: [String: [Entry]] = [:]
    private(set) var lastError: String?

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private var lastRefresh: Date?

    private init() {}

    struct CalendarOption: Identifiable, Hashable {
        var id: String
        var title: String
        var source: String
    }

    var eventCalendars: [CalendarOption] {
        guard hasCalendarAccess else { return [] }
        return store.calendars(for: .event)
            .map { CalendarOption(id: $0.calendarIdentifier,
                                  title: $0.title,
                                  source: $0.source.title) }
            .sorted {
                let source = $0.source.localizedStandardCompare($1.source)
                return source == .orderedSame
                    ? $0.title.localizedStandardCompare($1.title) == .orderedAscending
                    : source == .orderedAscending
            }
    }

    // MARK: Access

    var hasCalendarAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    var hasReminderAccess: Bool {
        EKEventStore.authorizationStatus(for: .reminder) == .fullAccess
    }

    func requestAccess(reminders: Bool, completion: @escaping (Bool) -> Void) {
        let handler: (Bool, Error?) -> Void = { granted, error in
            DispatchQueue.main.async {
                if let error { self.lastError = error.localizedDescription }
                completion(granted)
            }
        }
        if reminders {
            store.requestFullAccessToReminders(completion: handler)
        } else {
            store.requestFullAccessToEvents(completion: handler)
        }
    }

    // MARK: Refresh

    /// Pull the next few months in. Cheap enough to call on appear; throttled
    /// so scrolling a calendar doesn't hammer EventKit.
    func refresh(settings: VaultSettings, force: Bool = false) {
        guard settings.appleCalendarEnabled || settings.appleRemindersEnabled else {
            if !mirrored.isEmpty { mirrored = [:] }
            return
        }
        if !force, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 60 { return }
        lastRefresh = Date()

        var collected: [String: [Entry]] = [:]

        if settings.appleCalendarEnabled, hasCalendarAccess {
            let start = Date().adding(-2, .month)
            let end = Date().adding(12, .month)
            let excluded = Set(settings.excludedAppleCalendarIDs)
            let calendars = store.calendars(for: .event)
                .filter { !excluded.contains($0.calendarIdentifier) }
            if !calendars.isEmpty {
                let predicate = store.predicateForEvents(withStart: start,
                                                         end: end,
                                                         calendars: calendars)
                for event in store.events(matching: predicate) {
                    if !settings.appleCalendarShowsRepeatingEvents,
                       !(event.recurrenceRules ?? []).isEmpty {
                        continue
                    }
                    guard let entry = makeEntry(from: event) else { continue }
                    collected[DateKey.day(event.startDate), default: []].append(entry)
                }
            }
            self.mirrored = collected
        }

        if settings.appleRemindersEnabled, hasReminderAccess {
            let predicate = store.predicateForIncompleteReminders(
                withDueDateStarting: nil, ending: nil, calendars: nil
            )
            store.fetchReminders(matching: predicate) { [weak self] reminders in
                guard let self, let reminders else { return }
                var withReminders = collected
                for reminder in reminders {
                    guard let entry = self.makeEntry(from: reminder),
                          let due = entry.due else { continue }
                    withReminders[DateKey.day(due), default: []].append(entry)
                }
                DispatchQueue.main.async { self.mirrored = withReminders }
            }
        } else {
            self.mirrored = collected
        }
    }

    // MARK: Lookup

    func entries(on date: Date) -> [Entry] {
        mirrored[DateKey.day(date)] ?? []
    }

    /// What Apple is offering for this day that hasn't been written out yet.
    func pending(on date: Date, claimed: Set<String>) -> [Entry] {
        entries(on: date)
            .filter { entry in
                guard let external = entry.externalId else { return false }
                return !claimed.contains(external)
            }
            .sorted { ($0.startMinute ?? 1440) < ($1.startMinute ?? 1440) }
    }

    // MARK: Export

    enum ExportError: LocalizedError {
        case noAccess
        case noDate
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noAccess: return "dian doesn't have access to that app yet. turn it on in settings."
            case .noDate:   return "give it a date first — there's nowhere to put it otherwise."
            case .failed(let message): return message
            }
        }
    }

    /// Copy one entry out to Apple Calendar (events) or Reminders (tasks).
    /// Returns the Apple identifier so the entry can remember it went.
    @discardableResult
    func export(_ entry: Entry) throws -> String {
        switch entry.kind {
        case .event: return try exportEvent(entry)
        case .task:  return try exportReminder(entry)
        case .note:  throw ExportError.failed("notes have nowhere to go in apple's apps.")
        }
    }

    struct DayExportResult {
        var exported: Int
        var skippedAppleItems: Int
    }

    /// Copy the actual day calendar—the timed rows, regardless of whether the
    /// dian bullet is a task or event—into Apple Calendar in one EventKit
    /// commit. Items originally claimed from Apple are skipped to avoid
    /// immediately echoing them back as duplicates.
    func exportDayCalendar(_ entries: [Entry], on day: Date) throws -> DayExportResult {
        guard hasCalendarAccess else { throw ExportError.noAccess }
        let scheduled = entries.filter { $0.isTimed && $0.state != .irrelevant }
        let originals = scheduled.filter { !$0.isExternal }
        guard !originals.isEmpty else {
            return DayExportResult(exported: 0,
                                   skippedAppleItems: scheduled.count - originals.count)
        }

        do {
            for entry in originals {
                let event = calendarEvent(for: entry, on: day)
                try store.save(event, span: .thisEvent, commit: false)
            }
            try store.commit()
        } catch {
            store.reset()
            throw ExportError.failed(error.localizedDescription)
        }
        return DayExportResult(exported: originals.count,
                               skippedAppleItems: scheduled.count - originals.count)
    }

    private func exportEvent(_ entry: Entry) throws -> String {
        guard hasCalendarAccess else { throw ExportError.noAccess }
        guard let day = entry.date ?? entry.home.anchorDate else { throw ExportError.noDate }

        let event = calendarEvent(for: entry, on: day)
        do {
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            throw ExportError.failed(error.localizedDescription)
        }
        return event.eventIdentifier ?? ""
    }

    private func calendarEvent(for entry: Entry, on day: Date) -> EKEvent {
        let event = EKEvent(eventStore: store)
        event.title = entry.title
        event.notes = entry.detail.isEmpty ? nil : entry.detail
        event.calendar = store.defaultCalendarForNewEvents

        if let startMinute = entry.startMinute {
            let start = Calendar.current.date(bySettingHour: startMinute / 60,
                                              minute: startMinute % 60,
                                              second: 0, of: day) ?? day
            event.startDate = start
            event.endDate = start.addingTimeInterval(TimeInterval((entry.durationMinutes ?? 60) * 60))
        } else {
            event.isAllDay = true
            event.startDate = Calendar.current.startOfDay(for: day)
            event.endDate = event.startDate.addingTimeInterval(86_400)
        }
        return event
    }

    private func exportReminder(_ entry: Entry) throws -> String {
        guard hasReminderAccess else { throw ExportError.noAccess }

        let reminder = EKReminder(eventStore: store)
        reminder.title = entry.title
        reminder.notes = entry.detail.isEmpty ? nil : entry.detail
        reminder.calendar = store.defaultCalendarForNewReminders()
        reminder.isCompleted = entry.state == .done

        if let importance = entry.importance {
            // dian runs 1–10 low to high; EventKit runs 1–9 high to low.
            reminder.priority = max(1, min(9, 11 - importance))
        }
        if let due = entry.due ?? entry.home.deadline {
            var comps = Calendar.current.dateComponents([.year, .month, .day], from: due)
            if let startMinute = entry.startMinute {
                comps.hour = startMinute / 60
                comps.minute = startMinute % 60
            }
            reminder.dueDateComponents = comps
        }

        do {
            try store.save(reminder, commit: true)
        } catch {
            throw ExportError.failed(error.localizedDescription)
        }
        return reminder.calendarItemIdentifier
    }

    // MARK: Conversion

    private func makeEntry(from event: EKEvent) -> Entry? {
        guard let identifier = event.eventIdentifier else { return nil }
        var entry = Entry(id: "ek-\(identifier)", kind: .event, title: event.title ?? "(untitled)")
        entry.externalId = identifier
        entry.date = event.startDate
        if !event.isAllDay {
            let comps = Calendar.current.dateComponents([.hour, .minute], from: event.startDate)
            entry.startMinute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
            entry.durationMinutes = max(15, Int(event.endDate.timeIntervalSince(event.startDate) / 60))
        }
        entry.detail = event.location ?? ""
        return entry
    }

    private func makeEntry(from reminder: EKReminder) -> Entry? {
        var entry = Entry(id: "ek-\(reminder.calendarItemIdentifier)",
                          kind: .task,
                          title: reminder.title ?? "(untitled)")
        entry.externalId = reminder.calendarItemIdentifier
        if let comps = reminder.dueDateComponents {
            entry.due = Calendar.current.date(from: comps)
        }
        if reminder.priority > 0, reminder.priority <= 9 {
            // EventKit priority runs 1 (highest) to 9 (lowest).
            entry.importance = 11 - reminder.priority
        }
        entry.state = reminder.isCompleted ? .done : .open
        return entry
    }
}
