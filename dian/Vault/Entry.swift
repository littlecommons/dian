//
//  Entry.swift
//  dian
//
//  Rapid logging, per the Bullet Journal method. An Entry is one bullet:
//  a task, an event, or a note. Its state is carried by the bullet glyph —
//
//      - [ ] Do homework                 ·  open task
//      - [x] Do homework                 ·  complete
//      - [>] Do homework                 ·  migrated (moved to another page)
//      - [<] Do homework                 ·  scheduled (moved into the future log)
//      - [-] ~~Do homework~~             ·  struck as irrelevant
//      - ○ Dentist appointment           ·  event
//      - — Idea about the vault format   ·  note
//
//  Structured data rides along in a trailing HTML comment, which is invisible
//  in any markdown reader but survives a round trip intact.
//

import Foundation

// MARK: - Kind / state / signifiers

enum EntryKind: String, Codable, CaseIterable, Identifiable {
    case task, event, note
    var id: String { rawValue }
    var label: String { rawValue.lowercased() }

    /// The glyph shown in the app (not necessarily the on-disk marker).
    var symbolName: String {
        switch self {
        case .task:  return "circle.fill"
        case .event: return "circle"
        case .note:  return "minus"
        }
    }

    mutating func cycle() {
        switch self {
        case .task:  self = .event
        case .event: self = .note
        case .note:  self = .task
        }
    }
}

enum EntryState: String, Codable, CaseIterable {
    case open
    case done
    case migrated     // >  moved to another collection
    case scheduled    // <  moved into the future log
    case irrelevant   //    struck through

    /// The character inside the checkbox on disk.
    var marker: Character {
        switch self {
        case .open:       return " "
        case .done:       return "x"
        case .migrated:   return ">"
        case .scheduled:  return "<"
        case .irrelevant: return "-"
        }
    }

    init(marker: Character) {
        switch marker {
        case "x", "X": self = .done
        case ">":      self = .migrated
        case "<":      self = .scheduled
        case "-", "~": self = .irrelevant
        default:       self = .open
        }
    }

    /// True when this entry has left the page — it's a tombstone, not live work.
    var isResolved: Bool { self != .open }

    /// True when the entry still counts as outstanding work.
    var isOutstanding: Bool { self == .open }

    var symbolName: String {
        switch self {
        case .open:       return "circle"
        case .done:       return "xmark"
        case .migrated:   return "chevron.right"
        case .scheduled:  return "chevron.left"
        case .irrelevant: return "minus"
        }
    }

    var label: String {
        switch self {
        case .open:       return "open"
        case .done:       return "complete"
        case .migrated:   return "migrated"
        case .scheduled:  return "scheduled"
        case .irrelevant: return "struck"
        }
    }
}

/// BuJo signifiers — drawn to the *left* of the bullet, modifying it.
enum Signifier: String, Codable, CaseIterable, Identifiable {
    case priority      // *
    case inspiration   // !
    case explore       // 👁

    var id: String { rawValue }

    var glyph: String {
        switch self {
        case .priority:    return "*"
        case .inspiration: return "!"
        case .explore:     return "◉"
        }
    }

    var symbolName: String {
        switch self {
        case .priority:    return "asterisk"
        case .inspiration: return "exclamationmark"
        case .explore:     return "eye"
        }
    }

    var label: String {
        switch self {
        case .priority:    return "priority"
        case .inspiration: return "inspiration"
        case .explore:     return "explore"
        }
    }
}

// MARK: - Entry

struct Entry: Identifiable, Hashable {
    var id: String
    var kind: EntryKind = .task
    var state: EntryState = .open
    var title: String = ""
    /// Free-text description. A migration only carries what is written anew;
    /// that can also add a description when the original had none.
    var detail: String = ""
    var signifiers: Set<Signifier> = []

    /// 1...10, nil when unrated.
    var importance: Int?
    var flexibility: Int?

    /// Derived from wherever the entry lives — never set by hand. The store
    /// rewrites it on every placement, so it can't drift from the page.
    var due: Date?
    /// The first day of an optional task work window. The task still lives on
    /// the page that owns its final deadline; this controls when it begins
    /// visiting Today/Open tasks before that deadline.
    var notBefore: Date?
    /// Explicitly visits Open tasks before its deadline. Normal tasks stay on
    /// their chosen page; old broad tasks are upgraded by the decoder.
    var isOpenTask: Bool = false
    /// The day the work was actually finished, independent of its placement.
    var completedOn: Date?

    /// Events: the day they fall on. Tasks on a day page inherit that day.
    var date: Date?
    /// Minutes since midnight. Tasks may have one too — that's the day
    /// calendar. Giving a task an hour is scheduling, not migrating: it stays
    /// on the same page either way.
    var startMinute: Int?
    var durationMinutes: Int?
    /// nil inherits the global timed-notification lead; -1 disables this
    /// entry; any non-negative value is an entry-specific lead in minutes.
    var notificationLeadMinutes: Int?
    /// nil inherits the global "at time" choice.
    var notificationAtTime: Bool?
    /// A deliberately exceptional, task-only phone alarm. Its day comes from
    /// the task's day page; this is the independent clock time that rings.
    /// Unlike notifications there is no inherited or global alarm setting.
    var alarmMinute: Int?

    /// Backlinks. A subtask keeps `projectId` when it's placed onto a day.
    var projectId: String?
    var areaId: String?

    /// Migration trail. A migrated entry is a tombstone: it points at the copy
    /// the user rewrote by hand, which is the one that's actually live.
    var migratedTo: PageRef?
    var migratedToId: String?
    var migratedFrom: PageRef?

    /// EventKit identifier for items mirrored from Apple Calendar / Reminders.
    var externalId: String?

    /// The recurring template this was written out from, if any.
    var recurringId: String?

    var created: Date?

    /// Where this entry currently lives. Set by the store on load; not serialised
    /// (the containing file *is* the answer).
    var home: PageRef = .inbox

    init(id: String = Entry.newID(), kind: EntryKind = .task, title: String = "") {
        self.id = id
        self.kind = kind
        self.title = title
        self.created = Date()
    }

    /// Keep an explicitly enabled alarm attached to the task when its
    /// day-calendar time is edited in place. A deliberately earlier alarm
    /// keeps the same lead. This never creates an alarm for a silent task.
    mutating func moveAlarmWithTaskTime(from oldMinute: Int?, to newMinute: Int?) {
        guard kind == .task, let alarmMinute, let newMinute else { return }
        let shifted = oldMinute.map { alarmMinute + newMinute - $0 } ?? newMinute
        self.alarmMinute = min(max(shifted, 0), 24 * 60 - 1)
    }

    static func newID() -> String {
        // Short, sortable-ish, collision-resistant enough for a personal vault.
        let stamp = String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
        let salt = String(UInt32.random(in: 0..<1_679_616), radix: 36)
        return "\(stamp)\(String(repeating: "0", count: max(0, 4 - salt.count)))\(salt)"
    }

    // MARK: Derived

    var isAllDay: Bool { startMinute == nil }

    /// Came in from Apple Calendar or Reminders. Once transcribed it's an
    /// ordinary dian entry; the id is kept only so it isn't offered twice.
    var isExternal: Bool { externalId != nil }

    /// Has a place on the day calendar.
    var isTimed: Bool { startMinute != nil }

    /// Where it sits on the timeline, and for how long.
    var timeSpan: (start: Int, end: Int)? {
        guard let startMinute else { return nil }
        return (startMinute, min(startMinute + (durationMinutes ?? 30), 24 * 60))
    }

    var isOverdue: Bool {
        guard let due, state == .open else { return false }
        return Calendar.current.startOfDay(for: due) < Calendar.current.startOfDay(for: Date())
    }

    /// Sort weight: priority signifier first, then importance, then due date.
    var sortWeight: Double {
        var w = 0.0
        if signifiers.contains(.priority) { w -= 100 }
        w -= Double(importance ?? 0)
        if let due { w -= max(0, 30 - due.timeIntervalSinceNow / 86_400) / 10 }
        return w
    }

    /// The time-of-day span, resolved against the entry's date.
    var startDateTime: Date? {
        guard let date, let startMinute else { return nil }
        return Calendar.current.date(byAdding: .minute, value: startMinute,
                                     to: Calendar.current.startOfDay(for: date))
    }

    /// The exact moment for the separate phone alarm. An alarm deliberately
    /// cannot float in the inbox or on a broad week/month page.
    var alarmDateTime: Date? {
        guard kind == .task,
              home.kind == .day,
              let day = home.anchorDate,
              let alarmMinute
        else { return nil }
        return Calendar.current.date(byAdding: .minute,
                                     value: alarmMinute,
                                     to: Calendar.current.startOfDay(for: day))
    }

    var timeLabel: String? {
        guard let startMinute else { return nil }
        var label = DateKey.time(startMinute)
        if let durationMinutes, durationMinutes > 0 {
            label += "–" + DateKey.time((startMinute + durationMinutes) % 1440)
        }
        return label
    }
}

// MARK: - Line codec

enum EntryCodec {
    private static let commentOpen = "<!--dian "
    private static let commentClose = "-->"

    // MARK: Encode

    static func encode(_ entry: Entry) -> [String] {
        var line = "- "

        // Signifiers sit to the left of the bullet, as in the book.
        let sigGlyphs = Signifier.allCases
            .filter { entry.signifiers.contains($0) }
            .map(\.glyph)
            .joined()
        if !sigGlyphs.isEmpty { line += sigGlyphs + " " }

        var title = entry.title
        switch entry.kind {
        case .task:
            line += "[\(entry.state.marker)] "
        case .event:
            line += "○ "
            if entry.state == .irrelevant { title = "~~\(title)~~" }
        case .note:
            line += "— "
            if entry.state == .irrelevant { title = "~~\(title)~~" }
        }
        line += title.isEmpty ? "(untitled)" : title

        // --- Metadata ----------------------------------------------------
        var meta: [String] = ["id=\(entry.id)", "kind=\(entry.kind.rawValue)"]
        if entry.kind != .task, entry.state != .open, entry.state != .irrelevant {
            meta.append("state=\(entry.state.rawValue)")
        }
        if let v = entry.importance { meta.append("imp=\(v)") }
        if let v = entry.flexibility { meta.append("flex=\(v)") }
        if let v = entry.due { meta.append("due=\(DateKey.day(v))") }
        if let v = entry.notBefore { meta.append("starts=\(DateKey.day(v))") }
        if entry.kind == .task { meta.append("open=\(entry.isOpenTask ? 1 : 0)") }
        if let v = entry.completedOn { meta.append("done=\(DateKey.day(v))") }
        if let v = entry.date { meta.append("date=\(DateKey.day(v))") }
        if let v = entry.startMinute { meta.append("at=\(DateKey.time(v))") }
        if let v = entry.durationMinutes { meta.append("dur=\(v)") }
        if let v = entry.notificationLeadMinutes { meta.append("nlead=\(v)") }
        if let v = entry.notificationAtTime { meta.append("nat=\(v ? 1 : 0)") }
        if let v = entry.alarmMinute { meta.append("alarm=\(DateKey.time(v))") }
        if let v = entry.projectId { meta.append("proj=\(v)") }
        if let v = entry.areaId { meta.append("area=\(v)") }
        if let v = entry.migratedTo { meta.append("to=\(v.raw)") }
        if let v = entry.migratedToId { meta.append("toid=\(v)") }
        if let v = entry.migratedFrom { meta.append("from=\(v.raw)") }
        if let v = entry.externalId { meta.append("ext=\(escape(v))") }
        if let v = entry.recurringId { meta.append("rec=\(v)") }
        if let v = entry.created { meta.append("created=\(DateKey.day(v))") }

        line += " " + commentOpen + meta.joined(separator: " ") + commentClose

        var lines = [line]
        // Description as indented continuation lines.
        for detailLine in entry.detail.components(separatedBy: .newlines) where !detailLine.isEmpty {
            lines.append("  " + detailLine)
        }
        return lines
    }

    static func encode(_ entries: [Entry]) -> String {
        entries.flatMap(encode).joined(separator: "\n")
    }

    // MARK: Decode

    static func decode(section body: String, home: PageRef) -> [Entry] {
        var entries: [Entry] = []
        var detailBuffer: [String] = []

        func flushDetail() {
            guard !entries.isEmpty, !detailBuffer.isEmpty else { detailBuffer.removeAll(); return }
            entries[entries.count - 1].detail = detailBuffer.joined(separator: "\n")
            detailBuffer.removeAll()
        }

        for rawLine in body.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            let isIndented = rawLine.hasPrefix("  ") || rawLine.hasPrefix("\t")
            if isIndented && !entries.isEmpty && !looksLikeBullet(trimmed) {
                detailBuffer.append(trimmed)
                continue
            }

            guard var entry = decodeLine(trimmed, home: home) else {
                // Not a bullet we understand — treat as detail of the previous
                // entry rather than losing the user's words.
                if !entries.isEmpty { detailBuffer.append(trimmed) }
                continue
            }
            flushDetail()
            entry.home = home
            entries.append(entry)
        }
        flushDetail()
        return entries
    }

    private static func looksLikeBullet(_ trimmed: String) -> Bool {
        decodeLine(trimmed, home: .inbox) != nil
    }

    static func decodeLine(_ line: String, home: PageRef) -> Entry? {
        var work = line.trimmingCharacters(in: .whitespaces)
        guard work.hasPrefix("- ") || work.hasPrefix("-\t") else { return nil }
        work = String(work.dropFirst(1)).trimmingCharacters(in: .whitespaces)

        // --- Trailing metadata comment -----------------------------------
        var meta: [String: String] = [:]
        if let openRange = work.range(of: commentOpen),
           let closeRange = work.range(of: commentClose, range: openRange.upperBound..<work.endIndex) {
            let block = String(work[openRange.upperBound..<closeRange.lowerBound])
            for pair in block.split(separator: " ") {
                guard let eq = pair.firstIndex(of: "=") else { continue }
                let key = String(pair[pair.startIndex..<eq])
                let value = unescape(String(pair[pair.index(after: eq)...]))
                meta[key] = value
            }
            work.removeSubrange(openRange.lowerBound..<closeRange.upperBound)
            work = work.trimmingCharacters(in: .whitespaces)
        }

        // --- Leading signifiers ------------------------------------------
        var signifiers: Set<Signifier> = []
        var scanning = true
        while scanning, let first = work.first {
            scanning = false
            for sig in Signifier.allCases where String(first) == sig.glyph {
                signifiers.insert(sig)
                work = String(work.dropFirst()).trimmingCharacters(in: .whitespaces)
                scanning = true
                break
            }
        }

        // --- Bullet marker -------------------------------------------------
        var kind: EntryKind
        var state: EntryState = .open

        if work.hasPrefix("["), work.count >= 3 {
            let marker = work[work.index(work.startIndex, offsetBy: 1)]
            guard work[work.index(work.startIndex, offsetBy: 2)] == "]" else { return nil }
            state = EntryState(marker: marker)
            kind = .task
            work = String(work.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        } else if work.hasPrefix("○") || work.hasPrefix("o ") {
            kind = .event
            work = String(work.dropFirst(1)).trimmingCharacters(in: .whitespaces)
        } else if work.hasPrefix("—") || work.hasPrefix("–") || work.hasPrefix("--") {
            kind = .note
            work = String(work.drop(while: { $0 == "—" || $0 == "–" || $0 == "-" }))
                .trimmingCharacters(in: .whitespaces)
        } else {
            // A plain "- something" line with no glyph. Only accept it if it
            // carries dian metadata; otherwise it's someone else's markdown.
            guard meta["id"] != nil else { return nil }
            kind = .task
        }

        // Strikethrough is the on-disk form of "irrelevant" for events/notes.
        if work.hasPrefix("~~"), work.hasSuffix("~~"), work.count > 4 {
            work = String(work.dropFirst(2).dropLast(2))
            state = .irrelevant
        }

        if let explicitKind = meta["kind"].flatMap(EntryKind.init(rawValue:)) { kind = explicitKind }
        if let explicitState = meta["state"].flatMap(EntryState.init(rawValue:)) { state = explicitState }

        // --- Assemble ------------------------------------------------------
        var entry = Entry(id: meta["id"] ?? Entry.newID(), kind: kind, title: work)
        entry.state = state
        entry.signifiers = signifiers
        entry.importance = meta["imp"].flatMap(Int.init).map { min(max($0, 1), 10) }
        entry.flexibility = meta["flex"].flatMap(Int.init).map { min(max($0, 1), 10) }
        entry.due = meta["due"].flatMap(DateKey.date(fromDay:))
        entry.notBefore = meta["starts"].flatMap(DateKey.date(fromDay:))
        entry.isOpenTask = meta["open"].map { $0 == "1" }
            ?? (entry.kind == .task && (entry.notBefore != nil || home.kind == .week || home.kind == .month))
        entry.completedOn = meta["done"].flatMap(DateKey.date(fromDay:))
        entry.date = meta["date"].flatMap(DateKey.date(fromDay:))
        entry.startMinute = meta["at"].flatMap(DateKey.minutes(fromTime:))
        entry.durationMinutes = meta["dur"].flatMap(Int.init)
        entry.notificationLeadMinutes = meta["nlead"].flatMap(Int.init)
        entry.notificationAtTime = meta["nat"].map { $0 == "1" || $0 == "true" }
        entry.alarmMinute = meta["alarm"].flatMap(DateKey.minutes(fromTime:))
        entry.projectId = meta["proj"]
        entry.areaId = meta["area"]
        entry.migratedTo = meta["to"].flatMap(PageRef.init(raw:))
        entry.migratedToId = meta["toid"]
        entry.migratedFrom = meta["from"].flatMap(PageRef.init(raw:))
        entry.externalId = meta["ext"]
        entry.recurringId = meta["rec"]
        entry.created = meta["created"].flatMap(DateKey.date(fromDay:))
        entry.home = home

        // Older bullet conversions omitted the event date. Infer it from any
        // calendar page, just as a new conversion does at the store boundary.
        if entry.kind == .event, entry.date == nil {
            entry.date = home.anchorDate
        }

        return entry
    }

    // Metadata values are space-separated, so spaces must be escaped.
    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: " ", with: "%20")
    }

    private static func unescape(_ value: String) -> String {
        value.replacingOccurrences(of: "%20", with: " ")
    }
}
