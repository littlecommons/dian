//
//  DayLine.swift
//  dian
//
//  The calendar's day as one line: blocks for
//  what's timed, empty time folded into one row, overlaps joined, and where
//  the day is now. Pure, so the rules are harness-checked.
//

import Foundation

enum DayLine {
    static let midnight = 24 * 60
    /// Shorter breaths than this aren't worth a line of text.
    static let smallestGap = 15

    struct Span: Equatable {
        let id: String
        let start: Int
        let end: Int
    }

    enum Moment: Equatable {
        /// Not today: nothing is past or running.
        case plain
        case past
        case running(minutesLeft: Int)
        case ahead
    }

    /// How a block meets the one above it.
    enum Join: Equatable {
        /// Follows on, or stands alone.
        case none
        /// The first overlap of a run, which is the one that says so.
        case overlapNamed
        case overlap
    }

    enum Row: Equatable {
        case block(id: String, join: Join, moment: Moment)
        case gap(from: Int, to: Int)
        /// `untilNext` is nil when nothing timed is left today.
        case now(minute: Int, untilNext: Int?)
    }

    /// `now` is nil on any day but today. Inside a block there's no separate
    /// now row: the block says it's running.
    static func rows(for spans: [Span], now: Int?) -> [Row] {
        let ordered = spans.enumerated().sorted {
            ($0.element.start, $0.offset) < ($1.element.start, $1.offset)
        }.map(\.element)

        var rows: [Row] = []
        var reach: Int?
        var overlapping = false
        var nowPlaced = now == nil

        for span in ordered {
            let end = min(max(span.end, span.start), midnight)
            var join = Join.none

            if let reach, span.start < reach {
                join = overlapping ? .overlap : .overlapNamed
                overlapping = true
            } else {
                overlapping = false
                if let now, !nowPlaced, now < span.start, now >= reach ?? 0 {
                    rows.append(.now(minute: now, untilNext: span.start - now))
                    nowPlaced = true
                } else if let reach, span.start - reach >= smallestGap {
                    rows.append(.gap(from: reach, to: span.start))
                }
            }

            let moment = moment(start: span.start, end: end, now: now)
            if case .running = moment { nowPlaced = true }
            rows.append(.block(id: span.id, join: join, moment: moment))
            reach = max(reach ?? 0, end)
        }

        if let now, !nowPlaced { rows.append(.now(minute: now, untilNext: nil)) }
        return rows
    }

    private static func moment(start: Int, end: Int, now: Int?) -> Moment {
        guard let now else { return .plain }
        if end <= now { return .past }
        if start <= now { return .running(minutesLeft: end - now) }
        return .ahead
    }

    /// A block is as tall as the thing is long, between a height you can tap
    /// and one that doesn't push the evening off the screen.
    static func blockHeight(minutes: Int) -> Double {
        min(max(24 + Double(minutes) * 0.55, 44), 104)
    }

    /// Where a tap on open time starts a new entry: the time itself, or for
    /// "now" the next quarter hour, never past the last one of the day.
    static func addMinute(fromNow now: Int) -> Int {
        min((now + 14) / 15 * 15, midnight - 15)
    }

    /// "21:00–01:00": an end past midnight wraps instead of being cut.
    static func rangeLabel(start: Int, duration: Int) -> String {
        "\(DateKey.time(start))–\(DateKey.time((start + duration) % midnight))"
    }
}

/// The weeks the calendar draws. ISO weeks, as week pages are, so the strip
/// is always exactly the week whose page you're on.
enum CalendarWeeks {
    private static var iso: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar
    }

    static func week(of day: Date) -> [Date] {
        guard let start = iso.dateInterval(of: .weekOfYear, for: day)?.start else { return [] }
        return (0..<7).compactMap { iso.date(byAdding: .day, value: $0, to: start) }
    }

    /// Every week with a day in `day`'s month, whole.
    static func month(of day: Date) -> [[Date]] {
        guard let month = iso.dateInterval(of: .month, for: day) else { return [] }
        var weeks: [[Date]] = []
        var cursor = month.start
        // `end` is the next month's first instant, so it's excluded: asking
        // `contains` drew 1 January as a December day.
        while cursor < month.end {
            let week = week(of: cursor)
            guard let last = week.last,
                  let next = iso.date(byAdding: .day, value: 1, to: last) else { break }
            weeks.append(week)
            cursor = next
        }
        return weeks
    }

    static func isInMonth(_ day: Date, of month: Date) -> Bool {
        iso.isDate(day, equalTo: month, toGranularity: .month)
    }

    /// `day` and what's left of its week: what the line runs on through.
    static func restOfWeek(from day: Date) -> [Date] {
        let start = iso.startOfDay(for: day)
        return week(of: day).filter { $0 >= start }
    }

    /// The day to open a week or month on: the one you were on if it's in
    /// there, then today, then its first.
    static func landing(in days: [Date], from current: Date) -> Date {
        days.first { iso.isDate($0, inSameDayAs: current) }
            ?? days.first { iso.isDate($0, inSameDayAs: Date()) }
            ?? days.first ?? current
    }
}
