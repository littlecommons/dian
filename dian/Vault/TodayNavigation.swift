//
//  TodayNavigation.swift
//  dian
//
//  The rules behind Today's layout and the ways around it. Views stay thin; what can be decided
//  without a screen is decided here, where the harness can check it.
//

import Foundation

// MARK: - Today, in job order

/// The blocks of a day page, top to bottom: what's waiting, what's owed, what
/// today holds, then reflection. Overdue stays above the log on purpose —
/// you face the debt before you plan the day.
enum TodaySection: String, CaseIterable, Hashable {
    case heading
    case waiting
    case overdue
    case log
    case openTasks
    case projects
    case dayCalendar
    case habits
    case dayMark
    case writing

    /// The sections a day page shows, in order. Overdue and open tasks belong
    /// only to today: past days are history, and the debt is carried once.
    /// A section with nothing in it still renders nothing; this is the order,
    /// not a promise that every block has content.
    static func order(isToday: Bool) -> [TodaySection] {
        allCases.filter { section in
            switch section {
            case .overdue, .openTasks: return isToday
            default:                   return true
            }
        }
    }
}

// MARK: - Waiting for you

/// Where something waiting to be written onto a page comes from. The order of
/// the cases is the order of the strip's rows.
enum WaitingSource: String, CaseIterable, Hashable, Identifiable {
    case apple
    case recurring

    var id: String { rawValue }
}

/// One row of the "waiting for you" strip.
struct WaitingRow: Equatable {
    let source: WaitingSource
    let headline: String
    let line: String
}

/// What Apple and the recurring templates are holding for one page. Each row
/// opens its own one-at-a-time rewrite sheet; nothing here claims anything.
struct WaitingCounts: Equatable {
    var appleEvents: Int = 0
    var reminders: Int = 0
    var recurring: Int = 0

    init(appleEvents: Int = 0, reminders: Int = 0, recurring: Int = 0) {
        self.appleEvents = appleEvents
        self.reminders = reminders
        self.recurring = recurring
    }

    /// Apple's pending items are events or reminders (imported as tasks).
    init(apple: [Entry], recurring: Int) {
        self.appleEvents = apple.filter { $0.kind == .event }.count
        self.reminders = apple.filter { $0.kind != .event }.count
        self.recurring = recurring
    }

    var apple: Int { appleEvents + reminders }
    var total: Int { apple + recurring }
    var isEmpty: Bool { total == 0 }

    /// Apple only ever offers things for a single day, and only when one of
    /// its two settings is on.
    static func appleApplies(to ref: PageRef,
                             calendarEnabled: Bool,
                             remindersEnabled: Bool) -> Bool {
        ref.kind == .day && ref.anchorDate != nil && (calendarEnabled || remindersEnabled)
    }

    var rows: [WaitingRow] {
        WaitingSource.allCases.compactMap { source in
            switch source {
            case .apple:
                guard apple > 0 else { return nil }
                var parts: [String] = []
                if appleEvents > 0 { parts.append(Self.counted(appleEvents, "apple event", "apple events")) }
                if reminders > 0 { parts.append(Self.counted(reminders, "reminder", "reminders")) }
                return WaitingRow(source: .apple,
                                  headline: parts.joined(separator: " and "),
                                  line: apple == 1 ? "write it out to bring it in"
                                                   : "write them out to bring them in")
            case .recurring:
                guard recurring > 0 else { return nil }
                return WaitingRow(source: .recurring,
                                  headline: Self.counted(recurring, "recurring task", "recurring tasks"),
                                  line: recurring == 1 ? "write it out to add it"
                                                       : "write them out to add them")
            }
        }
    }

    private static func counted(_ n: Int, _ one: String, _ many: String) -> String {
        "\(n) \(n == 1 ? one : many)"
    }
}

// MARK: - The day in a sentence

enum DaySentenceRules {
    /// The writing block's row says only whether the sentence exists; the
    /// sentence itself is shown once, in the heading.
    static func writingPreview(summary: String) -> String {
        summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "not written yet" : "shown at the top"
    }
}

// MARK: - The thumb-zone +

/// Where the iOS `+` floats and what it says. iOS only; the Mac has ⌘N.
enum ThumbAddRules {
    /// The pages it adds to: a day, a week, a month. Nowhere else.
    static func applies(to ref: PageRef) -> Bool {
        switch ref.kind {
        case .day, .week, .month: return true
        default:                  return false
        }
    }

    /// Hidden while a keyboard is up on the page, so it never sits on a field.
    static func isShown(keyboardUp: Bool) -> Bool { !keyboardUp }

    /// The undo bar's height plus 8 pt of air, while the bar is up. The bar is
    /// 44 pt at the default text size and grows with Dynamic Type.
    static func lift(undoBarShowing: Bool, barHeight: Double = 44) -> Double {
        undoBarShowing ? max(barHeight, 44) + 8 : 0
    }

    /// Room under a page's last block so it can scroll clear of the `+`.
    static func pageBottomPadding(showsThumbAdd: Bool) -> Double { showsThumbAdd ? 96 : 40 }

    /// VoiceOver: "Add to Thursday 19 November", "Add to week 47", "Add to November".
    static func accessibilityLabel(for ref: PageRef) -> String {
        switch ref.kind {
        case .day:
            guard let d = ref.anchorDate else { return "add to " + ref.title }
            return "add to " + d.formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased()
        case .week:
            return "add to " + ref.shortTitle
        case .month:
            guard let d = ref.anchorDate else { return "add to " + ref.title }
            return "add to " + d.formatted(.dateTime.month(.wide)).lowercased()
        default:
            return "add to " + ref.title
        }
    }
}

// MARK: - One header affordance

/// Where a section header leads. A header with a destination is one button
/// ending in `›`; a header without one is plain text. No header carries an
/// action: the one that did (hide open tasks) lives in its section, in words.
enum HeaderDestination: String, CaseIterable, Hashable {
    case overdueList
    case projects
    case dayCalendar
    case habits
    case caughtPile

    /// What VoiceOver says it opens.
    var place: String {
        switch self {
        case .overdueList: return "the full list"
        case .projects:    return "projects"
        case .dayCalendar: return "the day calendar"
        case .habits:      return "habits"
        case .caughtPile:  return "the caught pile"
        }
    }

    /// Every destination moves the journal, so where page links are hidden
    /// (the ritual: overdue, caught) a header shows no `›`.
    static func shown(_ destination: HeaderDestination?, pageLinksAllowed: Bool) -> HeaderDestination? {
        pageLinksAllowed ? destination : nil
    }

    /// "overdue, 14. Opens the full list." — the header read as one button.
    static func accessibilityLabel(title: String, count: Int?, destination: HeaderDestination?) -> String {
        var label = title.lowercased()
        if let count, count > 0 { label += ", \(count)" }
        guard let destination else { return label }
        return label + ". opens \(destination.place)."
    }
}

// MARK: - The way back after a day jump

extension PageRef {
    /// What a back chip calls this page: "week 45", "Nov 2026".
    var returnLabel: String { shortTitle }
}

/// A page you were browsing when you opened a day from it. (The Future Log
/// opens months, never days, so it's never an origin itself; a month pushed
/// from it is.) Search results
/// and an entry's "go to its page ›" are "take me there", not browsing, and
/// pass no origin; nor does the week strip, which moves Today in place.
enum DayJumpOrigin: Hashable {
    case page(PageRef)
    case history
    case habit(String)

    /// Habit names are the user's and can be long; the chip keeps to 14.
    static let labelLimit = 14

    /// The chip's label, after `‹`.
    var label: String {
        switch self {
        case .page(let ref): return ref.returnLabel
        case .history:       return "history"
        case .habit(let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count > Self.labelLimit else { return trimmed }
            return String(trimmed.prefix(Self.labelLimit - 1)) + "…"
        }
    }

    /// VoiceOver reads the whole name: "Back to week 45".
    var accessibilityLabel: String {
        switch self {
        case .habit(let name):
            return "back to " + name.trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            return "back to " + label
        }
    }
}

/// Where a chip takes you: the tab you jumped from, and that tab's stack as
/// it was at the jump.
struct DayJumpReturn<Tab: Equatable, Path> {
    let tab: Tab
    let path: Path
    let origin: DayJumpOrigin
}

/// Restoring a jump: the stack saved at the jump holds each page as it was
/// *pushed*, but a week or month page steps in place, so the page you were
/// actually on is the origin. It replaces the top page of the saved stack;
/// with nothing pushed, it's what the tab's root should show.
enum DayJumpRestore {
    static func path<Route>(_ path: [Route],
                            origin: DayJumpOrigin,
                            pageOf: (Route) -> PageRef?,
                            route: (PageRef) -> Route) -> (path: [Route], rootPage: PageRef?) {
        guard case .page(let ref) = origin else { return (path, nil) }
        guard let last = path.last else { return (path, ref) }
        guard pageOf(last) != nil else { return (path, nil) }
        var restored = path
        restored[restored.count - 1] = route(ref)
        return (restored, nil)
    }
}

/// One remembered way back after a day jump — never a stack. Days still
/// retarget Today; this only remembers the latest place you jumped from.
/// It lives in memory: a fresh launch has none.
struct DayJumpTrail<Tab: Equatable, Path> {
    /// The tab that shows the day (Today).
    let home: Tab
    private(set) var pending: DayJumpReturn<Tab, Path>?

    init(home: Tab) { self.home = home }

    var showsChip: Bool { pending != nil }

    /// A day was opened. With an origin, the chip names it (replacing any
    /// older one). Without one (Search, "go to its page ›") nothing new is
    /// remembered and an existing chip stays: the latest *origin* is still
    /// the page you were browsing.
    mutating func dayOpened(from tab: Tab, path: Path, origin: DayJumpOrigin?) {
        guard let origin else { return }
        pending = DayJumpReturn(tab: tab, path: path, origin: origin)
    }

    /// The selected tab changed. Leaving Today drops the chip, so it's gone
    /// when you come back.
    mutating func tabChanged(to tab: Tab) {
        if tab != home { pending = nil }
    }

    /// Today popped to its root (its tab tapped again, another sidebar row on
    /// the Mac) or sent back to today: the chip goes.
    mutating func homeReset() { pending = nil }

    /// The chip was tapped: hand back where to go, and forget it.
    mutating func take() -> DayJumpReturn<Tab, Path>? {
        defer { pending = nil }
        return pending
    }
}

// MARK: - The Mac library and Journal menu

enum MacLibraryRules {
    /// The sidebar's Overdue row shows the whole pile, uncapped, and
    /// nothing at zero; the row itself is always there.
    static func overdueCount(_ count: Int) -> Int? { count > 0 ? count : nil }

    /// Capture commands say what happens and where it lands; the ellipsis
    /// says a window opens first. "Quick Catch" is only the section's name.
    static let addToTodayTitle = "add to today…"   // ⌘N
    static let addToCaughtTitle = "add to caught…" // ⇧⌘N (⌘G is left for Find Next)
    /// Phase 6 §5.5: an untitled note in the folder you're browsing. No
    /// ellipsis: it opens straight into the note, no window asks anything.
    static let newNoteTitle = "new note"             // ⌥⌘N

    /// The folder a New Note lands in: the innermost folder on the Notes
    /// stack (a folder you opened, or the folder of the note you're in), or
    /// the top level. `stack` is the Notes stack, oldest first, each entry the
    /// folder it shows (a note's own folder for a note) or nil for anything
    /// else.
    static func newNoteFolder(stack: [String?]) -> String {
        stack.last(where: { $0 != nil }).flatMap { $0 } ?? ""
    }
}
