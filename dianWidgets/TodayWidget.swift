//
//  TodayWidget.swift
//  dianWidgets
//
//  "What's still on today's page, and what's overdue." Every size carries
//  the overdue line, at zero too (D3), with the full count, never capped and
//  never redacted (D6). The rows are titles to read, not buttons: the tile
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
    var body: some View {
        Text("nothing left today")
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
    @Environment(\.dynamicTypeSize) private var typeSize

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
            let minute = WidgetDayKey.minuteOfDay(entry.date)
            let fit = WidgetDay.fit(day.remaining(at: entry.date),
                                    limit: WidgetRowBudget.rows(3, for: typeSize))
            VStack(alignment: .leading, spacing: 4) {
                header
                OverdueLine(count: day.overdueCount, accent: accent)
                    .padding(.bottom, 2)
                if fit.shown.isEmpty {
                    EmptyDayLine()
                } else {
                    ForEach(fit.shown) { ItemRow(item: $0, minute: minute) }
                }
                if fit.more > 0 { MoreLine(text: "+ \(fit.more) more") }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(day.spokenSummary(dateLabel: WidgetStyle.longDay.string(from: entry.date),
                                                  at: entry.date))
        }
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Text(WidgetStyle.longDay.string(from: entry.date))
                    .font(WidgetStyle.serif(.headline))
                    .foregroundStyle(WidgetStyle.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 8)
                CatchCorner()
                    .padding(.top, -6)
                    .padding(.trailing, -6)
            }
            .frame(height: 32)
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
            let minute = WidgetDayKey.minuteOfDay(entry.date)
            let remaining = day.remaining(at: entry.date)
            let fit = WidgetDay.fit(remaining, limit: WidgetRowBudget.rows(4, for: typeSize))
            // Only the overdue words open Overdue; "4 left today" is the tile's.
            HStack(spacing: 4) {
                Link(destination: WidgetLinks.overdue) {
                    OverdueLine(count: day.overdueCount, accent: accent)
                }
                Spacer(minLength: 4)
                if !remaining.isEmpty {
                    Text("\(remaining.count) left today")
                        .font(WidgetStyle.label(.caption))
                        .foregroundStyle(WidgetStyle.faintInk)
                        .lineLimit(1)
                }
            }
            Rectangle().fill(WidgetStyle.hairline).frame(height: 0.5)
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 4) {
                if fit.shown.isEmpty {
                    EmptyDayLine()
                } else {
                    ForEach(fit.shown) { ItemRow(item: $0, minute: minute, timeColumn: true) }
                }
                if fit.more > 0 { MoreLine(text: "+ \(fit.more) more") }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(day.spokenSummary(dateLabel: WidgetStyle.longDay.string(from: entry.date),
                                                  at: entry.date))
        }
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
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var content: some View {
        switch entry.display {
        case .noSnapshot:
            NoSnapshotView()
        case .stale(let last, let savedAt, let accent):
            Link(destination: WidgetLinks.overdue) {
                OverdueLine(count: last?.overdueCount ?? 0, accent: accent, trailing: "›")
            }
            Rectangle().fill(WidgetStyle.hairline).frame(height: 0.5)
            StaleLine(savedAt: savedAt)
        case .current(let day, let accent):
            overdueBlock(day, accent: accent)
            Rectangle().fill(WidgetStyle.hairline).frame(height: 0.5).padding(.vertical, 4)
            todayBlock(day)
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
    private func overdueBlock(_ day: WidgetDay, accent: String) -> some View {
        Link(destination: WidgetLinks.overdue) {
            VStack(alignment: .leading, spacing: 3) {
                OverdueLine(count: day.overdueCount, accent: accent, trailing: "›")
                ForEach(day.overdueSample.prefix(WidgetRowBudget.rows(3, for: typeSize))) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        WidgetGlyph(kind: .task)
                            .opacity(0.5)
                        Text(item.title)
                            .font(WidgetStyle.serif(.footnote))
                            .foregroundStyle(WidgetStyle.faintInk)
                            .lineLimit(1)
                            .privacySensitive()
                        Spacer(minLength: 6)
                        Text(item.page)
                            .font(WidgetStyle.label(.caption2))
                            .foregroundStyle(WidgetStyle.faintInk)
                            .lineLimit(1)
                    }
                }
                let notShown = day.overdueCount - min(day.overdueSample.count,
                                                      WidgetRowBudget.rows(3, for: typeSize))
                if notShown > 0 && !day.overdueSample.isEmpty {
                    MoreLine(text: "and \(notShown) more")
                }
            }
        }
    }

    @ViewBuilder
    private func todayBlock(_ day: WidgetDay) -> some View {
        let minute = WidgetDayKey.minuteOfDay(entry.date)
        let remaining = day.remaining(at: entry.date)
        let fit = WidgetDay.fit(remaining, limit: WidgetRowBudget.rows(6, for: typeSize))
        VStack(alignment: .leading, spacing: 3) {
            Text(remaining.isEmpty ? "today" : "today · \(remaining.count) left")
                .font(WidgetStyle.label(.caption))
                .foregroundStyle(WidgetStyle.faintInk)
            if fit.shown.isEmpty {
                EmptyDayLine()
            } else {
                ForEach(fit.shown) { ItemRow(item: $0, minute: minute, timeColumn: true) }
            }
            if fit.more > 0 { MoreLine(text: "+ \(fit.more) more") }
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
