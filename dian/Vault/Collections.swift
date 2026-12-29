//
//  Collections.swift
//  dian
//
//  The named things that aren't time pages: long tasks (temp projects),
//  habits, areas, notes, and the Index itself.
//

import Foundation

// MARK: - Long task / temp project

enum LongTaskState: String, Codable, CaseIterable, Identifiable {
    case pending, doing, done

    var id: String { rawValue }
    var label: String { rawValue }

    var symbolName: String {
        switch self {
        case .pending: return "circle"
        case .doing:   return "circle.lefthalf.filled"
        case .done:    return "checkmark.circle.fill"
        }
    }
}

/// A piece of work with a start and an end and subtasks inside it.
/// Subtasks are ordinary `Entry` values carrying `projectId` — which means a
/// subtask can be *placed* onto a Tuesday and still belong to its project.
struct LongTask: Identifiable, Hashable {
    var id: String
    var title: String = ""
    var notes: String = ""
    var start: Date?
    var due: Date?
    var importance: Int?
    var flexibility: Int?
    var state: LongTaskState = .pending
    /// Projects written before explicit states existed keep their old rule:
    /// all ordinary subtasks done means the project is done. The first explicit
    /// state change retires that compatibility behavior.
    var usesLegacyCompletion: Bool = false
    var isArchived: Bool = false
    var areaId: String?
    /// Another long task may own this one as a genuine nested project.
    var parentId: String?
    var created: Date = Date()

    init(id: String = Entry.newID(), title: String = "") {
        self.id = id
        self.title = title
    }

    var ref: PageRef { .project(id) }

    /// Long tasks surface on a month page when they start in that month, or
    /// when they started earlier and still aren't finished.
    func appears(in interval: DateInterval, isComplete: Bool) -> Bool {
        guard !isArchived else { return false }
        // Foundation's DateInterval.contains includes its end, while our page
        // intervals are documented as [start, end). Without this explicit
        // check, a project beginning tomorrow also appears on today.
        func isInside(_ date: Date) -> Bool {
            date >= interval.start && date < interval.end
        }

        if let start, isInside(start) { return true }
        if let start, start < interval.start, !isComplete {
            // Still running, including when it is behind schedule. Hiding a
            // project the morning after its due date made overdue work vanish.
            return true
        }
        if let due, isInside(due) { return true }
        return false
    }

    var spanLabel: String {
        switch (start, due) {
        case let (s?, d?):
            return "\(s.formatted(.dateTime.day().month(.abbreviated)).lowercased()) → \(d.formatted(.dateTime.day().month(.abbreviated)).lowercased())"
        case let (s?, nil):
            return "from \(s.formatted(.dateTime.day().month(.abbreviated)).lowercased())"
        case let (nil, d?):
            return "by \(d.formatted(.dateTime.day().month(.abbreviated)).lowercased())"
        case (nil, nil):
            return "no dates"
        }
    }

    /// How much of the schedule has elapsed, 0...1.
    var elapsedFraction: Double {
        guard let start, let due else { return 0 }
        let total = due.timeIntervalSince(start)
        guard total > 0 else { return 1 }
        return min(max(Date().timeIntervalSince(start) / total, 0), 1)
    }

    func document() -> MarkdownDocument {
        var doc = MarkdownDocument()
        doc.set("type", "project")
        doc.set("id", id)
        doc.set("title", title)
        doc.set("start", day: start)
        doc.set("due", day: due)
        doc.set("importance", int: importance)
        doc.set("flexibility", int: flexibility)
        if !usesLegacyCompletion { doc.set("status", state.rawValue) }
        doc.set("archived", bool: isArchived)
        if let areaId { doc.set("area", areaId) }
        if let parentId { doc.set("parent", parentId) }
        doc.set("created", day: created)
        doc.ensureSections(["Notes", "Subtasks"])
        doc.setBody(notes, of: "Notes")
        return doc
    }

    init?(document doc: MarkdownDocument, fallbackID: String) {
        guard doc["type"] == "project" else { return nil }
        self.id = doc["id"] ?? fallbackID
        self.title = doc["title"] ?? ""
        self.notes = doc.body(of: "Notes")
        self.start = doc.date("start")
        self.due = doc.date("due")
        self.importance = doc.int("importance")
        self.flexibility = doc.int("flexibility")
        if let rawState = doc["status"], let state = LongTaskState(rawValue: rawState) {
            self.state = state
            self.usesLegacyCompletion = false
        } else {
            // Existing projects were considered active until their ordinary
            // subtasks were all checked. Preserve that meaning on upgrade.
            self.state = .doing
            self.usesLegacyCompletion = true
        }
        self.isArchived = doc.bool("archived")
        self.areaId = doc["area"]
        self.parentId = doc["parent"]
        self.created = doc.date("created") ?? Date()
    }
}

// MARK: - Habits

/// Habits are the *rhythm* half of dian; recurring tasks are the *appointment*
/// half. The line between them is drawn deliberately:
///
///   · A habit is daily or weekly, and measures volume — how many times, or
///     how long. "Read 30 minutes a day." "See family 5 hours a week."
///   · A recurring task is weekly-or-rarer and names occasions. It can't be
///     daily (that's a habit), and a weekly one must name two or more days
///     (a single weekly occasion is a weekly habit with a day on it).
///
/// Without that rule the two features overlapped and it was never clear which
/// to reach for. See `RecurringTemplate.validationProblem`.
enum HabitCadence: String, Codable, CaseIterable, Identifiable {
    case daily, weekly
    /// Kept only so vaults written before habits were restricted still load
    /// with their original meaning. Never offered when creating one.
    case monthly

    var id: String { rawValue }
    var label: String { rawValue.lowercased() }

    /// What you can actually choose. Monthly rhythms are recurring tasks now.
    static var selectable: [HabitCadence] { [.daily, .weekly] }

    var isLegacy: Bool { self == .monthly }

    /// Which page kind logs this habit.
    var pageKind: PageRef.Kind {
        switch self {
        case .daily:   return .day
        case .weekly:  return .week
        case .monthly: return .month
        }
    }

    var periodWord: String {
        switch self {
        case .daily:   return "day"
        case .weekly:  return "week"
        case .monthly: return "month"
        }
    }

    var blurb: String {
        switch self {
        case .daily:   return "every day"
        case .weekly:  return "across the week"
        case .monthly: return "every month (legacy — use a recurring task)"
        }
    }
}

/// Two ways to hold yourself to something: how *often*, or how *long*.
enum HabitMetric: String, Codable, CaseIterable, Identifiable {
    case count   // "3 times"
    case time    // "30 minutes" — need not be contiguous

    var id: String { rawValue }
    var label: String { self == .count ? "occurrences" : "time" }
    var unitLabel: String { self == .count ? "times" : "minutes" }
}

/// A planned placement for a habit.
///
/// For an occurrence habit, one slot is one of the occurrences — "the second of
/// my three daily walks, at 18:00". For a time habit, a slot is a *chunk* of
/// the total — "20 minutes of the hour, here" — so an hour of reading can be
/// split across the day without pretending it happens in one sitting.
///
/// Slots are optional. A habit with none is pure volume and stays off the
/// calendar; that's still the right shape for most habits.
struct HabitSlot: Identifiable, Hashable {
    var id: String
    /// Weekly habits only: 1 = Sunday … 7 = Saturday.
    var weekday: Int?
    /// Minutes since midnight.
    var startMinute: Int?
    /// Time habits only: how much of the total this chunk is worth.
    var minutes: Int?

    init(id: String = Entry.newID(), weekday: Int? = nil,
         startMinute: Int? = nil, minutes: Int? = nil) {
        self.id = id
        self.weekday = weekday
        self.startMinute = startMinute
        self.minutes = minutes
    }

    /// Does this slot belong on the given day?
    func falls(on date: Date, cadence: HabitCadence) -> Bool {
        guard cadence == .weekly, let weekday else { return cadence == .daily }
        return Calendar.current.component(.weekday, from: date) == weekday
    }

    var timeLabel: String? {
        startMinute.map { DateKey.time($0) }
    }

    // MARK: Codec — "weekday.start.minutes", with "-" for absent

    func encoded() -> String {
        let parts = [
            weekday.map(String.init) ?? "-",
            startMinute.map(String.init) ?? "-",
            minutes.map(String.init) ?? "-",
            id
        ]
        return parts.joined(separator: ".")
    }

    init?(encoded: String) {
        let parts = encoded.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4 else { return nil }
        self.weekday = Int(parts[0])
        self.startMinute = Int(parts[1])
        self.minutes = Int(parts[2])
        self.id = parts[3].isEmpty ? Entry.newID() : parts[3]
    }
}

struct Habit: Identifiable, Hashable {
    var id: String
    var name: String = ""
    var cadence: HabitCadence = .daily
    var metric: HabitMetric = .count
    /// Occurrences, or minutes, depending on `metric`.
    var target: Int = 1
    /// Planned placements. Empty means "whenever" — the usual case.
    var slots: [HabitSlot] = []
    var areaId: String?
    var isArchived: Bool = false

    init(id: String = Entry.newID(), name: String = "") {
        self.id = id
        self.name = name
    }

    func targetLabel() -> String {
        switch metric {
        case .count: return target == 1 ? "once" : "\(target)×"
        case .time:  return Self.durationLabel(minutes: target)
        }
    }

    static func durationLabel(minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    func progressLabel(_ value: Int) -> String {
        switch metric {
        case .count: return "\(value)/\(target)"
        case .time:  return "\(Self.durationLabel(minutes: value)) / \(Self.durationLabel(minutes: target))"
        }
    }

    /// What one slot is worth when it's ticked off.
    func worth(of slot: HabitSlot) -> Int {
        switch metric {
        case .count: return 1
        case .time:  return slot.minutes ?? 0
        }
    }

    /// Minutes already committed to slots — a time habit shouldn't be able to
    /// plan more than its own target.
    var plannedMinutes: Int {
        slots.reduce(0) { $0 + ($1.minutes ?? 0) }
    }

    var unplannedMinutes: Int { max(0, target - plannedMinutes) }

    /// Slots landing on a particular day.
    func slots(on date: Date) -> [HabitSlot] {
        slots.filter { $0.falls(on: date, cadence: cadence) }
            .sorted { ($0.startMinute ?? 1440) < ($1.startMinute ?? 1440) }
    }

    // MARK: Line codec (habits.md)

    func encode() -> String {
        var meta = ["id=\(id)", "cadence=\(cadence.rawValue)",
                    "metric=\(metric.rawValue)", "target=\(target)"]
        if !slots.isEmpty {
            meta.append("slots=" + slots.map { $0.encoded() }.joined(separator: ";"))
        }
        if let areaId { meta.append("area=\(areaId)") }
        if isArchived { meta.append("archived=true") }
        return "- \(name.isEmpty ? "(unnamed)" : name) <!--dian.habit \(meta.joined(separator: " "))-->"
    }

    init?(line: String) {
        var work = line.trimmingCharacters(in: .whitespaces)
        guard work.hasPrefix("- ") else { return nil }
        work = String(work.dropFirst(2))

        var meta: [String: String] = [:]
        guard let openRange = work.range(of: "<!--dian.habit "),
              let closeRange = work.range(of: "-->", range: openRange.upperBound..<work.endIndex)
        else { return nil }

        for pair in work[openRange.upperBound..<closeRange.lowerBound].split(separator: " ") {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            meta[String(pair[pair.startIndex..<eq])] = String(pair[pair.index(after: eq)...])
        }

        self.id = meta["id"] ?? Entry.newID()
        self.name = String(work[work.startIndex..<openRange.lowerBound])
            .trimmingCharacters(in: .whitespaces)
        self.cadence = meta["cadence"].flatMap(HabitCadence.init(rawValue:)) ?? .daily
        self.metric = meta["metric"].flatMap(HabitMetric.init(rawValue:)) ?? .count
        self.target = meta["target"].flatMap(Int.init) ?? 1
        self.slots = (meta["slots"] ?? "")
            .split(separator: ";")
            .compactMap { HabitSlot(encoded: String($0)) }
        self.areaId = meta["area"]
        self.isArchived = meta["archived"] == "true"
    }
}

/// A habit's progress on one page (one day, one week, or one month).
///
/// `value` is the running total; `doneSlots` records which planned placements
/// have been ticked, so a half-planned habit can track both at once.
struct HabitLog: Identifiable, Hashable {
    var habitId: String
    var value: Int = 0
    var doneSlots: Set<String> = []

    /// This period's own arrangement of the habit, which overrides the habit's
    /// general slots without touching them. Shifting tonight's run to 19:00
    /// shouldn't rewrite what "usually" means — so the day owns a copy.
    ///
    /// `ownsPlan` has to be separate from `plan.isEmpty`: clearing every slot
    /// for one day is a real state ("not today"), and without the flag it
    /// would silently fall back to the general plan.
    var ownsPlan: Bool = false
    var plan: [HabitSlot] = []

    var id: String { habitId }

    func encode(target: Int) -> String {
        let done = value >= target
        var meta = ["habit=\(habitId)", "value=\(value)"]
        if !doneSlots.isEmpty {
            meta.append("slots=" + doneSlots.sorted().joined(separator: ","))
        }
        if ownsPlan {
            meta.append("own=true")
            if !plan.isEmpty {
                meta.append("plan=" + plan.map { $0.encoded() }.joined(separator: ";"))
            }
        }
        return "- [\(done ? "x" : " ")] <!--dian.hlog \(meta.joined(separator: " "))-->"
    }

    init(habitId: String, value: Int = 0, doneSlots: Set<String> = []) {
        self.habitId = habitId
        self.value = value
        self.doneSlots = doneSlots
    }

    init?(line: String) {
        let work = line.trimmingCharacters(in: .whitespaces)
        guard let openRange = work.range(of: "<!--dian.hlog "),
              let closeRange = work.range(of: "-->", range: openRange.upperBound..<work.endIndex)
        else { return nil }

        var meta: [String: String] = [:]
        for pair in work[openRange.upperBound..<closeRange.lowerBound].split(separator: " ") {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            meta[String(pair[pair.startIndex..<eq])] = String(pair[pair.index(after: eq)...])
        }
        guard let habitId = meta["habit"] else { return nil }
        self.habitId = habitId
        self.value = meta["value"].flatMap(Int.init) ?? 0
        self.doneSlots = Set((meta["slots"] ?? "").split(separator: ",").map(String.init))
        self.ownsPlan = meta["own"] == "true"
        self.plan = (meta["plan"] ?? "")
            .split(separator: ";")
            .compactMap { HabitSlot(encoded: String($0)) }
    }
}

// MARK: - Areas

/// A sub-section of the journal with its own calendar, tasks, long tasks and
/// notes — each of which can either surface in the main app or stay private
/// to the area.
struct Area: Identifiable, Hashable {
    var id: String
    var name: String = ""
    var slug: String = ""
    var accent: String = AccentChoice.crimson.rawValue
    var symbolName: String = "square.grid.2x2"

    // Per-feature visibility in the main journal. Each is independent.
    var showsCalendar: Bool = true
    var showsQuickTasks: Bool = true
    var showsLongTasks: Bool = true
    var showsNotes: Bool = false

    init(id: String = Entry.newID(), name: String = "") {
        self.id = id
        self.name = name
        self.slug = Area.makeSlug(name)
    }

    var ref: PageRef { .area(slug) }
    var notesFolder: String { "areas/\(slug)/notes" }

    var accentColor: AccentChoice { AccentChoice(rawValue: accent) ?? .crimson }

    static func makeSlug(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let base = name.lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .unicodeScalars
            .filter { allowed.contains($0) }
            .map(String.init)
            .joined()
        return base.isEmpty ? "area-\(Int.random(in: 1000...9999))" : base
    }

    func document() -> MarkdownDocument {
        var doc = MarkdownDocument()
        doc.set("type", "area")
        doc.set("id", id)
        doc.set("name", name)
        doc.set("slug", slug)
        doc.set("accent", accent)
        doc.set("symbol", symbolName)
        doc.set("showsCalendar", bool: showsCalendar)
        doc.set("showsQuickTasks", bool: showsQuickTasks)
        doc.set("showsLongTasks", bool: showsLongTasks)
        doc.set("showsNotes", bool: showsNotes)
        doc.ensureSections(["Notes", "Tasks"])
        return doc
    }

    init?(document doc: MarkdownDocument, fallbackSlug: String) {
        guard doc["type"] == "area" else { return nil }
        self.id = doc["id"] ?? Entry.newID()
        self.name = doc["name"] ?? fallbackSlug
        self.slug = doc["slug"] ?? fallbackSlug
        self.accent = doc["accent"] ?? AccentChoice.crimson.rawValue
        self.symbolName = doc["symbol"] ?? "square.grid.2x2"
        self.showsCalendar = doc.bool("showsCalendar", default: true)
        self.showsQuickTasks = doc.bool("showsQuickTasks", default: true)
        self.showsLongTasks = doc.bool("showsLongTasks", default: true)
        self.showsNotes = doc.bool("showsNotes", default: false)
    }
}

// MARK: - Notes

/// A markdown note. Folders are literal folders under `notes/`.
struct NoteDoc: Identifiable, Hashable {
    /// Path relative to `notes/`, without the `.md` extension. May be nested.
    var path: String
    var title: String = ""
    var body: String = ""
    var created: Date = Date()
    var modified: Date = Date()
    var isPinned = false
    /// Locked in its own right, independent of any folder it sits in. Lives in
    /// the note's frontmatter so it survives a move, a rename, or an export.
    var isLocked: Bool = false
    /// Deleted notes stay as ordinary Markdown in Dian's private trash for 30
    /// days. The original path makes restore independent of the trash filename.
    var trashedAt: Date?
    var originalPath: String?

    var id: String { path }
    var ref: PageRef { .note(path) }

    var folder: String {
        let parts = path.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: "/") : ""
    }

    var name: String { String(path.split(separator: "/").last ?? "") }

    /// Finder/Obsidian-style ordering: numeric runs compare as numbers, so
    /// 2, 19, 110 stays in human order instead of 110 sorting before 19.
    nonisolated static func naturalOrder(_ lhs: NoteDoc, _ rhs: NoteDoc) -> Bool {
        let titleOrder = lhs.title.localizedStandardCompare(rhs.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
    }

    init(path: String, title: String = "") {
        self.path = path
        self.title = title.isEmpty ? String(path.split(separator: "/").last ?? "note") : title
    }

    /// `[[wiki links]]` found in the body.
    var outboundLinks: [String] {
        var links: [String] = []
        var scan = Substring(body)
        while let open = scan.range(of: "[["),
              let close = scan.range(of: "]]", range: open.upperBound..<scan.endIndex) {
            let target = String(scan[open.upperBound..<close.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            if !target.isEmpty { links.append(target) }
            scan = scan[close.upperBound...]
        }
        return links
    }

    func document() -> MarkdownDocument {
        var doc = MarkdownDocument()
        doc.set("type", "note")
        doc.set("title", title)
        doc.set("created", day: created)
        doc.set("modified", day: modified)
        doc.set("createdAt", ISO8601DateFormatter().string(from: created))
        doc.set("modifiedAt", ISO8601DateFormatter().string(from: modified))
        if isPinned { doc.set("pinned", bool: true) }
        if isLocked { doc.set("locked", bool: true) }
        if let trashedAt {
            doc.set("trashedAt", ISO8601DateFormatter().string(from: trashedAt))
        }
        if let originalPath { doc.set("originalPath", originalPath) }
        doc.sections = [MarkdownDocument.Section(heading: "", body: body)]
        return doc
    }

    init?(document doc: MarkdownDocument, path: String) {
        guard doc["type"] == "note" else { return nil }
        self.path = path
        self.title = doc["title"] ?? String(path.split(separator: "/").last ?? "note")
        // A note body is free-form Markdown. The shared parser separates `##`
        // headings for journal pages, so put them back here instead of losing
        // everything after the preamble when a note is reloaded.
        self.body = doc.sections.map { section in
            guard !section.heading.isEmpty else { return section.body }
            let heading = "## \(section.heading)"
            return section.body.isEmpty ? heading : "\(heading)\n\n\(section.body)"
        }
        .filter { !$0.isEmpty }
        .joined(separator: "\n\n")
        self.created = doc["createdAt"].flatMap { ISO8601DateFormatter().date(from: $0) } ?? doc.date("created") ?? Date()
        self.modified = doc["modifiedAt"].flatMap { ISO8601DateFormatter().date(from: $0) } ?? doc.date("modified") ?? Date()
        self.isPinned = doc.bool("pinned")
        self.isLocked = doc.bool("locked")
        self.trashedAt = doc["trashedAt"].flatMap { ISO8601DateFormatter().date(from: $0) }
        self.originalPath = doc["originalPath"]
    }
}

// MARK: - Index

/// One row of the Index. Built-in rows are fixed destinations; `.link` rows are
/// user-added shortcuts to a note or a notes folder.
struct IndexRow: Identifiable, Hashable {
    enum Destination: Hashable {
        case monthlyLog
        case futureLog
        case projects
        case quickCatch
        case areas
        case notes
        case history
        case habits
        case recurring
        case search
        case overdue
        case note(String)          // path under notes/
        case folder(String)        // folder under notes/
        case area(String)          // area slug
    }

    var id: String = Entry.newID()
    var title: String
    var destination: Destination
    /// Built-ins can be hidden but not deleted.
    var isBuiltIn: Bool = false
    var isHidden: Bool = false

    var symbolName: String {
        switch destination {
        case .monthlyLog: return "calendar"
        case .futureLog:  return "calendar.badge.clock"
        case .projects:   return "flag"
        case .quickCatch: return "tray"
        case .areas:      return "square.grid.2x2"
        case .notes:      return "doc.text"
        case .history:    return "clock.arrow.circlepath"
        case .habits:     return "repeat"
        case .recurring:  return "repeat.circle"
        case .overdue:    return "exclamationmark.arrow.circlepath"
        case .search:     return "magnifyingglass"
        case .note:       return "doc"
        case .folder:     return "folder"
        case .area:       return "square.grid.2x2"
        }
    }

    var subtitle: String {
        switch destination {
        case .monthlyLog: return "this month, and the ones behind it"
        case .futureLog:  return "the months ahead, at a glance"
        case .projects:   return "what you're working through"
        case .quickCatch: return "catch it before it's gone"
        case .areas:      return "your own sub-sections"
        case .notes:      return "folders, links, plain markdown"
        case .history:    return "one sentence a day"
        case .habits:     return "daily, weekly, monthly"
        case .recurring:  return "things that come back"
        case .overdue:    return "what you still owe"
        case .search:     return "find anything in the journal"
        case .note(let p):   return p
        case .folder(let p): return p + "/"
        case .area(let s):   return s
        }
    }

    // MARK: Codec

    func encode() -> String {
        var meta = ["id=\(id)"]
        switch destination {
        case .monthlyLog: meta.append("kind=monthly")
        case .futureLog:  meta.append("kind=future")
        case .projects:   meta.append("kind=projects")
        case .quickCatch: meta.append("kind=quickcatch")
        case .areas:      meta.append("kind=areas")
        case .notes:      meta.append("kind=notes")
        case .history:    meta.append("kind=history")
        case .habits:     meta.append("kind=habits")
        case .recurring:  meta.append("kind=recurring")
        case .overdue:    meta.append("kind=overdue")
        case .search:     meta.append("kind=search")
        case .note(let p):   meta.append("kind=note"); meta.append("target=\(p.replacingOccurrences(of: " ", with: "%20"))")
        case .folder(let p): meta.append("kind=folder"); meta.append("target=\(p.replacingOccurrences(of: " ", with: "%20"))")
        case .area(let s):   meta.append("kind=area"); meta.append("target=\(s)")
        }
        if isBuiltIn { meta.append("builtin=true") }
        if isHidden { meta.append("hidden=true") }
        return "- \(title) <!--dian.index \(meta.joined(separator: " "))-->"
    }

    init(title: String, destination: Destination, isBuiltIn: Bool = false, isHidden: Bool = false) {
        self.title = title
        self.destination = destination
        self.isBuiltIn = isBuiltIn
        self.isHidden = isHidden
    }

    init?(line: String) {
        var work = line.trimmingCharacters(in: .whitespaces)
        guard work.hasPrefix("- ") else { return nil }
        work = String(work.dropFirst(2))

        guard let openRange = work.range(of: "<!--dian.index "),
              let closeRange = work.range(of: "-->", range: openRange.upperBound..<work.endIndex)
        else { return nil }

        var meta: [String: String] = [:]
        for pair in work[openRange.upperBound..<closeRange.lowerBound].split(separator: " ") {
            guard let eq = pair.firstIndex(of: "=") else { continue }
            meta[String(pair[pair.startIndex..<eq])] = String(pair[pair.index(after: eq)...])
                .replacingOccurrences(of: "%20", with: " ")
        }

        let target = meta["target"] ?? ""
        switch meta["kind"] {
        case "monthly":    destination = .monthlyLog
        case "future":     destination = .futureLog
        case "projects":   destination = .projects
        case "quickcatch": destination = .quickCatch
        case "areas":      destination = .areas
        case "notes":      destination = .notes
        case "history":    destination = .history
        case "habits":     destination = .habits
        case "recurring":  destination = .recurring
        case "overdue":    destination = .overdue
        case "search":     destination = .search
        case "note":       destination = .note(target)
        case "folder":     destination = .folder(target)
        case "area":       destination = .area(target)
        default: return nil
        }

        self.id = meta["id"] ?? Entry.newID()
        self.title = String(work[work.startIndex..<openRange.lowerBound])
            .trimmingCharacters(in: .whitespaces)
        self.isBuiltIn = meta["builtin"] == "true"
        self.isHidden = meta["hidden"] == "true"
        // The old default title; a title the user chose is left alone.
        if isBuiltIn, destination == .projects, title == "Projects & Long Tasks" {
            self.title = "Projects"
        }
    }

    /// What the Index shows. dian's own names read in lowercase like the rest
    /// of the app; index.md keeps them as they were, and a title the user
    /// chose is shown exactly as written.
    var displayTitle: String {
        isBuiltIn && Self.defaults.contains { $0.destination == destination && $0.title == title }
            ? title.lowercased() : title
    }

    /// The Index every new vault starts with.
    static var defaults: [IndexRow] {
        [
            IndexRow(title: "Monthly Log", destination: .monthlyLog, isBuiltIn: true),
            IndexRow(title: "Future Log", destination: .futureLog, isBuiltIn: true),
            IndexRow(title: "Projects", destination: .projects, isBuiltIn: true),
            IndexRow(title: "Quick Catch", destination: .quickCatch, isBuiltIn: true),
            IndexRow(title: "Areas", destination: .areas, isBuiltIn: true),
            IndexRow(title: "Notes", destination: .notes, isBuiltIn: true),
            IndexRow(title: "History", destination: .history, isBuiltIn: true),
            IndexRow(title: "Habits", destination: .habits, isBuiltIn: true),
            IndexRow(title: "Recurring", destination: .recurring, isBuiltIn: true),
            IndexRow(title: "Search", destination: .search, isBuiltIn: true),
            IndexRow(title: "Overdue", destination: .overdue, isBuiltIn: true)
        ]
    }
}
