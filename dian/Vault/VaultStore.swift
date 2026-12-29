//
//  VaultStore.swift
//  dian
//
//  The vault: an app-owned folder of markdown files, loaded into memory at
//  launch and safely reloaded when CloudKit applies a remote change.
//
//  The folder lives inside the app's own container, so it can't be edited
//  out from under the app the way an Obsidian vault can. `exportArchive()`
//  hands the user a copy; the original stays ours.
//
//      <container>/Vault/
//        index.md          settings.md      habits.md      inbox.md
//        daily/2026-07-28.md
//        weekly/2026-W31.md
//        monthly/2026-07.md
//        projects/<id>.md
//        areas/<slug>/area.md
//        notes/<nested folders>/<note>.md
//

import Foundation
import Observation

// MARK: - Page

/// One markdown file, parsed. `entries` and `habitLogs` are projections of the
/// document's sections; writing them back is `flatten()`.
struct Page {
    var ref: PageRef
    var doc: MarkdownDocument
    var entries: [Entry] = []
    var habitLogs: [HabitLog] = []

    init(ref: PageRef, doc: MarkdownDocument? = nil) {
        self.ref = ref
        if let doc {
            self.doc = doc
        } else {
            var fresh = MarkdownDocument()
            fresh.set("type", ref.kind.rawValue)
            switch ref.kind {
            case .day:   fresh.set("date", ref.key)
            case .week:  fresh.set("week", ref.key)
            case .month: fresh.set("month", ref.key)
            default:     break
            }
            fresh.ensureSections(ref.standardSections)
            self.doc = fresh
        }
        self.doc.ensureSections(ref.standardSections)
        reload()
    }

    /// Re-derive `entries` / `habitLogs` from the document text.
    mutating func reload() {
        let section = ref.entrySection
        entries = section.isEmpty ? [] : EntryCodec.decode(section: doc.body(of: section), home: ref)
        habitLogs = doc.lines(of: "Habits").compactMap(HabitLog.init(line:))
    }

    /// Write `entries` / `habitLogs` back into the document text.
    mutating func flatten(habits: [Habit]) {
        let section = ref.entrySection
        if !section.isEmpty {
            doc.setBody(EntryCodec.encode(entries), of: section)
        }
        if doc.sections.contains(where: { $0.heading.caseInsensitiveCompare("Habits") == .orderedSame }) {
            let targets = Dictionary(uniqueKeysWithValues: habits.map { ($0.id, $0.target) })
            doc.setBody(
                habitLogs.map { $0.encode(target: targets[$0.habitId] ?? 1) }.joined(separator: "\n"),
                of: "Habits"
            )
        }
    }

    // MARK: Writing sections

    var prelude: String {
        get { doc.body(of: "Prelude") }
        set { doc.setBody(newValue, of: "Prelude") }
    }

    var reflection: String {
        get { doc.body(of: "Reflection") }
        set { doc.setBody(newValue, of: "Reflection") }
    }

    /// The one-sentence day summary that feeds History. Lives in frontmatter so
    /// History can be built without opening every body.
    var summary: String {
        get { doc["summary"] ?? "" }
        set { doc.set("summary", newValue.isEmpty ? nil : newValue) }
    }

    var dayRating: Int? {
        get { doc.int("rating") }
        set { doc.set("rating", int: newValue) }
    }

    var dayEmoji: String {
        get { doc["emoji"] ?? "" }
        set { doc.set("emoji", newValue.isEmpty ? nil : String(newValue.prefix(1))) }
    }

    var isEmpty: Bool {
        entries.isEmpty
            && habitLogs.allSatisfy { $0.value == 0 }
            && prelude.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && reflection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && summary.isEmpty
            && dayRating == nil
            && dayEmoji.isEmpty
    }
}

// MARK: - Settings

/// A destination reached by swiping inward from an edge of the launch Quick
/// Catch cover. It is stored as one compact frontmatter value so a project id
/// or note path stays attached to the action it belongs to.
struct LaunchQuickCatchShortcut: Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case none
        case today
        case quickCatch
        case search
        case weeklyLog
        case monthlyLog
        case futureLog
        case project
        case note

        var id: String { rawValue }
    }

    var kind: Kind = .none
    var target: String?

    init(kind: Kind = .none, target: String? = nil) {
        self.kind = kind
        self.target = target
    }

    init(raw: String?) {
        guard let raw, !raw.isEmpty else { return }
        let parts = raw.split(separator: "/", maxSplits: 1,
                              omittingEmptySubsequences: false)
        guard let first = parts.first,
              let parsed = Kind(rawValue: String(first))
        else { return }
        kind = parsed
        if parts.count > 1, !parts[1].isEmpty { target = String(parts[1]) }
    }

    var raw: String {
        guard let target, !target.isEmpty else { return kind.rawValue }
        return "\(kind.rawValue)/\(target)"
    }
}

struct VaultSettings {
    /// The bullet a fresh Quick Catch starts with. Project "Add subtask"
    /// overrides this to task because that action is semantically specific.
    var quickCatchDefaultKind: EntryKind = .task
    /// Edge gestures exist only on the temporary launch/return Quick Catch
    /// cover. The Quick Catch tab remains an ordinary writing screen.
    var quickCatchSwipeTop = LaunchQuickCatchShortcut()
    var quickCatchSwipeBottom = LaunchQuickCatchShortcut()
    var quickCatchSwipeLeft = LaunchQuickCatchShortcut()
    var quickCatchSwipeRight = LaunchQuickCatchShortcut()
    /// The morning brief, shown once on the first journal visit of a day.
    var openingEnabled: Bool = true
    var reviewEnabled: Bool = true
    /// Minutes since midnight for each weekday (index 0 = Sunday). -1 = no prompt.
    var reviewMinuteByWeekday: [Int] = Array(repeating: 21 * 60, count: 7)

    var calendarShowsEvents: Bool = true
    /// Off by default: the dentist shows, "do homework" doesn't.
    var calendarShowsTasks: Bool = false
    var calendarDefaultMode: String = "month"

    /// The rewrite ritual. Off makes migration a plain tap — kept as an escape
    /// hatch, but the friction is the point.
    var requiresRewriteToMigrate: Bool = true

    var appleCalendarEnabled: Bool = false
    var appleRemindersEnabled: Bool = false
    /// EventKit identifiers are stable for the calendar source on this device.
    /// Unknown identifiers are harmless and kept so a temporarily unavailable
    /// subscribed calendar stays excluded when it returns.
    var excludedAppleCalendarIDs: [String] = []
    var appleCalendarShowsRepeatingEvents: Bool = true

    var dailySummaryNotificationEnabled: Bool = false
    var dailySummaryNotificationMinute: Int = 8 * 60
    var timedNotificationsEnabled: Bool = false
    var timedNotificationLeadMinutes: Int = 10
    var timedNotificationsAtTime: Bool = true

    // MARK: Locked notes
    //
    // A lock is a gate on the screen, not encryption on disk — the files stay
    // plain markdown, which is the whole promise of the vault. See NoteLock.swift.

    /// How the user proves it's them.
    var notesLockMethod: NoteLockMethod = .device
    /// Lock the entire Notes tab, rather than picking notes and folders.
    var notesLockWholeTab: Bool = false
    /// Folder paths (relative to `notes/`) that are locked, with everything
    /// under them. Individual notes carry their own flag in their frontmatter.
    var lockedFolders: [String] = []

    /// Three average sentences. An English word runs about 4.7 characters,
    /// 5.7 with its space — so 300 is roughly 50 words.
    var historyCharacterCap: Int = 300

    func document() -> MarkdownDocument {
        var doc = MarkdownDocument()
        doc.set("type", "settings")
        doc.set("vaultFormat", int: VaultFormat.current)
        doc.set("minimumReader", int: VaultFormat.minimumReader)
        doc.set("writerBuild", VaultFormat.writerBuild)
        doc.set("quickCatchDefaultKind", quickCatchDefaultKind.rawValue)
        doc.set("quickCatchSwipeTop", quickCatchSwipeTop.raw)
        doc.set("quickCatchSwipeBottom", quickCatchSwipeBottom.raw)
        doc.set("quickCatchSwipeLeft", quickCatchSwipeLeft.raw)
        doc.set("quickCatchSwipeRight", quickCatchSwipeRight.raw)
        doc.set("openingEnabled", bool: openingEnabled)
        doc.set("reviewEnabled", bool: reviewEnabled)
        doc.set("reviewMinutes", reviewMinuteByWeekday.map(String.init).joined(separator: ","))
        doc.set("calendarShowsEvents", bool: calendarShowsEvents)
        doc.set("calendarShowsTasks", bool: calendarShowsTasks)
        doc.set("calendarDefaultMode", calendarDefaultMode)
        doc.set("requiresRewriteToMigrate", bool: requiresRewriteToMigrate)
        doc.set("appleCalendarEnabled", bool: appleCalendarEnabled)
        doc.set("appleRemindersEnabled", bool: appleRemindersEnabled)
        doc.set("excludedAppleCalendarIDs", excludedAppleCalendarIDs.joined(separator: "\n"))
        doc.set("appleCalendarShowsRepeatingEvents", bool: appleCalendarShowsRepeatingEvents)
        doc.set("dailySummaryNotificationEnabled", bool: dailySummaryNotificationEnabled)
        doc.set("dailySummaryNotificationMinute", int: dailySummaryNotificationMinute)
        doc.set("timedNotificationsEnabled", bool: timedNotificationsEnabled)
        doc.set("timedNotificationLeadMinutes", int: timedNotificationLeadMinutes)
        doc.set("timedNotificationsAtTime", bool: timedNotificationsAtTime)
        doc.set("historyCharacterCap", int: historyCharacterCap)
        doc.set("notesLockMethod", notesLockMethod.rawValue)
        doc.set("notesLockWholeTab", bool: notesLockWholeTab)
        // Newline-separated: folder names may contain commas, but never
        // newlines, and frontmatter escapes newlines on write.
        doc.set("lockedFolders", lockedFolders.joined(separator: "\n"))
        return doc
    }

    init() {}

    init(document doc: MarkdownDocument) {
        quickCatchDefaultKind = doc["quickCatchDefaultKind"]
            .flatMap(EntryKind.init(rawValue:)) ?? .task
        quickCatchSwipeTop = LaunchQuickCatchShortcut(raw: doc["quickCatchSwipeTop"])
        quickCatchSwipeBottom = LaunchQuickCatchShortcut(raw: doc["quickCatchSwipeBottom"])
        quickCatchSwipeLeft = LaunchQuickCatchShortcut(raw: doc["quickCatchSwipeLeft"])
        quickCatchSwipeRight = LaunchQuickCatchShortcut(raw: doc["quickCatchSwipeRight"])
        openingEnabled = doc.bool("openingEnabled", default: true)
        reviewEnabled = doc.bool("reviewEnabled", default: true)
        if let raw = doc["reviewMinutes"] {
            let parsed = raw.split(separator: ",").compactMap { Int($0) }
            if parsed.count == 7 { reviewMinuteByWeekday = parsed }
        }
        calendarShowsEvents = doc.bool("calendarShowsEvents", default: true)
        calendarShowsTasks = doc.bool("calendarShowsTasks", default: false)
        calendarDefaultMode = doc["calendarDefaultMode"] ?? "month"
        requiresRewriteToMigrate = doc.bool("requiresRewriteToMigrate", default: true)
        appleCalendarEnabled = doc.bool("appleCalendarEnabled", default: false)
        appleRemindersEnabled = doc.bool("appleRemindersEnabled", default: false)
        excludedAppleCalendarIDs = (doc["excludedAppleCalendarIDs"] ?? "")
            .components(separatedBy: "\n")
            .filter { !$0.isEmpty }
        appleCalendarShowsRepeatingEvents = doc.bool("appleCalendarShowsRepeatingEvents", default: true)
        dailySummaryNotificationEnabled = doc.bool("dailySummaryNotificationEnabled", default: false)
        dailySummaryNotificationMinute = min(max(doc.int("dailySummaryNotificationMinute") ?? 8 * 60, 0), 1439)
        timedNotificationsEnabled = doc.bool("timedNotificationsEnabled", default: false)
        timedNotificationLeadMinutes = min(max(doc.int("timedNotificationLeadMinutes") ?? 10, 0), 720)
        timedNotificationsAtTime = doc.bool("timedNotificationsAtTime", default: true)
        // Older vaults stored a word cap; convert it rather than losing it.
        if let characters = doc.int("historyCharacterCap") {
            historyCharacterCap = characters
        } else if let words = doc.int("historyWordCap") {
            historyCharacterCap = words * 6
        }
        notesLockMethod = doc["notesLockMethod"].flatMap(NoteLockMethod.init(rawValue:)) ?? .device
        notesLockWholeTab = doc.bool("notesLockWholeTab", default: false)
        lockedFolders = (doc["lockedFolders"] ?? "")
            .components(separatedBy: "\n")
            .filter { !$0.isEmpty }
    }
}

// MARK: - Store

private struct ImportWritePayload: Sendable {
    var path: String
    var text: String
}

@Observable
final class VaultStore {

    // MARK: Contents

    private(set) var pages: [String: Page] = [:]
    private(set) var longTasks: [LongTask] = []
    private(set) var habits: [Habit] = []
    private(set) var recurring: [RecurringTemplate] = []
    private(set) var areas: [Area] = []
    private(set) var notes: [NoteDoc] = []
    private(set) var trashedNotes: [NoteDoc] = []
    /// Monotonic IDs of opening/closing rituals completed on any device.
    /// Stored in rituals.md so CloudKit can merge the set without one device
    /// erasing another device's offline completions.
    private(set) var seenJournalPromptIDs: Set<String> = []
    /// Note folders as real directories, so an empty folder survives a relaunch.
    private(set) var noteFolders: [String] = []
    var indexRows: [IndexRow] = [] { didSet { markDirty(.index) } }
    var settings = VaultSettings() { didSet { markDirty(.settings) } }

    private(set) var isLoaded = false
    /// Surfaced in Settings so the user can see the vault is real.
    private(set) var fileCount = 0
    /// Losing documents preserved by sync. They are visible in Settings but
    /// deliberately excluded from the live journal projections.
    private(set) var conflictCopies: [VaultConflictCopy] = []

    // MARK: Location

    let root: URL

    @ObservationIgnored private var dirtyPages: Set<String> = []
    @ObservationIgnored private var dirtyProjects: Set<String> = []
    @ObservationIgnored private var dirtyAreas: Set<String> = []
    @ObservationIgnored private var dirtyNotes: Set<String> = []
    @ObservationIgnored private var dirtyFlags: Set<GlobalFile> = []
    @ObservationIgnored private var saveTimer: Timer?
    @ObservationIgnored private var suppressDiskChangeNotifications = false
    /// Editors keep keystrokes local so a large vault does not invalidate on
    /// every character. The path lets an incoming sync flush only the editor
    /// whose file is about to be merged; lifecycle snapshots still flush all.
    @ObservationIgnored private var editorDraftFlushers:
        [UUID: (relativePath: String?, flush: () -> Void)] = [:]

    /// Cloud sync observes successful disk mutations here. Keeping this at the
    /// file boundary means every feature that writes Markdown is covered.
    @ObservationIgnored var diskChangeHandler: ((VaultDiskChange) -> Void)?
    /// The paired Watch needs the same boundary, including writes applied from
    /// CloudKit. It receives a derived Today package, never the Markdown file.
    @ObservationIgnored var watchChangeHandler: (() -> Void)?
    /// The Mac Raycast companion persists the same compact projection locally.
    @ObservationIgnored var raycastChangeHandler: (() -> Void)?
    /// The iPhone's home-screen and Lock Screen widgets read a compact
    /// projection from the App Group; this keeps it current, CloudKit applies
    /// and Watch catches included.
    @ObservationIgnored var widgetChangeHandler: (() -> Void)?
    @ObservationIgnored var notificationChangeHandler: (() -> Void)?
    /// AlarmKit is another local projection of synced task state. Kept
    /// separate from notifications because alarms have their own permission,
    /// lifecycle, and deliberately have no global defaults.
    @ObservationIgnored var alarmChangeHandler: (() -> Void)?

    private enum GlobalFile { case index, settings, habits, recurring, rituals }

    init(root: URL? = nil) {
        self.root = root ?? VaultStore.defaultRoot()
        load()
    }

    static func defaultRoot() -> URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory,
                                                 in: .userDomainMask,
                                                 appropriateFor: nil,
                                                 create: true))
            ?? URL.temporaryDirectory
        return base.appendingPathComponent("Vault", isDirectory: true)
    }

    // MARK: - Loading

    func load() {
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        for folder in ["daily", "weekly", "monthly", "projects", "areas", "notes"] {
            try? fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }

        pages.removeAll()
        longTasks.removeAll()
        areas.removeAll()
        notes.removeAll()
        trashedNotes.removeAll()
        habits.removeAll()
        recurring.removeAll()
        seenJournalPromptIDs.removeAll()
        withoutDirtying {
            indexRows = []
            settings = VaultSettings()
        }

        var seen = 0
        noteFolders.removeAll()
        let rootParts = canonicalParts(of: root)

        let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey])
        while let url = enumerator?.nextObject() as? URL {
            let parts = relativeParts(of: url, under: rootParts)
            guard !parts.isEmpty else { continue }

            // Conflict copies are deliberately kept beside the vault for
            // export and sync, but never ingested as live journal pages.
            if parts.first == "conflicts" {
                if parts.count == 1 { enumerator?.skipDescendants() }
                continue
            }

            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDirectory {
                // Real directories under notes/, so an empty folder persists.
                if parts.first == "notes", parts.count > 1,
                   parts.dropFirst().first != "_trash" {
                    noteFolders.append(parts.dropFirst().joined(separator: "/"))
                }
                continue
            }
            guard url.pathExtension == "md" else { continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            seen += 1
            ingest(text: text, relativeParts: parts, url: url)
        }
        noteFolders.sort()
        fileCount = seen
        conflictCopies = VaultSyncDisk.conflictCopies(at: root)

        let legacySeen = PromptSchedule.legacySeenIDs()
        if !legacySeen.isEmpty {
            seenJournalPromptIDs.formUnion(legacySeen)
            markDirty(.rituals)
            // Do not erase the only old copy until the synced ledger is
            // durably present on disk.
            flushPendingWrites()
            if FileManager.default.fileExists(atPath: root.appendingPathComponent("rituals.md").path) {
                PromptSchedule.clearLegacySeenIDs()
            }
        }

        if indexRows.isEmpty { indexRows = IndexRow.defaults }
        reconcileIndexBuiltIns()
        isLoaded = true
        purgeExpiredNoteTrash()
    }

    /// Path components of a URL with symlinks resolved, so `/var` and
    /// `/private/var` can't produce two different answers for one file.
    private func canonicalParts(of url: URL) -> [String] {
        url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
    }

    /// A file's path relative to the vault root, as components. Empty when the
    /// file isn't inside the vault.
    private func relativeParts(of url: URL, under rootParts: [String]) -> [String] {
        let parts = canonicalParts(of: url)
        guard parts.count > rootParts.count,
              Array(parts.prefix(rootParts.count)) == rootParts
        else { return [] }
        return Array(parts.dropFirst(rootParts.count))
    }

    private func ingest(text: String, relativeParts parts: [String], url: URL) {
        let doc = MarkdownDocument.parse(text)
        let relative = parts.joined(separator: "/")

        switch doc["type"] {
        case "index":
            // `didSet` would mark dirty and rewrite what we just read.
            let rows = doc.lines(of: "Sections").compactMap(IndexRow.init(line:))
            if !rows.isEmpty { withoutDirtying { indexRows = rows } }

        case "settings":
            withoutDirtying { settings = VaultSettings(document: doc) }

        case "habits":
            habits = doc.lines(of: "Habits").compactMap(Habit.init(line:))

        case "recurring":
            recurring = doc.lines(of: "Recurring").compactMap(RecurringTemplate.init(line:))

        case "rituals":
            seenJournalPromptIDs = Set(doc.lines(of: "Seen").compactMap { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("- ") else { return nil }
                let id = String(trimmed.dropFirst(2))
                return id.isEmpty ? nil : id
            })

        case "project":
            let fallback = url.deletingPathExtension().lastPathComponent
            guard var task = LongTask(document: doc, fallbackID: fallback) else { return }
            if task.id.isEmpty { task.id = fallback }
            longTasks.append(task)
            var page = Page(ref: .project(task.id), doc: doc)
            page.reload()
            pages[page.ref.raw] = page

        case "area":
            let fallback = url.deletingPathExtension().deletingLastPathComponent().lastPathComponent
            guard let area = Area(document: doc, fallbackSlug: fallback) else { return }
            areas.append(area)
            var page = Page(ref: area.ref, doc: doc)
            page.reload()
            pages[page.ref.raw] = page

        case "note":
            // Notes under notes/ are addressed relative to it; an area's own
            // notes keep their full path so the two trees can't collide.
            let stripped = String(relative.dropLast(3))   // ".md"
            let path = stripped.hasPrefix("notes/")
                ? String(stripped.dropFirst("notes/".count))
                : stripped
            if let note = NoteDoc(document: doc, path: path) {
                if path.hasPrefix("_trash/") || note.trashedAt != nil {
                    trashedNotes.append(note)
                } else {
                    notes.append(note)
                }
            }

        case "day", "week", "month", "inbox":
            guard let kind = PageRef.Kind(rawValue: doc["type"] ?? ""),
                  let ref = refForTimePage(kind: kind, doc: doc, url: url)
            else { return }
            var page = Page(ref: ref, doc: doc)
            page.reload()
            pages[ref.raw] = page

        default:
            break
        }
    }

    private func refForTimePage(kind: PageRef.Kind, doc: MarkdownDocument, url: URL) -> PageRef? {
        let stem = url.deletingPathExtension().lastPathComponent
        switch kind {
        case .day:   return PageRef(kind: .day, key: doc["date"] ?? stem)
        case .week:  return PageRef(kind: .week, key: doc["week"] ?? stem)
        case .month: return PageRef(kind: .month, key: doc["month"] ?? stem)
        case .inbox: return .inbox
        default:     return nil
        }
    }

    /// Keep built-in rows present (and in order) even if the file is old or edited.
    private func reconcileIndexBuiltIns() {
        var rows = indexRows
        for builtIn in IndexRow.defaults where !rows.contains(where: { $0.destination == builtIn.destination }) {
            rows.append(builtIn)
        }
        if rows != indexRows { withoutDirtying { indexRows = rows } }
    }

    @ObservationIgnored private var suppressDirty = false
    private func withoutDirtying(_ body: () -> Void) {
        suppressDirty = true
        body()
        suppressDirty = false
    }

    // MARK: - Page access

    /// The page at `ref`, creating an empty in-memory one if it doesn't exist.
    /// Nothing hits disk until something is actually written.
    func page(_ ref: PageRef) -> Page {
        pages[ref.raw] ?? Page(ref: ref)
    }

    func hasPage(_ ref: PageRef) -> Bool { pages[ref.raw] != nil }

    /// Mutate a page and persist it.
    func update(_ ref: PageRef, _ body: (inout Page) -> Void) {
        var page = self.page(ref)
        body(&page)
        page.flatten(habits: habits)
        pages[ref.raw] = page
        markDirty(page: ref)
    }

    // MARK: - Entries

    /// Every entry that currently lives on `ref`.
    func entries(on ref: PageRef) -> [Entry] { page(ref).entries }

    /// Outstanding (still-open) entries on a page, best-first.
    func openEntries(on ref: PageRef) -> [Entry] {
        page(ref).entries
            .filter { $0.state.isOutstanding }
            .sorted { $0.sortWeight < $1.sortWeight }
    }

    func entry(id: String) -> Entry? {
        for page in pages.values {
            if let match = page.entries.first(where: { $0.id == id }) { return match }
        }
        return nil
    }

    func add(_ entry: Entry, to ref: PageRef) {
        var stored = entry
        stored.home = ref
        if stored.kind == .event, stored.date == nil { stored.date = ref.anchorDate }
        // Project pages are retained for legacy vaults. New project subtasks
        // are tagged while living on an ordinary time page.
        if ref.kind == .project, stored.projectId == nil { stored.projectId = ref.key }
        if ref.kind == .area, stored.areaId == nil { stored.areaId = area(slug: ref.key)?.id }
        applyPlacementDeadline(&stored, on: ref)
        update(ref) { $0.entries.append(stored) }
    }

    /// Replace an entry in place. The entry carries its own `home`.
    @discardableResult
    func save(_ entry: Entry, asOf now: Date = Date()) -> Bool {
        var entry = entry
        let previous = self.entry(id: entry.id)
        // A stale editor must not resurrect a migrated copy or move a task by
        // changing its address. A real move goes through the rewrite ritual.
        if let previous {
            guard previous.home == entry.home,
                  previous.state != .migrated, previous.state != .scheduled else { return false }
        }
        if entry.state == .done, previous?.state != .done {
            guard canComplete(previous ?? entry, asOf: now) else { return false }
            entry.completedOn = min(Calendar.current.startOfDay(for: entry.completedOn ?? now),
                                    Calendar.current.startOfDay(for: now))
        } else if entry.state != .done {
            entry.completedOn = nil
        } else if let completedOn = entry.completedOn {
            entry.completedOn = min(Calendar.current.startOfDay(for: completedOn),
                                    Calendar.current.startOfDay(for: now))
        }
        applyPlacementDeadline(&entry, on: entry.home)
        update(entry.home) { page in
            if let idx = page.entries.firstIndex(where: { $0.id == entry.id }) {
                page.entries[idx] = entry
            } else {
                page.entries.append(entry)
            }
        }
        return true
    }

    /// Delete an entry *and* its whole migration trail.
    ///
    /// Striking something keeps it — that's the point of striking. Deleting
    /// says it shouldn't have been written down at all, so the `>` marks
    /// pointing at it go too. Otherwise you're left with tombstones that lead
    /// nowhere, which is worse than either outcome.
    func delete(_ entry: Entry) {
        var doomed: Set<String> = [entry.id]

        // Forwards: every copy this one was rewritten into.
        var cursor: Entry? = entry
        while let current = cursor, let nextId = current.migratedToId {
            guard !doomed.contains(nextId) else { break }
            doomed.insert(nextId)
            cursor = self.entry(id: nextId)
        }

        // Backwards: every mark left behind pointing at anything doomed.
        var changed = true
        while changed {
            changed = false
            for page in pages.values {
                for candidate in page.entries {
                    guard let target = candidate.migratedToId,
                          doomed.contains(target),
                          !doomed.contains(candidate.id)
                    else { continue }
                    doomed.insert(candidate.id)
                    changed = true
                }
            }
        }

        for page in pages.values where page.entries.contains(where: { doomed.contains($0.id) }) {
            update(page.ref) { $0.entries.removeAll { doomed.contains($0.id) } }
        }
    }

    // MARK: - Overdue

    /// Open tasks whose page has already passed.
    ///
    /// Nothing moves on its own — an overdue task stays where it was written,
    /// and shows up as a debt until you migrate it forward or strike it. That's
    /// the monthly migration, applied daily.
    func overdueEntries(asOf date: Date = Date()) -> [Entry] {
        let today = Calendar.current.startOfDay(for: date)
        var result: [Entry] = []

        for page in pages.values {
            switch page.ref.kind {
            case .day, .week, .month:
                guard let deadline = page.ref.deadline, deadline < today else { continue }
                result.append(contentsOf: page.entries.filter {
                    $0.state == .open && $0.kind == .task
                })
            default:
                continue
            }
        }
        // Most recently missed first — old debts sink.
        return result.sorted { ($0.due ?? .distantPast) > ($1.due ?? .distantPast) }
    }

    /// The same uncapped overdue pile in the stable order used by the review:
    /// oldest page first, then the line's physical position on that page.
    func overdueReviewEntries(asOf date: Date = Date()) -> [Entry] {
        let overdue = overdueEntries(asOf: date)
        var positions: [String: Int] = [:]
        for page in pages.values {
            for (position, entry) in page.entries.enumerated() {
                positions[entry.id] = position
            }
        }
        return OverdueReview.order(overdue, positions: positions)
    }

    /// How many days past its page an entry is.
    func daysOverdue(_ entry: Entry, asOf date: Date = Date()) -> Int {
        guard let due = entry.due else { return 0 }
        let cal = Calendar.current
        return max(0, cal.dateComponents([.day],
                                         from: cal.startOfDay(for: due),
                                         to: cal.startOfDay(for: date)).day ?? 0)
    }

    /// Open tasks that have started asking for attention before their final
    /// due date. Broad week/month/year tasks may opt into a start date, while
    /// a task on a specific future day becomes a true date-range task when it
    /// has `notBefore`. These visit Today without moving from the page that
    /// owns their final deadline.
    func openPeriodTasks(asOf date: Date = Date()) -> [Entry] {
        let today = Calendar.current.startOfDay(for: date)
        return pages.values.flatMap(\.entries)
            .filter {
                guard $0.kind == .task, $0.state.isOutstanding,
                      let due = $0.due,
                      Calendar.current.startOfDay(for: due) >= today
                else { return false }

                guard $0.isOpenTask || $0.notBefore != nil else { return false }

                let hasStarted = $0.notBefore.map {
                    Calendar.current.startOfDay(for: $0) <= today
                } ?? true
                guard hasStarted else { return false }

                // A day task already appears in that day's own log when its
                // deadline arrives, so do not duplicate it in Open tasks.
                return $0.home.kind != .day
                    || Calendar.current.startOfDay(for: due) > today
            }
            .sorted { ($0.due ?? .distantFuture, $0.sortWeight)
                < ($1.due ?? .distantFuture, $1.sortWeight) }
    }

    func canComplete(_ entry: Entry, asOf date: Date = Date()) -> Bool {
        guard entry.kind == .task,
              entry.state != .migrated, entry.state != .scheduled else { return false }
        let deadline = entry.home.deadline ?? entry.due
        return deadline.map { Calendar.current.startOfDay(for: $0)
            >= Calendar.current.startOfDay(for: date) } ?? true
    }

    @discardableResult
    func setState(_ state: EntryState, for entry: Entry, asOf date: Date = Date()) -> Bool {
        guard var updated = self.entry(id: entry.id) else { return false }
        updated.state = state
        return save(updated, asOf: date)
    }

    /// A one-tap strike or done that can be taken back for a few seconds.
    /// Only an open entry qualifies, and the store's own rules still apply:
    /// an overdue task can't be completed this way either. Returns nil when
    /// nothing changed.
    func performUndoable(_ action: EntryUndo.Action, on entry: Entry,
                         asOf date: Date = Date()) -> EntryUndo? {
        guard let before = self.entry(id: entry.id), before.state == .open,
              setState(action.state, for: before, asOf: date),
              let after = self.entry(id: entry.id) else { return nil }
        return EntryUndo(action: action, entryId: after.id, home: after.home, after: after)
    }

    /// Put an entry back to open, exactly as it was before a one-tap strike
    /// or done: completion date cleared, everything else (alarm included)
    /// kept. Refused once it has been migrated, deleted, moved or edited since,
    /// so an undo can never overwrite newer work.
    @discardableResult
    func undo(_ record: EntryUndo, asOf date: Date = Date()) -> Bool {
        guard let stored = entry(id: record.entryId),
              stored.home == record.home,
              stored.state == record.action.state,
              EntryUndo.sameEntry(stored, record.after) else { return false }
        var restored = stored
        restored.state = .open
        restored.completedOn = nil
        return save(restored, asOf: date)
    }

    // MARK: - Migration (the rewrite ritual)

    enum MigrationError: LocalizedError {
        case nothingWritten
        case sameDestination
        case noLongerEditable

        var errorDescription: String? {
            switch self {
            case .nothingWritten:  return "write it out first — your own words are fine."
            case .sameDestination: return "that's where it already lives."
            case .noLongerEditable: return "this entry has already moved. open its current copy."
            }
        }
    }

    /// Move an entry to another page. The user must have written the task out
    /// again by hand — the writing *is* the filter, per the book — but not
    /// word-for-word: what lands is whatever they typed. "Dentist on the 9th"
    /// can become "Dentist" on the 9th, because the page it lands on is what
    /// says when it's owed. The original line stays as a `>` (or `<`) tombstone
    /// pointing at the new home.
    ///
    /// `copiedDetail` may be new even when the original had none. The rewrite
    /// may also deliberately change the bullet kind and its calendar time.
    @discardableResult
    func migrate(_ entry: Entry,
                 to destination: PageRef,
                 copiedTitle: String,
                 copiedDetail: String?,
                 migratedKind: EntryKind? = nil,
                 startMinute: Int? = nil,
                 durationMinutes: Int? = nil,
                 notBefore: Date? = nil,
                 isOpenTask: Bool? = nil,
                 migrateAlarm: Bool = false) throws -> Entry {

        guard let current = self.entry(id: entry.id), current.home == entry.home,
              current.state != .migrated, current.state != .scheduled
        else { throw MigrationError.noLongerEditable }

        let requestedDestination = destination
        let destination: PageRef = {
            guard let projectId = entry.projectId,
                  let ceiling = longTask(id: projectId)?.due,
                  let deadline = requestedDestination.deadline,
                  deadline > Calendar.current.startOfDay(for: ceiling) else { return requestedDestination }
            return .day(ceiling)
        }()

        guard destination != entry.home else { throw MigrationError.sameDestination }

        if settings.requiresRewriteToMigrate {
            guard !copiedTitle.tidiedWhitespace.isEmpty else { throw MigrationError.nothingWritten }
        }

        // The copy that becomes the live entry.
        var moved = entry
        moved.id = Entry.newID()
        moved.home = destination
        moved.state = .open
        moved.completedOn = nil
        moved.isOpenTask = isOpenTask ?? entry.isOpenTask
        moved.kind = migratedKind ?? entry.kind
        // Take the rewrite as written, tidying the whitespace — otherwise a
        // stray double space survives every future migration of this task.
        moved.title = settings.requiresRewriteToMigrate
            ? copiedTitle.tidiedWhitespace
            : entry.title
        moved.detail = copiedDetail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        moved.migratedFrom = entry.home
        moved.migratedTo = nil
        moved.migratedToId = nil
        moved.notBefore = destination.kind == .day
            || destination.kind == .week
            || destination.kind == .month
            ? notBefore
            : nil
        moved.date = moved.kind == .event ? (destination.anchorDate ?? moved.date) : nil
        // Moving pages is what changes a deadline — there's no other way to.
        applyPlacementDeadline(&moved, on: destination)
        // An hour only means something on a day.
        if destination.kind == .day && moved.kind != .note {
            moved.startMinute = startMinute
            moved.durationMinutes = startMinute == nil ? nil : durationMinutes
        } else {
            moved.startMinute = nil
            moved.durationMinutes = nil
        }
        // Alarms are task-only and need an exact day. They never migrate by
        // implication: the migration sheet asks before carrying one forward.
        moved.alarmMinute = migrateAlarm
            && destination.kind == .day
            && moved.kind == .task
            ? entry.alarmMinute
            : nil

        // The tombstone left behind. `<` when it went into the future log
        // (a month further out than the one we're in), `>` otherwise.
        var tombstone = entry
        tombstone.state = isFutureLogDestination(destination) ? .scheduled : .migrated
        tombstone.migratedTo = destination
        tombstone.migratedToId = moved.id
        tombstone.alarmMinute = nil

        save(tombstone)
        add(moved, to: destination)
        return moved
    }

    /// Turning a bullet into a project leaves a navigable mark in its journal.
    /// The project is a real file, not a task with a special presentation mode.
    @discardableResult
    func convertToProject(_ entry: Entry, title: String, start: Date?, due: Date?) throws -> LongTask {
        guard let current = self.entry(id: entry.id), current.state.isOutstanding else {
            throw MigrationError.noLongerEditable
        }
        guard !title.tidiedWhitespace.isEmpty else { throw MigrationError.nothingWritten }
        var project = LongTask(title: title.tidiedWhitespace)
        project.notes = entry.detail
        project.due = due
        project.start = start.map { beginning in due.map { min(beginning, $0) } ?? beginning }
        project.importance = entry.importance
        project.flexibility = entry.flexibility
        project.parentId = entry.projectId
        project.areaId = entry.areaId
        var mark = current
        mark.state = .migrated
        mark.migratedTo = project.ref
        mark.migratedToId = nil // A project address, not another bullet id.
        mark.alarmMinute = nil
        guard save(mark) else { throw MigrationError.noLongerEditable }
        save(project)
        return project
    }

    private func isFutureLogDestination(_ ref: PageRef) -> Bool {
        guard ref.kind == .month, let anchor = ref.anchorDate else { return false }
        let thisMonth = Calendar.current.dateInterval(of: .month, for: Date())
        return anchor >= (thisMonth?.end ?? Date())
    }

    /// Every physical line in one migration chain, oldest to newest. Backward
    /// links are derived from the tombstones' stable target ids; `migratedFrom`
    /// records the page but deliberately is not asked to identify an entry.
    func migrationHistory(for entry: Entry) -> [Entry] {
        let all = pages.values.flatMap(\.entries)
        let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        var root = byId[entry.id] ?? entry
        var backwardsSeen: Set<String> = [root.id]

        // Find the first mark in the chain, even when the detail sheet was
        // opened from the current live copy.
        while let previous = all.first(where: { $0.migratedToId == root.id }),
              backwardsSeen.insert(previous.id).inserted {
            root = previous
        }

        var history: [Entry] = [root]
        var cursor = root
        var forwardsSeen: Set<String> = [root.id]
        while let nextId = cursor.migratedToId,
              let next = byId[nextId],
              forwardsSeen.insert(next.id).inserted {
            history.append(next)
            cursor = next
        }
        return history
    }

    /// Follow every tombstone—not merely the first one—to wherever the task
    /// actually lives now.
    func liveEntry(following entry: Entry) -> Entry? {
        let stored = self.entry(id: entry.id) ?? entry
        guard stored.migratedToId != nil else { return nil }
        return migrationHistory(for: stored).last
    }

    // MARK: - Queries across pages

    /// Every entry whose page falls inside `interval`, plus dated entries that
    /// land there. Used by the calendar and the future log.
    ///
    /// - Parameter scopedToArea: an area id to show *only* that area's items;
    ///   `nil` means the main journal, where each area's own visibility
    ///   settings decide whether its items surface at all.
    func entries(in interval: DateInterval,
                 kinds: Set<EntryKind> = Set(EntryKind.allCases),
                 scopedToArea areaScope: String? = nil) -> [Entry] {
        var result: [Entry] = []
        for page in pages.values {
            let pageInSpan = page.ref.interval.map { interval.intersects($0) } ?? false
            for entry in page.entries where kinds.contains(entry.kind) {
                guard passesAreaFilter(entry, scope: areaScope) else { continue }
                if let date = entry.date ?? entry.due, interval.contains(date) {
                    result.append(entry)
                } else if pageInSpan, entry.date == nil, entry.due == nil {
                    result.append(entry)
                }
            }
        }
        return result
    }

    /// Entries that land on a specific calendar day (events by date, tasks by due date).
    func entries(on date: Date,
                 kinds: Set<EntryKind> = Set(EntryKind.allCases),
                 scopedToArea areaScope: String? = nil) -> [Entry] {
        let cal = Calendar.current
        let dayRef = PageRef.day(date)
        var result = page(dayRef).entries.filter {
            kinds.contains($0.kind) && passesAreaFilter($0, scope: areaScope)
        }

        // Items living elsewhere but landing on this day are *shown* here, not moved.
        for page in pages.values where page.ref != dayRef {
            for entry in page.entries where kinds.contains(entry.kind) && entry.state.isOutstanding {
                guard passesAreaFilter(entry, scope: areaScope) else { continue }
                guard let anchor = entry.date ?? entry.due,
                      cal.isDate(anchor, inSameDayAs: date) else { continue }
                result.append(entry)
            }
        }
        return result.sorted {
            ($0.startMinute ?? 24 * 60, $0.sortWeight) < ($1.startMinute ?? 24 * 60, $1.sortWeight)
        }
    }

    /// Calendar entries for a whole visible span, grouped in one vault pass.
    ///
    /// Calendar grids used to call `entries(on:)` independently for every
    /// cell—14 full scans for a week and up to 42 for a month. Apart from the
    /// wasted work, any observable update could make a scroll frame pay for
    /// all of those scans again. This preserves the same placement semantics:
    /// everything physically written on a day is shown there, while an
    /// outstanding item living on another page visits the day of its date or
    /// deadline.
    func calendarEntriesByDay(
        in interval: DateInterval,
        kinds: Set<EntryKind> = Set(EntryKind.allCases),
        scopedToArea areaScope: String? = nil
    ) -> [String: [Entry]] {
        var grouped: [String: [Entry]] = [:]

        for page in pages.values {
            let localDay = page.ref.kind == .day ? page.ref.anchorDate : nil
            let localKey = localDay.flatMap { interval.contains($0) ? DateKey.day($0) : nil }

            for entry in page.entries where kinds.contains(entry.kind) {
                guard passesAreaFilter(entry, scope: areaScope) else { continue }

                if let localKey {
                    grouped[localKey, default: []].append(entry)
                }

                // Entries living on weeks, months, projects, or areas visit
                // the day where they land. A deliberately unusual dated entry
                // on a day page may visit a second day too, matching
                // `entries(on:)`, but never duplicates itself on its home day.
                guard entry.state.isOutstanding,
                      let anchor = entry.date ?? entry.due,
                      interval.contains(anchor)
                else { continue }
                let landingKey = DateKey.day(anchor)
                if landingKey != localKey {
                    grouped[landingKey, default: []].append(entry)
                }
            }
        }

        for key in Array(grouped.keys) {
            grouped[key]?.sort {
                ($0.startMinute ?? 24 * 60, $0.sortWeight)
                    < ($1.startMinute ?? 24 * 60, $1.sortWeight)
            }
        }
        return grouped
    }

    // MARK: - Area visibility

    /// An area decides, per feature, whether its things appear in the main
    /// journal or stay inside the area.
    private func passesAreaFilter(_ entry: Entry, scope: String?) -> Bool {
        if let scope { return entry.areaId == scope }
        guard let areaId = entry.areaId, let area = area(id: areaId) else { return true }
        return entry.kind == .event ? area.showsCalendar : area.showsQuickTasks
    }

    func showsInMainJournal(_ task: LongTask) -> Bool {
        guard let areaId = task.areaId, let area = area(id: areaId) else { return true }
        return area.showsLongTasks
    }

    /// Notes that belong to an area, for that area's own notes tree.
    func notes(inArea area: Area) -> [NoteDoc] {
        notes.filter { $0.path.hasPrefix(area.notesFolder + "/") }
            .sorted(by: NoteDoc.naturalOrder)
    }

    // MARK: - Long tasks

    func longTask(id: String) -> LongTask? { longTasks.first { $0.id == id } }

    func save(_ task: LongTask) {
        var task = task
        if task.parentId == task.id { task.parentId = nil }
        if let idx = longTasks.firstIndex(where: { $0.id == task.id }) {
            longTasks[idx] = task
        } else {
            longTasks.append(task)
        }
        // Keep the project's own page frontmatter in sync with the model.
        var page = self.page(task.ref)
        let carriedEntries = page.entries
        page.doc = task.document()
        page.entries = carriedEntries
        page.flatten(habits: habits)
        pages[task.ref.raw] = page
        markDirty(project: task.id)
        markDirty(page: task.ref)
    }

    func delete(_ task: LongTask) {
        longTasks.removeAll { $0.id == task.id }
        pages[task.ref.raw] = nil
        removeFile(at: task.ref.relativePath)
        // Keep nested projects rather than silently destroying them. Direct
        // children become roots; their own descendants remain attached.
        let childIDs = longTasks.indices.filter { longTasks[$0].parentId == task.id }
        for index in childIDs {
            longTasks[index].parentId = nil
            markDirty(project: longTasks[index].id)
        }
        // Subtasks placed elsewhere lose their parent, not their existence.
        for page in pages.values {
            guard page.entries.contains(where: { $0.projectId == task.id }) else { continue }
            update(page.ref) { p in
                for idx in p.entries.indices where p.entries[idx].projectId == task.id {
                    p.entries[idx].projectId = nil
                }
            }
        }
    }

    /// A long task's subtasks, wherever they currently live.
    func subtasks(of task: LongTask) -> [Entry] {
        var result: [Entry] = []
        for page in pages.values {
            result.append(contentsOf: page.entries.filter { $0.projectId == task.id })
        }
        return result.sorted { $0.sortWeight < $1.sortWeight }
    }

    func parentLongTask(of task: LongTask) -> LongTask? {
        guard let parentId = task.parentId else { return nil }
        return longTask(id: parentId)
    }

    func childLongTasks(of task: LongTask) -> [LongTask] {
        longTasks
            .filter { $0.parentId == task.id }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    /// Orphaned children surface as roots so a missing parent can never make a
    /// project disappear from the interface.
    func isRootLongTask(_ task: LongTask) -> Bool {
        task.parentId == nil || parentLongTask(of: task) == nil
    }

    func longTaskState(of task: LongTask) -> LongTaskState {
        if task.usesLegacyCompletion {
            let subs = subtasks(of: task).filter { $0.state != .irrelevant }
            if !subs.isEmpty, subs.allSatisfy({ $0.state == .done }) { return .done }
        }
        return task.state
    }

    func setLongTaskState(_ state: LongTaskState, for task: LongTask) {
        var updated = task
        updated.state = state
        updated.usesLegacyCompletion = false
        save(updated)
    }

    func isComplete(_ task: LongTask) -> Bool {
        longTaskState(of: task) == .done
    }

    func completion(of task: LongTask) -> Double {
        if isComplete(task) { return 1 }
        let subs = subtasks(of: task).filter { $0.state != .irrelevant && $0.state != .migrated }
        guard !subs.isEmpty else { return 0 }
        return Double(subs.filter { $0.state == .done }.count) / Double(subs.count)
    }

    func longTasks(in interval: DateInterval, scopedToArea areaScope: String? = nil) -> [LongTask] {
        longTasks
            .filter { task in
                if let areaScope { return task.areaId == areaScope }
                return showsInMainJournal(task)
            }
            .filter(isRootLongTask)
            .filter { $0.appears(in: interval, isComplete: isComplete($0)) }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    // MARK: - Habits

    func save(_ habit: Habit) {
        if let idx = habits.firstIndex(where: { $0.id == habit.id }) {
            habits[idx] = habit
        } else {
            habits.append(habit)
        }
        markDirty(.habits)
    }

    func delete(_ habit: Habit) {
        habits.removeAll { $0.id == habit.id }
        markDirty(.habits)
    }

    func habits(cadence: HabitCadence, areaId: String? = nil) -> [Habit] {
        habits.filter { !$0.isArchived && $0.cadence == cadence && $0.areaId == areaId }
    }

    /// This period's arrangement of a habit: its own if it has one, otherwise
    /// the habit's general plan. Reading always goes through here so callers
    /// can't accidentally use the general setting when a day has overridden it.
    func plan(for habit: Habit, on date: Date) -> [HabitSlot] {
        let ref = logPage(for: habit, containing: date)
        guard let log = pages[ref.raw]?.habitLogs.first(where: { $0.habitId == habit.id }),
              log.ownsPlan
        else { return habit.slots }
        return log.plan
    }

    /// The slots that actually land on this day, after any override.
    func slots(for habit: Habit, on date: Date) -> [HabitSlot] {
        plan(for: habit, on: date).filter { $0.falls(on: date, cadence: habit.cadence) }
    }

    /// Habits with a placement on this day that has a time, paired with those
    /// slots. This is what puts a habit on the day calendar.
    func scheduledHabits(on date: Date) -> [(habit: Habit, slots: [HabitSlot])] {
        habits
            .filter { !$0.isArchived }
            .compactMap { habit in
                let landing = slots(for: habit, on: date).filter { $0.startMinute != nil }
                return landing.isEmpty ? nil : (habit: habit, slots: landing)
            }
    }

    /// Habits owed on this day with nothing on the clock — the ones that belong
    /// in the unscheduled tray, where you can give them a time just for today.
    func unscheduledHabits(on date: Date) -> [Habit] {
        habits.filter { habit in
            guard !habit.isArchived else { return false }
            guard habit.cadence == .daily || habit.cadence == .weekly else { return false }
            // A weekly habit is owed on any day of its week.
            let landing = slots(for: habit, on: date)
            if landing.contains(where: { $0.startMinute != nil }) { return false }
            // Already met? Then it isn't waiting for anything.
            let ref = logPage(for: habit, containing: date)
            return habitValue(habit, on: ref) < habit.target
        }
    }

    // MARK: Rearranging a habit for one period only

    /// Take a copy of the general plan so this period can be changed without
    /// rewriting what the habit usually means.
    private func seedPlan(for habit: Habit, on date: Date) {
        let ref = logPage(for: habit, containing: date)
        update(ref) { page in
            if let idx = page.habitLogs.firstIndex(where: { $0.habitId == habit.id }) {
                guard !page.habitLogs[idx].ownsPlan else { return }
                page.habitLogs[idx].ownsPlan = true
                page.habitLogs[idx].plan = habit.slots
            } else {
                var log = HabitLog(habitId: habit.id)
                log.ownsPlan = true
                log.plan = habit.slots
                page.habitLogs.append(log)
            }
        }
    }

    /// Move one placement to a new time, for this period only.
    func moveSlot(_ slot: HabitSlot, of habit: Habit, on date: Date, toStartMinute minute: Int) {
        seedPlan(for: habit, on: date)
        let ref = logPage(for: habit, containing: date)
        update(ref) { page in
            guard let logIdx = page.habitLogs.firstIndex(where: { $0.habitId == habit.id }),
                  let slotIdx = page.habitLogs[logIdx].plan.firstIndex(where: { $0.id == slot.id })
            else { return }
            page.habitLogs[logIdx].plan[slotIdx].startMinute = min(max(minute, 0), 24 * 60 - 5)
        }
    }

    /// Give an unplanned habit a time on this day alone.
    func scheduleHabit(_ habit: Habit, on date: Date, at minute: Int, minutes: Int? = nil) {
        seedPlan(for: habit, on: date)
        let ref = logPage(for: habit, containing: date)
        let weekday = habit.cadence == .weekly
            ? Calendar.current.component(.weekday, from: date)
            : nil

        update(ref) { page in
            guard let logIdx = page.habitLogs.firstIndex(where: { $0.habitId == habit.id }) else { return }
            // Reuse a timeless slot for today rather than inventing a second one.
            if let slotIdx = page.habitLogs[logIdx].plan.firstIndex(where: {
                $0.startMinute == nil && $0.falls(on: date, cadence: habit.cadence)
            }) {
                page.habitLogs[logIdx].plan[slotIdx].startMinute = minute
                if let minutes { page.habitLogs[logIdx].plan[slotIdx].minutes = minutes }
            } else {
                page.habitLogs[logIdx].plan.append(
                    HabitSlot(weekday: weekday, startMinute: minute,
                              minutes: habit.metric == .time ? (minutes ?? habit.unplannedMinutes) : nil)
                )
            }
        }
    }

    /// Take a placement back off the clock for this period.
    func unscheduleSlot(_ slot: HabitSlot, of habit: Habit, on date: Date) {
        seedPlan(for: habit, on: date)
        let ref = logPage(for: habit, containing: date)
        update(ref) { page in
            guard let logIdx = page.habitLogs.firstIndex(where: { $0.habitId == habit.id }),
                  let slotIdx = page.habitLogs[logIdx].plan.firstIndex(where: { $0.id == slot.id })
            else { return }
            page.habitLogs[logIdx].plan[slotIdx].startMinute = nil
        }
    }

    /// Throw away this period's arrangement and go back to the habit's own.
    func resetPlan(for habit: Habit, on date: Date) {
        let ref = logPage(for: habit, containing: date)
        update(ref) { page in
            guard let idx = page.habitLogs.firstIndex(where: { $0.habitId == habit.id }) else { return }
            page.habitLogs[idx].ownsPlan = false
            page.habitLogs[idx].plan = []
        }
    }

    /// Is this period running on its own arrangement?
    func hasOwnPlan(for habit: Habit, on date: Date) -> Bool {
        let ref = logPage(for: habit, containing: date)
        return pages[ref.raw]?.habitLogs.first { $0.habitId == habit.id }?.ownsPlan ?? false
    }

    /// Has this particular planned placement been ticked off?
    func isSlotDone(_ slot: HabitSlot, of habit: Habit, on date: Date) -> Bool {
        let ref = logPage(for: habit, containing: date)
        return page(ref).habitLogs.first { $0.habitId == habit.id }?
            .doneSlots.contains(slot.id) ?? false
    }

    /// Tick a planned placement, moving the habit's total by what it's worth.
    func toggleSlot(_ slot: HabitSlot, of habit: Habit, on date: Date) {
        let ref = logPage(for: habit, containing: date)
        let worth = habit.worth(of: slot)

        update(ref) { page in
            if let idx = page.habitLogs.firstIndex(where: { $0.habitId == habit.id }) {
                if page.habitLogs[idx].doneSlots.contains(slot.id) {
                    page.habitLogs[idx].doneSlots.remove(slot.id)
                    page.habitLogs[idx].value = max(0, page.habitLogs[idx].value - worth)
                } else {
                    page.habitLogs[idx].doneSlots.insert(slot.id)
                    page.habitLogs[idx].value += worth
                }
            } else {
                page.habitLogs.append(HabitLog(habitId: habit.id,
                                               value: worth,
                                               doneSlots: [slot.id]))
            }
        }
    }

    // MARK: - Habit history

    /// One period per entry, oldest first: how much was logged against a habit
    /// and what it was aiming for. Reads straight off the day/week pages.
    ///
    /// Deliberately avoids `page(_:)`, which builds an empty `Page` for any ref
    /// that doesn't exist yet. Over a three-year window that's a thousand
    /// throwaway allocations per call, and the history screen asks three times
    /// per render.
    func habitHistory(_ habit: Habit, periods: Int) -> [(ref: PageRef, value: Int)] {
        var result: [(ref: PageRef, value: Int)] = []
        result.reserveCapacity(periods)
        let today = Date()

        for step in stride(from: periods - 1, through: 0, by: -1) {
            let date: Date
            switch habit.cadence {
            case .daily:   date = today.adding(-step, .day)
            case .weekly:  date = today.adding(-step * 7, .day)
            case .monthly: date = today.adding(-step, .month)
            }
            let ref = logPage(for: habit, containing: date)
            let value = pages[ref.raw]?.habitLogs.first { $0.habitId == habit.id }?.value ?? 0
            result.append((ref: ref, value: value))
        }
        return result
    }

    /// Consecutive met periods ending with the most recent completed one.
    /// Today (or this week) doesn't break a streak just by being unfinished.
    func currentStreak(_ habit: Habit) -> Int {
        let history = habitHistory(habit, periods: 400).reversed()
        var streak = 0
        for (index, period) in history.enumerated() {
            if period.value >= habit.target {
                streak += 1
            } else if index == 0 {
                continue   // the period still in progress
            } else {
                break
            }
        }
        return streak
    }

    func bestStreak(_ habit: Habit) -> Int {
        var best = 0, running = 0
        for period in habitHistory(habit, periods: 400) {
            if period.value >= habit.target {
                running += 1
                best = max(best, running)
            } else {
                running = 0
            }
        }
        return best
    }

    /// Share of periods met, counting only ones that have any record at all —
    /// a vault that started last month shouldn't read as 3% complete.
    func completionRate(_ habit: Habit, periods: Int = 90) -> Double? {
        let history = habitHistory(habit, periods: periods).filter { $0.value > 0 }
        guard !history.isEmpty else { return nil }
        let met = history.filter { $0.value >= habit.target }.count
        return Double(met) / Double(history.count)
    }

    func habitValue(_ habit: Habit, on ref: PageRef) -> Int {
        page(ref).habitLogs.first { $0.habitId == habit.id }?.value ?? 0
    }

    func setHabitValue(_ value: Int, for habit: Habit, on ref: PageRef) {
        update(ref) { page in
            if let idx = page.habitLogs.firstIndex(where: { $0.habitId == habit.id }) {
                page.habitLogs[idx].value = max(0, value)
            } else {
                page.habitLogs.append(HabitLog(habitId: habit.id, value: max(0, value)))
            }
        }
    }

    /// The page a habit of this cadence logs against for a given date.
    func logPage(for habit: Habit, containing date: Date) -> PageRef {
        switch habit.cadence {
        case .daily:   return .day(date)
        case .weekly:  return .week(date)
        case .monthly: return .month(date)
        }
    }

    // MARK: - Recurring templates

    func recurringTemplate(id: String) -> RecurringTemplate? {
        recurring.first { $0.id == id }
    }

    func save(_ template: RecurringTemplate) {
        if let idx = recurring.firstIndex(where: { $0.id == template.id }) {
            recurring[idx] = template
        } else {
            recurring.append(template)
        }
        markDirty(.recurring)
    }

    func delete(_ template: RecurringTemplate) {
        recurring.removeAll { $0.id == template.id }
        markDirty(.recurring)
    }

    /// Templates that want to be on this page but haven't been written out yet.
    /// An entry already on the page — even a struck one — counts as handled,
    /// so skipping something doesn't make it nag for the rest of the day.
    func pendingRecurring(for ref: PageRef) -> [RecurringTemplate] {
        let already = Set(page(ref).entries.compactMap(\.recurringId))
        return recurring.filter { $0.fires(on: ref) && !already.contains($0.id) }
    }

    /// Write a recurring template onto a page. Same rule as migration: it has
    /// to be written out by hand, in whatever words the user chooses.
    @discardableResult
    func materialize(_ template: RecurringTemplate,
                     on ref: PageRef,
                     copiedTitle: String) throws -> Entry {
        if settings.requiresRewriteToMigrate {
            guard !copiedTitle.tidiedWhitespace.isEmpty else { throw MigrationError.nothingWritten }
        }
        let title = settings.requiresRewriteToMigrate
            ? copiedTitle.tidiedWhitespace
            : template.title
        // `add` stamps the deadline from the page it lands on.
        let entry = template.makeEntry(on: ref, title: title)
        add(entry, to: ref)
        return entry
    }

    /// Mark a template as dealt with for this page without adding real work.
    func skipRecurring(_ template: RecurringTemplate, on ref: PageRef) {
        var entry = template.makeEntry(on: ref, title: template.title)
        entry.state = .irrelevant
        add(entry, to: ref)
    }

    // MARK: - Apple items

    /// Every Apple identifier already written into the vault, so nothing is
    /// offered to you twice.
    var claimedExternalIds: Set<String> {
        var ids: Set<String> = []
        for page in pages.values {
            for entry in page.entries {
                if let external = entry.externalId { ids.insert(external) }
            }
        }
        return ids
    }

    /// Say "no thanks" to something Apple is offering. Recorded as a struck
    /// entry so it stops being offered without pretending it was done.
    func dismissExternal(_ entry: Entry, on ref: PageRef) {
        var stored = entry
        stored.id = Entry.newID()
        stored.state = .irrelevant
        add(stored, to: ref)
    }

    // MARK: - Project deadline ceiling

    /// Stamp the deadline from wherever the entry now lives. This is the only
    /// thing that ever writes `due`, so a task's deadline and its page can't
    /// disagree: to change when something is owed, you move it.
    private func applyPlacementDeadline(_ entry: inout Entry, on ref: PageRef) {
        if entry.kind != .task || ref.kind != .day {
            entry.alarmMinute = nil
        }
        guard entry.kind == .task else {
            entry.due = nil
            entry.notBefore = nil
            entry.isOpenTask = false
            entry.completedOn = nil
            if entry.kind == .event {
                // A bullet conversion must immediately become a calendar
                // entry, including in the week/month projections.
                entry.date = entry.date ?? ref.anchorDate
            } else {
                entry.date = nil
                entry.startMinute = nil
                entry.durationMinutes = nil
            }
            return
        }
        entry.date = nil
        if ref.kind == .project {
            entry.due = longTask(id: ref.key)?.due
        } else {
            entry.due = ref.deadline
        }
        if let due = entry.due,
           let starts = entry.notBefore,
           Calendar.current.startOfDay(for: starts) > Calendar.current.startOfDay(for: due) {
            entry.notBefore = Calendar.current.startOfDay(for: due)
        }
    }

    /// Would this entry breach its project's deadline? Used to warn before saving.
    func projectDeadlineBreach(for entry: Entry) -> (project: LongTask, ceiling: Date)? {
        guard let projectId = entry.projectId,
              let project = longTask(id: projectId),
              let ceiling = project.due
        else { return nil }

        let limit = Calendar.current.startOfDay(for: ceiling)
        let candidate = entry.kind == .event ? entry.date : entry.due
        guard let candidate, Calendar.current.startOfDay(for: candidate) > limit else { return nil }
        return (project, ceiling)
    }

    /// The same check for a move: landing on a page that starts after the
    /// project's deadline is just as much a breach as a late due date.
    func projectDeadlineBreach(for entry: Entry,
                               movingTo ref: PageRef) -> (project: LongTask, ceiling: Date)? {
        if let breach = projectDeadlineBreach(for: entry) { return breach }
        guard let projectId = entry.projectId,
              let project = longTask(id: projectId),
              let ceiling = project.due,
              let landing = ref.interval?.start ?? ref.anchorDate
        else { return nil }

        let cal = Calendar.current
        guard cal.startOfDay(for: landing) > cal.startOfDay(for: ceiling) else { return nil }
        return (project, ceiling)
    }

    /// The default deadline for a new subtask: its project's.
    func defaultDue(forSubtaskOf ref: PageRef) -> Date? {
        guard ref.kind == .project else { return nil }
        return longTask(id: ref.key)?.due
    }

    // MARK: - Areas

    func area(id: String) -> Area? { areas.first { $0.id == id } }
    func area(slug: String) -> Area? { areas.first { $0.slug == slug } }

    func save(_ area: Area) {
        if let idx = areas.firstIndex(where: { $0.id == area.id }) {
            areas[idx] = area
        } else {
            areas.append(area)
        }
        var page = self.page(area.ref)
        let carried = page.entries
        page.doc = area.document()
        page.entries = carried
        page.flatten(habits: habits)
        pages[area.ref.raw] = page
        markDirty(area: area.slug)
        markDirty(page: area.ref)
    }

    func delete(_ area: Area) {
        areas.removeAll { $0.id == area.id }
        pages[area.ref.raw] = nil
        removeDirectory(at: "areas/\(area.slug)")
        notes.removeAll { $0.path.hasPrefix("\(area.notesFolder)/") }
        longTasks.removeAll { $0.areaId == area.id }
        habits.removeAll { $0.areaId == area.id }
        markDirty(.habits)
    }

    // MARK: - Notes

    func note(path: String) -> NoteDoc? { notes.first { $0.path == path } }

    private func storedNote(path: String) -> NoteDoc? {
        note(path: path) ?? trashedNotes.first { $0.path == path }
    }

    func setPinned(_ pinned: Bool, note: NoteDoc) {
        flushEditorDrafts(affecting: [note.ref.relativePath])
        guard let index = notes.firstIndex(where: { $0.path == note.path }) else { return }
        notes[index].isPinned = pinned
        markDirty(note: note.path)
    }

    func save(_ note: NoteDoc) {
        var stored = note
        stored.modified = Date()
        if let idx = notes.firstIndex(where: { $0.path == note.path }) {
            notes[idx] = stored
        } else if let idx = trashedNotes.firstIndex(where: { $0.path == note.path }) {
            trashedNotes[idx] = stored
        } else {
            notes.append(stored)
        }
        markDirty(note: stored.path)
    }

    /// Synchronous batch commit for the headless harness.
    @discardableResult
    func commitImportedNotes(_ candidates: [NoteDoc]) -> Int {
        let imported = freshImportCandidates(candidates)
        guard !imported.isEmpty else { return candidates.count }
        let payloads = importPayloads(for: imported)

        suppressDiskChangeNotifications = true
        for payload in payloads { write(payload.text, to: payload.path) }
        suppressDiskChangeNotifications = false
        finishImportedNotes(imported, payloads: payloads)
        return candidates.count - imported.count
    }

    /// iPhone imports use this path: atomic file writes happen away from the UI
    /// actor, then the live store and CloudKit are updated once at the end.
    func commitImportedNotesInBackground(_ candidates: [NoteDoc]) async -> Int {
        let imported = freshImportCandidates(candidates)
        guard !imported.isEmpty else { return candidates.count }
        let payloads = importPayloads(for: imported)
        let vaultRoot = root
        let writtenPaths = await Task.detached(priority: .utility) {
            var written: Set<String> = []
            for payload in payloads {
                let destination = vaultRoot.appendingPathComponent(payload.path)
                do {
                    try FileManager.default.createDirectory(
                        at: destination.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try payload.text.write(to: destination, atomically: true, encoding: .utf8)
                    written.insert(payload.path)
                } catch {
                    continue
                }
            }
            return written
        }.value

        let committed = imported.filter { writtenPaths.contains($0.ref.relativePath) }
        let committedPayloads = payloads.filter { writtenPaths.contains($0.path) }
        finishImportedNotes(committed, payloads: committedPayloads)
        return candidates.count - committed.count
    }

    private func freshImportCandidates(_ candidates: [NoteDoc]) -> [NoteDoc] {
        var occupied = Set(notes.map(\.path))
        var imported: [NoteDoc] = []
        for note in candidates where occupied.insert(note.path).inserted {
            imported.append(note)
        }
        return imported
    }

    private func importPayloads(for notes: [NoteDoc]) -> [ImportWritePayload] {
        notes.map {
            ImportWritePayload(path: $0.ref.relativePath,
                               text: $0.document().serialize())
        }
    }

    private func finishImportedNotes(_ imported: [NoteDoc],
                                     payloads: [ImportWritePayload]) {
        guard !imported.isEmpty else { return }
        notes.append(contentsOf: imported)
        var folders = Set(noteFolders)
        for note in imported where !note.folder.isEmpty {
            let components = note.folder.split(separator: "/").map(String.init)
            for count in 1...components.count {
                folders.insert(components.prefix(count).joined(separator: "/"))
            }
        }
        noteFolders = folders.sorted()
        fileCount += imported.count
        let now = Date()
        let syncItems = payloads.map {
            VaultSyncItem(kind: .file, path: $0.path, text: $0.text, modifiedAt: now)
        }
        diskChangeHandler?(.wroteItems(syncItems))
        watchChangeHandler?()
        raycastChangeHandler?()
        widgetChangeHandler?()
        notificationChangeHandler?()
        alarmChangeHandler?()
    }

    /// Move a note into Dian's synced 30-day trash. The trash copy is written
    /// first, then the old path is deleted at once, so the note is never only
    /// in memory and other devices cannot keep resurrecting it as a live note.
    /// Returns false, changing nothing, when the trash copy can't be written.
    @discardableResult
    func delete(_ note: NoteDoc) -> Bool {
        guard note.trashedAt == nil else {
            permanentlyDelete(note)
            return true
        }
        flushEditorDrafts(affecting: [note.ref.relativePath])
        var trashed = self.note(path: note.path) ?? note
        trashed.originalPath = note.path
        trashed.trashedAt = Date()
        trashed.path = "_trash/\(UUID().uuidString)"
        trashed.modified = Date()
        guard write(trashed.document().serialize(), to: trashed.ref.relativePath) else { return false }

        removeFile(at: note.ref.relativePath)
        notes.removeAll { $0.path == note.path }
        indexRows.removeAll { $0.destination == .note(note.path) }
        trashedNotes.append(trashed)
        return true
    }

    /// Bring a note back from the trash. The restored note is written first,
    /// then the trash copy removed, so it is never only in memory. Returns
    /// false, changing nothing, when the restored note can't be written.
    @discardableResult
    func restore(_ note: NoteDoc) -> Bool {
        guard note.trashedAt != nil else { return false }
        var restored = note
        if noteNameIsAvailable(note.title) {
            let fallback = note.title.replacingOccurrences(of: "/", with: "-")
            restored.path = uniquePath(note.originalPath ?? fallback)
        } else {
            let restoredTitle = uniqueAvailableNoteTitle(note.title)
            restored.title = restoredTitle
            let originalFolder = note.originalPath.map {
                ($0 as NSString).deletingLastPathComponent
            } ?? ""
            let safeTitle = restoredTitle.replacingOccurrences(of: "/", with: "-")
            let desiredPath = originalFolder.isEmpty ? safeTitle : "\(originalFolder)/\(safeTitle)"
            restored.path = uniquePath(desiredPath)
        }
        restored.trashedAt = nil
        restored.originalPath = nil
        restored.modified = Date()
        guard write(restored.document().serialize(), to: restored.ref.relativePath) else { return false }

        removeFile(at: note.ref.relativePath)
        trashedNotes.removeAll { $0.path == note.path }
        notes.append(restored)
        if !restored.folder.isEmpty { createFolder(restored.folder) }
        return true
    }

    func permanentlyDelete(_ note: NoteDoc) {
        notes.removeAll { $0.path == note.path }
        trashedNotes.removeAll { $0.path == note.path }
        removeFile(at: note.ref.relativePath)
        indexRows.removeAll { $0.destination == .note(note.path) }
    }

    func emptyNoteTrash() {
        for note in trashedNotes { removeFile(at: note.ref.relativePath) }
        trashedNotes.removeAll()
        removeDirectory(at: "notes/_trash")
    }

    private func purgeExpiredNoteTrash() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? .distantPast
        let expired = trashedNotes.filter { ($0.trashedAt ?? .distantFuture) < cutoff }
        for note in expired { permanentlyDelete(note) }
    }

    func noteNameIsAvailable(_ title: String, excluding path: String? = nil) -> Bool {
        let wanted = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !notes.contains {
            $0.path != path && $0.title.caseInsensitiveCompare(wanted) == .orderedSame
        }
    }

    private func uniqueAvailableNoteTitle(_ desired: String) -> String {
        let base = desired.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return "Untitled" }
        return NoteNaming.numbered(base, taken: takenNoteTitles())
    }

    /// Every live note's title, lowercased, for `NoteNaming.numbered`.
    private func takenNoteTitles(excluding path: String? = nil) -> Set<String> {
        Set(notes.lazy.filter { $0.path != path }.map { $0.title.lowercased() })
    }

    /// `desired` if no live note has that path in any capitalisation (the
    /// disk is case-insensitive), otherwise `desired (2)`, `desired (3)`…
    private func uniqueNotePath(_ desired: String, excluding path: String? = nil) -> String {
        let taken = Set(notes.lazy.filter { $0.path != path }.map { $0.path.lowercased() })
        guard taken.contains(desired.lowercased()) else { return desired }
        var counter = 2
        while taken.contains(NoteNaming.withNumber(desired, counter).lowercased()) { counter += 1 }
        return NoteNaming.withNumber(desired, counter)
    }

    /// Make a note in `folder` ("" is the notes root). A title another note
    /// already has, in any capitalisation and anywhere in the vault, gets
    /// " (2)", " (3)"…: one numbering rule for every way of naming a note.
    /// The file follows the title.
    @discardableResult
    func createNote(titled title: String, in folder: String) -> NoteDoc {
        let finalTitle = NoteNaming.numbered(title, taken: takenNoteTitles())
        let file = NoteNaming.fileName(for: finalTitle)
        let path = uniqueNotePath(folder.isEmpty ? file : "\(folder)/\(file)")
        let note = NoteDoc(path: path, title: finalTitle)
        save(note)
        return note
    }

    /// A new note, "untitled" (or "untitled (2)"…), waiting for its title.
    @discardableResult
    func createUntitledNote(in folder: String) -> NoteDoc {
        createNote(titled: NoteNaming.untitled, in: folder)
    }

    /// Give a note the name written in its title field. A name another note
    /// has, in any capitalisation, is numbered (" (2)") rather than refused;
    /// the file and every link to the note follow, as `rename` does. An empty
    /// name changes nothing. Returns the note's path afterwards, or nil if
    /// nothing changed.
    @discardableResult
    func retitleNote(_ path: String, to wanted: String) -> String? {
        let trimmed = wanted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let before = note(path: path) else { return nil }
        flushEditorDrafts(affecting: [before.ref.relativePath])
        guard var current = note(path: path), trimmed != current.title else { return nil }
        let title = NoteNaming.numbered(trimmed, taken: takenNoteTitles(excluding: path))
        guard title != current.title else { return nil }
        let file = NoteNaming.fileName(for: title)
        let folder = current.folder
        let newPath = uniqueNotePath(folder.isEmpty ? file : "\(folder)/\(file)", excluding: path)
        current.title = title
        if newPath == path {
            save(current)
            return path
        }
        guard rename(current, to: newPath) else { return nil }
        return newPath
    }

    /// Called when you leave a note. An untitled note left empty is deleted
    /// outright, not trashed, unless `deletingEmpty` is false (backgrounding,
    /// where the editor is still on screen). Anything else is left alone: the
    /// body never names a note, so one with text and no title stays
    /// "untitled".
    @discardableResult
    func settleUntitledNote(_ path: String, deletingEmpty: Bool = true) -> UntitledSettlement {
        guard deletingEmpty, let current = note(path: path), NoteNaming.isUntitled(current.title) else {
            return .kept
        }
        flushEditorDrafts(affecting: [current.ref.relativePath])
        guard let settled = note(path: path),
              settled.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .kept }
        permanentlyDelete(settled)
        return .deleted
    }

    /// Move a note into another folder. No ritual for this one — organising
    /// notes isn't a commitment, it's tidying, and making you retype a filename
    /// to drag it into a folder would be friction with nothing behind it.
    @discardableResult
    func move(_ note: NoteDoc, toFolder folder: String) -> Bool {
        let destination = folder.isEmpty ? note.name : "\(folder)/\(note.name)"
        guard destination != note.path else { return true }
        return rename(note, to: uniquePath(destination))
    }

    /// Move a set of notes into one folder. Every note that can move does;
    /// each one reports what happened, so the sheet can say "2 of 3 moved"
    /// and name the rest. A clashing file name gets a number, as a single
    /// move does, so a refusal means the note is gone or the disk said no.
    func moveNotes(_ notes: [NoteDoc], toFolder folder: String) -> [NoteMoveOutcome] {
        notes.map { requested in
            guard let current = note(path: requested.path) else {
                return .failed(title: requested.title, reason: "is no longer there")
            }
            guard current.folder != folder else { return .alreadyThere }
            let destination = uniquePath(folder.isEmpty ? current.name : "\(folder)/\(current.name)")
            guard rename(current, to: destination) else {
                return .failed(title: current.title, reason: "couldn't be moved: the disk refused")
            }
            return .moved(destination)
        }
    }

    /// Move a whole folder inside another, carrying its notes and subfolders.
    /// Refuses a parent already holding that name in any capitalisation: on a
    /// case-insensitive disk the two would silently merge into one directory.
    @discardableResult
    func moveFolder(_ path: String, into parent: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        let destination = parent.isEmpty ? name : "\(parent)/\(name)"
        let taken = subfolders(of: parent).contains {
            $0 != path && $0.caseInsensitiveCompare(destination) == .orderedSame
        }
        guard !taken else { return false }
        return relocateFolder(path, to: destination)
    }

    /// Rename a folder where it stands. Refuses an empty, hidden, too-long or
    /// control-character name, a slash, the Trash's name, and a name another
    /// folder already has in any capitalisation. A change of capitals alone
    /// works: the directory moves in one step, which a case-insensitive disk
    /// allows.
    @discardableResult
    func renameFolder(_ path: String, to newName: String) -> Bool {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix("."),
              name.utf8.count <= 255,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { return false }
        let parent = (path as NSString).deletingLastPathComponent
        let destination = parent.isEmpty ? name : "\(parent)/\(name)"
        guard destination != path else { return true }
        guard path != "_trash", destination.caseInsensitiveCompare("_trash") != .orderedSame else {
            return false
        }
        let taken = subfolders(of: parent).contains {
            $0 != path && $0.caseInsensitiveCompare(destination) == .orderedSame
        }
        guard !taken else { return false }
        return relocateFolder(path, to: destination)
    }

    @discardableResult
    private func relocateFolder(_ path: String, to destination: String) -> Bool {
        // Refuse to move a folder into itself or its own descendant.
        guard destination != path, !destination.hasPrefix(path + "/") else { return false }
        guard !noteFolders.contains(destination) else { return false }

        // Outstanding writes land at the old paths first. Then the directory
        // moves in one filesystem step, so its notes, empty subfolders and any
        // non-note files travel together, nothing is ever only in memory, and
        // a name the disk rejects stops here with nothing moved.
        flush()
        guard moveDirectory(from: "notes/\(path)", to: "notes/\(destination)") else { return false }

        // Only notes *inside* the folder follow. A note named like the folder
        // (`work.md` beside `work/`, common in imported Obsidian vaults) stays.
        for note in notes where note.path.hasPrefix(path + "/") {
            retarget(note, to: destination + String(note.path.dropFirst(path.count)))
        }
        let moved = noteFolders.filter { $0 == path || $0.hasPrefix(path + "/") }
        noteFolders.removeAll { $0 == path || $0.hasPrefix(path + "/") }
        noteFolders.append(destination)
        noteFolders += moved.map { destination + String($0.dropFirst(path.count)) }
        noteFolders = Array(Set(noteFolders)).sorted()

        // Index rows pointing at the folder or anything under it follow it. A
        // row still carrying the folder's old name takes the new one.
        let oldName = (path as NSString).lastPathComponent
        let newName = (destination as NSString).lastPathComponent
        for idx in indexRows.indices {
            guard case .folder(let target) = indexRows[idx].destination,
                  target == path || target.hasPrefix(path + "/") else { continue }
            indexRows[idx].destination = .folder(destination + String(target.dropFirst(path.count)))
            if target == path, indexRows[idx].title == oldName { indexRows[idx].title = newName }
        }
        // So should its lock — moving a folder mustn't quietly unlock it.
        relocateFolderLocks(from: path, to: destination)
        return true
    }

    /// Append a counter rather than clobbering a note that's already there.
    private func uniquePath(_ desired: String) -> String {
        guard note(path: desired) != nil else { return desired }
        var counter = 2
        while note(path: NoteNaming.withNumber(desired, counter)) != nil { counter += 1 }
        return NoteNaming.withNumber(desired, counter)
    }

    /// Folders a note or folder could be moved into, excluding itself and its
    /// own descendants.
    func moveTargets(excluding path: String = "") -> [String] {
        var all = noteFolders
        for note in notes where !note.folder.isEmpty { all.append(note.folder) }
        var unique = Set(all)
        if !path.isEmpty {
            unique = unique.filter { $0 != path && !$0.hasPrefix(path + "/") }
        }
        return unique.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    @discardableResult
    func rename(_ note: NoteDoc, to newPath: String) -> Bool {
        guard newPath != note.path else { return true }
        guard self.note(path: newPath) == nil else { return false }
        // Organizing notes must preserve the last keystrokes in every editor
        // whose links may change. Resolve references before changing identity.
        flush()
        guard self.note(path: note.path) != nil else { return false }
        // The file moves before anything changes in memory, in one filesystem
        // step, so a crash or a failed move never leaves the note only in memory.
        guard moveFile(from: note.ref.relativePath,
                       to: PageRef.note(newPath).relativePath) else { return false }
        retarget(note, to: newPath)
        return true
    }

    /// Point a note, every link that resolves to it, and its Index rows at a
    /// new path. Its file must already be there.
    private func retarget(_ note: NoteDoc, to newPath: String) {
        guard var moved = self.note(path: note.path) else { return }
        let targets = Set(notes.flatMap(\.outboundLinks)).filter { resolveLink($0)?.path == note.path }
        let oldTitle = moved.title
        moved.path = newPath
        moved.title = note.title
        var replacements: [String: String] = [:]
        for target in targets {
            let explicitPath = target == note.path || target.contains("/")
            let titleIsUnique = !notes.contains { $0.path != note.path && $0.title.caseInsensitiveCompare(moved.title) == .orderedSame }
            replacements[target] = explicitPath || !titleIsUnique ? newPath : moved.title
        }
        notes.removeAll { $0.path == note.path }
        notes.append(moved)
        for index in notes.indices {
            let updated = notes[index].body.rewritingWikiLinks(replacements)
            if updated != notes[index].body {
                notes[index].body = updated
                markDirty(note: notes[index].path)
            }
        }
        markDirty(note: newPath)
        for index in indexRows.indices where indexRows[index].destination == .note(note.path) {
            indexRows[index].destination = .note(newPath)
            if indexRows[index].title == oldTitle { indexRows[index].title = moved.title }
        }
    }

    /// Immediate child folders of `folder` ("" is the notes root). Folders are
    /// real directories, so an empty one still exists.
    func subfolders(of folder: String) -> [String] {
        let prefix = folder.isEmpty ? "" : folder + "/"
        var found: Set<String> = []

        for note in notes where note.path.hasPrefix(prefix) {
            let parts = String(note.path.dropFirst(prefix.count)).split(separator: "/")
            if parts.count > 1 { found.insert(prefix + parts[0]) }
        }
        for dir in noteFolders where dir.hasPrefix(prefix) && dir != folder {
            let parts = String(dir.dropFirst(prefix.count)).split(separator: "/")
            if parts.count == 1 { found.insert(prefix + parts[0]) }
        }
        return found.sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    /// `path` is relative to `notes/`, unless it's one of an area's own folders,
    /// which live under `areas/<slug>/`.
    func createFolder(_ path: String) {
        guard !path.isEmpty else { return }
        let onDisk = path.hasPrefix("areas/") ? path : "notes/\(path)"
        let url = root.appendingPathComponent(onDisk)
        let existed = FileManager.default.fileExists(atPath: url.path)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            if !existed { notifyDiskChange(.createdFolder(onDisk)) }
        } catch {
            return
        }
        if !path.hasPrefix("areas/"), !noteFolders.contains(path) {
            noteFolders.append(path)
            noteFolders.sort()
        }
    }

    /// Trash every note in a folder, then remove the folder. Files dian can't
    /// show (anything but notes and hidden files) go to `notes/_trash` with
    /// the directory, kept until the trash is emptied, rather than deleted
    /// unseen. If a note can't be trashed, the folder and everything in it
    /// stay, locks and Index rows included.
    func deleteFolder(_ path: String) {
        let contained = notes.filter { $0.path.hasPrefix(path + "/") }
        var everythingTrashed = true
        for note in contained where !delete(note) { everythingTrashed = false }
        guard everythingTrashed else { return }
        let directory = "notes/\(path)"
        if holdsVisibleFiles(directory) {
            let kept = "notes/_trash/\(UUID().uuidString)"
            guard moveDirectoryAside(from: directory, to: kept) else { return }
        } else {
            removeDirectory(at: directory)
        }
        noteFolders.removeAll { $0 == path || $0.hasPrefix(path + "/") }
        indexRows.removeAll {
            guard case .folder(let target) = $0.destination else { return false }
            return target == path || target.hasPrefix(path + "/")
        }
        removeFolderLocks(under: path)
    }

    func notes(in folder: String) -> [NoteDoc] {
        notes.filter { $0.folder == folder }.sorted(by: NoteDoc.naturalOrder)
    }

    /// Resolve a `[[wiki link]]` by path first, then by title.
    func resolveLink(_ target: String) -> NoteDoc? {
        note(path: target)
            ?? notes.first { $0.title.caseInsensitiveCompare(target) == .orderedSame }
            ?? notes.first { $0.name.caseInsensitiveCompare(target) == .orderedSame }
    }

    func backlinks(to note: NoteDoc) -> [NoteDoc] {
        notes.filter { candidate in
            candidate.path != note.path && candidate.outboundLinks.contains { resolveLink($0)?.path == note.path }
        }
    }

    // MARK: - History

    /// Days that have a summary, newest first.
    func historyEntries() -> [(ref: PageRef, summary: String)] {
        pages.values
            .filter { $0.ref.kind == .day && !$0.summary.isEmpty }
            .sorted { ($0.ref.anchorDate ?? .distantPast) > ($1.ref.anchorDate ?? .distantPast) }
            .map { ($0.ref, $0.summary) }
    }

    // MARK: - Dirty tracking & persistence

    private func markDirty(page ref: PageRef) {
        guard !suppressDirty else { return }
        dirtyPages.insert(ref.raw)
        scheduleSave()
    }

    private func markDirty(project id: String) {
        guard !suppressDirty else { return }
        dirtyProjects.insert(id)
        scheduleSave()
    }

    private func markDirty(area slug: String) {
        guard !suppressDirty else { return }
        dirtyAreas.insert(slug)
        scheduleSave()
    }

    private func markDirty(note path: String) {
        guard !suppressDirty else { return }
        dirtyNotes.insert(path)
        scheduleSave()
    }

    private func markDirty(_ file: GlobalFile) {
        guard !suppressDirty else { return }
        dirtyFlags.insert(file)
        scheduleSave()
    }

    /// Coalesce writes — typing in a prelude shouldn't hit the disk per keystroke.
    private func scheduleSave() {
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            self?.flush()
        }
    }

    func registerEditorDraftFlusher(id: UUID,
                                    relativePath: String? = nil,
                                    _ flusher: @escaping () -> Void) {
        editorDraftFlushers[id] = (relativePath, flusher)
    }

    func unregisterEditorDraftFlusher(id: UUID) {
        editorDraftFlushers[id] = nil
    }

    /// Write everything outstanding. Called on the debounce and on backgrounding.
    func flush() {
        flushEditorDrafts(affecting: nil)
        flushPendingWrites()
    }

    private func flushEditorDrafts(affecting paths: Set<String>?) {
        if let paths, paths.isEmpty { return }
        // Copy first: a disappearing editor may unregister while committing.
        for item in Array(editorDraftFlushers.values) {
            if let paths,
               let relativePath = item.relativePath,
               !paths.contains(relativePath) {
                continue
            }
            item.flush()
        }
    }

    private func flushPendingWrites() {
        saveTimer?.invalidate()
        saveTimer = nil

        for raw in dirtyPages {
            guard let ref = PageRef(raw: raw), var page = pages[raw] else { continue }
            // An untouched page shouldn't leave an empty file behind.
            if page.isEmpty && ref.kind != .project && ref.kind != .area {
                pages[raw] = nil
                removeFile(at: ref.relativePath)
                continue
            }
            page.flatten(habits: habits)
            pages[raw] = page
            write(page.doc.serialize(), to: ref.relativePath)
        }
        dirtyPages.removeAll()

        for id in dirtyProjects {
            guard let task = longTask(id: id) else { continue }
            var page = self.page(task.ref)
            page.doc = task.document()
            page.flatten(habits: habits)
            pages[task.ref.raw] = page
            write(page.doc.serialize(), to: task.ref.relativePath)
        }
        dirtyProjects.removeAll()

        for slug in dirtyAreas {
            guard let area = area(slug: slug) else { continue }
            var page = self.page(area.ref)
            page.doc = area.document()
            page.flatten(habits: habits)
            pages[area.ref.raw] = page
            write(page.doc.serialize(), to: area.ref.relativePath)
        }
        dirtyAreas.removeAll()

        for path in dirtyNotes {
            guard let note = storedNote(path: path) else { continue }
            write(note.document().serialize(), to: note.ref.relativePath)
        }
        dirtyNotes.removeAll()

        for file in dirtyFlags {
            switch file {
            case .index:    write(indexDocument().serialize(), to: "index.md")
            case .settings: write(settings.document().serialize(), to: "settings.md")
            case .habits:   write(habitsDocument().serialize(), to: "habits.md")
            case .recurring: write(recurringDocument().serialize(), to: "recurring.md")
            case .rituals: write(ritualsDocument().serialize(), to: "rituals.md")
            }
        }
        dirtyFlags.removeAll()
    }

    private func indexDocument() -> MarkdownDocument {
        var doc = MarkdownDocument()
        doc.set("type", "index")
        doc.ensureSections(["Sections"])
        doc.setBody(indexRows.map { $0.encode() }.joined(separator: "\n"), of: "Sections")
        return doc
    }

    private func recurringDocument() -> MarkdownDocument {
        var doc = MarkdownDocument()
        doc.set("type", "recurring")
        doc.ensureSections(["Recurring"])
        doc.setBody(recurring.map { $0.encode() }.joined(separator: "\n"), of: "Recurring")
        return doc
    }

    private func ritualsDocument() -> MarkdownDocument {
        var doc = MarkdownDocument()
        doc.set("type", "rituals")
        doc.set("vaultFormat", int: VaultFormat.current)
        doc.set("minimumReader", int: VaultFormat.minimumReader)
        doc.set("writerBuild", VaultFormat.writerBuild)
        doc.ensureSections(["Seen"])
        doc.setBody(seenJournalPromptIDs.sorted().map { "- \($0)" }.joined(separator: "\n"),
                    of: "Seen")
        return doc
    }

    func markJournalPromptsSeen(_ prompts: [JournalPrompt]) {
        let before = seenJournalPromptIDs.count
        seenJournalPromptIDs.formUnion(prompts.map(\.id))
        guard seenJournalPromptIDs.count != before else { return }
        markDirty(.rituals)
    }

    private func habitsDocument() -> MarkdownDocument {
        var doc = MarkdownDocument()
        doc.set("type", "habits")
        doc.ensureSections(["Habits"])
        doc.setBody(habits.map { $0.encode() }.joined(separator: "\n"), of: "Habits")
        return doc
    }

    // MARK: - Disk primitives

    @discardableResult
    private func write(_ text: String, to relativePath: String) -> Bool {
        let url = root.appendingPathComponent(relativePath)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            notifyDiskChange(.wroteFile(relativePath))
            return true
        } catch {
            // The in-memory model remains dirty only until the next explicit
            // mutation. Disk failures are surfaced by sync status when relevant.
            return false
        }
    }

    /// Whether a directory still holds a file other than a hidden one
    /// (`.DS_Store` and the like are disposable).
    private func holdsVisibleFiles(_ relativePath: String) -> Bool {
        let walker = FileManager.default.enumerator(
            at: root.appendingPathComponent(relativePath),
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles])
        while let url = walker?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                return true
            }
        }
        return false
    }

    /// Move a directory out of the way without announcing its contents to
    /// sync: only the old directory's deletion is synced.
    private func moveDirectoryAside(from oldPath: String, to newPath: String) -> Bool {
        let fm = FileManager.default
        let destination = root.appendingPathComponent(newPath)
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try fm.moveItem(at: root.appendingPathComponent(oldPath), to: destination)
        } catch {
            return false
        }
        notifyDiskChange(.deletedDirectory(oldPath))
        return true
    }

    /// Move a file in one filesystem step, so it exists at one path or the
    /// other at every instant. A change of capitals alone works too: on a
    /// case-insensitive disk both paths are the same file, which writing the
    /// new path and then removing the old one would delete. Never overwrites.
    /// A file that was never written has nothing to move.
    private func moveFile(from oldPath: String, to newPath: String) -> Bool {
        let fm = FileManager.default
        let source = root.appendingPathComponent(oldPath)
        guard fm.fileExists(atPath: source.path) else { return true }
        let destination = root.appendingPathComponent(newPath)
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try fm.moveItem(at: source, to: destination)
        } catch {
            return false
        }
        // Save before delete, so sync never holds only the deletion.
        notifyDiskChange(.wroteFile(newPath))
        notifyDiskChange(.deletedFile(oldPath))
        return true
    }

    /// Move a directory and everything in it in one filesystem step. Never
    /// merges into an existing directory; a capitals-only rename works. Sync
    /// hears of every Markdown file and folder at the new path before the old
    /// directory's deletion. A folder never written to disk is just created.
    private func moveDirectory(from oldPath: String, to newPath: String) -> Bool {
        let fm = FileManager.default
        let source = root.appendingPathComponent(oldPath)
        let destination = root.appendingPathComponent(newPath)
        let existed = fm.fileExists(atPath: source.path)
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            if existed {
                try fm.moveItem(at: source, to: destination)
            } else {
                try fm.createDirectory(at: destination, withIntermediateDirectories: false)
            }
        } catch {
            return false
        }

        notifyDiskChange(.createdFolder(newPath))
        let depth = destination.standardizedFileURL.pathComponents.count
        let walker = fm.enumerator(at: destination,
                                   includingPropertiesForKeys: [.isDirectoryKey],
                                   options: [.skipsHiddenFiles])
        while let url = walker?.nextObject() as? URL {
            let tail = url.standardizedFileURL.pathComponents.dropFirst(depth)
            let relative = newPath + "/" + tail.joined(separator: "/")
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                notifyDiskChange(.createdFolder(relative))
            } else if url.pathExtension == "md" {
                notifyDiskChange(.wroteFile(relative))
            }
        }
        if existed { notifyDiskChange(.deletedDirectory(oldPath)) }
        return true
    }

    private func removeFile(at relativePath: String) {
        let url = root.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
            notifyDiskChange(.deletedFile(relativePath))
        } catch {}
    }

    private func removeDirectory(at relativePath: String) {
        let url = root.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
            notifyDiskChange(.deletedDirectory(relativePath))
        } catch {}
    }

    private func notifyDiskChange(_ change: VaultDiskChange) {
        if !suppressDiskChangeNotifications { diskChangeHandler?(change) }
        watchChangeHandler?()
        raycastChangeHandler?()
        widgetChangeHandler?()
        notificationChangeHandler?()
        alarmChangeHandler?()
    }

    // MARK: - Sync boundary

    /// A stable disk snapshot for the CloudKit record provider. Empty note
    /// folders are included because they otherwise have no Markdown file.
    func syncSnapshot() -> [VaultSyncItem] {
        flush()
        return VaultSyncDisk.snapshot(at: root)
    }

    func syncItem(kind: VaultSyncItemKind, path: String) -> VaultSyncItem? {
        VaultSyncDisk.item(at: root, kind: kind, path: path)
    }

    /// Apply a bounded CKSyncEngine fetch chunk. Only the touched Markdown
    /// projections are reparsed; reloading every file made even a small opening
    /// sync hitch in proportion to the user's entire notes library.
    func applyRemoteChanges(files: [VaultRemoteFileChange],
                            folders: [VaultRemoteFolderChange],
                            deletions: [VaultRemoteDeletionChange]) -> VaultRemoteBatchResult {
        let affectedEditorPaths = Set(
            files.map(\.path) + deletions.compactMap { $0.kind == .file ? $0.path : nil }
        )
        flushEditorDrafts(affecting: affectedEditorPaths)
        flushPendingWrites()
        suppressDiskChangeNotifications = true
        defer { suppressDiskChangeNotifications = false }

        var result = VaultRemoteBatchResult()
        var changedDisk = false
        var changedFiles: Set<String> = []
        var deletedFiles: Set<String> = []
        var createdFolders: Set<String> = []
        var deletedFolders: Set<String> = []
        var fileCountDelta = 0

        for folder in folders where isSafeSyncPath(folder.path, kind: .folder) {
            if adoptCapitals(of: folder.path, changedFiles: &changedFiles,
                             deletedFiles: &deletedFiles, createdFolders: &createdFolders,
                             deletedFolders: &deletedFolders) { changedDisk = true }
            let url = root.appendingPathComponent(folder.path)
            let existed = FileManager.default.fileExists(atPath: url.path)
            do {
                try FileManager.default.createDirectory(at: url,
                                                        withIntermediateDirectories: true)
                result.appliedFolderIDs.insert(folder.id)
                changedDisk = changedDisk || !existed
                if !existed { createdFolders.insert(folder.path) }
            } catch {}
        }

        for change in files where isSafeSyncPath(change.path, kind: .file) {
            if adoptCapitals(of: change.path, changedFiles: &changedFiles,
                             deletedFiles: &deletedFiles, createdFolders: &createdFolders,
                             deletedFolders: &deletedFolders) { changedDisk = true }
            let localItem = VaultSyncDisk.item(at: root, kind: .file, path: change.path)
            let outcome: VaultMergeOutcome
            if let localItem, let local = localItem.text {
                outcome = VaultConflictMerger.merge(
                    base: change.baseText,
                    local: local,
                    remote: change.remoteText,
                    path: change.path,
                    remoteWins: change.remoteModifiedAt >= localItem.modifiedAt
                )
            } else {
                outcome = VaultMergeOutcome(text: change.remoteText, conflictText: nil)
            }

            write(outcome.text, to: change.path)
            changedDisk = true
            changedFiles.insert(change.path)
            if localItem == nil, !change.path.hasPrefix("conflicts/") {
                fileCountDelta += 1
            }

            var conflictItem: VaultSyncItem?
            if let conflict = outcome.conflictText {
                let path = conflictPath(for: change.path)
                write(conflict, to: path)
                conflictItem = VaultSyncDisk.item(at: root, kind: .file, path: path)
            }
            result.appliedFiles.append(VaultAppliedRemoteFile(
                id: change.id,
                outcome: outcome,
                conflictItem: conflictItem
            ))
        }

        for change in deletions {
            guard isSafeSyncPath(change.path, kind: change.kind) else {
                result.deletionResults[change.id] = false
                continue
            }

            // Another device changed its capitals: on a case-insensitive disk
            // the old path now names the renamed item, which deleting through
            // it would destroy. The old name is already gone.
            if let spelled = spelledOnDisk(change.path), spelled != change.path {
                if change.kind == .file {
                    deletedFiles.insert(change.path)
                    changedFiles.insert(spelled)
                } else {
                    deletedFolders.insert(change.path)
                    createdFolders.insert(spelled)
                }
                changedDisk = true
                result.deletionResults[change.id] = true
                continue
            }

            if change.kind == .file,
               let local = VaultSyncDisk.item(at: root, kind: .file, path: change.path)?.text {
                // No ancestor means this file has never completed an upload or
                // fetch. An offline edit likewise survives a remote tombstone.
                guard let base = change.baseText, local == base else {
                    result.deletionResults[change.id] = false
                    continue
                }
            }

            let url = root.appendingPathComponent(change.path)
            if change.kind == .folder,
               let children = try? FileManager.default.contentsOfDirectory(atPath: url.path),
               !children.isEmpty {
                result.deletionResults[change.id] = false
                continue
            }

            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                    changedDisk = true
                    if change.kind == .file {
                        deletedFiles.insert(change.path)
                        if !change.path.hasPrefix("conflicts/") { fileCountDelta -= 1 }
                    } else {
                        deletedFolders.insert(change.path)
                    }
                }
                result.deletionResults[change.id] = true
            } catch {
                result.deletionResults[change.id] = false
            }
        }

        if changedDisk {
            refreshRemoteProjections(changedFiles: changedFiles,
                                     deletedFiles: deletedFiles,
                                     createdFolders: createdFolders,
                                     deletedFolders: deletedFolders,
                                     fileCountDelta: fileCountDelta)
        }
        return result
    }

    /// An existing item's vault-relative path as the disk spells it. On a
    /// case-insensitive disk this can differ in capitals from the path asked for.
    private func spelledOnDisk(_ relativePath: String) -> String? {
        let url = root.appendingPathComponent(relativePath)
        guard FileManager.default.fileExists(atPath: url.path),
              let rootPath = try? root.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath,
              let path = try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
        else { return nil }
        let rootParts = URL(fileURLWithPath: rootPath).pathComponents
        let parts = URL(fileURLWithPath: path).pathComponents
        guard parts.count > rootParts.count else { return nil }
        return parts.dropFirst(rootParts.count).joined(separator: "/")
    }

    /// Another device renamed a note or folder by capitals alone. On a
    /// case-insensitive disk the incoming path names the existing item, so
    /// writing it would keep the old capitals here. Rename each such part of
    /// the path on disk first, in one step each, and re-read whatever moved.
    private func adoptCapitals(of syncPath: String,
                               changedFiles: inout Set<String>,
                               deletedFiles: inout Set<String>,
                               createdFolders: inout Set<String>,
                               deletedFolders: inout Set<String>) -> Bool {
        guard syncPath.hasPrefix("notes/") else { return false }
        let parts = syncPath.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return false }
        var adopted = false
        for end in 2...parts.count {
            let wanted = parts[..<end].joined(separator: "/")
            guard let spelled = spelledOnDisk(wanted), spelled != wanted,
                  spelled.caseInsensitiveCompare(wanted) == .orderedSame else { continue }
            do {
                try FileManager.default.moveItem(at: root.appendingPathComponent(spelled),
                                                 to: root.appendingPathComponent(wanted))
            } catch {
                return adopted
            }
            adopted = true
            for note in notes {
                let old = note.ref.relativePath
                guard old == spelled || old.hasPrefix(spelled + "/") else { continue }
                deletedFiles.insert(old)
                changedFiles.insert(wanted + String(old.dropFirst(spelled.count)))
            }
            let oldFolder = String(spelled.dropFirst("notes/".count))
            let newFolder = String(wanted.dropFirst("notes/".count))
            for folder in noteFolders where folder == oldFolder || folder.hasPrefix(oldFolder + "/") {
                deletedFolders.insert("notes/" + folder)
                createdFolders.insert("notes/" + newFolder + String(folder.dropFirst(oldFolder.count)))
            }
        }
        return adopted
    }

    /// Keep the observable model in step with remote disk mutations without a
    /// whole-vault `load()`. This is intentionally synchronous and small: the
    /// Cloud layer feeds it bounded chunks and yields between them.
    private func refreshRemoteProjections(changedFiles: Set<String>,
                                          deletedFiles: Set<String>,
                                          createdFolders: Set<String>,
                                          deletedFolders: Set<String>,
                                          fileCountDelta: Int) {
        for path in deletedFiles where !path.hasPrefix("conflicts/") {
            removeProjection(at: path)
        }

        for path in changedFiles where !path.hasPrefix("conflicts/") {
            removeProjection(at: path)
            let url = root.appendingPathComponent(path)
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            ingest(text: text,
                   relativeParts: path.split(separator: "/").map(String.init),
                   url: url)
            rememberNoteFolders(containing: path)
        }

        for path in createdFolders { rememberNoteFolder(path) }
        for path in deletedFolders { forgetNoteFolder(path) }
        noteFolders = Array(Set(noteFolders)).sorted()

        fileCount = max(0, fileCount + fileCountDelta)
        conflictCopies = VaultSyncDisk.conflictCopies(at: root)
        if indexRows.isEmpty { withoutDirtying { indexRows = IndexRow.defaults } }
        reconcileIndexBuiltIns()
        isLoaded = true
    }

    /// Remove the old parsed value for one physical Markdown path before its
    /// replacement is ingested. The filename fallback also handles an older or
    /// hand-edited document whose frontmatter id no longer matches its path.
    private func removeProjection(at relativePath: String) {
        let matchingPages = pages.compactMap { raw, page in
            page.ref.relativePath == relativePath ? raw : nil
        }
        for raw in matchingPages { pages[raw] = nil }

        if relativePath.hasPrefix("projects/"), relativePath.hasSuffix(".md") {
            let fallback = URL(fileURLWithPath: relativePath)
                .deletingPathExtension().lastPathComponent
            longTasks.removeAll { $0.ref.relativePath == relativePath || $0.id == fallback }
            pages[PageRef.project(fallback).raw] = nil
        } else if relativePath.hasPrefix("areas/"), relativePath.hasSuffix("/area.md") {
            let fallback = URL(fileURLWithPath: relativePath)
                .deletingLastPathComponent().lastPathComponent
            areas.removeAll { $0.ref.relativePath == relativePath || $0.slug == fallback }
            pages[PageRef.area(fallback).raw] = nil
        }

        notes.removeAll { $0.ref.relativePath == relativePath }
        trashedNotes.removeAll { $0.ref.relativePath == relativePath }

        switch relativePath {
        case "index.md":
            withoutDirtying { indexRows = [] }
        case "settings.md":
            withoutDirtying { settings = VaultSettings() }
        case "habits.md":
            habits = []
        case "recurring.md":
            recurring = []
        case "rituals.md":
            seenJournalPromptIDs = []
        default:
            break
        }
    }

    private func rememberNoteFolders(containing filePath: String) {
        guard filePath.hasPrefix("notes/"), !filePath.hasPrefix("notes/_trash/") else { return }
        let pieces = filePath.split(separator: "/").map(String.init)
        guard pieces.count > 2 else { return }
        for end in 2..<pieces.count {
            noteFolders.append(pieces[1..<end].joined(separator: "/"))
        }
    }

    private func rememberNoteFolder(_ syncPath: String) {
        guard syncPath.hasPrefix("notes/"), !syncPath.hasPrefix("notes/_trash") else { return }
        let relative = String(syncPath.dropFirst("notes/".count))
        let pieces = relative.split(separator: "/").map(String.init)
        guard !pieces.isEmpty else { return }
        for end in 1...pieces.count {
            noteFolders.append(pieces[..<end].joined(separator: "/"))
        }
    }

    private func forgetNoteFolder(_ syncPath: String) {
        guard syncPath.hasPrefix("notes/") else { return }
        let relative = String(syncPath.dropFirst("notes/".count))
        noteFolders.removeAll { $0 == relative || $0.hasPrefix(relative + "/") }
    }

    /// Apply a fetched file after first flushing any debounced editor text.
    /// The returned document may contain a union of local and remote entries.
    @discardableResult
    func applyRemoteFile(path: String,
                         text remote: String,
                         base: String?,
                         remoteModifiedAt: Date) -> VaultMergeOutcome? {
        applyRemoteChanges(
            files: [VaultRemoteFileChange(id: path,
                                          path: path,
                                          remoteText: remote,
                                          baseText: base,
                                          remoteModifiedAt: remoteModifiedAt)],
            folders: [],
            deletions: []
        ).appliedFiles.first?.outcome
    }

    func applyRemoteFolder(path: String) {
        _ = applyRemoteChanges(files: [],
                               folders: [VaultRemoteFolderChange(id: path, path: path)],
                               deletions: [])
    }

    /// A remote delete only wins over an unchanged local file. Offline edits
    /// survive and are re-uploaded instead of disappearing.
    @discardableResult
    func applyRemoteDeletion(kind: VaultSyncItemKind,
                             path: String,
                             base: String?) -> Bool {
        let result = applyRemoteChanges(
            files: [],
            folders: [],
            deletions: [VaultRemoteDeletionChange(id: path,
                                                   kind: kind,
                                                   path: path,
                                                   baseText: base)]
        )
        return result.deletionResults[path] ?? false
    }

    func conflictText(for copy: VaultConflictCopy) -> String? {
        guard copy.path.hasPrefix("conflicts/"),
              isSafeSyncPath(copy.path, kind: .file)
        else { return nil }
        return VaultSyncDisk.item(at: root, kind: .file, path: copy.path)?.text
    }

    func currentText(for copy: VaultConflictCopy) -> String? {
        guard !copy.originalPath.hasPrefix("conflicts/"),
              isSafeSyncPath(copy.originalPath, kind: .file)
        else { return nil }
        return VaultSyncDisk.item(at: root, kind: .file, path: copy.originalPath)?.text
    }

    func deleteConflictCopy(_ copy: VaultConflictCopy) {
        guard conflictCopies.contains(where: { $0.id == copy.id }),
              copy.path.hasPrefix("conflicts/"),
              isSafeSyncPath(copy.path, kind: .file)
        else { return }
        removeFile(at: copy.path)
        conflictCopies.removeAll { $0.id == copy.id }
    }

    var resolvedConflictCopies: [VaultConflictCopy] {
        VaultSyncDisk.conflictCopies(at: root, resolved: true)
    }

    func applyConflictMerge(_ copy: VaultConflictCopy, expectedCurrent: String?,
                            expectedPreserved: String, draft: ConflictMergeDraft) throws {
        guard isSafeSyncPath(copy.originalPath, kind: .file),
              !copy.originalPath.hasPrefix("conflicts/") else { throw ConflictResolutionError.invalid }
        flushEditorDrafts(affecting: [copy.originalPath])
        flushPendingWrites()
        guard conflictCopies.contains(copy), conflictText(for: copy) == expectedPreserved,
              currentText(for: copy) == expectedCurrent else { throw ConflictResolutionError.changed }
        let baseline = MarkdownDocument.parse(expectedCurrent ?? expectedPreserved)
        let result = MarkdownDocument.parse(draft.document().serialize())
        guard baseline["type"] != nil,
              ["type", "id", "date", "week", "month", "created", "vaultFormat", "minimumReader", "writerBuild"].allSatisfy({ result[$0] == baseline[$0] })
        else { throw ConflictResolutionError.invalid }
        if let heading = ConflictMergeDraft.entryHeading(type: baseline["type"]),
           result.body(of: heading) != baseline.body(of: heading) { throw ConflictResolutionError.invalid }

        // Preserve both reviewed versions before replacing the active file.
        // Resolved archives sync, but do not reappear as pending conflicts.
        for (role, source) in [("current", expectedCurrent), ("alternate", Optional(expectedPreserved))] {
            guard let text = source else { continue }
            let filename = String(conflictPath(for: copy.originalPath).dropFirst("conflicts/".count))
            let path = "conflicts/resolved/\(role)-\(UUID().uuidString)-\(filename)"
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            notifyDiskChange(.wroteFile(path))
        }
        let target = root.appendingPathComponent(copy.originalPath)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try result.serialize().write(to: target, atomically: true, encoding: .utf8)
        refreshRemoteProjections(changedFiles: [copy.originalPath], deletedFiles: [],
                                 createdFolders: [], deletedFolders: [],
                                 fileCountDelta: expectedCurrent == nil ? 1 : 0)
        notifyDiskChange(.wroteFile(copy.originalPath))
        try FileManager.default.removeItem(at: root.appendingPathComponent(copy.path))
        notifyDiskChange(.deletedFile(copy.path))
        conflictCopies.removeAll { $0.id == copy.id }
    }

    /// Resolve against the exact versions the reviewer saw. Flush live drafts
    /// before comparing so a second window or incoming sync cannot be discarded.
    @discardableResult
    func resolveConflict(_ copy: VaultConflictCopy, expectedCurrent: String?,
                         expectedPreserved: String, recover: Bool) throws -> NoteDoc? {
        flushEditorDrafts(affecting: [copy.originalPath])
        flushPendingWrites()
        guard conflictCopies.contains(where: { $0.id == copy.id }),
              conflictText(for: copy) == expectedPreserved,
              currentText(for: copy) == expectedCurrent else {
            throw ConflictResolutionError.changed
        }
        var recovered: NoteDoc?
        if recover {
            let title = "Recovered " + URL(fileURLWithPath: copy.originalPath)
                .deletingPathExtension().lastPathComponent
            var note = NoteDoc(path: "Recovered/\(UUID().uuidString)", title: title)
            note.body = "Recovered from \(copy.originalPath)\n\n" + expectedPreserved
            // Recovery must not turn a locked note into an unlocked copy.
            if copy.originalPath.hasPrefix("notes/") {
                let path = String(copy.originalPath.dropFirst(6).dropLast(3))
                note.isLocked = isLocked(note: self.note(path: path) ?? NoteDoc(path: path))
                let document = MarkdownDocument.parse(expectedPreserved)
                note.isLocked = note.isLocked || document.bool("locked")
            }
            let payloads = importPayloads(for: [note])
            let url = root.appendingPathComponent(note.ref.relativePath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try payloads[0].text.write(to: url, atomically: true, encoding: .utf8)
            finishImportedNotes([note], payloads: payloads)
            recovered = note
        }
        // Throw on deletion failure: the review remains available to retry.
        try FileManager.default.removeItem(at: root.appendingPathComponent(copy.path))
        notifyDiskChange(.deletedFile(copy.path))
        conflictCopies.removeAll { $0.id == copy.id }
        return recovered
    }

    private func isSafeSyncPath(_ path: String, kind: VaultSyncItemKind) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.split(separator: "/", omittingEmptySubsequences: false).contains("..")
        else { return false }
        switch kind {
        case .file: return URL(fileURLWithPath: path).pathExtension == "md"
        case .folder: return path.hasPrefix("notes/")
        case .audio: return false
        }
    }

    private func conflictPath(for original: String) -> String {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        var allowed = CharacterSet.alphanumerics
        allowed.formUnion(CharacterSet(charactersIn: "-_."))
        let safeName = "v2-" + (original.addingPercentEncoding(withAllowedCharacters: allowed)
            ?? UUID().uuidString)
        return "conflicts/\(stamp)--\(safeName)"
    }

    /// Seed the three global files so a brand-new vault is a real vault on disk.
    func bootstrapIfNeeded() {
        let indexURL = root.appendingPathComponent("index.md")
        guard !FileManager.default.fileExists(atPath: indexURL.path) else { return }
        dirtyFlags = [.index, .settings, .habits, .recurring, .rituals]
        flush()
    }

    // MARK: - Export

    /// Copy the whole vault somewhere the user can keep it. The app's own copy
    /// is untouched, so an exported folder can't corrupt the app's state.
    func exportCopy() throws -> URL {
        flush()
        let stamp = DateKey.day(Date())
        // A unique staging parent keeps a second export from invalidating a
        // folder that is still open in the system document picker.
        let stagingRoot = URL.temporaryDirectory
            .appendingPathComponent("dian-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingRoot,
                                                withIntermediateDirectories: true)
        let destination = stagingRoot
            .appendingPathComponent("dian-vault-\(stamp)", isDirectory: true)
        try FileManager.default.copyItem(at: root, to: destination)
        return destination
    }
}
