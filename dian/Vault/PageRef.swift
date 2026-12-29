//
//  PageRef.swift
//  dian
//
//  Every page in the vault has an address. A PageRef is that address: it maps
//  1:1 to a file on disk, and it's what a task means when it says "I live here".
//

import Foundation

struct PageRef: Hashable, Identifiable, Codable {
    enum Kind: String, Codable, CaseIterable {
        case day, week, month
        case project
        case area
        case note
        case inbox      // Quick Catch
    }

    var kind: Kind
    /// Day: "2026-07-28" · Week: "2026-W31" · Month: "2026-07"
    /// Project: the project id · Area: the area slug · Note: a relative path
    var key: String

    var id: String { raw }

    /// Stable string form, used as the dictionary key and stored in `to=`/`from=`.
    var raw: String { key.isEmpty ? kind.rawValue : "\(kind.rawValue)/\(key)" }

    init(kind: Kind, key: String) {
        self.kind = kind
        self.key = key
    }

    init?(raw: String) {
        let parts = raw.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = parts.first, let kind = Kind(rawValue: String(first)) else { return nil }
        self.kind = kind
        self.key = parts.count > 1 ? String(parts[1]) : ""
    }

    // MARK: Convenience constructors

    static func day(_ date: Date) -> PageRef { PageRef(kind: .day, key: DateKey.day(date)) }
    static func week(_ date: Date) -> PageRef { PageRef(kind: .week, key: DateKey.week(date)) }
    static func month(_ date: Date) -> PageRef { PageRef(kind: .month, key: DateKey.month(date)) }
    static func project(_ id: String) -> PageRef { PageRef(kind: .project, key: id) }
    static func area(_ slug: String) -> PageRef { PageRef(kind: .area, key: slug) }
    static func note(_ path: String) -> PageRef { PageRef(kind: .note, key: path) }
    static let inbox = PageRef(kind: .inbox, key: "")

    // MARK: Disk location

    /// Path relative to the vault root.
    var relativePath: String {
        switch kind {
        case .day:     return "daily/\(key).md"
        case .week:    return "weekly/\(key).md"
        case .month:   return "monthly/\(key).md"
        case .project: return "projects/\(key).md"
        case .area:    return "areas/\(key)/area.md"
        // An area's own notes keep their full path; everything else lives under notes/.
        case .note:    return key.hasPrefix("areas/") ? "\(key).md" : "notes/\(key).md"
        case .inbox:   return "inbox.md"
        }
    }

    // MARK: Calendar interpretation

    /// The date this page represents, if it's a time page.
    var anchorDate: Date? {
        switch kind {
        case .day:   return DateKey.date(fromDay: key)
        case .week:  return DateKey.date(fromWeek: key)
        case .month: return DateKey.date(fromMonth: key)
        default:     return nil
        }
    }

    /// The [start, end) span this page covers, for time pages.
    var interval: DateInterval? {
        guard let anchor = anchorDate else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        switch kind {
        case .day:
            let start = cal.startOfDay(for: anchor)
            return DateInterval(start: start, end: cal.date(byAdding: .day, value: 1, to: start)!)
        case .week:
            var iso = Calendar(identifier: .iso8601)
            iso.timeZone = .current
            return iso.dateInterval(of: .weekOfYear, for: anchor)
        case .month:
            return cal.dateInterval(of: .month, for: anchor)
        default:
            return nil
        }
    }

    func contains(_ date: Date) -> Bool {
        interval?.contains(date) ?? false
    }

    /// When work living on this page is owed. Placement *is* the due date:
    /// a task on Monday is due Monday, one on a week is due by the end of that
    /// week. Nothing sets a deadline by hand — you move it instead.
    /// Projects are resolved by the store, which knows their dates.
    var deadline: Date? {
        switch kind {
        case .day:
            return anchorDate.map { Calendar.current.startOfDay(for: $0) }
        case .week, .month:
            return interval.map { Calendar.current.startOfDay(for: $0.end.addingTimeInterval(-1)) }
        default:
            return nil
        }
    }

    /// Sections a page of this kind always has, in order.
    var standardSections: [String] {
        switch kind {
        case .day:     return ["Prelude", "Log", "Habits", "Reflection"]
        case .week:    return ["Prelude", "Tasks", "Habits", "Reflection"]
        case .month:   return ["Prelude", "Tasks", "Habits", "Reflection"]
        case .project: return ["Notes", "Subtasks"]
        case .area:    return ["Notes", "Tasks"]
        case .note:    return []
        case .inbox:   return ["Caught"]
        }
    }

    /// The section that holds this page's loose entries.
    var entrySection: String {
        switch kind {
        case .day:     return "Log"
        case .week:    return "Tasks"
        case .month:   return "Tasks"
        case .project: return "Subtasks"
        case .area:    return "Tasks"
        case .note:    return ""
        case .inbox:   return "Caught"
        }
    }

    // MARK: Display

    /// Human title for the page — long form, for navigation bars.
    var title: String {
        switch kind {
        case .day:
            guard let d = anchorDate else { return key }
            return d.formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased()
        case .week:
            guard let span = interval else { return key }
            let start = span.start
            let end = span.end.addingTimeInterval(-1)
            return "\(start.formatted(.dateTime.day().month(.abbreviated)).lowercased()) – \(end.formatted(.dateTime.day().month(.abbreviated)).lowercased())"
        case .month:
            guard let d = anchorDate else { return key }
            return d.formatted(.dateTime.month(.wide).year()).lowercased()
        case .project: return key
        case .area:    return key
        case .note:    return (key as NSString).lastPathComponent
        case .inbox:   return "quick catch"
        }
    }

    /// Short form, for dense rows and migration chips.
    var shortTitle: String {
        switch kind {
        case .day:
            guard let d = anchorDate else { return key }
            return d.formatted(.dateTime.day().month(.abbreviated)).lowercased()
        case .week:
            return "week \(key.components(separatedBy: "-W").last ?? key)"
        case .month:
            guard let d = anchorDate else { return key }
            return d.formatted(.dateTime.month(.abbreviated).year()).lowercased()
        default: return title
        }
    }

    var symbolName: String {
        switch kind {
        case .day:     return "sun.max"
        case .week:    return "calendar.day.timeline.left"
        case .month:   return "calendar"
        case .project: return "flag"
        case .area:    return "square.grid.2x2"
        case .note:    return "doc.text"
        case .inbox:   return "tray"
        }
    }
}
