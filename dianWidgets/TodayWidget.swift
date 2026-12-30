//
//  TodayWidget.swift
//  dianWidgets
//
//  "What's still on today's page, and what's overdue." Every size carries
//  the overdue line, at zero too (D3), with the full count, never capped and
//  never redacted (D6). Today's rows come first, and overdue tasks fill the
//  lines that are left. The rows are titles to read, not buttons: the tile
//  opens Today, the overdue line opens Overdue, `+` opens Quick Catch (D4).
//

import SwiftUI
import WidgetKit

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dian.today", provider: DianTimelineProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("today")
        .description("what's still on today's page, and what's overdue.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryRectangular, .accessoryInline])
    }
}

struct TodayWidgetView: View {
    let entry: DianEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .dianBackground(for: family)
            .widgetURL(WidgetLinks.today)
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryInline:
            TodayInline(entry: entry)
        case .accessoryRectangular:
            TodayRectangular(entry: entry)
        case .systemSmall:
            TodaySmall(entry: entry)
        case .systemLarge, .systemExtraLarge:
            TodayLarge(entry: entry)
        default:
            TodayMedium(entry: entry)
        }
    }
}

// MARK: - Shared pieces

/// `overdue · 12`: accent above zero, faint ink at zero, uncapped.
struct OverdueLine: View {
    let count: Int
    let accent: String
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            Text("overdue · \(count)")
                .contentTransition(.numericText())
                .foregroundStyle(count > 0 ? WidgetStyle.accent(accent) : WidgetStyle.faintInk)
                .widgetAccentable()
            if let trailing {
                Spacer(minLength: 4)
                Text(trailing).foregroundStyle(WidgetStyle.faintInk)
            }
        }
        .font(WidgetStyle.label(.caption))
        .lineLimit(1)
        // At the largest text sizes the number still has to show.
        .minimumScaleFactor(0.4)
        .accessibilityLabel("\(count) overdue")
    }
}

/// One line: glyph, title, and for an event its time (or `now`).
struct ItemRow: View {
    let item: WidgetItem
    let minute: Int
    /// Medium and large put times in a narrow leading column (Outlook).
    var timeColumn: Bool = false
    var font: Font = WidgetStyle.serif(.footnote)

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if timeColumn {
                Text(timeText ?? "")
                    .font(WidgetStyle.label(.caption2))
                    .foregroundStyle(WidgetStyle.faintInk)
                    .frame(width: 38, alignment: .leading)
            }
            WidgetGlyph(kind: item.kind)
            if !timeColumn, let timeText {
                Text(timeText)
                    .font(WidgetStyle.label(.caption2))
                    .foregroundStyle(WidgetStyle.faintInk)
            }
            Text(item.title)
                .font(font)
                .foregroundStyle(WidgetStyle.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .privacySensitive()
        }
    }

    private var timeText: String? {
        item.isNow(atMinute: minute) ? "now" : item.timeLabel
    }
}

/// Today's rows on `limit` lines, then `+ n more` for what doesn't fit.
struct TodayRows: View {
    let rows: [WidgetItem]
    let minute: Int
    let limit: Int
    var timeColumn: Bool = false
    var empty: String = "nothing left today"

    var body: some View {
        let fit = WidgetDay.fit(rows, limit: limit)
        if rows.isEmpty {
            EmptyDayLine(text: empty)
        } else if let first = rows.first, fit.shown.isEmpty {
            // One line for several rows: the first, and how many more.
            HStack(spacing: 6) {
                ItemRow(item: first, minute: minute)
                Spacer(minLength: 0)
                MoreLine(text: "+ \(rows.count - 1)").layoutPriority(1)
            }
        } else {
            ForEach(fit.shown) { ItemRow(item: $0, minute: minute, timeColumn: timeColumn) }
            if fit.more > 0 { MoreLine(text: "+ \(fit.more) more") }
        }
    }
}

/// One overdue task, quieter than today's rows. Where it was written goes at
/// the end when the row is wide enough.
struct OverdueRow: View {
    let item: WidgetOverdueItem
    var showsPage: Bool = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            WidgetGlyph(kind: .task)
                .opacity(0.5)
            Text(item.title)
                .font(WidgetStyle.serif(.footnote))
                .foregroundStyle(WidgetStyle.faintInk)
                .lineLimit(1)
                .privacySensitive()
            if showsPage {
                Spacer(minLength: 6)
                Text(item.page)
                    .font(WidgetStyle.label(.caption2))
                    .foregroundStyle(WidgetStyle.faintInk)
                    .lineLimit(1)
            }
        }
    }
}

struct MoreLine: View {
    let text: String
    var body: some View {
        Text(text)
            .font(WidgetStyle.label(.caption2))
            .foregroundStyle(WidgetStyle.faintInk)
            .lineLimit(1)
    }
}

struct EmptyDayLine: View {
    var text = "nothing left today"
    var body: some View {
        Text(text)
            .font(WidgetStyle.serif(.footnote))
            .foregroundStyle(WidgetStyle.faintInk)
            .lineLimit(1)
    }
}

/// Fresh install, or added before dian ever ran: no counts at all, because
/// an unknown count is an empty state, never `0`.
struct NoSnapshotView: View {
    var body: some View {
        Text("open dian once to start")
            .font(WidgetStyle.serif(.footnote))
            .foregroundStyle(WidgetStyle.faintInk)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// `saved 6 nov · open dian`, in place of rows that belong to another day.
struct StaleLine: View {
    let savedAt: Date
    var body: some View {
        Text(WidgetDisplay.staleLabel(savedAt: savedAt))
            .font(WidgetStyle.label(.caption2))
            .foregroundStyle(WidgetStyle.faintInk)
            .lineLimit(1)
    }
}

/// The `+` corner: the only thing on a widget that looks pressable.
struct CatchCorner: View {
    var body: some View {
        Link(destination: WidgetLinks.quickCatch) {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(WidgetStyle.ink)
                .frame(width: 44, height: 44)
                .background(Circle().fill(WidgetStyle.surface))
                .widgetAccentable()
        }
        .accessibilityLabel("catch something")
    }
}

// MARK: - Small

struct TodaySmall: View {
    let entry: DianEntry

    var body: some View {
        switch entry.display {
        case .noSnapshot:
            NoSnapshotView()
        case .stale(let last, let savedAt, let accent):
            VStack(alignment: .leading, spacing: 4) {
                header
                OverdueLine(count: last?.overdueCount ?? 0, accent: accent)
                Spacer(minLength: 0)
                StaleLine(savedAt: savedAt)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .current(let day, let accent):
            // As many rows as this phone and text size have room for.
            ViewThatFits(in: .vertical) {
                current(day, accent: accent, limit: 4)
                current(day, accent: accent, limit: 3)
                current(day, accent: accent, limit: 2)
                current(day, accent: accent, limit: 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func current(_ day: WidgetDay, accent: String, limit: Int) -> some View {
        let minute = WidgetDayKey.minuteOfDay(entry.date)
        let remaining = day.remaining(at: entry.date)
        let overdue = day.overdueFilling(limit: limit, used: remaining.count)
        return VStack(alignment: .leading, spacing: 4) {
            header
            OverdueLine(count: day.overdueCount, accent: accent)
                .padding(.bottom, 2)
            TodayRows(rows: remaining, minute: minute, limit: limit)
            ForEach(overdue) { OverdueRow(item: $0, showsPage: false) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.spokenSummary(dateLabel: WidgetStyle.longDay.string(from: entry.date),
                                              at: entry.date, overdue: overdue))
    }

    private var header: some View {
        Text(WidgetStyle.weekdayDay.string(from: entry.date))
            .font(WidgetStyle.serif(.title3).weight(.semibold))
            .foregroundStyle(WidgetStyle.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// MARK: - Medium

struct TodayMedium: View {
    let entry: DianEntry
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top) {
                Text(WidgetStyle.longDay.string(from: entry.date))
                    .font(WidgetStyle.serif(.headline))
                    .foregroundStyle(WidgetStyle.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 8)
                CatchCorner()
                    .padding(.top, -8)
                    .padding(.trailing, -8)
            }
            .frame(height: 30)
            rows
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var rows: some View {
        switch entry.display {
        case .noSnapshot:
            NoSnapshotView()
        case .stale(let last, let savedAt, let accent):
            Link(destination: WidgetLinks.overdue) {
                OverdueLine(count: last?.overdueCount ?? 0, accent: accent)
            }
            Rectangle().fill(WidgetStyle.hairline).frame(height: 0.5)
            StaleLine(savedAt: savedAt)
        case .current(let day, let accent):
            // As many rows as this phone and text size have room for.
            ViewThatFits(in: .vertical) {
                current(day, accent: accent, limit: 4)
                current(day, accent: accent, limit: 3)
                current(day, accent: accent, limit: 2)
                current(day, accent: accent, limit: 1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func current(_ day: WidgetDay, accent: String, limit: Int) -> some View {
        let minute = WidgetDayKey.minuteOfDay(entry.date)
        let remaining = day.remaining(at: entry.date)
        // Half a widget is too narrow for the largest text, so there the
        // events stay in one list with the tasks.
        let split = !typeSize.isAccessibilitySize
        let events = split ? WidgetEventLine.lines(entry.events, limit: limit) : []
        return VStack(alignment: .leading, spacing: 3) {
            // Only the overdue words open Overdue; "4 left today" is the tile's.
            HStack(spacing: 4) {
                Link(destination: WidgetLinks.overdue) {
                    OverdueLine(count: day.overdueCount, accent: accent)
                }
                Spacer(minLength: 4)
                if !remaining.isEmpty && split {
                    Text("\(remaining.count) left today")
                        .font(WidgetStyle.label(.caption))
                        .foregroundStyle(WidgetStyle.faintInk)
                        .lineLimit(1)
                }
            }
            Rectangle().fill(WidgetStyle.hairline).frame(height: 0.5)
                .padding(.vertical, 1)
            HStack(alignment: .top, spacing: 12) {
                tasks(day, rows: split ? remaining.filter { $0.kind == .task } : remaining,
                      nothingLeft: remaining.isEmpty, minute: minute, limit: limit, wide: events.isEmpty)
                if !events.isEmpty {
                    column(events, minute: minute)
                }
            }
        }
    }

    /// Today's tasks, then overdue ones on the lines that are left. The full
    /// width when no event is coming up, the left half otherwise.
    private func tasks(_ day: WidgetDay, rows: [WidgetItem], nothingLeft: Bool, minute: Int,
                       limit: Int, wide: Bool) -> some View {
        let overdue = day.overdueFilling(limit: limit, used: rows.count)
        return VStack(alignment: .leading, spacing: 3) {
            TodayRows(rows: rows, minute: minute, limit: limit,
                      empty: nothingLeft ? "nothing left today" : "no tasks left today")
            ForEach(overdue) { OverdueRow(item: $0, showsPage: wide) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.spokenSummary(dateLabel: WidgetStyle.longDay.string(from: entry.date),
                                              at: entry.date, overdue: overdue))
    }

    /// Today's events, then the next seven days' under their day.
    private func column(_ lines: [WidgetEventLine], minute: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(lines) { line in
                switch line {
                case .day(let label): MoreLine(text: label)
                case .event(let item, let day):
                    ItemRow(item: item, minute: day == entry.dayKey ? minute : -1)
                case .more(let count): MoreLine(text: "+ \(count) more")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Large

struct TodayLarge: View {
    let entry: DianEntry
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(WidgetStyle.longDay.string(from: entry.date))
                    .font(WidgetStyle.serif(.title3).weight(.semibold))
                    .foregroundStyle(WidgetStyle.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 8)
                CatchCorner()
                    .padding(.top, -6)
                    .padding(.trailing, -6)
            }
            .frame(height: 36)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var content: some View {
        switch entry.display {
        case .noSnapshot:
            NoSnapshotView()
        case .stale(let last, let savedAt, let accent):
            VStack(alignment: .leading, spacing: 4) {
                Link(destination: WidgetLinks.overdue) {
                    OverdueLine(count: last?.overdueCount ?? 0, accent: accent, trailing: "›")
                }
                Rectangle().fill(WidgetStyle.hairline).frame(height: 0.5)
                StaleLine(savedAt: savedAt)
            }
        case .current(let day, let accent):
            // As many rows as this phone and text size have room for.
            ViewThatFits(in: .vertical) {
                current(day, accent: accent, today: 6, overdue: 3)
                current(day, accent: accent, today: 5, overdue: 2)
                current(day, accent: accent, today: 4, overdue: 1)
                current(day, accent: accent, today: 3, overdue: 1)
                current(day, accent: accent, today: 3, overdue: 0)
                current(day, accent: accent, today: 2, overdue: 0)
                current(day, accent: accent, today: 1, overdue: 0)
            }
        }
    }

    /// Today first, then the overdue block. `today` and `overdue` are the
    /// rows each always has; overdue also gets the ones today doesn't need.
    private func current(_ day: WidgetDay, accent: String, today: Int, overdue: Int) -> some View {
        let used = min(today, max(1, day.remaining(at: entry.date).count))
        return VStack(alignment: .leading, spacing: 4) {
            todayBlock(day, limit: today)
            Rectangle().fill(WidgetStyle.hairline).frame(height: 0.5).padding(.vertical, 4)
            overdueBlock(day, accent: accent, limit: overdue + today - used)
            if !day.openTasks.isEmpty {
                Rectangle().fill(WidgetStyle.hairline).frame(height: 0.5).padding(.vertical, 4)
                ForEach(day.openTasks) { task in
                    (Text("open · ").font(WidgetStyle.label(.caption2))
                        .foregroundColor(WidgetStyle.faintInk)
                     + Text("\(task.title), \(task.due)").font(WidgetStyle.serif(.footnote))
                        .foregroundColor(WidgetStyle.ink))
                        .lineLimit(1)
                        .privacySensitive()
                }
            }
        }
    }

    /// The whole block is one link to Overdue. The header always carries the
    /// full count; the rows are a sample and "and 9 more" says exactly how
    /// much isn't shown.
    private func overdueBlock(_ day: WidgetDay, accent: String, limit: Int) -> some View {
        let sample = day.overdueSample.prefix(limit)
        return Link(destination: WidgetLinks.overdue) {
            VStack(alignment: .leading, spacing: 3) {
                OverdueLine(count: day.overdueCount, accent: accent, trailing: "›")
                ForEach(sample) { OverdueRow(item: $0) }
                let notShown = day.overdueCount - sample.count
                if notShown > 0 && !sample.isEmpty {
                    MoreLine(text: "and \(notShown) more")
                }
            }
        }
    }

    private func todayBlock(_ day: WidgetDay, limit: Int) -> some View {
        let minute = WidgetDayKey.minuteOfDay(entry.date)
        let remaining = day.remaining(at: entry.date)
        return VStack(alignment: .leading, spacing: 3) {
            Text(remaining.isEmpty ? "today" : "today · \(remaining.count) left")
                .font(WidgetStyle.label(.caption))
                .foregroundStyle(WidgetStyle.faintInk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            TodayRows(rows: remaining, minute: minute, limit: limit,
                      timeColumn: !typeSize.isAccessibilitySize)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.spokenSummary(dateLabel: WidgetStyle.longDay.string(from: entry.date),
                                              at: entry.date))
    }
}

// MARK: - Lock Screen

struct TodayRectangular: View {
    let entry: DianEntry

    var body: some View {
        switch entry.display {
        case .noSnapshot:
            Text("open dian once to start")
                .font(WidgetStyle.serif(.footnote))
        case .stale(let last, let savedAt, _):
            VStack(alignment: .leading, spacing: 1) {
                Text("\(last?.overdueCount ?? 0) overdue")
                    .font(WidgetStyle.label(.caption).weight(.bold))
                    .widgetAccentable()
                StaleLine(savedAt: savedAt)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .current(let day, _):
            let remaining = day.remaining(at: entry.date)
            let minute = WidgetDayKey.minuteOfDay(entry.date)
            VStack(alignment: .leading, spacing: 1) {
                // Counts are bold and never privacy-sensitive (D6).
                Text(day.lockLine(at: entry.date))
                    .font(WidgetStyle.label(.caption).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .widgetAccentable()
                ForEach(day.lockRows(at: entry.date)) { item in
                    HStack(spacing: 4) {
                        if let time = item.isNow(atMinute: minute) ? "now" : item.timeLabel {
                            Text(time).font(WidgetStyle.label(.caption2))
                        }
                        Text(item.title)
                            .font(WidgetStyle.serif(.footnote))
                            .lineLimit(1)
                            .privacySensitive()
                    }
                }
                if remaining.isEmpty {
                    Text("nothing left today").font(WidgetStyle.serif(.footnote))
                }
                ForEach(day.overdueFilling(limit: 2, used: remaining.count)) { item in
                    HStack(spacing: 4) {
                        Text(item.page).font(WidgetStyle.label(.caption2))
                        Text(item.title)
                            .font(WidgetStyle.serif(.footnote))
                            .lineLimit(1)
                            .privacySensitive()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TodayInline: View {
    let entry: DianEntry

    var body: some View {
        switch entry.display {
        case .noSnapshot:
            Text("open dian once")
        case .stale(let last, _, _):
            Text("\(last?.overdueCount ?? 0) overdue · open dian")
        case .current(let day, _):
            Text(day.lockLine(at: entry.date))
        }
    }
}
