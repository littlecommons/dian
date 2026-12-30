//
//  WidgetPreviews.swift
//  dianWidgets
//
//  Stress cases from the spec (§6) for Xcode's canvas: 0, 1, 12 and 1 400
//  overdue; nothing and 30 things today; 80-character titles; stale; no
//  snapshot. Dark mode, accented (tinted) rendering, the largest Dynamic
//  Type and the vibrant Lock Screen are the canvas's variant controls on
//  these same previews. These are canvas fixtures only: the widgets never
//  show invented data (the gallery uses the real snapshot or says
//  "open dian once").
//

import SwiftUI
import WidgetKit

enum WidgetSamples {
    static let titles = ["Call the bank", "Pay rent", "Water the plants", "Reply to Ana",
                         "Book the car service", "Send the invoice", "Renew the passport"]
    static let long = String(repeating: "Write the long letter to the council about the hedge ", count: 2)
        .prefix(80).description

    static func day(overdue: Int, items: Int, longTitles: Bool = false,
                    openTasks: Int = 1) -> WidgetDay {
        var rows: [WidgetItem] = []
        if items > 0 {
            rows.append(WidgetItem(id: "standup", kind: .event, title: longTitles ? long : "Stand-up",
                                   startMinute: 9 * 60, durationMinutes: 30))
        }
        if items > 1 {
            rows.append(WidgetItem(id: "dentist", kind: .event, title: longTitles ? long : "Dentist",
                                   startMinute: 14 * 60 + 30, durationMinutes: 60))
        }
        if items > 2 {
            for index in 2..<items {
                rows.append(WidgetItem(id: "task-\(index)", kind: .task,
                                       title: longTitles ? long : titles[index % titles.count]))
            }
        }
        let sample = (0..<min(WidgetSnapshot.overdueSampleLimit, overdue)).map {
            WidgetOverdueItem(id: "od-\($0)", title: longTitles ? long : titles[(5 + $0) % titles.count],
                              page: ["wed 18", "w46", "mon 16"][$0 % 3])
        }
        let open = (0..<openTasks).map {
            WidgetOpenTask(id: "open-\($0)", title: longTitles ? long : "Tax return", due: "due Sun 22")
        }
        return WidgetDay(day: WidgetDayKey.string(from: Date()), overdueCount: overdue,
                         overdueSample: sample, items: rows, openTasks: open, leftCount: rows.count)
    }

    static let placeholderDay = day(overdue: 12, items: 5)

    static func entry(_ day: WidgetDay, hour: Int = 10, accent: String = "crimson",
                      later: [WidgetEventDay] = []) -> DianEntry {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        let snapshot = WidgetSnapshot(generatedAt: date, horizonStart: day.day, horizonEnd: day.day,
                                      accent: accent, days: [day])
        return DianEntry(date: date, display: .current(day: day, accent: accent),
                         events: snapshot.comingEvents(at: date) + later)
    }

    /// Events on the days after today, for the medium's right column.
    static let laterEvents = [
        WidgetEventDay(day: "later-1", label: "sat 21", events: [
            WidgetItem(id: "market", kind: .event, title: "Farmers' market", startMinute: 10 * 60)]),
        WidgetEventDay(day: "later-2", label: "tue 24", events: [
            WidgetItem(id: "dinner", kind: .event, title: "Dinner with Ana", startMinute: 20 * 60)]),
    ]

    static let stale = DianEntry(date: Date(),
                                 display: .stale(lastKnown: day(overdue: 12, items: 0),
                                                 savedAt: Date().addingTimeInterval(-15 * 86_400),
                                                 accent: "crimson"))
    static let none = DianEntry(date: Date(), display: .noSnapshot)
}

#Preview("small", as: .systemSmall) {
    TodayWidget()
} timeline: {
    WidgetSamples.entry(WidgetSamples.day(overdue: 12, items: 7))
    WidgetSamples.entry(WidgetSamples.day(overdue: 0, items: 0))
    WidgetSamples.entry(WidgetSamples.day(overdue: 1_400, items: 30, longTitles: true))
    WidgetSamples.stale
    WidgetSamples.none
}

#Preview("medium", as: .systemMedium) {
    TodayWidget()
} timeline: {
    WidgetSamples.entry(WidgetSamples.day(overdue: 12, items: 6), hour: 14)
    WidgetSamples.entry(WidgetSamples.day(overdue: 12, items: 3), hour: 14, later: WidgetSamples.laterEvents)
    WidgetSamples.entry(WidgetSamples.day(overdue: 12, items: 4), hour: 20)
    WidgetSamples.entry(WidgetSamples.day(overdue: 12, items: 0))
    WidgetSamples.entry(WidgetSamples.day(overdue: 1, items: 2), accent: "forest")
    WidgetSamples.entry(WidgetSamples.day(overdue: 0, items: 0))
    WidgetSamples.entry(WidgetSamples.day(overdue: 1_400, items: 30, longTitles: true))
    WidgetSamples.stale
    WidgetSamples.none
}

#Preview("large", as: .systemLarge) {
    TodayWidget()
} timeline: {
    WidgetSamples.entry(WidgetSamples.day(overdue: 12, items: 7, openTasks: 2), hour: 9)
    WidgetSamples.entry(WidgetSamples.day(overdue: 143, items: 30, longTitles: true, openTasks: 2))
    WidgetSamples.entry(WidgetSamples.day(overdue: 1, items: 1, openTasks: 0))
    WidgetSamples.entry(WidgetSamples.day(overdue: 0, items: 0, openTasks: 0))
    WidgetSamples.entry(WidgetSamples.day(overdue: 1_400, items: 30))
    WidgetSamples.stale
    WidgetSamples.none
}

#Preview("lock rectangular", as: .accessoryRectangular) {
    TodayWidget()
} timeline: {
    WidgetSamples.entry(WidgetSamples.day(overdue: 12, items: 4))
    WidgetSamples.entry(WidgetSamples.day(overdue: 1_400, items: 30, longTitles: true))
    WidgetSamples.entry(WidgetSamples.day(overdue: 0, items: 0))
    WidgetSamples.stale
    WidgetSamples.none
}

#Preview("lock inline", as: .accessoryInline) {
    TodayWidget()
} timeline: {
    WidgetSamples.entry(WidgetSamples.day(overdue: 12, items: 4))
    WidgetSamples.entry(WidgetSamples.day(overdue: 0, items: 0))
    WidgetSamples.none
}

#Preview("overdue circle", as: .accessoryCircular) {
    OverdueWidget()
} timeline: {
    WidgetSamples.entry(WidgetSamples.day(overdue: 0, items: 0))
    WidgetSamples.entry(WidgetSamples.day(overdue: 1, items: 0))
    WidgetSamples.entry(WidgetSamples.day(overdue: 12, items: 0))
    WidgetSamples.entry(WidgetSamples.day(overdue: 1_400, items: 0))
    WidgetSamples.stale
    WidgetSamples.none
}

#Preview("catch", as: .systemSmall) {
    CatchWidget()
} timeline: {
    WidgetSamples.none
}

#Preview("catch circle", as: .accessoryCircular) {
    CatchWidget()
} timeline: {
    WidgetSamples.none
}
