//
//  WatchTodayPackage.swift
//  dian
//
//  The Watch never opens the Markdown vault. It receives this compact rolling
//  projection, stores it atomically, and can advance Today from its own clock
//  while every radio is unavailable.
//

import Foundation

struct WatchTodayPackage: Codable, Equatable, Sendable {
    static let currentSchema = 2
    static let defaultHorizonDays = 14

    var schema: Int = currentSchema
    var generatedAt: Date
    var horizonStart: String
    var horizonEnd: String
    var defaultCatchKind: String
    var overdue: [WatchEntrySnapshot]
    var days: [WatchDaySnapshot]
    /// Current week and month agenda lists. Optional keeps packages written by
    /// schema-2 builds readable while the phone rolls out the richer view.
    var periods: [WatchPeriodSnapshot]? = nil

    func day(on date: Date) -> WatchDaySnapshot? {
        let key = DateKey.day(date)
        return days.first { $0.day == key }
    }

    func period(kind: String, on date: Date) -> WatchPeriodSnapshot? {
        let key = kind == "week" ? DateKey.week(date) : DateKey.month(date)
        return periods?.first { $0.kind == kind && $0.key == key }
    }

    func isOutsideHorizon(on date: Date) -> Bool {
        let key = DateKey.day(date)
        return key < horizonStart || key > horizonEnd
    }
}

struct WatchDaySnapshot: Codable, Equatable, Sendable, Identifiable {
    var day: String
    var entries: [WatchEntrySnapshot]
    var projects: [WatchProjectSnapshot]
    /// Tasks visiting Today during their work window. Optional keeps packages
    /// saved by older builds decodable.
    var openTasks: [WatchEntrySnapshot]? = nil

    var id: String { day }
}

/// A read-only list for a broad calendar period. Days are kept as sections so
/// the Watch can show the same agenda shape without opening the Markdown vault.
struct WatchPeriodSnapshot: Codable, Equatable, Sendable, Identifiable {
    var kind: String
    var key: String
    var startDay: String
    var endDay: String
    var days: [WatchPeriodDaySnapshot]

    var id: String { "\(kind)/\(key)" }
}

struct WatchPeriodDaySnapshot: Codable, Equatable, Sendable, Identifiable {
    var day: String
    var entries: [WatchEntrySnapshot]

    var id: String { day }
}

struct WatchEntrySnapshot: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var title: String
    var detail: String
    var kind: String
    var state: String
    var home: String
    var due: Date?
    var startMinute: Int?
    var durationMinutes: Int?

    init(_ entry: Entry) {
        id = entry.id
        title = entry.title
        detail = entry.detail
        kind = entry.kind.rawValue
        state = entry.state.rawValue
        home = entry.home.title
        due = entry.due
        startMinute = entry.startMinute
        durationMinutes = entry.durationMinutes
    }
}

struct WatchProjectSnapshot: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var title: String
    var state: String
    var start: Date?
    var due: Date?
    var completion: Double

    init(_ project: LongTask, state: LongTaskState, completion: Double) {
        id = project.id
        title = project.title
        self.state = state.rawValue
        start = project.start
        due = project.due
        self.completion = completion
    }
}

extension VaultStore {
    func watchTodayPackage(asOf date: Date = Date(),
                           horizonDays: Int = WatchTodayPackage.defaultHorizonDays) -> WatchTodayPackage {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let dayCount = max(1, horizonDays)
        let end = calendar.date(byAdding: .day, value: dayCount - 1, to: start) ?? start
        let intervalEnd = calendar.date(byAdding: .day, value: dayCount, to: start)
            ?? end.addingTimeInterval(86_400)
        let entriesByDay = calendarEntriesByDay(
            in: DateInterval(start: start, end: intervalEnd)
        )

        var days: [WatchDaySnapshot] = []
        days.reserveCapacity(dayCount)
        for offset in 0..<dayCount {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                  let dayInterval = calendar.dateInterval(of: .day, for: day)
            else { continue }

            let key = DateKey.day(day)
            let entries = (entriesByDay[key] ?? [])
                .sorted {
                    ($0.startMinute ?? 24 * 60, $0.sortWeight)
                        < ($1.startMinute ?? 24 * 60, $1.sortWeight)
                }
                .map { WatchEntrySnapshot($0) }
            let projects = longTasks(in: dayInterval)
                .filter { !isComplete($0) }
                .map {
                    WatchProjectSnapshot(
                        $0,
                        state: longTaskState(of: $0),
                        completion: completion(of: $0)
                    )
                }
            let openTasks = openPeriodTasks(asOf: day).map { WatchEntrySnapshot($0) }
            days.append(WatchDaySnapshot(day: key, entries: entries,
                                         projects: projects, openTasks: openTasks))
        }

        // Keep enough broad-period projections to follow the Watch clock as
        // it crosses a week or month while the rolling day package is still
        // fresh. Each projection covers the full period, including days just
        // outside the rolling horizon, so a current list is not truncated at
        // the package boundary.
        var periodRefs: [(kind: String, key: String, interval: DateInterval?)] = []
        var seenPeriodRefs: Set<String> = []
        for offset in 0..<dayCount {
            guard let periodDate = calendar.date(byAdding: .day, value: offset, to: start) else {
                continue
            }
            let candidates: [(kind: String, key: String, interval: DateInterval?)] = [
                ("week", DateKey.week(periodDate), PageRef.week(periodDate).interval),
                ("month", DateKey.month(periodDate), PageRef.month(periodDate).interval)
            ]
            for candidate in candidates {
                let identity = candidate.kind + "/" + candidate.key
                guard seenPeriodRefs.insert(identity).inserted else { continue }
                periodRefs.append(candidate)
            }
        }

        let periods = periodRefs.compactMap { kind, key, interval -> WatchPeriodSnapshot? in
            guard let interval else { return nil }
            let entriesByDay = calendarEntriesByDay(
                in: interval,
                kinds: [.task, .event]
            )
            var periodDays: [WatchPeriodDaySnapshot] = []
            var cursor = calendar.startOfDay(for: interval.start)
            while cursor < interval.end {
                let key = DateKey.day(cursor)
                let entries = (entriesByDay[key] ?? [])
                    .filter { $0.state != .irrelevant }
                    .map { WatchEntrySnapshot($0) }
                if !entries.isEmpty {
                    periodDays.append(WatchPeriodDaySnapshot(day: key, entries: entries))
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else {
                    break
                }
                cursor = next
            }
            return WatchPeriodSnapshot(
                kind: kind,
                key: key,
                startDay: DateKey.day(interval.start),
                endDay: DateKey.day(interval.end.addingTimeInterval(-1)),
                days: periodDays
            )
        }

        return WatchTodayPackage(
            generatedAt: date,
            horizonStart: DateKey.day(start),
            horizonEnd: DateKey.day(end),
            defaultCatchKind: settings.quickCatchDefaultKind.rawValue,
            overdue: overdueEntries(asOf: date).map { WatchEntrySnapshot($0) },
            days: days,
            periods: periods
        )
    }
}
