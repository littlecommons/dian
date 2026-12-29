//
//  WidgetSnapshotBuilder.swift
//  dian
//
//  Builds the widgets' 14-day projection from the vault, using Today's own
//  derivations so no journal rule lives in the extension:
//
//  - overdue: `overdueEntries(asOf:)` for each day's midnight, uncapped, so
//    tomorrow's count already includes today's unfinished tasks;
//  - the log: `calendarEntriesByDay` (it applies area visibility exactly as
//    Today does), open tasks and events only;
//  - open tasks: `openPeriodTasks(asOf:)`.
//
//  It never reads notes and never copies an entry's `detail`.
//

import Foundation

extension VaultStore {
    func widgetSnapshot(asOf date: Date = Date(),
                        horizonDays: Int = WidgetSnapshot.defaultHorizonDays,
                        accent: String = "") -> WidgetSnapshot {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let dayCount = max(1, horizonDays)
        let end = calendar.date(byAdding: .day, value: dayCount - 1, to: start) ?? start
        let intervalEnd = calendar.date(byAdding: .day, value: dayCount, to: start)
            ?? end.addingTimeInterval(86_400)
        let entriesByDay = calendarEntriesByDay(
            in: DateInterval(start: start, end: intervalEnd),
            kinds: [.task, .event]
        )
        let positions = widgetPagePositions()

        var days: [WidgetDay] = []
        days.reserveCapacity(dayCount)
        for offset in 0..<dayCount {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let key = DateKey.day(day)

            let overdue = Self.widgetStableOrder(overdueEntries(asOf: day), positions: positions) {
                // Today's order: most recently missed first.
                ($0.due ?? .distantPast) > ($1.due ?? .distantPast)
            }
            let sample = overdue.prefix(WidgetSnapshot.overdueSampleLimit).map {
                WidgetOverdueItem(id: $0.id, title: $0.title, page: Self.widgetPageLabel($0.home, today: day))
            }

            let outstanding = (entriesByDay[key] ?? []).filter {
                $0.state == .open && ($0.kind == .task || $0.kind == .event)
            }
            // Today's log: the calendar order (by start, then weight) with
            // stable ties, re-sorted by weight exactly as DayView does.
            let calendarOrder = Self.widgetStableOrder(outstanding, positions: positions) {
                ($0.startMinute ?? 24 * 60, $0.sortWeight) < ($1.startMinute ?? 24 * 60, $1.sortWeight)
            }
            let items = Self.liveLogOrder(calendarOrder).map {
                WidgetItem(id: $0.id, kind: $0.kind == .event ? .event : .task, title: $0.title,
                           startMinute: $0.startMinute, durationMinutes: $0.durationMinutes)
            }

            let open = Self.widgetStableOrder(openPeriodTasks(asOf: day), positions: positions) {
                ($0.due ?? .distantFuture, $0.sortWeight) < ($1.due ?? .distantFuture, $1.sortWeight)
            }.prefix(WidgetSnapshot.openTaskLimit).map {
                WidgetOpenTask(id: $0.id, title: $0.title,
                               due: $0.due.map { "due " + WidgetDayKey.weekdayDay.string(from: $0) } ?? "")
            }

            days.append(WidgetDay(day: key, overdueCount: overdue.count,
                                  overdueSample: Array(sample), items: items,
                                  openTasks: Array(open), leftCount: items.count))
        }

        return WidgetSnapshot(
            // Whole seconds, so the encoded file matches what was compared.
            generatedAt: Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down)),
            horizonStart: DateKey.day(start),
            horizonEnd: DateKey.day(end),
            accent: accent,
            days: days
        )
    }

    /// The order of Today's live log rows (DayView and the widgets both use
    /// it): by weight (priority, importance, closeness of the deadline), ties
    /// keeping the order they came in, which is the day's calendar order.
    static func liveLogOrder(_ entries: [Entry]) -> [Entry] {
        entries.enumerated()
            .sorted { ($0.element.sortWeight, $0.offset) < ($1.element.sortWeight, $1.offset) }
            .map(\.element)
    }

    /// Each entry's line on its page, so ties break the same way on every
    /// launch (the store's pages are a dictionary, whose order isn't).
    private func widgetPagePositions() -> [String: (page: String, line: Int)] {
        var positions: [String: (page: String, line: Int)] = [:]
        for page in pages.values {
            for (line, entry) in page.entries.enumerated() {
                positions[entry.id] = (page.ref.id, line)
            }
        }
        return positions
    }

    /// Today's comparison first; ties by page, then line, then id.
    private static func widgetStableOrder(
        _ entries: [Entry],
        positions: [String: (page: String, line: Int)],
        by areInIncreasingOrder: (Entry, Entry) -> Bool
    ) -> [Entry] {
        entries.sorted { a, b in
            if areInIncreasingOrder(a, b) { return true }
            if areInIncreasingOrder(b, a) { return false }
            let pa = positions[a.id], pb = positions[b.id]
            if pa?.page != pb?.page { return (pa?.page ?? "") < (pb?.page ?? "") }
            if pa?.line != pb?.line { return (pa?.line ?? 0) < (pb?.line ?? 0) }
            return a.id < b.id
        }
    }

    /// Where an overdue task was written, as short as a widget row needs:
    /// "Wed 18", "w46", "Oct" (with the year when it isn't this one's).
    static func widgetPageLabel(_ ref: PageRef, today: Date) -> String {
        guard let anchor = ref.anchorDate else { return ref.shortTitle }
        switch ref.kind {
        case .day:
            return WidgetDayKey.weekdayDay.string(from: anchor)
        case .week:
            let number = Int(ref.key.components(separatedBy: "-W").last ?? "") ?? 0
            return "w\(number)"
        case .month:
            let calendar = Calendar.current
            return calendar.component(.year, from: anchor) == calendar.component(.year, from: today)
                ? WidgetDayKey.month.string(from: anchor)
                : WidgetDayKey.monthYear.string(from: anchor)
        default:
            return ref.shortTitle
        }
    }
}
