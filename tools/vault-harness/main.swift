//  Headless checks of dian's vault layer.
//  Each section is its own function — top-level code type-checks as one scope
//  and gets very slow otherwise.

import Foundation

var failures = 0
var checks = 0

func check(_ condition: Bool, _ label: String, _ detail: String = "") {
    checks += 1
    if condition {
        print("  ok   " + label)
    } else {
        failures += 1
        print("  FAIL " + label + (detail.isEmpty ? "" : " — " + detail))
    }
}

func section(_ name: String) { print("") ; print(name) }

// ---------------------------------------------------------------- markdown

func testMarkdown() {
    section("markdown document")

    var doc = MarkdownDocument()
    doc.set("type", "day")
    doc.set("date", "2026-07-28")
    doc.set("summary", "Shipped the parser.\nCalled mom.")
    doc.ensureSections(["Prelude", "Log", "Habits", "Reflection"])
    doc.setBody("# Heading\n\nSome **bold** text.", of: "Prelude")
    doc.setBody("- [ ] a task <!--dian id=t1 kind=task-->", of: "Log")

    let reparsed = MarkdownDocument.parse(doc.serialize())

    check(reparsed["type"] == "day", "frontmatter string round-trips")

    let summary: String = reparsed["summary"] ?? ""
    check(summary == "Shipped the parser.\nCalled mom.",
          "embedded newline survives frontmatter", summary.debugDescription)

    let prelude: String = reparsed.body(of: "Prelude")
    check(prelude == "# Heading\n\nSome **bold** text.",
          "section body round-trips", prelude.debugDescription)

    let headings: [String] = reparsed.sections.map { $0.heading }
    check(headings == ["Prelude", "Log", "Habits", "Reflection"],
          "section order preserved", headings.joined(separator: ","))

    // A `##` inside a fenced code block must not become a heading.
    let raw = "---\ntype: note\n---\n\n## Body\n\n```\n## not a heading\n```\n"
    let fenced: [String] = MarkdownDocument.parse(raw).sections.map { $0.heading }
    check(fenced == ["Body"], "## inside a code fence isn't a section",
          fenced.joined(separator: ","))
}

// ------------------------------------------------------------------ entries

func testEntryCodec() {
    section("entry codec")

    var entry = Entry(kind: .task, title: "Do the reading")
    entry.detail = "chapter 4\nand the appendix"
    entry.signifiers = [.priority, .explore]
    entry.importance = 8
    entry.flexibility = 3
    entry.projectId = "p_thesis"
    entry.notificationLeadMinutes = 15
    entry.notificationAtTime = false
    entry.alarmMinute = 7 * 60 + 15

    let encoded: String = EntryCodec.encode([entry])
    let decoded: [Entry] = EntryCodec.decode(section: encoded, home: PageRef.day(Date()))

    check(decoded.count == 1, "one entry decodes from one entry")
    guard let d = decoded.first else { return }

    check(d.id == entry.id, "id round-trips")
    check(d.title == "Do the reading", "title round-trips", d.title)
    check(d.detail == "chapter 4\nand the appendix",
          "multi-line detail round-trips", d.detail.debugDescription)
    check(d.signifiers.contains(.priority) && d.signifiers.contains(.explore)
            && d.signifiers.count == 2,
          "signifiers round-trip")
    check(d.importance == 8 && d.flexibility == 3, "ratings round-trip")

    check(d.projectId == "p_thesis", "project backlink round-trips")
    check(d.notificationLeadMinutes == 15 && d.notificationAtTime == false,
          "per-entry notification overrides round-trip")
    check(d.alarmMinute == 435,
          "a task-only phone alarm round-trips separately from notifications")

    entry.isOpenTask = true
    entry.completedOn = DateKey.date(fromDay: "2026-09-06")
    let stateEncoded: String = EntryCodec.encode(entry).joined(separator: "\n")
    let stateDecoded: Entry? = EntryCodec.decodeLine(
        stateEncoded,
        home: PageRef.day(DateKey.date(fromDay: "2026-09-07") ?? Date())
    )
    check(stateDecoded?.isOpenTask == true
            && stateDecoded?.completedOn.map(DateKey.day) == "2026-09-06",
          "open-task flag and completion date round-trip")

    // Older files have only the [x] marker. They remain completed and can be
    // written back without inventing a completion date.
    let legacyLine = "- [x] legacy completion <!--dian id=legacy-done kind=task-->"
    let legacy = EntryCodec.decodeLine(
        legacyLine,
        home: PageRef.day(DateKey.date(fromDay: "2026-09-07") ?? Date())
    )
    let legacyRoundTrip = legacy.flatMap {
        EntryCodec.decodeLine(EntryCodec.encode($0).joined(separator: "\n"), home: $0.home)
    }
    check(legacy?.state == .done && legacy?.completedOn == nil
            && legacyRoundTrip?.state == .done && legacyRoundTrip?.completedOn == nil,
          "a legacy completed record remains completed without a date")

    let legacyWeek = EntryCodec.decodeLine(
        "- [ ] broad legacy <!--dian id=legacy-week kind=task-->",
        home: .week(DateKey.date(fromDay: "2026-09-07") ?? Date())
    )
    let legacyDay = EntryCodec.decodeLine(
        "- [ ] ordinary day <!--dian id=legacy-day kind=task-->",
        home: .day(DateKey.date(fromDay: "2026-09-07") ?? Date())
    )
    check(legacyWeek?.isOpenTask == true && legacyDay?.isOpenTask == false,
          "legacy broad tasks infer Open visibility while ordinary day tasks do not")
}

func testBulletMarkers() {
    section("bujo markers")

    var cases: [(line: String, state: EntryState, kind: EntryKind)] = []
    cases.append((line: "- [ ] open <!--dian id=a kind=task-->", state: .open, kind: .task))
    cases.append((line: "- [x] done <!--dian id=b kind=task-->", state: .done, kind: .task))
    cases.append((line: "- [>] moved <!--dian id=c kind=task-->", state: .migrated, kind: .task))
    cases.append((line: "- [<] parked <!--dian id=d kind=task-->", state: .scheduled, kind: .task))
    cases.append((line: "- [-] struck <!--dian id=e kind=task-->", state: .irrelevant, kind: .task))
    cases.append((line: "- \u{25CB} dentist <!--dian id=f kind=event-->", state: .open, kind: .event))
    cases.append((line: "- \u{2014} an idea <!--dian id=g kind=note-->", state: .open, kind: .note))
    cases.append((line: "- \u{25CB} ~~off~~ <!--dian id=h kind=event-->", state: .irrelevant, kind: .event))

    for testCase in cases {
        let parsed: Entry? = EntryCodec.decodeLine(testCase.line, home: PageRef.inbox)
        let gotState: EntryState = parsed?.state ?? .open
        let gotKind: EntryKind = parsed?.kind ?? .note
        let ok: Bool = (parsed != nil) && gotState == testCase.state && gotKind == testCase.kind
        check(ok, "marker parses: " + testCase.kind.rawValue + "/" + testCase.state.rawValue,
              gotKind.rawValue + "/" + gotState.rawValue)
    }

    // Foreign markdown must be left alone, not swallowed as an entry.
    let plain: Entry? = EntryCodec.decodeLine("- just a plain list item", home: PageRef.inbox)
    check(plain == nil, "a plain bullet without dian metadata is not an entry")

    // Strikethrough on an event survives a full round trip.
    var cancelled = Entry(kind: .event, title: "cancelled thing")
    cancelled.state = .irrelevant
    let rtEncoded: String = EntryCodec.encode([cancelled])
    let rt: [Entry] = EntryCodec.decode(section: rtEncoded, home: PageRef.inbox)
    let title: String = rt.first?.title ?? "nil"
    check(title == "cancelled thing" && rt.first?.state == .irrelevant,
          "struck event round-trips without keeping ~~ in the title", title)
}

// ------------------------------------------------------------------- store

func testPersistence(_ root: URL) -> VaultStore {
    section("store: persistence")

    let vault = VaultStore(root: root)
    vault.bootstrapIfNeeded()

    let today: Date = DateKey.date(fromDay: "2026-07-28") ?? Date()
    let dayRef = PageRef.day(today)

    var homework = Entry(kind: .task, title: "Do homework")
    homework.importance = 6
    vault.add(homework, to: dayRef)

    var dentist = Entry(kind: .event, title: "Dentist")
    dentist.date = today
    dentist.startMinute = 870
    dentist.durationMinutes = 45
    vault.add(dentist, to: dayRef)

    vault.settings.quickCatchDefaultKind = .event
    vault.settings.quickCatchSwipeTop = LaunchQuickCatchShortcut(kind: .today)
    vault.settings.quickCatchSwipeBottom = LaunchQuickCatchShortcut(
        kind: .note, target: "reference/110"
    )
    vault.settings.quickCatchSwipeLeft = LaunchQuickCatchShortcut(
        kind: .project, target: "project-alpha"
    )
    vault.settings.quickCatchSwipeRight = LaunchQuickCatchShortcut(kind: .monthlyLog)
    let openedDay = JournalPrompt(phase: .opening, ref: dayRef)
    vault.markJournalPromptsSeen([openedDay])

    vault.update(dayRef) { page in page.summary = "A quiet Tuesday." }
    vault.flush()

    let dayFile: URL = root.appendingPathComponent(dayRef.relativePath)
    check(FileManager.default.fileExists(atPath: dayFile.path),
          "day page written to disk", dayRef.relativePath)

    // Reload from disk into a fresh store — the real round trip.
    let reloaded = VaultStore(root: root)
    let entries: [Entry] = reloaded.entries(on: dayRef)
    check(entries.count == 2, "both entries survive a reload", String(entries.count))

    let hasTask: Bool = entries.contains { $0.title == "Do homework" && $0.importance == 6 }
    check(hasTask, "task survives with its rating")

    let hasEvent: Bool = entries.contains { $0.title == "Dentist" && $0.startMinute == 870 }
    check(hasEvent, "event survives with its time")

    let summary: String = reloaded.page(dayRef).summary
    check(summary == "A quiet Tuesday.", "day summary survives", summary)
    check(reloaded.historyEntries().count == 1, "summary shows up in History")
    check(reloaded.settings.quickCatchDefaultKind == .event,
          "the Quick Catch default kind survives a reload")
    check(reloaded.settings.quickCatchSwipeTop.kind == .today,
          "a fixed Quick Catch swipe survives a reload")
    check(reloaded.settings.quickCatchSwipeBottom
            == LaunchQuickCatchShortcut(kind: .note, target: "reference/110"),
          "a Quick Catch note swipe keeps its nested path")
    check(reloaded.settings.quickCatchSwipeLeft
            == LaunchQuickCatchShortcut(kind: .project, target: "project-alpha"),
          "a Quick Catch project swipe keeps its target")
    check(reloaded.settings.quickCatchSwipeRight.kind == .monthlyLog,
          "each Quick Catch edge persists independently")
    check(reloaded.seenJournalPromptIDs.contains(openedDay.id),
          "completed opening and closing rituals survive a vault reload")

    let settingsText = (try? String(contentsOf: root.appendingPathComponent("settings.md"),
                                    encoding: .utf8)) ?? ""
    let settingsDoc = MarkdownDocument.parse(settingsText)
    check(settingsDoc.int("vaultFormat") == VaultFormat.current
          && settingsDoc["writerBuild"] != nil,
          "settings advertise the vault format and writer build")

    return reloaded
}

func testExport(_ vault: VaultStore) {
    section("store: exporting")

    do {
        let exported = try vault.exportCopy()
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        check(fm.fileExists(atPath: exported.path, isDirectory: &isDirectory)
              && isDirectory.boolValue,
              "export creates a vault folder")
        check(fm.fileExists(atPath: exported.appendingPathComponent("settings.md").path),
              "export contains the vault's Markdown files")

        let second = try vault.exportCopy()
        check(second != exported && fm.fileExists(atPath: exported.path),
              "a second export does not invalidate the first")
        try? fm.removeItem(at: exported.deletingLastPathComponent())
        try? fm.removeItem(at: second.deletingLastPathComponent())
    } catch {
        check(false, "export completes", error.localizedDescription)
    }
}

func testMarkdownNoteImport(_ root: URL) {
    section("store: Markdown note import")

    let fm = FileManager.default
    let vaultRoot = URL.temporaryDirectory
        .appendingPathComponent("dian-import-vault-\(UUID().uuidString)", isDirectory: true)
    let source = URL.temporaryDirectory
        .appendingPathComponent("Obsidian Test \(UUID().uuidString)", isDirectory: true)
    let projects = source.appendingPathComponent("Projects", isDirectory: true)
    try? fm.createDirectory(at: projects, withIntermediateDirectories: true)
    try? fm.createDirectory(at: source.appendingPathComponent(".obsidian", isDirectory: true),
                            withIntermediateDirectories: true)

    let planText = "# Plan\n\nAn imported note.\n\n## Next\n\n- Link [[Idea]]\n"
    let ideaText = "---\ntags: [seed]\n---\n\n# Idea\n\nKeep the original YAML too.\n"
    try? planText.write(to: projects.appendingPathComponent("Plan.md"),
                        atomically: true, encoding: .utf8)
    try? ideaText.write(to: source.appendingPathComponent("Idea.markdown"),
                        atomically: true, encoding: .utf8)
    try? Data([0, 1, 2]).write(to: source.appendingPathComponent("drawing.png"))
    try? "{}".write(to: source.appendingPathComponent(".obsidian/config.json"),
                     atomically: true, encoding: .utf8)

    let vault = VaultStore(root: vaultRoot)
    let report = vault.importNotes(from: [source])
    let importedRoot = source.lastPathComponent

    check(report.importedFiles == 2, "a folder recursively imports its Markdown files")
    check(report.skippedFiles == 1, "non-Markdown files are ignored")
    check(vault.note(path: "\(importedRoot)/Projects/Plan") != nil,
          "the selected folder and nested structure are preserved")
    check(vault.note(path: "\(importedRoot)/Idea") != nil,
          ".markdown files import alongside .md files")

    let reloaded = VaultStore(root: vaultRoot)
    let plan = reloaded.note(path: "\(importedRoot)/Projects/Plan")
    let idea = reloaded.note(path: "\(importedRoot)/Idea")
    check(plan?.body.contains("## Next") == true,
          "level-two headings survive the dian note round trip")
    check(idea?.body.contains("tags: [seed]") == true,
          "source YAML is preserved as note content")
    check(plan?.outboundLinks == ["Idea"] && reloaded.resolveLink("Idea")?.path == idea?.path,
          "Obsidian wiki links remain usable")

    try? "changed elsewhere".write(to: projects.appendingPathComponent("Plan.md"),
                                    atomically: true, encoding: .utf8)
    let afterSourceEdit = VaultStore(root: vaultRoot)
    check(afterSourceEdit.note(path: "\(importedRoot)/Projects/Plan")?.body.contains("## Next") == true,
          "the import is a copy, not a live link to its source")

    let second = vault.importNotes(from: [source])
    check(second.importedFiles == 2 && second.renamedRoots == 1
          && vault.note(path: "\(importedRoot) (2)/Idea") != nil,
          "importing again never overwrites the first copy")

    var batchEvents = 0
    var singleWriteEvents = 0
    vault.diskChangeHandler = { change in
        switch change {
        case .wroteItems(let items): batchEvents += items.count == 220 ? 1 : 0
        case .wroteFile: singleWriteEvents += 1
        default: break
        }
    }
    let bulkFiles = (1...220).map { number in
        PreparedNoteImport.File(relativeFolder: "",
                                stem: "Note \(number)",
                                markdown: "# Note \(number)\n\nImported in one large batch.",
                                created: nil,
                                modified: nil)
    }
    let bulkPrepared = PreparedNoteImport(
        selections: [.init(rootName: "Bulk", files: bulkFiles)],
        skippedFiles: 0,
        failedFiles: 0
    )
    let bulk = vault.importNotes(bulkPrepared)
    check(bulk.importedFiles == 220 && vault.note(path: "Bulk/Note 220") != nil,
          "more than 200 notes commit as one batch")
    check(batchEvents == 1 && singleWriteEvents == 0,
          "a large import emits one batched sync event")
    let bulkReload = VaultStore(root: vaultRoot)
    check(bulkReload.notes.filter { $0.path.hasPrefix("Bulk/") }.count == 220,
          "the complete large batch survives reload")

    try? fm.removeItem(at: source)
    try? fm.removeItem(at: vaultRoot)
}

// ------------------------------------------------------------- migration

func testMigration(_ vault: VaultStore) {
    section("store: the migration ritual")

    let today: Date = DateKey.date(fromDay: "2026-07-28") ?? Date()
    let dayRef = PageRef.day(today)
    let tomorrow = PageRef.day(today.adding(1, .day))

    guard let source = vault.entries(on: dayRef).first(where: { $0.title == "Do homework" })
    else {
        check(false, "found the task to migrate")
        return
    }

    // Writing nothing at all is refused — the writing is the whole filter.
    var refused = false
    do {
        _ = try vault.migrate(source, to: tomorrow, copiedTitle: "   ", copiedDetail: nil)
    } catch {
        refused = true
    }
    check(refused, "an empty rewrite is refused")

    let untouched: Bool = vault.entries(on: dayRef).contains {
        $0.id == source.id && $0.state == .open
    }
    check(untouched, "a refused migration leaves the original untouched")

    // It need not match the original: the words are the user's, and stray
    // whitespace is tidied on the way in.
    var moved: Entry?
    do {
        moved = try vault.migrate(source, to: tomorrow,
                                  copiedTitle: "  Homework,   the maths one ", copiedDetail: nil)
    } catch {
        check(false, "a rewrite in the user's own words is accepted", String(describing: error))
    }

    guard let copy = moved else { return }

    check(copy.title == "Homework, the maths one",
          "the copy is titled as written, whitespace tidied", copy.title)

    check(copy.home == tomorrow, "the copy lives on the destination page")
    check(copy.state == .open, "the copy is open")
    check(copy.id != source.id, "the copy is a new entry, not the same one twice")
    check(copy.migratedFrom == dayRef, "the copy remembers where it came from")

    let tombstone: Entry? = vault.entries(on: dayRef).first { $0.id == source.id }
    let tombState: String = tombstone?.state.rawValue ?? "missing"
    check(tombstone?.state == .migrated, "the original becomes a > migrated mark", tombState)
    check(tombstone?.migratedTo == tomorrow, "the mark points at the destination")
    check(tombstone?.migratedToId == copy.id, "the mark points at the copy")

    if let tomb = tombstone {
        check(vault.liveEntry(following: tomb)?.id == copy.id,
              "the trail can be followed to the live task")
    }

    // The task now lives in exactly one place. Retitling doesn't make a second
    // copy, and the original is a tombstone rather than live work.
    var liveCopies = 0
    for page in vault.pages.values {
        for entry in page.entries where entry.state.isOutstanding {
            if entry.id == copy.id || entry.id == source.id { liveCopies += 1 }
        }
    }
    check(liveCopies == 1, "exactly one live copy exists after a migration", String(liveCopies))
}

func testDescriptionStaysBehind(_ vault: VaultStore) {
    section("store: descriptions travel only if copied")

    let today: Date = DateKey.date(fromDay: "2026-07-28") ?? Date()
    let dayRef = PageRef.day(today)
    let tomorrow = PageRef.day(today.adding(1, .day))

    var withDetail = Entry(kind: .task, title: "Email the registrar")
    withDetail.detail = "ask about the transfer credit"
    vault.add(withDetail, to: dayRef)

    guard let stored = vault.entries(on: dayRef).first(where: {
        $0.title == "Email the registrar"
    }) else {
        check(false, "found the task with a description")
        return
    }

    let leftBehind: Entry? = try? vault.migrate(stored, to: tomorrow,
                                                copiedTitle: "Email the registrar",
                                                copiedDetail: nil)
    let carried: String = leftBehind?.detail ?? "nil"
    check(carried == "", "a description not copied is left behind", carried.debugDescription)

    // A description written afresh travels as written — it doesn't have to
    // reproduce the original.
    var ownWords = Entry(kind: .task, title: "Book the studio")
    ownWords.detail = "the one on Mercer"
    vault.add(ownWords, to: dayRef)
    guard let studio = vault.entries(on: dayRef).first(where: { $0.title == "Book the studio" })
    else { return }

    let rewritten: Entry? = try? vault.migrate(studio, to: tomorrow,
                                               copiedTitle: "Studio",
                                               copiedDetail: "the one on Mercer St, ask for Ana")
    let landedDetail: String = rewritten?.detail ?? "nil"
    check(landedDetail == "the one on Mercer St, ask for Ana",
          "a description in the user's own words travels as written", landedDetail)
    check(rewritten?.title == "Studio", "and so does a shortened title",
          rewritten?.title ?? "nil")

    // The rewritten bullet is allowed to become a different kind, gain a
    // brand-new description, and take a place on the destination day calendar.
    var thought = Entry(kind: .note, title: "Maybe call Ana")
    vault.add(thought, to: dayRef)
    guard let storedThought = vault.entries(on: dayRef).first(where: { $0.title == thought.title })
    else { return }

    let planned: Entry? = try? vault.migrate(
        storedThought,
        to: tomorrow,
        copiedTitle: "Call Ana",
        copiedDetail: "Ask about the fall booking",
        migratedKind: .task,
        startMinute: 9 * 60 + 30,
        durationMinutes: 25
    )
    check(planned?.kind == .task, "a migration can rewrite the bullet kind")
    check(planned?.detail == "Ask about the fall booking",
          "a migration can add a description the original never had",
          planned?.detail ?? "nil")
    check(planned?.startMinute == 570 && planned?.durationMinutes == 25,
          "a migration can schedule a time on its destination day")
}

func testFutureScheduling(_ vault: VaultStore) {
    section("store: scheduling into the future log")

    let today: Date = DateKey.date(fromDay: "2026-07-28") ?? Date()
    let dayRef = PageRef.day(today)
    let laterMonth = PageRef.month(Date().adding(3, .month))

    var parked = Entry(kind: .task, title: "Renew the passport")
    vault.add(parked, to: dayRef)
    guard let stored = vault.entries(on: dayRef).first(where: {
        $0.title == "Renew the passport"
    }) else { return }
    parked = stored

    _ = try? vault.migrate(parked, to: laterMonth,
                           copiedTitle: "Renew the passport", copiedDetail: nil)

    let mark: Entry? = vault.entries(on: dayRef).first { $0.id == parked.id }
    let got: String = mark?.state.rawValue ?? "missing"
    check(mark?.state == .scheduled, "moving into a future month marks it < scheduled", got)
}

// ---------------------------------------------------------------- habits

func testHabits(_ vault: VaultStore, root: URL) -> VaultStore {
    section("store: habits")

    let today: Date = DateKey.date(fromDay: "2026-07-28") ?? Date()
    let dayRef = PageRef.day(today)

    var reading = Habit(name: "read")
    reading.cadence = .daily
    reading.metric = .time
    reading.target = 30
    vault.save(reading)

    vault.setHabitValue(20, for: reading, on: dayRef)
    check(vault.habitValue(reading, on: dayRef) == 20, "habit progress records")
    vault.setHabitValue(35, for: reading, on: dayRef)
    vault.flush()

    let reloaded = VaultStore(root: root)
    let back: Habit? = reloaded.habits.first { $0.name == "read" }
    check(back?.metric == .time && back?.target == 30, "habit definition survives a reload")

    let value: Int = reloaded.habitValue(back ?? reading, on: dayRef)
    check(value == 35, "habit progress survives a reload", String(value))

    return reloaded
}

// --------------------------------------------------------------- long tasks

func testLongTasks(_ vault: VaultStore, root: URL) {
    section("store: long tasks")

    let today: Date = DateKey.date(fromDay: "2026-07-28") ?? Date()
    let dayRef = PageRef.day(today)

    var deck = LongTask(title: "Rebuild the deck")
    deck.start = DateKey.date(fromDay: "2026-07-10")
    deck.due = DateKey.date(fromDay: "2026-08-20")
    vault.save(deck)
    check(vault.longTaskState(of: deck) == .pending,
          "a new long task starts pending")

    let step = Entry(kind: .task, title: "Measure the frame")
    vault.add(step, to: deck.ref)
    guard let stored = vault.entries(on: deck.ref).first else {
        check(false, "subtask was added to the project page")
        return
    }
    check(stored.projectId == deck.id,
          "a bullet added to a project page belongs to the project")

    // Placing a subtask on a day moves it but keeps it linked home.
    let placed: Entry? = try? vault.migrate(stored, to: dayRef,
                                            copiedTitle: "Measure the frame", copiedDetail: nil)
    check(placed?.home == dayRef, "a subtask can be placed onto a day")
    check(placed?.projectId == deck.id, "a placed subtask still belongs to its project")

    let subtasks: [Entry] = vault.subtasks(of: deck)
    check(subtasks.contains { $0.id == placed?.id },
          "the project still shows a subtask that lives on a day")

    let directDay = PageRef.day(DateKey.date(fromDay: "2026-08-03") ?? today)
    var directStep = Entry(kind: .task, title: "Order the boards")
    directStep.projectId = deck.id
    vault.add(directStep, to: directDay)
    let directlyPlaced = vault.entries(on: directDay).first { $0.title == directStep.title }
    check(directlyPlaced?.projectId == deck.id && directlyPlaced?.due == directDay.deadline,
          "a new subtask can be born on a dated page without migration")
    check(vault.entries(on: deck.ref).allSatisfy { $0.migratedToId != directlyPlaced?.id },
          "directly dating a new subtask creates no migration tombstone")

    let julyDate: Date = DateKey.date(fromDay: "2026-07-15") ?? Date()
    let augustDate: Date = DateKey.date(fromDay: "2026-08-15") ?? Date()
    guard let july = Calendar.current.dateInterval(of: .month, for: julyDate),
          let august = Calendar.current.dateInterval(of: .month, for: augustDate)
    else { return }

    check(vault.longTasks(in: july).contains { $0.id == deck.id },
          "a long task shows in the month it starts")
    check(vault.longTasks(in: august).contains { $0.id == deck.id },
          "an unfinished long task keeps showing in later months")

    let beforeStart = PageRef.day(DateKey.date(fromDay: "2026-07-09") ?? today).interval!
    let activeDay = PageRef.day(DateKey.date(fromDay: "2026-07-28") ?? today).interval!
    let dueDay = PageRef.day(DateKey.date(fromDay: "2026-08-20") ?? today).interval!
    let afterDue = PageRef.day(DateKey.date(fromDay: "2026-08-21") ?? today).interval!
    check(!vault.longTasks(in: beforeStart).contains { $0.id == deck.id },
          "a long task stays out of days before it starts")
    check(vault.longTasks(in: activeDay).contains { $0.id == deck.id },
          "a running long task is applicable to a day inside its span")
    check(vault.longTasks(in: dueDay).contains { $0.id == deck.id },
          "a long task remains applicable on its due day")
    check(vault.longTasks(in: afterDue).contains { $0.id == deck.id },
          "an unfinished long task stays visible after its due day")

    var railings = LongTask(title: "Replace the railings")
    railings.parentId = deck.id
    railings.state = .doing
    vault.save(railings)
    check(vault.childLongTasks(of: deck).map(\.id) == [railings.id],
          "a long task can contain a nested project")
    check(!vault.isRootLongTask(railings),
          "a nested project does not duplicate itself in the root project list")

    guard let currentDeck = vault.longTask(id: deck.id) else {
        check(false, "saved project remains available for a state change")
        return
    }
    vault.setLongTaskState(.done, for: currentDeck)
    check(vault.longTask(id: deck.id).map(vault.isComplete) == true,
          "a project can be marked done explicitly")

    vault.flush()
    let reloaded = VaultStore(root: root)
    check(reloaded.longTask(id: deck.id).map { reloaded.longTaskState(of: $0) } == .done,
          "project status survives a reload")
    check(reloaded.longTask(id: railings.id)?.parentId == deck.id,
          "nested project membership survives a reload")
}

// ------------------------------------------------------------ index & notes

func testIndexAndNotes(_ vault: VaultStore, root: URL) {
    section("store: index and notes")

    vault.indexRows.append(IndexRow(title: "School", destination: .folder("school")))
    vault.createFolder("school")
    vault.save(NoteDoc(path: "school/reading list", title: "Reading list"))
    for title in ["110", "2", "19"] {
        vault.save(NoteDoc(path: "school/\(title)", title: title))
    }
    vault.flush()

    let final = VaultStore(root: root)
    check(final.indexRows.contains { $0.title == "School" },
          "a custom index row survives a reload")

    let builtInCount: Int = final.indexRows.filter { $0.isBuiltIn }.count
    check(builtInCount == IndexRow.defaults.count,
          "built-in index rows are all present", String(builtInCount))

    check(final.note(path: "school/reading list") != nil, "a nested note survives a reload")

    let folders: [String] = final.subfolders(of: "")
    check(folders.contains("school"), "the folder is listed", folders.joined(separator: ","))

    let numericTitles = final.notes(in: "school")
        .map(\.title)
        .filter { Int($0) != nil }
    check(numericTitles == ["2", "19", "110"],
          "numeric note names use natural Finder-style order",
          numericTitles.joined(separator: ", "))

    checkIndexTitleRename()
}

func checkIndexTitleRename() {
    let old = IndexRow(title: "Projects & Long Tasks", destination: .projects, isBuiltIn: true)
    check(IndexRow(line: old.encode())?.title == "Projects",
          "the old built-in Projects title reads as Projects")
    let custom = IndexRow(title: "My big things", destination: .projects, isBuiltIn: true)
    check(IndexRow(line: custom.encode())?.title == "My big things",
          "a renamed Projects row keeps the user's title")
    check(custom.displayTitle == "My big things", "and the Index shows it as written")
    check(IndexRow.defaults.allSatisfy { $0.displayTitle == $0.title.lowercased() },
          "dian's own Index names read in lowercase")
    check(IndexRow(title: "Projects", destination: .folder("work")).displayTitle == "Projects",
          "a row of the user's own keeps its capitals")
    check(PageRef.day(Date()).standardSections.first == "Prelude",
          "the headings inside journal files keep their capitals")
    let userRow = IndexRow(title: "Projects & Long Tasks", destination: .folder("work"))
    check(IndexRow(line: userRow.encode())?.title == "Projects & Long Tasks",
          "a user's own row with the old wording is left alone")
}

func testNoteLibrary(_ root: URL) {
    section("notes: sorting, pins, precise dates, outline, search")
    let date = DateKey.date(fromDay: "2026-10-20")!
    var two = NoteDoc(path: "library/2", title: "2")
    two.created = date
    two.modified = date.addingTimeInterval(3600)
    var nineteen = NoteDoc(path: "library/19", title: "19")
    nineteen.created = date.addingTimeInterval(7200)
    nineteen.modified = date.addingTimeInterval(7200)
    var pinned = NoteDoc(path: "library/Pinned", title: "Pinned")
    pinned.isPinned = true
    pinned.created = date
    pinned.modified = date
    check(NoteSortOrder.name.ordered([nineteen, two]).map(\.title) == ["2", "19"], "name sorting retains natural numeric ordering")
    check(NoteSortOrder.nameDescending.ordered([two, nineteen]).map(\.title) == ["19", "2"], "reverse name sorting is available")
    check(NoteSortOrder.editedNewest.ordered([two, pinned, nineteen]).map(\.title) == ["Pinned", "19", "2"], "pinned notes precede recently edited notes")
    check(NoteSortOrder.editedOldest.ordered([nineteen, two]).first?.id == two.id, "oldest edited sorting is available")
    check(NoteSortOrder.createdNewest.ordered([two, nineteen]).first?.id == nineteen.id, "creation sorting uses original creation date")
    let decoded = NoteDoc(document: MarkdownDocument.parse(nineteen.document().serialize()), path: nineteen.path)!
    check(decoded.modified == nineteen.modified && decoded.created == nineteen.created, "same-day creation and edit times survive Markdown round-trip")
    check(NoteDoc(document: pinned.document(), path: pinned.path)?.isPinned == true, "pins round-trip in note frontmatter")
    var legacyDoc = MarkdownDocument()
    legacyDoc["type"] = "note"
    legacyDoc["modified"] = "2026-10-19"
    check(NoteDoc(document: legacyDoc, path: "legacy")?.modified == date.adding(-1, .day), "older day-only edit dates still load")
    var outline = two
    outline.body = "# First\ntext\n```markdown\n## Not a heading\n```\n## Second\n### Third\n~~~\n# Also code\n~~~\n#NoSpace\n"
    check(outline.outline.map(\.title) == ["First", "Second", "Third"], "outline excludes fenced code and malformed headings")
    check(outline.outline.map(\.line) == [1, 6, 7], "outline records heading positions")
    check(outline.previewText == "text", "note previews show writing instead of repeating the Markdown title")


    let vault = VaultStore(root: root.appendingPathComponent("note-library"))
    var current = NoteDoc(path: "library/draft", title: "Needle note")
    current.body = "Original body"
    vault.save(current)
    let edited = vault.note(path: current.path)!.modified
    let flusher = UUID()
    vault.registerEditorDraftFlusher(id: flusher, relativePath: current.ref.relativePath) {
        guard var fresh = vault.note(path: current.path), fresh.body != "Latest typed body" else { return }
        fresh.body = "Latest typed body"
        vault.save(fresh)
    }
    vault.setPinned(true, note: current)
    vault.unregisterEditorDraftFlusher(id: flusher)
    vault.flush()
    check(vault.note(path: current.path)?.body == "Latest typed body", "pinning flushes live writing without replacing it with a stale note")
    check(vault.note(path: current.path)?.isPinned == true, "pinning updates the live note")
    check(vault.note(path: current.path)!.modified >= edited, "live body edit retains its edit date")
    let reloaded = VaultStore(root: vault.root)
    check(reloaded.note(path: current.path)?.isPinned == true, "pin survives a disk reload")
    var locked = NoteDoc(path: "private", title: "Needle private")
    locked.isLocked = true
    vault.save(locked)
    for index in 0..<5 {
        vault.add(Entry(kind: .task, title: "Needle task \(index)"), to: .inbox)
    }
    vault.add(Entry(kind: .event, title: "Needle event"), to: .day(date))
    check(vault.search("needle", limit: 1, category: .notes).first?.title == "Needle note", "category filtering happens before the result limit")
    check(vault.search("needle", category: .tasks).count == 5, "search task filter excludes other entry kinds")
    check(vault.search("needle", category: .events).count == 1, "search event filter selects events")
    check(!vault.search("needle", category: .notes).contains { $0.title == locked.title }, "filtered search still excludes locked notes")
    check(vault.search("needle", includeLocked: true, category: .notes).contains { $0.title == locked.title }, "unlocked search may include locked notes")
    var linking = NoteDoc(path: "library/reference", title: "Reference")
    linking.body = "See [[library/draft]] and [[Needle note]]. Plain library/draft stays unchanged."
    vault.save(linking)
    var renamed = current
    renamed.title = "Needle renamed"
    check(vault.rename(renamed, to: "library/renamed"), "a note can be renamed from a stale editor snapshot")
    check(vault.note(path: "library/renamed")?.body == "Latest typed body", "rename preserves the latest saved writing")
    check(vault.note(path: "library/renamed")?.isPinned == true, "rename preserves pin metadata")
    let links = vault.note(path: linking.path)!.body
    check(links.contains("[[library/renamed]]") && links.contains("[[Needle renamed]]"), "rename updates path and title wiki links")
    check(links.contains("Plain library/draft stays unchanged."), "rename does not replace ordinary prose")
    check(vault.backlinks(to: vault.note(path: "library/renamed")!).contains { $0.path == linking.path }, "backlinks still resolve after rename")
    vault.flush()
    check(VaultStore(root: vault.root).note(path: linking.path)?.body == links, "rewritten wiki links survive reload")

}

func testNoteTrash(_ root: URL) {
    section("store: note trash")
    let vault = VaultStore(root: root.appendingPathComponent("trash"))
    let note = NoteDoc(path: "school/temporary", title: "Temporary")
    vault.save(note)
    vault.flush()
    vault.delete(note)
    vault.flush()

    check(vault.note(path: note.path) == nil, "a deleted note leaves the live library")
    check(vault.trashedNotes.count == 1, "a deleted note enters Dian Trash")
    guard let trashed = vault.trashedNotes.first else { return }
    check(trashed.originalPath == note.path && trashed.trashedAt != nil,
          "trash remembers where and when the note was deleted")
    let trashSnapshot = vault.syncSnapshot()
    check(trashSnapshot.contains {
        $0.kind == .file && $0.path.hasPrefix("notes/_trash/")
    }, "trash remains part of the synced vault")
    check(!vault.noteFolders.contains(where: { $0 == "_trash" || $0.hasPrefix("_trash/") }),
          "trash storage never appears as a normal note folder")

    vault.restore(trashed)
    vault.flush()
    check(vault.note(path: note.path) != nil, "a trashed note restores to its original folder")
    check(vault.trashedNotes.isEmpty, "restoring removes the trash copy")

    guard let restored = vault.note(path: note.path) else { return }
    vault.delete(restored)
    vault.flush()
    guard let secondTrash = vault.trashedNotes.first else { return }
    vault.permanentlyDelete(secondTrash)
    check(vault.trashedNotes.isEmpty, "an individual trash item can be deleted permanently")
}

func testTaskAlarms(_ root: URL) {
    section("store: task-only phone alarms")
    let vault = VaultStore(root: root.appendingPathComponent("alarms"))
    let day = DateKey.date(fromDay: "2026-09-08") ?? Date()
    let sourceRef = PageRef.day(day)
    let targetRef = PageRef.day(day.adding(1, .day))

    var task = Entry(kind: .task, title: "Catch the train")
    task.alarmMinute = 6 * 60 + 40
    vault.add(task, to: sourceRef)
    vault.flush()

    let reloaded = VaultStore(root: root.appendingPathComponent("alarms"))
    guard let stored = reloaded.entries(on: sourceRef).first(where: { $0.id == task.id }) else {
        check(false, "the alarmed task survives reload")
        return
    }
    check(stored.alarmMinute == 400,
          "the alarm time survives a vault reload independently")
    check(stored.alarmDateTime.map { DateKey.day($0) } == "2026-09-08",
          "the alarm's day comes from the task's day page")

    var retimed = stored
    retimed.startMinute = 7 * 60
    retimed.alarmMinute = 6 * 60 + 30
    retimed.moveAlarmWithTaskTime(from: retimed.startMinute, to: 8 * 60)
    check(retimed.alarmMinute == 7 * 60 + 30,
          "editing a task's time moves its alarm by the same amount")

    var silentTask = stored
    silentTask.alarmMinute = nil
    silentTask.moveAlarmWithTaskTime(from: 7 * 60, to: 8 * 60)
    check(silentTask.alarmMinute == nil,
          "editing a task's time never creates an alarm")

    let carried = try? reloaded.migrate(stored,
                                        to: targetRef,
                                        copiedTitle: "Catch tomorrow's train",
                                        copiedDetail: nil,
                                        migrateAlarm: true)
    check(carried?.alarmMinute == 400
            && carried?.alarmDateTime.map { DateKey.day($0) } == "2026-09-09",
          "migration carries the alarm to the new day only when requested")
    check(reloaded.entry(id: stored.id)?.alarmMinute == nil,
          "the migration tombstone never keeps ringing")

    if let carried {
        let dropped = try? reloaded.migrate(carried,
                                            to: PageRef.day(day.adding(2, .day)),
                                            copiedTitle: "Catch the later train",
                                            copiedDetail: nil)
        check(dropped?.alarmMinute == nil,
              "migration drops the alarm when the user does not carry it")
    }

    var event = Entry(kind: .event, title: "Not a task")
    event.alarmMinute = 8 * 60
    vault.add(event, to: sourceRef)
    check(vault.entry(id: event.id)?.alarmMinute == nil,
          "events cannot acquire task alarms")

    var broadTask = Entry(kind: .task, title: "Sometime this week")
    broadTask.alarmMinute = 9 * 60
    vault.add(broadTask, to: .week(day))
    check(vault.entry(id: broadTask.id)?.alarmMinute == nil,
          "a task needs a specific day before it can have an alarm")
}

func testTaskDateRanges(_ root: URL) {
    section("store: task work windows")
    let vault = VaultStore(root: root.appendingPathComponent("task-ranges"))
    let start = DateKey.date(fromDay: "2026-09-05") ?? Date()
    let middle = DateKey.date(fromDay: "2026-09-07") ?? Date()
    let due = DateKey.date(fromDay: "2026-09-10") ?? Date()
    let dueRef = PageRef.day(due)

    var task = Entry(kind: .task, title: "Prepare the application")
    task.notBefore = start
    vault.add(task, to: dueRef)
    guard let stored = vault.entry(id: task.id) else {
        check(false, "a ranged task was stored")
        return
    }

    check(stored.due.map(DateKey.day) == "2026-09-10",
          "a ranged task keeps its final due date")
    check(!vault.openPeriodTasks(asOf: start.adding(-1, .day)).contains { $0.id == task.id },
          "a ranged task stays quiet before its first date")
    check(vault.openPeriodTasks(asOf: start).contains { $0.id == task.id },
          "a ranged task starts appearing on its first date")
    check(vault.openPeriodTasks(asOf: middle).contains { $0.id == task.id },
          "a ranged task remains open between its start and due dates")
    check(!vault.openPeriodTasks(asOf: due).contains { $0.id == task.id },
          "the final-day log replaces the visiting Open tasks copy")
    check(vault.entries(on: dueRef).contains { $0.id == task.id && $0.due == dueRef.deadline },
          "the task itself lives on and is due on the final day")

    var invalid = Entry(kind: .task, title: "Impossible range")
    invalid.notBefore = due.adding(3, .day)
    vault.add(invalid, to: dueRef)
    check(vault.entry(id: invalid.id)?.notBefore.map(DateKey.day) == "2026-09-10",
          "a start after the final deadline is pulled back to the deadline")

    let movedDue = due.adding(5, .day)
    let moved = try? vault.migrate(stored, to: .day(movedDue),
                                   copiedTitle: "Finish the application",
                                   copiedDetail: nil,
                                   notBefore: middle)
    check(moved?.notBefore.map(DateKey.day) == "2026-09-07"
            && moved?.due.map(DateKey.day) == "2026-09-15",
          "migration can set both the first date and final due date")
}

func testCompletionAndOpenTaskRules(_ root: URL) {
    section("store: completion and Open tasks")

    let vault = VaultStore(root: root.appendingPathComponent("completion"))
    let yesterday = DateKey.date(fromDay: "2026-09-06") ?? Date()
    let today = DateKey.date(fromDay: "2026-09-07") ?? Date()
    let tomorrow = DateKey.date(fromDay: "2026-09-08") ?? Date()

    // Completion is checked against the stored page, rather than trusting an
    // editor that changed due to a future date before saving.
    var overdue = Entry(kind: .task, title: "Cannot complete overdue")
    vault.add(overdue, to: .day(yesterday))
    guard let storedOverdue = vault.entry(id: overdue.id) else {
        check(false, "an overdue task was stored")
        return
    }
    overdue = storedOverdue
    overdue.due = tomorrow
    overdue.state = .done
    overdue.completedOn = today
    check(!vault.save(overdue, asOf: today),
          "direct save cannot complete an overdue task by changing its due date")
    check(vault.entry(id: overdue.id)?.state == .open
            && vault.entry(id: overdue.id)?.completedOn == nil,
          "a rejected completion leaves the overdue task open")
    check(!vault.setState(.done, for: overdue, asOf: today),
          "setState cannot complete an overdue task")

    var future = Entry(kind: .task, title: "Complete future task")
    vault.add(future, to: .day(tomorrow))
    guard let storedFuture = vault.entry(id: future.id) else {
        check(false, "a future task was stored")
        return
    }
    check(vault.setState(.done, for: storedFuture, asOf: today),
          "a future task can be completed")
    check(vault.entry(id: future.id)?.completedOn.map(DateKey.day) == "2026-09-07",
          "completion defaults to the actual completion date")

    guard let completed = vault.entry(id: future.id) else {
        check(false, "the completed future task remains addressable")
        return
    }
    let moved = try? vault.migrate(completed, to: .day(today),
                                   copiedTitle: "Continue the task", copiedDetail: nil)
    check(moved?.state == .open && moved?.completedOn == nil,
          "migration clears completion from the new copy")
    check(vault.entry(id: future.id)?.completedOn == nil,
          "migration clears completion from the source mark")

    guard let moved, let storedMoved = vault.entry(id: moved.id) else {
        check(false, "the migrated task was stored")
        return
    }
    check(vault.setState(.done, for: storedMoved, asOf: today),
          "the migrated task can be completed on its new due date")
    var corrected = vault.entry(id: moved.id) ?? moved
    corrected.completedOn = yesterday
    check(vault.save(corrected, asOf: today),
          "a completed task can have its completion date corrected")
    check(vault.entry(id: moved.id)?.completedOn.map(DateKey.day) == "2026-09-06",
          "completion date edits retain an older actual date")
    if let corrected = vault.entry(id: moved.id) {
        check(vault.setState(.open, for: corrected, asOf: today),
              "a completed task can be reopened")
    } else {
        check(false, "the corrected task remains addressable")
    }
    check(vault.entry(id: moved.id)?.completedOn == nil,
          "reopening clears the completion date")

    // Changing a task into an event must clear task-only metadata and stamp a
    // date so the calendar projection can find it immediately.
    var converted = Entry(kind: .task, title: "Convert to event")
    converted.notBefore = yesterday
    converted.isOpenTask = true
    converted.alarmMinute = 9 * 60
    vault.add(converted, to: .day(today))
    guard let storedConverted = vault.entry(id: converted.id) else {
        check(false, "the task to convert was stored")
        return
    }
    var event = storedConverted
    event.kind = .event
    event.date = nil
    check(vault.save(event, asOf: today),
          "converting an open task to an event saves")
    let savedEvent = vault.entry(id: converted.id)
    check(savedEvent?.kind == .event
            && savedEvent?.date.map(DateKey.day) == "2026-09-07"
            && savedEvent?.due == nil
            && savedEvent?.notBefore == nil
            && savedEvent?.isOpenTask == false
            && savedEvent?.alarmMinute == nil,
          "event conversion stamps its date and clears task-only fields")
    let legacyEvent = EntryCodec.decodeLine("- ○ Earlier conversion <!--dian id=old-event kind=event-->",
                                             home: .month(today))
    check(legacyEvent?.date == PageRef.month(today).anchorDate,
          "older undated event conversions recover their calendar date on read")
    let weekSpan = PageRef.week(today).interval
        ?? DateInterval(start: today, duration: 7 * 86_400)
    let calendar = vault.calendarEntriesByDay(in: weekSpan)
    check(calendar["2026-09-07"]?.contains { $0.id == converted.id } == true,
          "a converted event appears in the calendar projection")

    // Ordinary broad tasks stay on their page. Only an explicit Open flag (or
    // a work-window start) makes them visit Today before their deadline.
    var normal = Entry(kind: .task, title: "Normal broad task")
    vault.add(normal, to: .week(today))
    check(vault.entry(id: normal.id)?.isOpenTask == false
            && !vault.openPeriodTasks(asOf: today).contains { $0.id == normal.id },
          "a normal broad task does not appear in Open tasks early")

    var explicit = Entry(kind: .task, title: "Explicit Open task")
    explicit.isOpenTask = true
    explicit.notBefore = today
    vault.add(explicit, to: .week(today))
    check(vault.openPeriodTasks(asOf: today).contains { $0.id == explicit.id },
          "an explicitly open broad task visits Today")

    var clamped = Entry(kind: .task, title: "Clamped Open task")
    clamped.isOpenTask = true
    clamped.notBefore = (PageRef.week(today).deadline ?? today).adding(2, .day)
    vault.add(clamped, to: .week(today))
    check(vault.entry(id: clamped.id)?.notBefore.map(DateKey.day)
            == PageRef.week(today).deadline.map(DateKey.day),
          "an Open task start is clamped to its broad-page deadline")
}

func testDateSelectionAndPeriodLists(_ root: URL) {
    section("date hierarchy and Watch period lists")
    func day(_ text: String) -> Date { DateKey.date(fromDay: text)! }
    let ceiling = day("2028-02-10")
    check(DatePlacementCalendar.clamped(nil, latestDate: ceiling) == nil,
          "opening an undated capture never creates a deadline")
    check(DatePlacementCalendar.clamped(.day(day("2028-02-09")), latestDate: ceiling) == .day(day("2028-02-09")),
          "an allowed date keeps its exact placement")
    check(DatePlacementCalendar.clamped(.month(ceiling), latestDate: ceiling) == .day(ceiling),
          "a month extending beyond its project resolves visibly to the ceiling day")
    check(DatePlacementCalendar.clamped(.week(ceiling), latestDate: ceiling) == .day(ceiling),
          "a week extending beyond its project resolves to the ceiling day")
    check(DatePlacementCalendar.clamped(DatePlacementPeriod.year(2029).pageRef, latestDate: ceiling) == .day(ceiling),
          "a future year cannot place a subtask beyond its project")
    let january = DatePlacementCalendar.weeks(year: 2027, month: 1)
    check(january.first?.key == "2026-W53", "January includes its cross-year ISO week")
    if let first = january.first {
        let dates = DatePlacementCalendar.days(year: 2027, month: 1, week: first).map(DateKey.day)
        check(dates == ["2027-01-01", "2027-01-02", "2027-01-03"],
              "a boundary week offers only days inside the selected month")
    }
    let february = DatePlacementCalendar.weeks(year: 2028, month: 2)
    let dates = february.flatMap { DatePlacementCalendar.days(year: 2028, month: 2, week: $0) }
    check(dates.count == 29 && Set(dates).count == 29,
          "leap February exposes every day exactly once")
    let capped = DatePlacementCalendar.weeks(year: 2028, month: 2, latestDate: day("2028-02-10"))
    let cappedDays = capped.flatMap {
        DatePlacementCalendar.days(year: 2028, month: 2, week: $0, latestDate: day("2028-02-10"))
    }
    check(cappedDays.count == 10 && cappedDays.allSatisfy { $0 <= day("2028-02-10") },
          "start-date options cannot extend beyond the due day")
    check(DatePlacementPeriod.year(2028).pageRef.deadline.map(DateKey.day) == "2028-12-31",
          "year-only placement is due at year end")
    check(DateKey.day(DatePlacementPeriod.year(2028).periodStart) == "2028-01-01"
          && DateKey.day(DatePlacementPeriod.month(day("2028-08-10")).periodStart) == "2028-08-01",
          "broad start choices resolve to the beginning of their period")
    let vault = VaultStore(root: root.appendingPathComponent("period-lists"))
    let now = day("2026-09-28")
    let nextMonth = day("2026-10-03")
    let event = Entry(kind: .event, title: "October event")
    let task = Entry(kind: .task, title: "October task")
    vault.add(event, to: .day(nextMonth))
    vault.add(task, to: .day(nextMonth))
    let package = vault.watchTodayPackage(asOf: now)
    let october = package.period(kind: "month", on: nextMonth)
    check(october?.days.flatMap(\.entries).contains { $0.id == event.id } == true,
          "Watch month lists survive an offline month boundary")
    check(october?.days.flatMap(\.entries).contains { $0.id == task.id } == true,
          "Watch month payload includes optional tasks as well as events")
    check(package.period(kind: "week", on: now.adding(7, .day)) != nil,
          "Watch week lists cover later weeks in the rolling horizon")
    if let data = try? JSONEncoder().encode(package),
       var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
        object.removeValue(forKey: "periods")
        let oldData = try! JSONSerialization.data(withJSONObject: object)
        check((try? JSONDecoder().decode(WatchTodayPackage.self, from: oldData))?.periods == nil,
              "legacy Watch packages remain decodable without period lists")
    } else { check(false, "Watch package encodes") }
    var projectSource = Entry(kind: .task, title: "Plan the launch")
    projectSource.detail = "Launch notes"
    projectSource.alarmMinute = 600
    vault.add(projectSource, to: .day(now))
    if let source = vault.entry(id: projectSource.id),
       let project = try? vault.convertToProject(source, title: "Launch", start: nextMonth,
                                                due: now) {
        check(project.start == now && project.due == now && project.notes == "Launch notes",
              "project conversion preserves detail and caps its start at its deadline")
        let mark = vault.entry(id: source.id)
        check(mark?.state == .migrated && mark?.migratedTo == project.ref && mark?.alarmMinute == nil,
              "project conversion leaves a navigable journal mark without an alarm")
    } else { check(false, "task converts to a real project") }
    let shortcut = LaunchQuickCatchShortcut(kind: .search)
    check(LaunchQuickCatchShortcut(raw: shortcut.raw).kind == .search,
          "the Search edge shortcut round-trips")
}

// ------------------------------------------------------------ date row

func testDateRowRules() {
    section("date row: chips, labels, meaning, midnight")
    func day(_ text: String) -> Date { DateKey.date(fromDay: text)! }
    let today = day("2026-11-02")  // a Monday
    let chips = DateRowRules.chips(today: today)
    check(chips.map(\.label) == ["today", "tomorrow", "wed 4", "thu 5", "fri 6"],
          "the row offers today, tomorrow and the next three days", chips.map(\.label).joined(separator: ","))
    check(chips[2].spokenDate == "wednesday 4 november", "a chip speaks its full date")
    check(chips.allSatisfy { $0.unavailable == nil }, "with no project or home, every day is offered")
    let capped = DateRowRules.chips(today: today, ceiling: day("2026-11-04"))
    check(capped.map(\.unavailable) == [nil, nil, nil, .afterProjectEnd, .afterProjectEnd],
          "days after the project's end are dimmed, the end day itself is not")
    let home = DateRowRules.chips(today: today, excludedHome: .day(today))
    check(home.first?.unavailable == .alreadyHere && home.dropFirst().allSatisfy { $0.unavailable == nil },
          "migration dims the day the entry already lives on")
    let monthEnd = DateRowRules.chips(today: day("2026-11-29"))
    check(monthEnd.map(\.label) == ["today", "tomorrow", "tue 1", "wed 2", "thu 3"]
          && DateKey.day(monthEnd[2].day) == "2026-12-01",
          "the row runs across a month boundary")
    let yearEnd = DateRowRules.chips(today: day("2026-12-30"))
    check(yearEnd.map(\.label) == ["today", "tomorrow", "fri 1", "sat 2", "sun 3"]
          && DateKey.day(yearEnd[2].day) == "2027-01-01",
          "the row runs across a year boundary")

    check(DateRowRules.literalDay(for: .day(day("2026-11-03")), today: today) == day("2026-11-03"),
          "a picked day inside the row lights its literal chip")
    check(DateRowRules.literalDay(for: .day(day("2026-11-07")), today: today) == nil
          && DateRowRules.literalDay(for: .week(today), today: today) == nil
          && DateRowRules.literalDay(for: nil, today: today) == nil,
          "later days, periods and caught light no literal chip")
    check(DateRowRules.trailingLabel(for: nil, today: today) == "pick…"
          && DateRowRules.trailingLabel(for: .day(day("2026-11-03")), today: today) == "pick…",
          "the trailing chip says pick… unless it holds a value of its own")
    check(DateRowRules.trailingLabel(for: .day(day("2026-11-14")), today: today) == "sat 14 nov",
          "a picked day reads as a short date")
    check(DateRowRules.trailingLabel(for: .week(day("2026-11-11")), today: today) == "w46",
          "a picked week reads as its ISO number")
    check(DateRowRules.trailingLabel(for: .week(day("2027-01-01")), today: today) == "w53",
          "a week crossing into the new year keeps its own number")
    check(DateRowRules.trailingLabel(for: .month(day("2026-12-05")), today: today) == "december"
          && DateRowRules.trailingLabel(for: .month(day("2027-01-05")), today: today) == "january 2027",
          "a month reads by name, with its year only when it isn't this one")
    check(DateRowRules.trailingLabel(for: .year(2027), today: today) == "2027", "a year reads as itself")
    check(DateRowRules.trailingSpokenLabel(for: .week(day("2026-11-11")), today: today)
          == "picked: week 46, due sunday 15 november"
          && DateRowRules.trailingSpokenLabel(for: nil, today: today) == "pick a day, week, month or year",
          "VoiceOver hears what was picked and when it's due")

    check(DateRowRules.meaning(for: nil) == nil && DateRowRules.meaning(for: .day(today)) == nil,
          "caught and a day need no meaning line")
    check(DateRowRules.meaning(for: .week(day("2026-11-11")))?.text == "due by sun 15 nov",
          "a week says when it's owed")
    check(DateRowRules.meaning(for: .month(today))?.text == "due by 30 nov", "a month says its last day")
    check(DateRowRules.meaning(for: .year(2027))?.text == "due by the end of 2027", "a year says its end")
    let ceiling = day("2026-11-13")
    let pulled = DateRowRules.meaning(for: .week(day("2026-11-11")), ceiling: ceiling)
    check(pulled?.text == "its project ends fri 13 nov; this lands there" && pulled?.isWarning == true,
          "a week running past its project says where it lands")
    check(DateRowRules.landing(.week(day("2026-11-11")), ceiling: ceiling) == .day(ceiling)
          && DateRowRules.landing(.day(day("2026-11-12")), ceiling: ceiling) == .day(day("2026-11-12"))
          && DateRowRules.landing(.year(2027), ceiling: nil) == DatePlacementPeriod.year(2027).pageRef,
          "only a period past the ceiling is pulled back to it")
    check(DateRowRules.meaning(for: .week(day("2026-11-12")), excludedHome: .week(day("2026-11-11")))?.isWarning == true,
          "picking the page it already lives on says so")

    let tomorrow = DatePlacementPeriod.day(day("2026-11-03"))
    let afterMidnight = day("2026-11-03")
    check(DateRowRules.literalDay(for: tomorrow, today: afterMidnight) == afterMidnight
          && DateRowRules.chips(today: afterMidnight).first?.label == "today",
          "across midnight, yesterday's tomorrow becomes today")
    check(DateRowRules.defaultMigrationSelection(today: today, home: .day(today)) == .day(day("2026-11-03"))
          && DateRowRules.defaultMigrationSelection(today: today, home: .inbox) == .day(today),
          "migration starts on today, or tomorrow for something already on today")
    check(DatePlacementPeriod(ref: .week(today)) == .week(today)
          && DatePlacementPeriod(ref: .inbox) == nil
          && DatePlacementPeriod(ref: .day(today))?.pageRef == .day(today),
          "a time page reads back as its period")

    check(OneLineTitleEdit.interpret(old: "Dentist", new: "Dentist") == .unchanged, "plain typing is untouched")
    check(OneLineTitleEdit.interpret(old: "Dentist", new: "Dentist\n") == .returnKey("Dentist"),
          "Return at the end of a title is the Return key")
    check(OneLineTitleEdit.interpret(old: "Dentist", new: "Den\ntist") == .returnKey("Dentist"),
          "Return in the middle of a title never splits it")
    check(OneLineTitleEdit.interpret(old: "x", new: "x\r\n") == .returnKey("x"), "a CRLF Return counts once")
    check(OneLineTitleEdit.interpret(old: "", new: "buy milk\ncall mum") == .flattened("buy milk call mum")
          && OneLineTitleEdit.interpret(old: "a", new: "a\n\n") == .flattened("a"),
          "pasted newlines become single spaces")
    // Review fix: Return accepts a pending autocorrection in the same event.
    check(OneLineTitleEdit.interpret(old: "Call teh", new: "Call the\n") == .returnKey("Call the")
          && OneLineTitleEdit.interpret(old: "dont", new: "don't\n") == .returnKey("don't"),
          "Return that also autocorrects the last word still files")
    check(OneLineTitleEdit.interpret(old: "", new: "milk\n") == .flattened("milk")
          && OneLineTitleEdit.interpret(old: "Buy ", new: "Buy milk\n") == .flattened("Buy milk")
          && OneLineTitleEdit.interpret(old: "Buy", new: "Buymilk and eggs\n") == .flattened("Buymilk and eggs"),
          "a pasted line ending in a newline never files by itself")
}

// ------------------------------------------------- placement = deadline

func testPlacementDeadlines(_ vault: VaultStore) {
    section("store: placement sets the deadline")

    let monday: Date = DateKey.date(fromDay: "2026-08-03") ?? Date()
    let dayRef = PageRef.day(monday)
    let weekRef = PageRef.week(monday)
    let monthRef = PageRef.month(monday)

    // A task on a day is due that day.
    vault.add(Entry(kind: .task, title: "Mow the lawn"), to: dayRef)
    let onDay: Entry? = vault.entries(on: dayRef).first { $0.title == "Mow the lawn" }
    let dayDue: String = onDay?.due.map { DateKey.day($0) } ?? "nil"
    check(dayDue == "2026-08-03", "a task on a day is due that day", dayDue)

    // Calendar screens group a whole visible span in one vault pass while
    // preserving the ordinary per-day placement result.
    let visibleWeek = PageRef.week(monday).interval
        ?? DateInterval(start: monday, duration: 7 * 86_400)
    let initialCalendar = vault.calendarEntriesByDay(in: visibleWeek)
    check(initialCalendar["2026-08-03"]?.contains { $0.id == onDay?.id } == true,
          "batched calendar lookup keeps entries on their day")

    // Editing an event's date can temporarily leave it stored on its old day
    // page. Date-aware span queries must follow the event date, not the file it
    // happens to be written in, or opening rituals show it twice.
    var movedEvent = Entry(kind: .event, title: "Meet tomorrow")
    movedEvent.date = monday.adding(1, .day).addingTimeInterval(10 * 60 * 60)
    movedEvent.startMinute = 10 * 60
    vault.add(movedEvent, to: dayRef)
    let todaySpan = dayRef.interval ?? DateInterval(start: monday, duration: 86_400)
    let tomorrowSpan = PageRef.day(monday.adding(1, .day)).interval
        ?? DateInterval(start: monday.adding(1, .day), duration: 86_400)
    check(!vault.entries(in: todaySpan).contains { $0.id == movedEvent.id },
          "a future-dated event stored on today is not due today")
    check(vault.entries(in: tomorrowSpan).contains { $0.id == movedEvent.id },
          "a future-dated event appears on its actual day")

    // A task on a week is due at the end of that week.
    vault.add(Entry(kind: .task, title: "Sort the shed"), to: weekRef)
    let onWeek: Entry? = vault.entries(on: weekRef).first { $0.title == "Sort the shed" }
    let weekEnd: String = weekRef.interval.map {
        DateKey.day(Calendar.current.startOfDay(for: $0.end.addingTimeInterval(-1)))
    } ?? "nil"
    let weekDue: String = onWeek?.due.map { DateKey.day($0) } ?? "nil"
    check(weekDue == weekEnd, "a task on a week is due when the week ends", weekDue)
    let calendarAfterWeekTask = vault.calendarEntriesByDay(in: visibleWeek)
    check(calendarAfterWeekTask[weekEnd]?.contains { $0.id == onWeek?.id } == true,
          "batched calendar lookup lands a week task on its deadline")

    // A task on a month is due at the end of that month.
    vault.add(Entry(kind: .task, title: "Renew the insurance"), to: monthRef)
    let onMonth: Entry? = vault.entries(on: monthRef).first { $0.title == "Renew the insurance" }
    let monthDue: String = onMonth?.due.map { DateKey.day($0) } ?? "nil"
    check(monthDue == "2026-08-31", "a task on a month is due when the month ends", monthDue)

    // Caught things aren't owed anything yet.
    vault.add(Entry(kind: .task, title: "Look into that thing"), to: PageRef.inbox)
    let caught: Entry? = vault.entries(on: PageRef.inbox).first { $0.title == "Look into that thing" }
    check(caught?.due == nil, "a caught task has no deadline until it's placed")

    // Moving pages is what changes a deadline.
    guard let mover = onDay else { return }
    let laterDay = PageRef.day(monday.adding(3, .day))
    let moved: Entry? = try? vault.migrate(mover, to: laterDay,
                                           copiedTitle: "Mow the lawn", copiedDetail: nil)
    let movedDue: String = moved?.due.map { DateKey.day($0) } ?? "nil"
    check(movedDue == "2026-08-06", "migrating to another day moves the deadline with it", movedDue)

    // An hour only means something on a day.
    var timed = Entry(kind: .task, title: "Call the bank")
    timed.startMinute = 10 * 60
    timed.durationMinutes = 30
    vault.add(timed, to: dayRef)
    guard let scheduled = vault.entries(on: dayRef).first(where: { $0.title == "Call the bank" })
    else { return }
    check(scheduled.startMinute == 600, "a task can hold an hour on a day")

    let offDay: Entry? = try? vault.migrate(scheduled, to: monthRef,
                                            copiedTitle: "Call the bank", copiedDetail: nil)
    check(offDay?.startMinute == nil, "moving off a day drops the hour",
          String(describing: offDay?.startMinute))
}

// ------------------------------------------------ deleting and overdue

func testDeleteCascade(_ root: URL) {
    section("store: deleting takes the trail with it")

    let vault = VaultStore(root: root.appendingPathComponent("cascade"))
    let monday: Date = DateKey.date(fromDay: "2026-08-03") ?? Date()
    let a = PageRef.day(monday)
    let b = PageRef.day(monday.adding(1, .day))
    let c = PageRef.day(monday.adding(2, .day))

    vault.add(Entry(kind: .task, title: "Chase the invoice"), to: a)
    guard let first = vault.entries(on: a).first else { check(false, "seeded"); return }

    // Move it twice, so there's a chain of two tombstones and one live copy.
    guard let second = try? vault.migrate(first, to: b,
                                          copiedTitle: "Chase the invoice", copiedDetail: nil),
          let third = try? vault.migrate(second, to: c,
                                         copiedTitle: "Chase the invoice", copiedDetail: nil)
    else { check(false, "migrated twice"); return }

    let beforeCount = vault.pages.values.flatMap { $0.entries }.count
    check(beforeCount == 3, "two marks and one live copy exist", String(beforeCount))

    check(vault.liveEntry(following: first)?.id == third.id,
          "the oldest tombstone follows every hop to the newest copy")
    check(vault.liveEntry(following: second)?.id == third.id,
          "an intermediate tombstone also follows to the newest copy")
    let fullHistory = vault.migrationHistory(for: third)
    check(fullHistory.map(\.id) == [first.id, second.id, third.id],
          "migration history is complete and ordered oldest to newest")
    check(fullHistory.map(\.home) == [a, b, c],
          "migration history preserves every place the task lived")

    // Deleting the live copy should leave nothing pointing at it.
    vault.delete(third)
    let remaining = vault.pages.values.flatMap { $0.entries }
    check(remaining.isEmpty, "deleting the live copy removes the whole trail",
          "\(remaining.count) left")

    // Striking is the opposite: it's a record, so it stays.
    vault.add(Entry(kind: .task, title: "Ring the dentist"), to: a)
    guard let struck = vault.entries(on: a).first else { return }
    guard let moved = try? vault.migrate(struck, to: b,
                                         copiedTitle: "Ring the dentist", copiedDetail: nil)
    else { return }
    vault.setState(.irrelevant, for: moved)
    let afterStrike = vault.pages.values.flatMap { $0.entries }.count
    check(afterStrike == 2, "striking keeps both the mark and the entry", String(afterStrike))

    // And no tombstone should ever point at something that isn't there.
    var dangling = 0
    let ids = Set(vault.pages.values.flatMap { $0.entries }.map(\.id))
    for page in vault.pages.values {
        for entry in page.entries {
            if let target = entry.migratedToId, !ids.contains(target) { dangling += 1 }
        }
    }
    check(dangling == 0, "no mark points nowhere", String(dangling))
}

func testOverdue(_ root: URL) {
    section("store: overdue")

    let vault = VaultStore(root: root.appendingPathComponent("overdue"))
    let today = Date()
    let longAgo = today.adding(-9, .day)
    let yesterday = today.adding(-1, .day)
    let tomorrow = today.adding(1, .day)

    vault.add(Entry(kind: .task, title: "Old debt"), to: PageRef.day(longAgo))
    vault.add(Entry(kind: .task, title: "Yesterday's task"), to: PageRef.day(yesterday))
    vault.add(Entry(kind: .task, title: "Tomorrow's task"), to: PageRef.day(tomorrow))
    vault.add(Entry(kind: .task, title: "Today's task"), to: PageRef.day(today))
    vault.add(Entry(kind: .event, title: "Past event"), to: PageRef.day(yesterday))

    // A finished one isn't a debt.
    vault.add(Entry(kind: .task, title: "Already done"), to: PageRef.day(yesterday))
    if let done = vault.entries(on: PageRef.day(yesterday)).first(where: { $0.title == "Already done" }) {
        vault.setState(.done, for: done, asOf: yesterday)
    }

    let overdue: [Entry] = vault.overdueEntries(asOf: today)
    let titles: [String] = overdue.map { $0.title }

    check(titles.contains("Old debt"), "an old open task is overdue")
    check(titles.contains("Yesterday's task"), "yesterday's open task is overdue")
    check(!titles.contains("Today's task"), "today isn't overdue yet")
    check(!titles.contains("Tomorrow's task"), "tomorrow isn't overdue")
    check(!titles.contains("Already done"), "a completed task isn't a debt")
    check(!titles.contains("Past event"), "a past event isn't a debt — only tasks are")

    // Most recently missed first.
    check(titles.first == "Yesterday's task", "the freshest debt sorts first",
          titles.joined(separator: ","))

    let days: Int = overdue.first { $0.title == "Old debt" }.map { vault.daysOverdue($0, asOf: today) } ?? 0
    check(days == 9, "lateness is counted in days", String(days))
}

func testOverdueReview(_ root: URL) {
    section("store: overdue review")

    let vault = VaultStore(root: root.appendingPathComponent("overdue-review"))
    let today = DateKey.date(fromDay: "2026-11-08") ?? Date()
    let oldestDay = today.adding(-5, .day)
    let recentDay = today.adding(-1, .day)

    let first = Entry(id: "review-first", kind: .task, title: "First on page")
    let second = Entry(id: "review-second", kind: .task, title: "Second on page")
    let recent = Entry(id: "review-recent", kind: .task, title: "Recent debt")
    vault.add(first, to: .day(oldestDay))
    vault.add(second, to: .day(oldestDay))
    vault.add(recent, to: .day(recentDay))

    let ordered = vault.overdueReviewEntries(asOf: today)
    check(ordered.map(\.id) == [first.id, second.id, recent.id],
          "review orders oldest first and preserves page position")

    var review = OverdueReview(overdue: ordered,
                               positions: [first.id: 0, second.id: 1, recent.id: 0])
    check(review.counter == "1 of 3" && review.currentID == first.id,
          "review begins on the oldest card with a counter")
    review.record(.moved(.day(today)), for: first.id)
    review.record(.struck, for: second.id)
    check(review.counter == "3 of 3" && review.summary == "2 reviewed · 1 moved · 1 struck",
          "answers advance and the summary omits zero counts")

    // Undo restores the struck card before the draft that was already next.
    var stored = Dictionary(uniqueKeysWithValues: vault.pages.values
        .flatMap(\.entries).map { ($0.id, $0) })
    let undoResult = review.reconcile(overdue: [second, recent], stored: stored,
                                      positions: [second.id: 1, recent.id: 0])
    check(undoResult.restoredStrikeID == second.id && review.currentID == second.id
            && review.counter == "2 of 3",
          "undo returns the struck card and steps the counter back")

    review.record(.struck, for: second.id)
    if var liveRecent = stored[recent.id] {
        liveRecent.state = .migrated
        liveRecent.migratedTo = .day(today.adding(1, .day))
        stored[recent.id] = liveRecent
    }
    _ = review.reconcile(overdue: [], stored: stored)
    check(review.currentSettlement == .moved(.day(today.adding(1, .day))),
          "a remotely moved current card stays visible with its reason")
    review.record(.settledElsewhere, for: recent.id)
    check(review.isFinished
            && review.summary == "3 reviewed · 1 moved · 1 struck · 1 settled on another device",
          "acknowledging a remote settlement reaches the end summary")

    let newDebt = Entry(id: "review-new", kind: .task, title: "New at midnight")
    var growing = OverdueReview(overdue: [first])
    let growth = growing.reconcile(overdue: [first, newDebt],
                                   stored: [first.id: first, newDebt.id: newDebt])
    check(growth.appendedCount == 1 && growing.queue == [first.id, newDebt.id],
          "newly overdue work appends without displacing the current card")

    let yesterday = DatePlacementPeriod.day(today.adding(-1, .day))
    let tomorrow = DatePlacementPeriod.day(today.adding(1, .day))
    check(DateRowRules.repointedAfterDayTurn(yesterday, today: today) == .day(today),
          "a past migration suggestion re-points to the new today")
    check(DateRowRules.repointedAfterDayTurn(tomorrow, today: today) == tomorrow,
          "a still-current migration destination survives midnight")
}

func testOverdueReviewQueue() {
    section("store: overdue review queue edges")

    let a = Entry(id: "queue-a", kind: .task, title: "A")
    let b = Entry(id: "queue-b", kind: .task, title: "B")
    let c = Entry(id: "queue-c", kind: .task, title: "C")
    let all = [a.id: a, b.id: b, c.id: c]

    // A waiting card settled elsewhere drops out and the total shrinks.
    var review = OverdueReview(overdue: [a, b, c])
    review.reconcile(overdue: [a, c], stored: all)
    check(review.queue == [a.id, c.id] && review.counter == "1 of 2"
            && review.currentSettlement == nil,
          "a waiting card settled elsewhere leaves the queue and the total shrinks")

    // Settlement reasons for the current card.
    var struck = a
    struck.state = .irrelevant
    check(OverdueReview.settledReason(stored: struck) == .struck,
          "a current card struck elsewhere says so")
    check(OverdueReview.settledReason(stored: nil) == .deleted,
          "a current card deleted elsewhere says so")
    var done = a
    done.state = .done
    check(OverdueReview.settledReason(stored: done) == .settled,
          "any other settlement falls back to settled")

    // A moved answer is never pulled back by a later reconcile.
    var moving = OverdueReview(overdue: [a, b])
    moving.record(.moved(.day(Date())), for: a.id)
    let result = moving.reconcile(overdue: [b], stored: all)
    check(result.restoredStrikeID == nil && moving.currentID == b.id
            && moving.counter == "2 of 2",
          "a move stays answered across reconciles")

    // Only the last strike comes back; earlier answers keep their place.
    var strikes = OverdueReview(overdue: [a, b, c])
    strikes.record(.struck, for: a.id)
    strikes.record(.struck, for: b.id)
    strikes.reconcile(overdue: [b, c], stored: all)
    check(strikes.currentID == b.id && strikes.queue == [b.id, c.id]
            && strikes.counter == "2 of 3",
          "undoing the last strike returns that card ahead of the one waiting")

    // Recording for anything but the current card is ignored (no double answers).
    var guarded = OverdueReview(overdue: [a, b])
    guarded.record(.struck, for: b.id)
    check(guarded.currentID == a.id && guarded.answered.isEmpty,
          "an answer for a card that isn't current changes nothing")

    // Undo while the current card is inert: the inert one is counted, then
    // the struck card comes back.
    var inert = OverdueReview(overdue: [a, b, c])
    inert.record(.struck, for: a.id)
    inert.reconcile(overdue: [c], stored: all)
    check(inert.currentSettlement != nil && inert.currentID == b.id,
          "a current card settled elsewhere goes inert")
    inert.reconcile(overdue: [a, c], stored: all)
    check(inert.currentID == a.id && inert.queue == [a.id, c.id]
            && inert.answered.map(\.outcome) == [.settledElsewhere]
            && inert.counter == "2 of 3",
          "undo past an inert card counts it as settled elsewhere")

    // Duplicate ids in hand-edited Markdown don't trap the review's lookups.
    let twice = OverdueReview.byID([a, a, b])
    check(twice.count == 2, "duplicate entry ids are tolerated")

    // An empty start is already finished, with nothing answered.
    let empty = OverdueReview(overdue: [])
    check(empty.isFinished && empty.counter == nil && empty.answered.isEmpty,
          "a review with nothing overdue starts on the end card")
}

// ------------------------------------------------------- habits & slots

func testHabitSlots(_ root: URL) {
    section("store: habit slots")

    let vault = VaultStore(root: root.appendingPathComponent("slots"))

    // A weekly time habit, half of it planned.
    var family = Habit(name: "family")
    family.cadence = .weekly
    family.metric = .time
    family.target = 300
    family.slots = [
        HabitSlot(weekday: 1, startMinute: 660, minutes: 120),
        HabitSlot(weekday: 4, startMinute: 1140, minutes: 60)
    ]
    vault.save(family)
    vault.flush()

    let reloaded = VaultStore(root: root.appendingPathComponent("slots"))
    guard let back = reloaded.habits.first(where: { $0.name == "family" }) else {
        check(false, "habit survived reload")
        return
    }

    check(back.slots.count == 2, "slots survive a reload", String(back.slots.count))
    check(back.slots.first?.weekday == 1, "a slot's weekday round-trips")
    check(back.slots.first?.startMinute == 660, "a slot's time round-trips")
    check(back.slots.first?.minutes == 120, "a time chunk's size round-trips")
    check(back.plannedMinutes == 180, "planned minutes add up", String(back.plannedMinutes))
    check(back.unplannedMinutes == 120, "the rest stays loose", String(back.unplannedMinutes))

    // Slots only land on their own weekday.
    let sunday = nextWeekday(1)
    let wednesday = nextWeekday(4)
    check(back.slots(on: sunday).count == 1, "the Sunday slot lands on Sunday",
          String(back.slots(on: sunday).count))
    check(back.slots(on: wednesday).count == 1, "the Wednesday slot lands on Wednesday")
    check(back.slots(on: nextWeekday(3)).isEmpty, "nothing lands on a day with no slot")

    // A daily habit's slots land every day.
    var walk = Habit(name: "walk")
    walk.cadence = .daily
    walk.metric = .count
    walk.target = 2
    walk.slots = [HabitSlot(startMinute: 480), HabitSlot(startMinute: 1080)]
    reloaded.save(walk)
    check(walk.slots(on: sunday).count == 2, "a daily habit's slots land on any day")

    // Ticking a slot moves the total by what the slot is worth.
    guard let timeHabit = reloaded.habits.first(where: { $0.name == "family" }),
          let slot = timeHabit.slots.first else { return }
    let ref = reloaded.logPage(for: timeHabit, containing: sunday)

    check(!reloaded.isSlotDone(slot, of: timeHabit, on: sunday), "a slot starts untouched")
    reloaded.toggleSlot(slot, of: timeHabit, on: sunday)
    check(reloaded.isSlotDone(slot, of: timeHabit, on: sunday), "ticking a slot records it")
    check(reloaded.habitValue(timeHabit, on: ref) == 120,
          "ticking a time chunk adds its minutes",
          String(reloaded.habitValue(timeHabit, on: ref)))

    reloaded.toggleSlot(slot, of: timeHabit, on: sunday)
    check(!reloaded.isSlotDone(slot, of: timeHabit, on: sunday), "unticking clears it")
    check(reloaded.habitValue(timeHabit, on: ref) == 0, "unticking takes the minutes back",
          String(reloaded.habitValue(timeHabit, on: ref)))

    // An occurrence slot is worth one, not its minutes.
    reloaded.save(walk)
    guard let countHabit = reloaded.habits.first(where: { $0.name == "walk" }),
          let countSlot = countHabit.slots.first else { return }
    let dayRef = reloaded.logPage(for: countHabit, containing: sunday)
    reloaded.toggleSlot(countSlot, of: countHabit, on: sunday)
    check(reloaded.habitValue(countHabit, on: dayRef) == 1,
          "ticking an occurrence adds one",
          String(reloaded.habitValue(countHabit, on: dayRef)))

    // Done-slot records survive a save/load cycle.
    reloaded.flush()
    let afterFlush = VaultStore(root: root.appendingPathComponent("slots"))
    check(afterFlush.isSlotDone(countSlot, of: countHabit, on: sunday),
          "a ticked slot survives a reload")
}

/// The next date falling on a given weekday (1 = Sunday).
func nextWeekday(_ weekday: Int) -> Date {
    let cal = Calendar.current
    var date = cal.startOfDay(for: Date())
    for _ in 0..<8 {
        if cal.component(.weekday, from: date) == weekday { return date }
        date = date.adding(1, .day)
    }
    return date
}

// ------------------------------------------- habits vs recurring tasks

func testRecurringValidation() {
    section("recurring tasks can't be habits")

    func template(_ frequency: Recurrence.Frequency, interval: Int, days: Set<Int>) -> RecurringTemplate {
        var candidate = RecurringTemplate(title: "thing")
        candidate.rule.frequency = frequency
        candidate.rule.interval = interval
        candidate.rule.weekdays = days
        return candidate
    }

    check(template(.daily, interval: 1, days: []).validationProblem != nil,
          "a daily recurring task is refused — that's a habit")

    check(template(.weekly, interval: 1, days: [2]).validationProblem != nil,
          "a once-weekly recurring task is refused — that's a weekly habit")

    check(template(.weekly, interval: 1, days: [2, 5]).isValid,
          "twice a week is a recurring task")

    check(template(.weekly, interval: 2, days: [2]).isValid,
          "once a fortnight is fine with a single day")

    check(template(.monthly, interval: 1, days: []).isValid,
          "monthly is a recurring task")

    // An invalid template must never fire, even if one is somehow saved.
    let bad = template(.daily, interval: 1, days: [])
    check(!bad.fires(on: PageRef.day(Date())), "an invalid template never fires")

    // Habits no longer offer monthly, but old ones still load with meaning.
    check(HabitCadence.selectable == [.daily, .weekly],
          "only daily and weekly habits can be created")
    check(HabitCadence.monthly.isLegacy, "monthly habits are marked legacy")
    check(HabitCadence(rawValue: "monthly") == .monthly,
          "an old monthly habit still parses as monthly")
}

// --------------------------------------------------- moving notes about

func testNoteMoving(_ root: URL) {
    section("store: moving notes and folders")

    let vault = VaultStore(root: root.appendingPathComponent("moving"))

    vault.createFolder("school")
    vault.createFolder("school/term one")
    vault.createFolder("archive")
    vault.save(NoteDoc(path: "loose note", title: "Loose note"))
    vault.save(NoteDoc(path: "school/essay", title: "Essay"))
    vault.save(NoteDoc(path: "school/term one/lecture", title: "Lecture"))
    vault.indexRows.append(IndexRow(title: "School", destination: .folder("school")))

    // Move a single note into a folder.
    guard let loose = vault.note(path: "loose note") else { check(false, "seeded"); return }
    vault.move(loose, toFolder: "archive")
    check(vault.note(path: "archive/loose note") != nil, "a note moves into a folder")
    check(vault.note(path: "loose note") == nil, "it doesn't stay where it was")

    // Move a folder, and its contents come along.
    vault.moveFolder("school", into: "archive")
    check(vault.note(path: "archive/school/essay") != nil, "a moved folder brings its notes")
    check(vault.note(path: "archive/school/term one/lecture") != nil,
          "a moved folder brings its subfolders' notes")
    check(vault.note(path: "school/essay") == nil, "nothing is left behind")

    // Index rows follow the folder.
    let row = vault.indexRows.first { $0.title == "School" }
    check(row?.destination == .folder("archive/school"),
          "an index row follows the folder it points at")

    // A folder can't be moved inside itself.
    vault.moveFolder("archive", into: "archive/school")
    check(vault.note(path: "archive/school/essay") != nil,
          "moving a folder into its own child is refused")

    // Moving onto a name that's taken shouldn't clobber it.
    vault.save(NoteDoc(path: "duplicate", title: "Duplicate"))
    vault.createFolder("elsewhere")
    vault.save(NoteDoc(path: "elsewhere/duplicate", title: "Duplicate"))
    guard let clashing = vault.note(path: "duplicate") else { return }
    vault.move(clashing, toFolder: "elsewhere")
    check(vault.note(path: "elsewhere/duplicate") != nil, "the original is untouched")
    check(vault.note(path: "elsewhere/duplicate (2)") != nil,
          "a clashing move gets \"(2)\" instead of overwriting")

    // And it all survives a reload.
    vault.flush()
    let reloaded = VaultStore(root: root.appendingPathComponent("moving"))
    check(reloaded.note(path: "archive/school/term one/lecture") != nil,
          "moves survive a reload")

    checkFolderRename(root)
    checkRenameDurability(root)
    checkFolderMoveCaseClash(root)
    checkFolderMoveCarriesEverything(root)
    checkDeleteNeverLoses(root)
    checkCapitalsOnlyFolderRename(root)
}

/// "work" → "Work": allowed now, because the directory moves in one step.
/// The other device, on a case-insensitive disk, adopts the new capitals and
/// never deletes the renamed folder through its old name.
func checkCapitalsOnlyFolderRename(_ root: URL) {
    section("store: renaming a folder by capitals alone")
    let fm = FileManager.default
    let deviceA = root.appendingPathComponent("capitals-a")
    let vault = VaultStore(root: deviceA)
    vault.createFolder("work/empty")
    vault.createFolder("home")
    vault.save(NoteDoc(path: "work/plan", title: "Plan"))
    vault.save(NoteDoc(path: "home/list", title: "List"))
    vault.indexRows.append(IndexRow(title: "work", destination: .folder("work")))
    vault.setLocked(true, folder: "work")
    vault.flush()
    let notesA = deviceA.appendingPathComponent("notes")
    try? Data([7]).write(to: notesA.appendingPathComponent("work/chart.png"))
    let before = (try? String(contentsOf: notesA.appendingPathComponent("work/plan.md"),
                              encoding: .utf8)) ?? ""
    for name in ["capitals-b1", "capitals-b2"] {
        try? fm.copyItem(at: deviceA, to: root.appendingPathComponent(name))
    }

    check(vault.renameFolder("work", to: "Work"), "a capitals-only rename succeeds")
    check(!vault.renameFolder("home", to: "WORK"), "another folder's name in other capitals is still refused")
    let top = (try? fm.contentsOfDirectory(atPath: notesA.path)) ?? []
    check(top.contains("Work") && !top.contains("work"), "the disk spells the new capitals",
          top.joined(separator: ","))
    check(fm.fileExists(atPath: notesA.appendingPathComponent("Work/chart.png").path),
          "its other files are still in it")
    let crashed = VaultStore(root: deviceA)
    check(crashed.note(path: "Work/plan") != nil && crashed.note(path: "work/plan") == nil,
          "a crash before the debounced write finds the note under the new capitals")
    check(crashed.subfolders(of: "Work").contains("Work/empty"), "an empty subfolder survives")
    check(vault.isLocked(folder: "Work"), "the lock follows")
    check(vault.indexRows.contains { $0.destination == .folder("Work") && $0.title == "Work" },
          "the Index row follows, and takes the new name")
    vault.flush()
    let after = (try? String(contentsOf: notesA.appendingPathComponent("Work/plan.md"),
                             encoding: .utf8)) ?? ""

    // What device A's sync sends: the note and folders at the new path, and
    // deletions at the old one. The deleted note's text is unchanged, so only
    // the capitals stop the deletion from removing it.
    let saves = [VaultRemoteFileChange(id: "new-plan", path: "notes/Work/plan.md",
                                       remoteText: after, baseText: nil,
                                       remoteModifiedAt: Date())]
    let folders = [VaultRemoteFolderChange(id: "new-work", path: "notes/Work"),
                   VaultRemoteFolderChange(id: "new-empty", path: "notes/Work/empty")]
    let deletions = [VaultRemoteDeletionChange(id: "old-plan", kind: .file,
                                               path: "notes/work/plan.md", baseText: before),
                     VaultRemoteDeletionChange(id: "old-empty", kind: .folder,
                                               path: "notes/work/empty", baseText: nil),
                     VaultRemoteDeletionChange(id: "old-work", kind: .folder,
                                               path: "notes/work", baseText: nil)]

    for (name, together) in [("capitals-b1", true), ("capitals-b2", false)] {
        let dirB = root.appendingPathComponent(name)
        let deviceB = VaultStore(root: dirB)
        var results: [String: Bool] = [:]
        if together {
            results = deviceB.applyRemoteChanges(files: saves, folders: folders,
                                                 deletions: deletions).deletionResults
        } else {
            _ = deviceB.applyRemoteChanges(files: saves, folders: folders, deletions: [])
            results = deviceB.applyRemoteChanges(files: [], folders: [],
                                                 deletions: deletions).deletionResults
        }
        let label = together ? "in one batch" : "in later batches"
        check(deviceB.note(path: "Work/plan") != nil && deviceB.note(path: "work/plan") == nil,
              "the other device follows the rename (\(label))",
              deviceB.notes.map(\.path).joined(separator: ","))
        let names = (try? fm.contentsOfDirectory(atPath: dirB.appendingPathComponent("notes").path)) ?? []
        check(names.contains("Work") && !names.contains("work"),
              "and its disk spells the new capitals (\(label))", names.joined(separator: ","))
        check(fm.fileExists(atPath: dirB.appendingPathComponent("notes/Work/plan.md").path)
              && fm.fileExists(atPath: dirB.appendingPathComponent("notes/Work/chart.png").path),
              "the old name's deletion removes nothing (\(label))")
        check(results.values.allSatisfy { $0 }, "and settles, so sync doesn't resend it (\(label))",
              results.description)
        let reloaded = VaultStore(root: dirB)
        check(reloaded.note(path: "Work/plan") != nil && reloaded.subfolders(of: "Work").contains("Work/empty"),
              "it all survives a reload (\(label))")
    }
}

/// Trashing writes the trash copy before removing the note, and deleting a
/// folder sets aside files dian can't show instead of deleting them unseen.
func checkDeleteNeverLoses(_ root: URL) {
    section("store: deleting never leaves a note only in memory")
    let dir = root.appendingPathComponent("delete-durability")
    let fm = FileManager.default
    let notesDir = dir.appendingPathComponent("notes")
    let vault = VaultStore(root: dir)
    vault.createFolder("old")
    vault.createFolder("tidy")
    vault.createFolder("guarded")
    vault.save(NoteDoc(path: "loose", title: "Loose"))
    vault.save(NoteDoc(path: "old/letter", title: "Letter"))
    vault.save(NoteDoc(path: "tidy/list", title: "List"))
    vault.save(NoteDoc(path: "guarded/secret", title: "Secret"))
    vault.setLocked(true, folder: "guarded")
    vault.flush()
    try? Data([9]).write(to: notesDir.appendingPathComponent("old/scan.pdf"))
    try? Data([0]).write(to: notesDir.appendingPathComponent("tidy/.DS_Store"))

    guard let loose = vault.note(path: "loose") else { check(false, "seeded"); return }
    check(vault.delete(loose), "a note goes to the trash")
    check(VaultStore(root: dir).trashedNotes.contains { $0.originalPath == "loose" },
          "a crash before the debounced write finds it in the trash")

    vault.deleteFolder("old")
    let crashed = VaultStore(root: dir)
    check(crashed.trashedNotes.contains { $0.originalPath == "old/letter" },
          "a deleted folder's note is in the trash after a crash")
    check(!crashed.subfolders(of: "").contains("old"), "the folder is gone")
    let trashDir = notesDir.appendingPathComponent("_trash")
    let setAside = ((try? fm.contentsOfDirectory(atPath: trashDir.path)) ?? []).contains {
        fm.fileExists(atPath: trashDir.appendingPathComponent("\($0)/scan.pdf").path)
    }
    check(setAside, "a file dian can't show is set aside in the trash, not deleted")
    vault.deleteFolder("tidy")
    check(!fm.fileExists(atPath: notesDir.appendingPathComponent("tidy").path),
          "a folder holding only hidden files is simply removed")

    // A trash the disk won't write into: nothing is deleted.
    try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: trashDir.path)
    vault.deleteFolder("guarded")
    check(vault.note(path: "guarded/secret") != nil, "a note that can't be trashed stays")
    check(vault.isLocked(folder: "guarded"), "and its folder keeps its lock")
    check(fm.fileExists(atPath: notesDir.appendingPathComponent("guarded/secret.md").path),
          "and its file", "")
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: trashDir.path)

    vault.emptyNoteTrash()
    check(!fm.fileExists(atPath: trashDir.path), "emptying the trash removes set-aside files too")
    checkRestoreNeverLoses(root)
}

/// Restoring writes the note back before removing its trash copy.
func checkRestoreNeverLoses(_ root: URL) {
    section("store: restoring never leaves a note only in memory")
    let dir = root.appendingPathComponent("restore-durability")
    let fm = FileManager.default
    let vault = VaultStore(root: dir)
    vault.createFolder("letters")
    vault.save(NoteDoc(path: "letters/draft", title: "Draft"))
    vault.save(NoteDoc(path: "loose", title: "Loose"))
    vault.flush()
    for path in ["letters/draft", "loose"] {
        if let note = vault.note(path: path) { vault.delete(note) }
    }

    guard let loose = vault.trashedNotes.first(where: { $0.originalPath == "loose" }),
          let draft = vault.trashedNotes.first(where: { $0.originalPath == "letters/draft" })
    else { check(false, "seeded"); return }
    check(vault.restore(loose), "a note restores")
    let crashed = VaultStore(root: dir)
    check(crashed.note(path: "loose") != nil,
          "a crash before the debounced write finds it restored")
    check(!crashed.trashedNotes.contains { $0.originalPath == "loose" }, "and not still in the trash")

    // A folder the disk won't write into: the note stays in the trash.
    let letters = dir.appendingPathComponent("notes/letters")
    try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: letters.path)
    check(!vault.restore(draft), "a restore the disk refuses is refused")
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: letters.path)
    check(vault.trashedNotes.contains { $0.path == draft.path } && vault.note(path: "letters/draft") == nil,
          "the note stays in the trash in memory")
    check(VaultStore(root: dir).trashedNotes.contains { $0.originalPath == "letters/draft" },
          "and on disk")
}

/// A folder moves as one directory: non-note files travel with it, a crash
/// right after finds every note at its new path, and a move the disk refuses
/// leaves everything where it was.
func checkFolderMoveCarriesEverything(_ root: URL) {
    section("store: a moved folder carries everything in it")
    let dir = root.appendingPathComponent("folder-move-all")
    let fm = FileManager.default
    let vault = VaultStore(root: dir)
    vault.createFolder("trip/photos")
    vault.createFolder("archive")
    vault.save(NoteDoc(path: "trip/plan", title: "Plan"))
    vault.save(NoteDoc(path: "trip/photos/list", title: "List"))
    vault.flush()
    let notesDir = dir.appendingPathComponent("notes")
    try? Data([1, 2, 3]).write(to: notesDir.appendingPathComponent("trip/map.png"))
    try? "a,b".write(to: notesDir.appendingPathComponent("trip/photos/shots.csv"),
                     atomically: true, encoding: .utf8)

    var changes: [String] = []
    vault.diskChangeHandler = { changes.append(String(describing: $0)) }
    check(vault.renameFolder("trip", to: "holiday"), "the folder renames")
    check(fm.fileExists(atPath: notesDir.appendingPathComponent("holiday/map.png").path)
          && fm.fileExists(atPath: notesDir.appendingPathComponent("holiday/photos/shots.csv").path),
          "non-note files travel with it")
    check(!fm.fileExists(atPath: notesDir.appendingPathComponent("trip").path),
          "nothing is left under the old name")
    let crashed = VaultStore(root: dir)
    check(crashed.note(path: "holiday/plan") != nil && crashed.note(path: "holiday/photos/list") != nil,
          "a crash before the debounced write finds every note at its new path")
    let joined = changes.joined(separator: " | ")
    let wrote = changes.firstIndex { $0.contains("wroteFile(\"notes/holiday/photos/list.md\")") }
    let gone = changes.firstIndex { $0.contains("deletedDirectory(\"notes/trip\")") }
    check(wrote != nil && gone != nil && wrote! < gone!,
          "sync hears of each note at its new path before the old folder goes", joined)
    check(changes.contains { $0.contains("createdFolder(\"notes/holiday/photos\")") },
          "and of each subfolder", joined)
    check(!changes.contains { $0.contains("shots.csv") || $0.contains("map.png") },
          "but not of files it doesn't sync", joined)
    check(vault.subfolders(of: "holiday").contains("holiday/photos"), "the subfolder follows in memory")

    // A parent the disk won't write into: the move is refused, nothing moves.
    let archive = notesDir.appendingPathComponent("archive")
    try? fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: archive.path)
    check(!vault.moveFolder("holiday", into: "archive"), "a move the disk refuses is refused")
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: archive.path)
    check(vault.note(path: "holiday/plan") != nil && vault.subfolders(of: "").contains("holiday"),
          "the folder keeps its place in memory")
    let after = VaultStore(root: dir)
    check(after.note(path: "holiday/plan") != nil
          && fm.fileExists(atPath: notesDir.appendingPathComponent("holiday/map.png").path),
          "and on disk, with its other files")

    check(vault.moveFolder("holiday", into: "archive"), "the same move succeeds once the disk allows it")
    vault.flush()
    check(VaultStore(root: dir).note(path: "archive/holiday/photos/list") != nil,
          "and survives a reload")
}

/// Moving `work` into a parent that already holds `Work` would merge the two
/// directories on a case-insensitive disk. It is refused, as rename is.
func checkFolderMoveCaseClash(_ root: URL) {
    section("store: moving a folder onto a name in other capitals")
    let dir = root.appendingPathComponent("folder-move-case")
    let vault = VaultStore(root: dir)
    vault.createFolder("inbox/Work")
    vault.createFolder("work")
    vault.save(NoteDoc(path: "inbox/Work/theirs", title: "Theirs"))
    vault.save(NoteDoc(path: "work/mine", title: "Mine"))
    vault.flush()

    check(!vault.moveFolder("work", into: "inbox"), "the move is refused")
    check(vault.note(path: "work/mine") != nil, "the moving folder keeps its note")
    check(vault.subfolders(of: "").contains("work"), "and its place")
    check(vault.note(path: "inbox/Work/theirs") != nil, "the folder already there is untouched")
    let reloaded = VaultStore(root: dir)
    check(reloaded.note(path: "work/mine") != nil && reloaded.note(path: "inbox/Work/theirs") != nil,
          "both survive a reload, apart")
    check(vault.moveFolder("work", into: "inbox/Work"), "moving into the other folder itself still works")
    check(vault.note(path: "inbox/Work/work/mine") != nil, "and carries its note")
}

/// Rename I/O audit: a renamed note is on disk at its new path straight away,
/// so a crash before the debounced write, or a move the disk refuses, loses
/// nothing. A reload without `flush()` stands in for the crash.
func checkRenameDurability(_ root: URL) {
    section("store: rename never leaves a note only in memory")
    let dir = root.appendingPathComponent("rename-durability")
    let vault = VaultStore(root: dir)
    vault.createFolder("shut")
    vault.save(NoteDoc(path: "draft", title: "Draft"))
    vault.save(NoteDoc(path: "plan", title: "plan"))
    vault.flush()

    var changes: [String] = []
    vault.diskChangeHandler = { changes.append(String(describing: $0)) }
    guard let draft = vault.note(path: "draft") else { check(false, "seeded"); return }
    check(vault.rename(draft, to: "final"), "a note renames")
    check(VaultStore(root: dir).note(path: "final") != nil,
          "a crash before the debounced write still finds it at its new path")
    check(VaultStore(root: dir).note(path: "draft") == nil, "and not at its old one")
    let saved = changes.firstIndex { $0.contains("wroteFile") && $0.contains("final.md") }
    let deleted = changes.firstIndex { $0.contains("deletedFile") && $0.contains("draft.md") }
    check(saved != nil && deleted != nil && saved! < deleted!,
          "sync hears of the new file before the old one goes", changes.joined(separator: " | "))

    // Capitals alone: on a case-insensitive disk both names are one file.
    guard var plan = vault.note(path: "plan") else { return }
    plan.title = "Plan"
    check(vault.rename(plan, to: "Plan"), "a capitals-only rename succeeds")
    let names = (try? FileManager.default.contentsOfDirectory(
        atPath: dir.appendingPathComponent("notes").path)) ?? []
    check(names.contains("Plan.md") && !names.contains("plan.md"),
          "the file on disk takes the new capitals", names.joined(separator: ","))
    check(VaultStore(root: dir).note(path: "Plan") != nil,
          "a capitals-only rename survives a crash")

    // A destination the disk won't write into: the note stays where it was.
    let shut = dir.appendingPathComponent("notes/shut")
    try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: shut.path)
    guard let final = vault.note(path: "final") else { return }
    check(!vault.rename(final, to: "shut/final"), "a move the disk refuses is refused")
    check(vault.note(path: "final") != nil, "the note keeps its place in memory")
    try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shut.path)
    check(VaultStore(root: dir).note(path: "final") != nil, "and on disk")
}

func checkFolderRename(_ root: URL) {
    section("store: renaming folders")
    let dir = root.appendingPathComponent("folder-rename")
    let vault = VaultStore(root: dir)

    vault.createFolder("work")
    vault.createFolder("work/empty")
    vault.createFolder("home")
    vault.save(NoteDoc(path: "work/plan", title: "Plan"))
    var linker = NoteDoc(path: "linker", title: "Linker")
    linker.body = "See [[work/plan]]."
    vault.save(linker)
    vault.indexRows.append(IndexRow(title: "Work", destination: .folder("work")))
    vault.setLocked(true, folder: "work")

    check(vault.renameFolder("work", to: "job"), "a folder can be renamed")
    check(vault.note(path: "job/plan") != nil, "its notes come along")
    check(vault.note(path: "work/plan") == nil, "nothing is left under the old name")
    check(vault.subfolders(of: "job").contains("job/empty"), "an empty subfolder survives")
    check(vault.indexRows.contains { $0.destination == .folder("job") },
          "an index row follows the renamed folder")
    check(vault.settings.lockedFolders == ["job"], "a lock follows the renamed folder",
          vault.settings.lockedFolders.joined(separator: ","))
    check(vault.note(path: "linker")?.body.contains("[[job/plan]]") == true,
          "path links to its notes are rewritten")

    check(!vault.renameFolder("job", to: "home"), "a taken name is refused")
    check(!vault.renameFolder("job", to: "HOME"), "a taken name in other capitals is refused")
    check(!vault.renameFolder("job", to: "a/b"), "a slash is refused")
    check(!vault.renameFolder("job", to: "  "), "an empty name is refused")
    check(!vault.renameFolder("job", to: ".hidden"), "a hidden name is refused")
    check(!vault.renameFolder("job", to: "_trash"), "the Trash's name is refused")
    check(vault.note(path: "job/plan") != nil, "refused renames change nothing")
    check(vault.renameFolder("job/empty", to: "filled"), "a nested folder can be renamed")
    check(vault.subfolders(of: "job").contains("job/filled"), "it stays in its parent")

    vault.flush()
    let reloaded = VaultStore(root: dir)
    check(reloaded.note(path: "job/plan") != nil, "a folder rename survives a reload")
    check(reloaded.subfolders(of: "").contains("job") && !reloaded.subfolders(of: "").contains("work"),
          "only the new name exists after a reload",
          reloaded.subfolders(of: "").joined(separator: ","))

    checkFolderRenameEdges(root)
}

/// Regressions from the Phase 1 review: a sibling note named like the folder,
/// index rows for subfolders, and names the disk can't hold.
func checkFolderRenameEdges(_ root: URL) {
    section("store: folder rename and delete edges")
    let dir = root.appendingPathComponent("folder-edges")
    let vault = VaultStore(root: dir)

    vault.createFolder("work")
    vault.createFolder("work/sub")
    vault.save(NoteDoc(path: "work", title: "Work"))          // work.md beside work/
    vault.save(NoteDoc(path: "work/plan", title: "Plan"))
    vault.save(NoteDoc(path: "work/sub/deep", title: "Deep"))
    vault.indexRows.append(IndexRow(title: "work", destination: .folder("work")))
    vault.indexRows.append(IndexRow(title: "Sub", destination: .folder("work/sub")))

    check(!vault.renameFolder("work", to: String(repeating: "x", count: 300)),
          "a name too long for the disk is refused")
    check(!vault.renameFolder("work", to: "bad\u{0}name"), "a control character is refused")
    vault.flush()
    let afterRefusal = VaultStore(root: dir)
    check(afterRefusal.note(path: "work/plan") != nil && afterRefusal.note(path: "work/sub/deep") != nil,
          "a refused rename loses nothing on disk")

    check(vault.renameFolder("work", to: "job"), "the folder renames")
    check(vault.note(path: "work") != nil, "a note named like the folder stays where it is")
    check(vault.note(path: "job") == nil, "and isn't dragged along as job.md")
    check(vault.indexRows.contains { $0.destination == .folder("job/sub") },
          "an index row for a subfolder follows the rename")
    check(vault.indexRows.contains { $0.destination == .folder("job") && $0.title == "job" },
          "a folder row still showing the old name takes the new one")
    check(vault.indexRows.contains { $0.title == "Sub" },
          "a row the user titled keeps its title")

    vault.deleteFolder("job")
    check(vault.note(path: "work") != nil, "deleting a folder spares the note named like it")
    check(!vault.indexRows.contains { if case .folder = $0.destination { return true }; return false },
          "deleting a folder removes rows for it and its subfolders")
    vault.flush()
    check(VaultStore(root: dir).note(path: "work") != nil, "the spared note survives a reload")
}

// ------------------------------------------- a habit's plan for one period

func testPerPeriodPlan(_ root: URL) {
    section("store: rearranging a habit for one day")

    let vault = VaultStore(root: root.appendingPathComponent("plan"))
    let monday: Date = DateKey.date(fromDay: "2026-08-03") ?? Date()

    var read = Habit(name: "read")
    read.cadence = .daily
    read.metric = .time
    read.target = 60
    read.slots = [HabitSlot(startMinute: 1260, minutes: 60)]   // 21:00
    vault.save(read)

    check(vault.plan(for: read, on: monday).first?.startMinute == 1260,
          "with no override, the habit's own time is used")
    check(!vault.hasOwnPlan(for: read, on: monday), "a day starts with no plan of its own")

    // Move it for one day only.
    guard let slot = vault.slots(for: read, on: monday).first else { return }
    vault.moveSlot(slot, of: read, on: monday, toStartMinute: 420)   // 07:00

    check(vault.plan(for: read, on: monday).first?.startMinute == 420,
          "the day takes the new time",
          String(describing: vault.plan(for: read, on: monday).first?.startMinute))
    check(vault.hasOwnPlan(for: read, on: monday), "the day now owns its plan")

    let general: Habit? = vault.habits.first { $0.name == "read" }
    check(general?.slots.first?.startMinute == 1260,
          "the habit's usual time is untouched",
          String(describing: general?.slots.first?.startMinute))

    let tuesday = monday.adding(1, .day)
    check(vault.plan(for: read, on: tuesday).first?.startMinute == 1260,
          "another day still uses the usual time")

    // Clearing the time for a day must not snap back to the general plan.
    vault.unscheduleSlot(slot, of: read, on: monday)
    check(vault.slots(for: read, on: monday).allSatisfy { $0.startMinute == nil },
          "the day can have no time at all")
    check(vault.hasOwnPlan(for: read, on: monday),
          "an emptied day keeps its own plan rather than falling back")
    check(vault.scheduledHabits(on: monday).isEmpty,
          "and it drops off the calendar for that day")

    // Reset puts it back.
    vault.resetPlan(for: read, on: monday)
    check(!vault.hasOwnPlan(for: read, on: monday), "resetting drops the override")
    check(vault.plan(for: read, on: monday).first?.startMinute == 1260,
          "and the usual time returns")

    // A habit with no times at all waits in the tray.
    var stretch = Habit(name: "stretch")
    stretch.cadence = .daily
    stretch.metric = .count
    stretch.target = 1
    vault.save(stretch)
    check(vault.unscheduledHabits(on: monday).contains { $0.name == "stretch" },
          "a habit with no time waits in the tray")
    check(!vault.scheduledHabits(on: monday).contains { $0.habit.name == "stretch" },
          "and isn't on the calendar")

    vault.scheduleHabit(stretch, on: monday, at: 600)
    check(vault.scheduledHabits(on: monday).contains { $0.habit.name == "stretch" },
          "giving it a time puts it on that day's calendar")
    check(!vault.unscheduledHabits(on: monday).contains { $0.name == "stretch" },
          "and takes it out of the tray")
    check(vault.habits.first { $0.name == "stretch" }?.slots.isEmpty == true,
          "without adding a time to the habit itself")

    // A met habit isn't waiting for anything.
    let ref = vault.logPage(for: stretch, containing: monday)
    vault.setHabitValue(1, for: stretch, on: ref)
    check(!vault.unscheduledHabits(on: monday).contains { $0.name == "stretch" },
          "a habit already met leaves the tray")

    // The whole arrangement survives a reload.
    guard let readSlot = vault.slots(for: read, on: monday).first else { return }
    vault.moveSlot(readSlot, of: read, on: monday, toStartMinute: 480)
    vault.flush()
    let reloaded = VaultStore(root: root.appendingPathComponent("plan"))
    guard let readBack = reloaded.habits.first(where: { $0.name == "read" }) else { return }
    check(reloaded.plan(for: readBack, on: monday).first?.startMinute == 480,
          "a day's own plan survives a reload",
          String(describing: reloaded.plan(for: readBack, on: monday).first?.startMinute))
    check(readBack.slots.first?.startMinute == 1260,
          "and the habit's usual time is still its own")
}

// ------------------------------------------------- when rituals are owed

func testPromptSchedule() {
    section("rituals are owed by period, not by date")

    var settings = VaultSettings()
    settings.openingEnabled = true
    settings.reviewEnabled = true
    settings.reviewMinuteByWeekday = Array(repeating: 4 * 60, count: 7)   // always past the hour
    var seenIDs: Set<String> = []

    func ids(_ date: Date) -> [String] {
        PromptSchedule.due(on: date, settings: settings, seenIDs: seenIDs).map { $0.id }
    }

    // Mid-month, mid-week: the month and week openings are still owed.
    let midMonth: Date = DateKey.date(fromDay: "2026-08-12")?.addingTimeInterval(12 * 3600) ?? Date()
    let owed = ids(midMonth)
    check(owed.contains("opening-month/2026-08"),
          "a month's opening is owed mid-month, not only on the 1st",
          owed.joined(separator: ","))
    check(owed.contains("opening-" + PageRef.week(midMonth).raw),
          "a week's opening is owed mid-week")
    check(owed.contains("opening-day/2026-08-12"), "today's opening is owed")

    // Order: widest first, and closing before opening.
    let monthIndex = owed.firstIndex(of: "opening-month/2026-08") ?? -1
    let weekIndex = owed.firstIndex(of: "opening-" + PageRef.week(midMonth).raw) ?? -1
    let dayIndex = owed.firstIndex(of: "opening-day/2026-08-12") ?? -1
    check(monthIndex < weekIndex && weekIndex < dayIndex,
          "openings run widest first")

    // Once seen, they stop being offered.
    seenIDs.formUnion(PromptSchedule.due(on: midMonth,
                                         settings: settings,
                                         seenIDs: seenIDs).map(\.id))
    check(ids(midMonth).isEmpty, "nothing is offered twice", ids(midMonth).joined(separator: ","))

    // A day's opening belongs to that day only.
    seenIDs = []
    let laterDay: Date = DateKey.date(fromDay: "2026-08-13")?.addingTimeInterval(12 * 3600) ?? Date()
    let laterOwed = ids(laterDay)
    check(laterOwed.contains("opening-day/2026-08-13"), "the new day is owed")
    check(!laterOwed.contains("opening-day/2026-08-12"),
          "yesterday's opening is never offered late")

    // A month's closing is owed on its last day.
    seenIDs = []
    let lastOfAugust: Date = DateKey.date(fromDay: "2026-08-31")?.addingTimeInterval(12 * 3600) ?? Date()
    check(ids(lastOfAugust).contains("closing-month/2026-08"),
          "a month's closing is owed on its last day")

    // And still owed shortly after, if it was missed.
    seenIDs = []
    let earlySeptember: Date = DateKey.date(fromDay: "2026-09-03")?.addingTimeInterval(12 * 3600) ?? Date()
    let septemberOwed = ids(earlySeptember)
    check(septemberOwed.contains("closing-month/2026-08"),
          "a missed month closing is still owed within the grace window",
          septemberOwed.joined(separator: ","))
    check(septemberOwed.contains("opening-month/2026-09"),
          "September's opening is owed too")

    let closeIndex = septemberOwed.firstIndex(of: "closing-month/2026-08") ?? 99
    let openIndex = septemberOwed.firstIndex(of: "opening-month/2026-09") ?? -1
    check(closeIndex < openIndex, "you close the old month before opening the new one")

    // Beyond the grace window it lapses.
    seenIDs = []
    let lateSeptember: Date = DateKey.date(fromDay: "2026-09-20")?.addingTimeInterval(12 * 3600) ?? Date()
    check(!ids(lateSeptember).contains("closing-month/2026-08"),
          "a long-missed closing lapses rather than nagging forever")

    // Switched off means nothing is owed.
    seenIDs = []
    var off = settings
    off.openingEnabled = false
    off.reviewEnabled = false
    check(PromptSchedule.due(on: midMonth, settings: off).isEmpty,
          "disabling both settings silences the prompts")

}

func testRitualDay() {
    section("the rituals' day runs from 4 am to 4 am")
    let zoneBefore = ProcessInfo.processInfo.environment["TZ"]
    defer {
        if let zoneBefore { setenv("TZ", zoneBefore, 1) } else { unsetenv("TZ") }
        NSTimeZone.resetSystemTimeZone()
    }

    var settings = VaultSettings()
    settings.openingEnabled = true
    settings.reviewEnabled = true
    settings.reviewMinuteByWeekday = Array(repeating: 21 * 60, count: 7)

    /// The system's own zone, as when you travel.
    func use(_ zone: String) {
        setenv("TZ", zone, 1)
        NSTimeZone.resetSystemTimeZone()
        check(TimeZone.current.identifier == zone && Calendar.current.timeZone.identifier == zone, "in \(zone)")
    }
    func at(_ text: String) -> Date {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .current
        format.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return format.date(from: text)!
    }
    /// Only the days' own rituals.
    func days(_ date: Date, seen: Set<String> = []) -> [String] {
        PromptSchedule.due(on: date, settings: settings, seenIDs: seen).map(\.id).filter { $0.contains("day/") }
    }
    func all(_ date: Date) -> [String] { PromptSchedule.due(on: date, settings: settings).map(\.id) }

    use("Europe/Madrid")
    check(Calendar.current.component(.hour, from: at("2026-12-29 03:59:59")) == 3, "the test clock follows its time zone")
    // The 28th was opened that morning; its evening review wasn't done.
    let opened: Set = ["opening-day/2026-12-28"]
    let closed = opened.union(["closing-day/2026-12-28"])
    check(days(at("2026-12-28 23:59:59"), seen: opened) == ["closing-day/2026-12-28"], "just before midnight the day can be closed")
    check(days(at("2026-12-29 00:00:00"), seen: opened) == ["closing-day/2026-12-28"], "at midnight it's still that day, and it can still be closed")
    check(days(at("2026-12-29 03:59:59"), seen: opened) == ["closing-day/2026-12-28"], "and until 4 am")
    check(days(at("2026-12-29 00:00:00"), seen: closed).isEmpty, "closed, nothing appears at midnight")
    check(days(at("2026-12-29 03:59:59"), seen: closed).isEmpty, "nor just before 4 am")
    check(days(at("2026-12-29 04:00:00"), seen: closed) == ["opening-day/2026-12-29"], "at 4 am the new day opens")
    check(days(at("2026-12-29 11:00:00"), seen: closed) == ["opening-day/2026-12-29"], "or whenever you come later")
    check(days(at("2026-12-29 04:00:00"), seen: opened) == ["opening-day/2026-12-29"], "a missed evening review ends at 4 am")
    check(days(at("2026-12-29 01:00:00")) == ["closing-day/2026-12-28"], "a day never opened isn't opened at 1 am")

    // New week and new month.
    let sundayNight = all(at("2026-11-02 01:00:00"))
    check(sundayNight.contains("closing-" + PageRef.week(at("2026-11-01 12:00:00")).raw), "1 am on Monday can still close the week", "\(sundayNight)")
    check(!sundayNight.contains { $0.hasPrefix("opening") }, "a week or month doesn't open before 4 am either")
    check(!all(at("2026-12-31 00:30:00")).contains("closing-month/2026-12"), "the last day's month review doesn't come at midnight")
    check(all(at("2026-12-31 04:00:00")).contains("closing-month/2026-12"), "it comes at 4 am")
    let newYear = all(at("2027-01-01 01:00:00"))
    check(newYear.contains("closing-month/2026-12") && !newYear.contains("opening-month/2027-01"), "the first of January at 1 am is still December")

    // Review hours after midnight.
    var late = settings
    late.reviewMinuteByWeekday = [-1, 60, -1, -1, -1, -1, -1]   // Monday, 1 am
    func lateDays(_ date: Date) -> [String] {
        PromptSchedule.due(on: date, settings: late).map(\.id).filter { $0.contains("closing-day") }
    }
    check(lateDays(at("2026-12-28 01:30:00")).isEmpty && lateDays(at("2026-12-28 22:00:00")).isEmpty
          && lateDays(at("2026-12-29 00:59:00")).isEmpty, "a 1 am review waits for the night after")
    check(lateDays(at("2026-12-29 01:00:00")) == ["closing-day/2026-12-28"], "then closes the day that's ending")

    // When it next turns.
    check(PromptSchedule.nextDayStart(after: at("2026-12-28 23:59:59")) == at("2026-12-29 04:00:00"), "an open app waits for 4 am")
    check(PromptSchedule.nextDayStart(after: at("2026-12-29 04:00:00")) == at("2026-12-30 04:00:00"), "and then for the next one")

    // The clocks change: 2 am becomes 3 am in March, 3 am becomes 2 am in October.
    for (before, day, hours) in [("2026-03-28", "2026-03-29", 3.0), ("2026-10-24", "2026-10-25", 5.0)] {
        let midnight = at(day + " 00:00:00"), four = at(day + " 04:00:00")
        check(four.timeIntervalSince(midnight) == hours * 3600, "clocks change on \(day)")
        check(PromptSchedule.nextDayStart(after: midnight) == four, "\(day): it turns at 4 on the clock")
        check(days(four.addingTimeInterval(-1), seen: ["closing-day/" + before]).isEmpty
              && days(four).contains("opening-day/" + day), "\(day): not before 4, then at 4")
        // Every quarter hour of the night, the repeated or missing hour too.
        let night = stride(from: 0, to: hours * 3600, by: 900).map { midnight.addingTimeInterval($0) }
        check(night.allSatisfy { days($0) == ["closing-day/" + before] }, "\(day): all night it's still the day before")
    }
    // Beirut's clocks change at midnight itself, so that day starts at 1 am.
    use("Asia/Beirut")
    check(days(at("2026-03-29 01:00:00")) == ["closing-day/2026-03-28"]
          && days(at("2026-03-29 04:00:00")) == ["opening-day/2026-03-29"], "a day with no midnight still turns at 4 am")

    // The same moment in two places.
    use("Europe/Madrid")
    let moment = at("2026-12-29 04:30:00")
    check(days(moment, seen: closed) == ["opening-day/2026-12-29"], "4:30 am in Madrid opens the 29th")
    use("America/New_York")
    check(days(moment, seen: closed.union(["opening-day/2026-12-29"])).isEmpty, "flown to New York it's the 28th again, and nothing repeats")
    check(PromptSchedule.nextDayStart(after: moment) == at("2026-12-29 04:00:00"), "the wait follows the new place")
    use("Asia/Tokyo")
    check(days(at("2026-12-29 01:00:00"), seen: closed).isEmpty, "landing in Tokyo at 1 am brings nothing until 4")
}

// ------------------------------------------------------------- note locks

func testNoteLocks(_ root: URL) {
    section("store: locked notes")

    let vault = VaultStore(root: root.appendingPathComponent("locks"))

    vault.createFolder("journal")
    vault.createFolder("journal/1998")
    vault.createFolder("recipes")
    vault.save(NoteDoc(path: "journal/august", title: "August"))
    vault.save(NoteDoc(path: "journal/1998/summer", title: "Summer"))
    vault.save(NoteDoc(path: "recipes/bread", title: "Bread"))
    vault.save(NoteDoc(path: "shopping", title: "Shopping"))

    check(!vault.hasAnyNoteLock, "a fresh vault locks nothing")

    // --- A folder lock reaches everything under it -----------------------
    vault.setLocked(true, folder: "journal")
    check(vault.isLocked(folder: "journal"), "the folder itself is locked")
    check(vault.isLocked(folder: "journal/1998"), "so is a folder inside it")
    check(vault.isLocked(notePath: "journal/august"), "so is a note in it")
    check(vault.isLocked(notePath: "journal/1998/summer"), "and a note nested deeper")
    check(!vault.isLocked(notePath: "recipes/bread"), "a sibling folder is untouched")
    check(!vault.isLocked(notePath: "shopping"), "and so is the root")

    // A folder inside a locked one adds nothing to the list.
    vault.setLocked(true, folder: "journal/1998")
    check(vault.settings.lockedFolders == ["journal"],
          "locking inside an already-locked folder is a no-op",
          vault.settings.lockedFolders.joined(separator: ","))

    // --- A note's own lock is independent --------------------------------
    if let bread = vault.note(path: "recipes/bread") {
        vault.setLocked(true, note: bread)
    }
    check(vault.isLocked(notePath: "recipes/bread"), "a note can be locked on its own")
    check(!vault.isLocked(folder: "recipes"), "without locking the folder it's in")

    // --- Visibility -------------------------------------------------------
    let shut: [NoteDoc] = vault.visibleNotes(vault.notes, unlocked: false)
    check(shut.count == 1 && shut.first?.path == "shopping",
          "only open notes are visible while locked", "\(shut.count)")
    check(vault.visibleNotes(vault.notes, unlocked: true).count == 4,
          "all of them once unlocked")

    // --- The whole-tab switch overrides everything -----------------------
    vault.settings.notesLockWholeTab = true
    check(vault.isLocked(notePath: "shopping"), "the whole-tab lock covers a loose note")
    check(vault.visibleNotes(vault.notes, unlocked: false).isEmpty,
          "and hides everything")
    vault.settings.notesLockWholeTab = false
    check(!vault.isLocked(notePath: "shopping"),
          "turning it off leaves the finer locks in place")
    check(vault.isLocked(notePath: "journal/august"), "the folder lock survived")

    // --- Moving a folder carries its lock --------------------------------
    vault.moveFolder("journal", into: "recipes")
    check(vault.settings.lockedFolders == ["recipes/journal"],
          "a moved folder takes its lock with it",
          vault.settings.lockedFolders.joined(separator: ","))
    check(vault.isLocked(notePath: "recipes/journal/august"),
          "and the notes inside are still locked")

    // --- A note's lock rides in its own file -----------------------------
    if let bread = vault.note(path: "recipes/bread") {
        vault.rename(bread, to: "recipes/sourdough")
    }
    check(vault.isLocked(notePath: "recipes/sourdough"),
          "renaming a locked note doesn't unlock it")

    vault.flush()
    let reloaded = VaultStore(root: root.appendingPathComponent("locks"))
    check(reloaded.settings.lockedFolders == ["recipes/journal"],
          "folder locks survive a reload",
          reloaded.settings.lockedFolders.joined(separator: ","))
    check(reloaded.note(path: "recipes/sourdough")?.isLocked == true,
          "and so does a note's own lock")
    check(reloaded.isLocked(notePath: "recipes/journal/1998/summer"),
          "a deep note is still covered after a reload")

    // --- Deleting a folder takes its lock with it ------------------------
    reloaded.deleteFolder("recipes/journal")
    check(reloaded.settings.lockedFolders.isEmpty,
          "deleting a locked folder drops the lock",
          reloaded.settings.lockedFolders.joined(separator: ","))
    check(reloaded.strandedFolderLocks.isEmpty, "leaving nothing stranded")
}

// ------------------------------------------------------------- vault sync

func testVaultSync(_ root: URL) {
    section("store: sync boundary")

    let ref = PageRef(kind: .day, key: "2026-08-14")
    func text(prelude: String, entries: [Entry]) -> String {
        var page = Page(ref: ref)
        page.prelude = prelude
        page.entries = entries.map { entry in
            var placed = entry
            placed.home = ref
            return placed
        }
        page.flatten(habits: [])
        return page.doc.serialize()
    }

    var ancestor = Entry(id: "sync-a", kind: .task, title: "ancestor")
    ancestor.created = nil
    var localA = ancestor
    localA.state = .done
    var localOnly = Entry(id: "sync-local", kind: .note, title: "from the phone")
    localOnly.created = nil
    var remoteOnly = Entry(id: "sync-remote", kind: .event, title: "from the Mac")
    remoteOnly.created = nil

    let base = text(prelude: "base prose", entries: [ancestor])
    let local = text(prelude: "phone prose", entries: [localA, localOnly])
    let remote = text(prelude: "Mac prose", entries: [ancestor, remoteOnly])
    let merged = VaultConflictMerger.merge(base: base,
                                           local: local,
                                           remote: remote,
                                           path: ref.relativePath,
                                           remoteWins: true)
    let mergedPage = Page(ref: ref, doc: MarkdownDocument.parse(merged.text))
    let mergedIDs = Set(mergedPage.entries.map(\.id))

    check(mergedIDs == ["sync-a", "sync-local", "sync-remote"],
          "independent bullets merge by stable id", mergedIDs.sorted().joined(separator: ","))
    check(mergedPage.entries.first(where: { $0.id == "sync-a" })?.state == .done,
          "a local bullet edit survives an unchanged remote copy")
    check(mergedPage.prelude == "Mac prose", "newer prose wins as a whole")
    check(merged.conflictText == local, "losing divergent prose is kept as a conflict copy")

    func ritualLedger(_ ids: [String]) -> String {
        var document = MarkdownDocument()
        document.set("type", "rituals")
        document.ensureSections(["Seen"])
        document.setBody(ids.map { "- \($0)" }.joined(separator: "\n"), of: "Seen")
        return document.serialize()
    }
    let ritualMerge = VaultConflictMerger.merge(
        base: ritualLedger([]),
        local: ritualLedger(["opening-day/2026-08-29"]),
        remote: ritualLedger(["closing-day/2026-08-28"]),
        path: "rituals.md",
        remoteWins: true
    )
    let mergedRitualIDs = Set(MarkdownDocument.parse(ritualMerge.text).lines(of: "Seen"))
    check(mergedRitualIDs == ["- opening-day/2026-08-29", "- closing-day/2026-08-28"],
          "offline ritual completions merge instead of replacing one another")
    check(ritualMerge.conflictText == nil,
          "the monotonic ritual ledger never creates a false conflict copy")

    let vaultRoot = root.appendingPathComponent("sync")
    let vault = VaultStore(root: vaultRoot)
    var changes: [String] = []
    vault.diskChangeHandler = { change in changes.append(String(describing: change)) }
    vault.update(ref) { page in
        page.prelude = "phone prose"
        page.entries = [localA, localOnly]
    }
    vault.createFolder("empty")
    vault.flush()

    let draftFlusherID = UUID()
    var draftFlusherRan = false
    vault.registerEditorDraftFlusher(id: draftFlusherID) {
        draftFlusherRan = true
        var note = NoteDoc(path: "buffered-draft", title: "Buffered draft")
        note.body = "the last keystrokes"
        vault.save(note)
    }
    let snapshot = vault.syncSnapshot()
    vault.unregisterEditorDraftFlusher(id: draftFlusherID)
    check(draftFlusherRan,
          "sync flushes a live editor draft before taking its snapshot")
    check(snapshot.contains {
        $0.kind == .file && $0.path == "notes/buffered-draft.md"
            && $0.text?.contains("the last keystrokes") == true
    }, "the flushed editor draft is present in the sync snapshot")
    check(snapshot.contains { $0.kind == .file && $0.path == ref.relativePath },
          "sync snapshot contains Markdown files")
    check(snapshot.contains { $0.kind == .folder && $0.path == "notes/empty" },
          "sync snapshot preserves empty note folders")
    check(!changes.isEmpty, "ordinary disk writes notify the sync layer")

    changes.removeAll()
    let affectedFlusherID = UUID()
    let unrelatedFlusherID = UUID()
    var affectedEditorFlushed = false
    var unrelatedEditorFlushed = false
    vault.registerEditorDraftFlusher(id: affectedFlusherID,
                                     relativePath: ref.relativePath) {
        affectedEditorFlushed = true
    }
    vault.registerEditorDraftFlusher(id: unrelatedFlusherID,
                                     relativePath: "notes/unrelated.md") {
        unrelatedEditorFlushed = true
    }
    let applied = vault.applyRemoteFile(path: ref.relativePath,
                                        text: remote,
                                        base: base,
                                        remoteModifiedAt: .distantFuture)
    vault.unregisterEditorDraftFlusher(id: affectedFlusherID)
    vault.unregisterEditorDraftFlusher(id: unrelatedFlusherID)
    check(affectedEditorFlushed && !unrelatedEditorFlushed,
          "a remote merge flushes only the editor for the affected file")
    check(applied?.text == merged.text, "remote application uses the tested merge")
    check(changes.isEmpty, "applying remote files does not echo them back as local writes")
    check(Set(vault.entries(on: ref).map(\.id)) == mergedIDs,
          "remote changes reload the live in-memory vault")
    check(vault.syncItem(kind: .file, path: "../outside.md") == nil,
          "remote paths cannot escape the vault")

    var remoteNote = NoteDoc(path: "synced/deep/note", title: "Remote note")
    remoteNote.body = "arrived without reparsing the rest of the vault"
    let remoteNoteText = remoteNote.document().serialize()
    let countBeforeRemoteNote = vault.fileCount
    let noteBatch = vault.applyRemoteChanges(
        files: [VaultRemoteFileChange(id: "remote-note",
                                      path: "notes/synced/deep/note.md",
                                      remoteText: remoteNoteText,
                                      baseText: nil,
                                      remoteModifiedAt: .distantFuture)],
        folders: [],
        deletions: []
    )
    check(noteBatch.appliedFiles.count == 1
            && vault.note(path: "synced/deep/note")?.body == remoteNote.body,
          "an incremental remote note refreshes its live projection")
    check(vault.noteFolders.contains("synced") && vault.noteFolders.contains("synced/deep"),
          "an incremental remote note remembers each physical parent folder")
    check(vault.fileCount == countBeforeRemoteNote + 1,
          "an incremental remote file keeps the visible file count accurate")

    let unsyncedRef = PageRef(kind: .day, key: "2026-08-15")
    vault.add(Entry(id: "unsynced", kind: .task, title: "offline work"), to: unsyncedRef)
    vault.flush()
    let unsyncedText = vault.syncItem(kind: .file, path: unsyncedRef.relativePath)?.text
    check(!vault.applyRemoteDeletion(kind: .file,
                                     path: unsyncedRef.relativePath,
                                     base: nil)
          && vault.hasPage(unsyncedRef),
          "a remote tombstone cannot erase a never-synced local file")
    check(vault.applyRemoteDeletion(kind: .file,
                                    path: unsyncedRef.relativePath,
                                    base: unsyncedText)
          && !vault.hasPage(unsyncedRef),
          "a remote delete removes a locally unchanged file")

    let comparison = ConflictReview(current: "same\ncurrent\nsame", preserved: "same\nalternate")
    check(comparison.currentOnly == ["current", "same"] && comparison.preservedOnly == ["alternate"],
          "conflict differences retain duplicate occurrences and source order")
    check(ConflictReview(current: "", preserved: "").identical, "empty conflict documents compare correctly")
    check(!ConflictReview(current: nil, preserved: "").identical, "missing conflict original differs from empty file")
    let conflicts = snapshotFiles(at: vaultRoot.appendingPathComponent("conflicts"))
    check(!conflicts.isEmpty, "a prose conflict copy is written beside the vault")
    check(vault.conflictCopies.count == conflicts.count,
          "preserved conflicts are exposed for the Settings browser")
    if let conflict = vault.conflictCopies.first {
        check(conflict.originalPath == ref.relativePath,
              "a conflict identifies the original Markdown path", conflict.originalPath)
        check(vault.conflictText(for: conflict)?.contains("phone prose") == true,
              "the complete losing document can be inspected")
        check(vault.currentText(for: conflict)?.contains("Mac prose") == true,
              "the conflict reviewer can compare the preserved and active documents")
        let preserved = vault.conflictText(for: conflict)!
        let current = vault.currentText(for: conflict)
        do {
            _ = try vault.resolveConflict(conflict, expectedCurrent: "stale", expectedPreserved: preserved, recover: false)
            check(false, "stale conflict review is rejected")
        } catch {
            check(vault.conflictCopies.contains(conflict), "stale conflict review preserves backup")
        }
        do {
            let recovered = try vault.resolveConflict(conflict, expectedCurrent: current,
                                                       expectedPreserved: preserved, recover: true)
            check(recovered?.body.contains(preserved) == true, "conflict recovery keeps complete alternate")
            check(recovered.flatMap { vault.note(path: $0.path) } != nil, "recovered conflict is available in Notes immediately")
            check(recovered.map { FileManager.default.fileExists(atPath: vaultRoot.appendingPathComponent($0.ref.relativePath).path) } == true,
                  "recovered note is durable before conflict removal")
        } catch { check(false, "conflict recovery succeeds", error.localizedDescription) }
        check(vault.conflictCopies.isEmpty
                && !FileManager.default.fileExists(atPath: vaultRoot
                    .appendingPathComponent(conflict.path).path),
              "a reviewed conflict copy can be deleted without deleting the active file")
        check(vault.currentText(for: conflict)?.contains("Mac prose") == true,
              "deleting the preserved copy leaves the active document untouched")
        try! preserved.write(to: vaultRoot.appendingPathComponent(conflict.path), atomically: true, encoding: .utf8)
        vault.load()
        do {
            _ = try vault.resolveConflict(conflict, expectedCurrent: vault.currentText(for: conflict),
                                           expectedPreserved: preserved, recover: false)
            check(vault.conflictCopies.isEmpty, "keep current resolves the conflict")
            check(vault.currentText(for: conflict) == current, "keep current preserves the live file exactly")
        } catch { check(false, "keep current succeeds", error.localizedDescription) }

    }
}

func testConflictMerge(_ base: URL) {
    section("conflicts: selective merge and safe application")
    let root = base.appendingPathComponent("selective-conflict")
    try! FileManager.default.createDirectory(at: root.appendingPathComponent("conflicts"), withIntermediateDirectories: true)
    var currentSettings = VaultSettings()
    currentSettings.calendarShowsTasks = true
    currentSettings.calendarShowsEvents = true
    var alternateSettings = currentSettings
    alternateSettings.calendarShowsTasks = false
    alternateSettings.calendarShowsEvents = false
    let current = currentSettings.document().serialize()
    let alternate = alternateSettings.document().serialize()
    try! current.write(to: root.appendingPathComponent("settings.md"), atomically: true, encoding: .utf8)
    try! alternate.write(to: root.appendingPathComponent("conflicts/2026--v2-settings.md"), atomically: true, encoding: .utf8)
    let vault = VaultStore(root: root)
    let copy = vault.conflictCopies[0]
    var draft = ConflictMergeDraft(current: current, alternate: alternate)
    check(draft.fields.count == 2, "settings merge presents only differing settings")
    draft.fields[draft.fields.firstIndex { $0.key == "calendarShowsTasks" }!].useAlternate = true
    do {
        try vault.applyConflictMerge(copy, expectedCurrent: "stale", expectedPreserved: alternate, draft: draft)
        check(false, "merge rejects stale current")
    } catch { check(vault.conflictCopies.count == 1, "stale merge retains conflict") }
    do {
        try vault.applyConflictMerge(copy, expectedCurrent: current, expectedPreserved: alternate, draft: draft)
        check(!vault.settings.calendarShowsTasks && vault.settings.calendarShowsEvents,
              "mixed setting choices become live immediately")
        check(vault.conflictCopies.isEmpty, "applied merge resolves pending conflict")
        check(vault.resolvedConflictCopies.count == 2, "merge archives both originals")
        let originals = vault.resolvedConflictCopies.compactMap { vault.conflictText(for: $0) }
        check(originals.contains(current) && originals.contains(alternate), "archived versions preserve exact original contents")
        check(vault.syncSnapshot().filter { $0.path.hasPrefix("conflicts/resolved/") }.count == 2,
              "resolved originals remain syncable")
        vault.load()
        check(!vault.settings.calendarShowsTasks && vault.settings.calendarShowsEvents,
              "mixed settings survive flush and reload")
        check(vault.conflictCopies.isEmpty && vault.resolvedConflictCopies.count == 2,
              "archive does not become pending again after reload")
    } catch { check(false, "selective merge succeeds", error.localizedDescription) }
    let ours = "---\ntype: day\ndate: 2026-09-08\n---\n\n## Prelude\n\nCurrent words\n\n## Log\n\n- [ ] Current task <!--dian id=merge-task kind=task-->\n"
    let theirs = ours.replacingOccurrences(of: "Current words", with: "Alternate words")
        .replacingOccurrences(of: "Current task", with: "Old task")
    var writing = ConflictMergeDraft(current: ours, alternate: theirs)
    check(writing.writing.count == 1 && writing.writing[0].heading == "Prelude",
          "writing merge keeps already-merged task records out of prose controls")
    writing.writing[0].result = "Current words plus selected alternate words"
    check(writing.document().body(of: "Prelude").contains("selected alternate"), "writing supports a custom combined result")
    check(writing.document().body(of: "Log").contains("Current task"), "combining prose preserves live task state")
    try! FileManager.default.createDirectory(at: root.appendingPathComponent("daily"), withIntermediateDirectories: true)
    try! ours.write(to: root.appendingPathComponent("daily/2026-09-08.md"), atomically: true, encoding: .utf8)
    try! theirs.write(to: root.appendingPathComponent("conflicts/2026--v2-daily%2F2026-09-08.md"), atomically: true, encoding: .utf8)
    vault.load()
    let writingCopy = vault.conflictCopies[0]
    var invalid = writing
    invalid.writing[0].result = "Forged section\n\n## Log\n\n- [x] Forged completion <!--dian id=merge-task kind=task-->"
    do {
        try vault.applyConflictMerge(writingCopy, expectedCurrent: ours, expectedPreserved: theirs, draft: invalid)
        check(false, "merge rejects injected task state")
    } catch { check(vault.entry(id: "merge-task")?.state == .open, "merge cannot inject completion through prose") }
    do {
        try vault.applyConflictMerge(writingCopy, expectedCurrent: ours, expectedPreserved: theirs, draft: writing)
        check(vault.currentText(for: writingCopy)?.contains("selected alternate words") == true,
              "combined writing is applied to the original page")
        check(vault.entry(id: "merge-task")?.title == "Current task", "applied writing merge preserves live entries")
    } catch { check(false, "writing merge succeeds", error.localizedDescription) }

}

func testWatchTodayPackage(_ base: URL) {
    section("watch: durable today package")

    let root = base.appendingPathComponent("watch-package")
    let vault = VaultStore(root: root)
    let today = DateKey.date(fromDay: "2026-08-29") ?? Date()
    let yesterday = DateKey.date(fromDay: "2026-08-28") ?? today.addingTimeInterval(-86_400)
    let tomorrow = DateKey.date(fromDay: "2026-08-30") ?? today.addingTimeInterval(86_400)

    vault.add(Entry(id: "watch-overdue", kind: .task, title: "old promise"),
              to: .day(yesterday))
    var timed = Entry(id: "watch-timed", kind: .task, title: "write outline")
    timed.startMinute = 9 * 60 + 30
    timed.durationMinutes = 45
    vault.add(timed, to: .day(today))
    vault.add(Entry(id: "watch-tomorrow", kind: .event, title: "dentist"),
              to: .day(tomorrow))
    var ranged = Entry(id: "watch-range", kind: .task, title: "prepare suitcase")
    ranged.notBefore = today
    vault.add(ranged, to: .day(tomorrow))

    var project = LongTask(id: "watch-project", title: "ship dian")
    project.start = DateKey.date(fromDay: "2026-08-20")
    project.due = DateKey.date(fromDay: "2026-09-02")
    project.state = .doing
    vault.save(project)

    vault.settings.quickCatchDefaultKind = .note

    let package = vault.watchTodayPackage(asOf: today, horizonDays: 3)
    check(package.days.count == 3, "the package carries a rolling day horizon")
    check(package.horizonStart == "2026-08-29" && package.horizonEnd == "2026-08-31",
          "the Watch can judge package freshness from explicit bounds")
    check(package.defaultCatchKind == "note",
          "the Watch inherits the user's Quick Catch default")
    check(package.overdue.map(\.id) == ["watch-overdue"],
          "the complete overdue set travels independently of the horizon")
    check(package.day(on: today)?.entries.contains(where: {
        $0.id == "watch-timed" && $0.startMinute == 570 && $0.durationMinutes == 45
    }) == true, "today's list retains its day-calendar timing")
    check(package.day(on: tomorrow)?.entries.contains(where: { $0.id == "watch-tomorrow" }) == true,
          "future day lists are ready before an offline midnight")
    check(package.day(on: today)?.openTasks?.contains(where: {
        $0.id == "watch-range" && $0.due.map(DateKey.day) == "2026-08-30"
    }) == true, "a ranged task reaches the Watch on its first visible day")
    check(package.day(on: today)?.projects.map(\.id) == ["watch-project"],
          "projects active today travel with the day")
    check(!package.isOutsideHorizon(on: tomorrow), "an offline day inside the horizon is current")

    let encoded = try? JSONEncoder().encode(package)
    let decoded = encoded.flatMap { try? JSONDecoder().decode(WatchTodayPackage.self, from: $0) }
    check(decoded == package, "the Today package survives transport and durable storage")

    let oldDayData = Data(#"{"day":"2026-08-29","entries":[],"projects":[]}"#.utf8)
    let oldDay = try? JSONDecoder().decode(WatchDaySnapshot.self, from: oldDayData)
    check(oldDay?.openTasks == nil,
          "a Watch package from before work windows remains readable")
}

func testAppleCalendarFilterSettings() {
    section("settings: Apple Calendar filters")

    var settings = VaultSettings()
    settings.excludedAppleCalendarIDs = ["school-calendar", "birthdays"]
    settings.appleCalendarShowsRepeatingEvents = false
    settings.dailySummaryNotificationEnabled = true
    settings.dailySummaryNotificationMinute = 7 * 60 + 45
    settings.timedNotificationsEnabled = true
    settings.timedNotificationLeadMinutes = 20
    settings.timedNotificationsAtTime = false

    let decoded = VaultSettings(document: settings.document())
    check(decoded.excludedAppleCalendarIDs == ["school-calendar", "birthdays"],
          "excluded Apple calendars round-trip through synced settings")
    check(!decoded.appleCalendarShowsRepeatingEvents,
          "the repeating-event filter round-trips through synced settings")
    check(decoded.dailySummaryNotificationEnabled
            && decoded.dailySummaryNotificationMinute == 465,
          "daily notification settings round-trip")
    check(decoded.timedNotificationsEnabled
            && decoded.timedNotificationLeadMinutes == 20
            && !decoded.timedNotificationsAtTime,
          "timed notification defaults round-trip")

    let legacy = VaultSettings(document: MarkdownDocument())
    check(legacy.excludedAppleCalendarIDs.isEmpty,
          "older settings keep every Apple calendar visible")
    check(legacy.appleCalendarShowsRepeatingEvents,
          "older settings keep repeating events visible")
}

func snapshotFiles(at root: URL) -> [URL] {
    let values = try? FileManager.default.contentsOfDirectory(at: root,
                                                               includingPropertiesForKeys: nil)
    return values ?? []
}


// ------------------------------------------------- entry actions and undo

func testEntryActionRules() {
    section("entry actions: glyph, menu, swipes")

    var task = Entry(kind: .task, title: "Call the bank")
    task.home = .day(Date())
    check(EntryActions.glyphAction(for: task, canComplete: true) == .complete,
          "an open task's glyph completes it")
    check(EntryActions.glyphAction(for: task, canComplete: false) == .refuseOverdue,
          "an overdue task's glyph refuses instead of completing")
    var done = task; done.state = .done
    check(EntryActions.glyphAction(for: done, canComplete: true) == .reopen,
          "a done task's glyph reopens it")
    check(EntryActions.glyphAction(for: done, canComplete: false) == .openDetails,
          "a done task on a past page isn't reopened by a stray glyph tap (it would become overdue)")
    var struck = task; struck.state = .irrelevant
    check(EntryActions.glyphAction(for: struck, canComplete: true) == .openDetails,
          "a struck entry's glyph opens details rather than restoring (D10)")
    let event = Entry(kind: .event, title: "Dentist")
    let note = Entry(kind: .note, title: "An idea")
    check(EntryActions.glyphAction(for: event, canComplete: false) == .openDetails
            && EntryActions.glyphAction(for: note, canComplete: false) == .openDetails,
          "event and note glyphs open details; they are never done")
    var moved = task; moved.state = .migrated
    var scheduled = task; scheduled.state = .scheduled
    check(EntryActions.glyphAction(for: moved, canComplete: false) == .openLiveCopy
            && EntryActions.glyphAction(for: scheduled, canComplete: false) == .openLiveCopy,
          "a tombstone's glyph opens its live copy (D7)")
    var apple = task; apple.externalId = "ek-1"
    check(EntryActions.glyphAction(for: apple, canComplete: true) == .none,
          "an Apple-mirrored glyph does nothing")
    var doneEvent = event; doneEvent.state = .done
    check(EntryActions.glyphAction(for: doneEvent, canComplete: true) == .openDetails,
          "the glyph never completes or reopens anything but a task")

    let open: [EntryAction] = EntryActions.actions(for: task, canComplete: true).map { $0.action }
    check(open == [.done, .migrate, .strike], "an open task offers Done · Migrate · Strike",
          open.map { $0.rawValue }.joined(separator: ","))
    check(EntryActions.actions(for: task, canComplete: true).allSatisfy { $0.isEnabled },
          "all three are enabled on a task that can be completed")
    let overdue = EntryActions.actions(for: task, canComplete: false)
    check(overdue.map { $0.action } == [.done, .migrate, .strike]
            && overdue.first?.isEnabled == false
            && overdue.dropFirst().allSatisfy { $0.isEnabled },
          "an overdue task keeps Done, disabled, ahead of Migrate and Strike")
    check(overdue.first?.menuTitle == "done — migrate it first",
          "the disabled Done says the rule in the menu", overdue.first?.menuTitle ?? "")
    check(EntryActions.actions(for: done, canComplete: true).map { $0.action } == [.reopen],
          "a done task offers Reopen only")
    check(EntryActions.actions(for: struck, canComplete: true).map { $0.action } == [.restore],
          "a struck entry offers Restore only")
    check(EntryActions.actions(for: event, canComplete: false).map { $0.action } == [.migrate, .strike]
            && EntryActions.actions(for: note, canComplete: false).map { $0.action } == [.migrate, .strike],
          "an open event or note offers Migrate · Strike")
    check(EntryActions.actions(for: moved, canComplete: false).isEmpty
            && EntryActions.actions(for: apple, canComplete: true).isEmpty,
          "tombstones and Apple items offer no state actions")

    check(EntryActions.leadingSwipe(for: task, canComplete: true) == .done
            && EntryActions.leadingSwipe(for: task, canComplete: false) == nil
            && EntryActions.leadingSwipe(for: done, canComplete: true) == .reopen
            && EntryActions.leadingSwipe(for: struck, canComplete: true) == .restore
            && EntryActions.leadingSwipe(for: event, canComplete: false) == nil,
          "swipe right is the enabled Done / Reopen / Restore, never an overdue Done")
    check(EntryActions.trailingSwipe(for: task, canComplete: false) == .migrate
            && EntryActions.trailingSwipe(for: done, canComplete: true) == nil
            && EntryActions.trailingSwipe(for: moved, canComplete: false) == nil,
          "swipe left migrates anything open, overdue included")
    check(EntryAction.done.offersUndo && EntryAction.strike.offersUndo
            && !EntryAction.reopen.offersUndo && !EntryAction.restore.offersUndo
            && !EntryAction.migrate.offersUndo,
          "only one-tap Done and Strike offer undo")

    let late: [String] = [0, 1, 3, 13, 14, 59, 60].map { EntryActions.lateLabel(days: $0) }
    check(late == ["due today", "1 day late", "3 days late", "13 days late",
                   "2 weeks late", "8 weeks late", "2 months late"],
          "the late label keeps its wording", late.joined(separator: ","))
    let monday = DateKey.date(fromDay: "2026-11-02") ?? Date()
    let line: String = EntryActions.overdueLine(days: 3, from: .day(monday), today: monday)
    check(line == "3 days late · from mon 2 nov", "the overdue line reads late · from its page", line)
    let weekLine: String = EntryActions.overdueLine(days: 9, from: .week(monday), today: monday)
    check(weekLine == "9 days late · from w45", "an overdue week names its week", weekLine)
}

func testEntryEditCarriesOnlyChanges() {
    section("details: writes carry only what changed")

    var stored = Entry(kind: .task, title: "Call the bank")
    stored.importance = 3
    stored.state = .done
    stored.completedOn = DateKey.date(fromDay: "2026-11-04")
    var old = stored
    old.importance = 3
    old.completedOn = nil   // the draft predates the remote completion
    old.state = .open
    var new = old
    new.signifiers = [.priority]
    stored.importance = 8   // changed on another device while details were open

    let merged = EntryEdit.applyingFieldChanges(from: old, to: new, onto: stored)
    check(merged.signifiers == [.priority], "the toggled signifier is written")
    check(merged.importance == 8, "a remote importance change isn't reverted by the stale draft")
    check(merged.state == .done && merged.completedOn == stored.completedOn,
          "a remote completion and its date survive an unrelated toggle")

    var corrected = old
    corrected.completedOn = DateKey.date(fromDay: "2026-11-02")
    let dated = EntryEdit.applyingFieldChanges(from: old, to: corrected, onto: stored)
    check(dated.completedOn == corrected.completedOn, "correcting done on is written while done")
    var reopened = stored
    reopened.state = .open
    reopened.completedOn = nil
    let ignored = EntryEdit.applyingFieldChanges(from: old, to: corrected, onto: reopened)
    check(ignored.completedOn == nil, "a done-on edit isn't written onto an entry reopened meanwhile")

    var retitled = new
    retitled.title = "Typed but not finished"
    retitled.state = .irrelevant
    let untouched = EntryEdit.applyingFieldChanges(from: new, to: retitled, onto: stored)
    check(untouched == stored, "text and state never travel through a field write")
}

func testPlacementLine() {
    section("details: the when line")

    let today = DateKey.date(fromDay: "2026-11-04") ?? Date()
    let monday = DateKey.date(fromDay: "2026-11-02") ?? Date()
    let day: String = DateRowRules.placementLine(home: .day(monday), kind: .task, today: today)
    check(day == "due mon 2 nov", "a task on a day is due that day", day)
    let event: String = DateRowRules.placementLine(home: .day(monday), kind: .event, today: today)
    check(event == "on mon 2 nov", "an event on a day is on it", event)
    let week: String = DateRowRules.placementLine(home: .week(monday), kind: .task, today: today)
    check(week == "w45 · due by sun 8 nov", "a week task is due by its last day", week)
    let month: String = DateRowRules.placementLine(home: .month(monday), kind: .task, today: today)
    check(month == "november · due by 30 nov", "a month task is due by its last day", month)
    let nextYear = DateKey.date(fromDay: "2027-12-01") ?? Date()
    let later: String = DateRowRules.placementLine(home: .month(nextYear), kind: .task, today: today)
    check(later == "december 2027 · due by 31 dec", "another year's month names its year", later)
    let caught: String = DateRowRules.placementLine(home: .inbox, kind: .task, today: today)
    check(caught == "caught · not due yet", "a caught task isn't due yet", caught)
    let area: String = DateRowRules.placementLine(home: .area("home"), kind: .task,
                                                  undatedName: "Home", today: today)
    check(area == "Home · not due yet", "an area task names its area", area)
}

func testEntryUndo(_ root: URL) {
    section("store: undo after a one-tap strike or done")

    let vault = VaultStore(root: root.appendingPathComponent("undo"))
    let today = DateKey.date(fromDay: "2026-11-04") ?? Date()
    let yesterday = DateKey.date(fromDay: "2026-11-03") ?? Date()

    var alarmed = Entry(kind: .task, title: "Call the bank")
    alarmed.alarmMinute = 9 * 60
    vault.add(alarmed, to: .day(today))
    guard let doneRecord = vault.performUndoable(.done, on: alarmed, asOf: today) else {
        check(false, "a one-tap done returns an undo record")
        return
    }
    check(vault.entry(id: alarmed.id)?.state == .done
            && vault.entry(id: alarmed.id)?.completedOn != nil,
          "the done is applied at once, with its completion date")
    check(vault.undo(doneRecord, asOf: today), "undo puts a done task back")
    let reopened = vault.entry(id: alarmed.id)
    check(reopened?.state == .open && reopened?.completedOn == nil,
          "undo reopens and clears the completion date")
    check(reopened?.alarmMinute == 9 * 60, "undo keeps the alarm")
    check(!vault.undo(doneRecord, asOf: today), "the same undo can't run twice")

    let strikeMe = Entry(kind: .note, title: "An idea")
    vault.add(strikeMe, to: .day(today))
    if let record = vault.performUndoable(.struck, on: strikeMe, asOf: today) {
        check(vault.entry(id: strikeMe.id)?.state == .irrelevant, "the strike is applied at once")
        check(vault.undo(record, asOf: today) && vault.entry(id: strikeMe.id)?.state == .open,
              "undo restores a struck entry to open")
    } else {
        check(false, "a one-tap strike returns an undo record")
    }

    // An overdue task can't be completed by the undoable path either.
    let owed = Entry(kind: .task, title: "Owed from yesterday")
    vault.add(owed, to: .day(yesterday))
    check(vault.performUndoable(.done, on: owed, asOf: today) == nil
            && vault.entry(id: owed.id)?.state == .open,
          "an overdue task refuses a one-tap done, and nothing changes")
    if let record = vault.performUndoable(.struck, on: owed, asOf: today) {
        check(vault.undo(record, asOf: today) && vault.entry(id: owed.id)?.state == .open,
              "an overdue strike can be undone back onto the overdue list")
    } else {
        check(false, "an overdue task can be struck")
    }

    // Already struck: nothing to do, nothing to undo.
    if let stored = vault.entry(id: strikeMe.id) {
        _ = vault.setState(.irrelevant, for: stored, asOf: today)
        check(vault.performUndoable(.struck, on: stored, asOf: today) == nil,
              "a struck entry isn't struck again with an undo")
    }

    // Changed since: migration, deletion, an edit.
    let migrateMe = Entry(kind: .task, title: "Write the report")
    vault.add(migrateMe, to: .day(today))
    if let record = vault.performUndoable(.done, on: migrateMe, asOf: today),
       let stored = vault.entry(id: migrateMe.id) {
        _ = try? vault.migrate(stored, to: .day(today.adding(1, .day)),
                               copiedTitle: "Write the report", copiedDetail: nil)
        check(!vault.undo(record, asOf: today), "undo refuses after a migration")
        check(vault.entry(id: migrateMe.id)?.state == .migrated,
              "the refused undo leaves the tombstone alone")
    }

    let deleteMe = Entry(kind: .task, title: "Throw away")
    vault.add(deleteMe, to: .day(today))
    if let record = vault.performUndoable(.struck, on: deleteMe, asOf: today),
       let stored = vault.entry(id: deleteMe.id) {
        vault.delete(stored)
        check(!vault.undo(record, asOf: today) && vault.entry(id: deleteMe.id) == nil,
              "undo refuses after a deletion and resurrects nothing")
    }

    let editMe = Entry(kind: .task, title: "Original words")
    vault.add(editMe, to: .day(today))
    if let record = vault.performUndoable(.struck, on: editMe, asOf: today),
       var stored = vault.entry(id: editMe.id) {
        stored.title = "Edited on another device"
        _ = vault.save(stored, asOf: today)
        check(!vault.undo(record, asOf: today), "undo refuses after a later edit")
        check(vault.entry(id: editMe.id)?.title == "Edited on another device"
                && vault.entry(id: editMe.id)?.state == .irrelevant,
              "the later edit survives the refused undo")
    }

    let reparsed = Entry(kind: .task, title: "Reparsed by sync")
    vault.add(reparsed, to: .day(today))
    if let record = vault.performUndoable(.struck, on: reparsed, asOf: today),
       var stored = vault.entry(id: reparsed.id) {
        stored.created = stored.created.map { Date(timeIntervalSince1970: floor($0.timeIntervalSince1970)) }
        _ = vault.save(stored, asOf: today)
        check(vault.undo(record, asOf: today),
              "a sync reparse that only rounds the creation stamp doesn't block undo")
    }
}

// ------------------------------------------------ today and navigation

func testTodayLayout() {
    section("today: job order and the waiting strip")

    let today = TodaySection.order(isToday: true)
    check(today == [.heading, .waiting, .overdue, .log, .openTasks, .projects,
                    .dayCalendar, .habits, .dayMark, .writing],
          "today reads heading → waiting → overdue → log → … → writing",
          today.map(\.rawValue).joined(separator: ","))
    if let o = today.firstIndex(of: .overdue), let l = today.firstIndex(of: .log),
       let w = today.firstIndex(of: .waiting) {
        check(w < o && o < l, "the debt sits above the log, below what's waiting")
    }
    let other = TodaySection.order(isToday: false)
    check(!other.contains(.overdue) && !other.contains(.openTasks),
          "another day carries no overdue and no open tasks")
    check(other.contains(.waiting), "another day still shows what's waiting for it")

    check(WaitingCounts().isEmpty && WaitingCounts().rows.isEmpty,
          "nothing waiting: no strip, no rows")

    let mixed = WaitingCounts(appleEvents: 2, reminders: 1, recurring: 1)
    check(mixed.total == 4, "the count is every waiting item", "\(mixed.total)")
    check(mixed.rows.map(\.source) == [.apple, .recurring], "apple row first, then recurring")
    check(mixed.rows.first?.headline == "2 apple events and 1 reminder",
          "apple headline names events and reminders", mixed.rows.first?.headline ?? "")
    check(mixed.rows.first?.line == "write them out to bring them in", "apple plural line")
    check(mixed.rows.last?.headline == "1 recurring task"
            && mixed.rows.last?.line == "write it out to add it",
          "one recurring task, singular line")

    let oneReminder = WaitingCounts(reminders: 1)
    check(oneReminder.rows.map(\.headline) == ["1 reminder"]
            && oneReminder.rows.first?.line == "write it out to bring it in",
          "one apple item, singular line")
    let recurring = WaitingCounts(recurring: 3)
    check(recurring.rows.map(\.source) == [.recurring]
            && recurring.rows.first?.headline == "3 recurring tasks"
            && recurring.rows.first?.line == "write them out to add them",
          "only recurring: one row, plural")

    var event = Entry(kind: .event, title: "Dentist")
    event.externalId = "ext-1"
    let reminder = Entry(kind: .task, title: "Call")
    let fromEntries = WaitingCounts(apple: [event, reminder], recurring: 0)
    check(fromEntries.appleEvents == 1 && fromEntries.reminders == 1,
          "apple entries split into events and reminders")

    let day = PageRef.day(Date())
    check(WaitingCounts.appleApplies(to: day, calendarEnabled: true, remindersEnabled: false),
          "apple applies to a day when calendar is on")
    check(!WaitingCounts.appleApplies(to: day, calendarEnabled: false, remindersEnabled: false),
          "apple never applies with both settings off")
    check(!WaitingCounts.appleApplies(to: .week(Date()), calendarEnabled: true, remindersEnabled: true),
          "apple never applies to a week or month page")

    check(DaySentenceRules.writingPreview(summary: "") == "not written yet"
            && DaySentenceRules.writingPreview(summary: "  \n") == "not written yet",
          "an empty sentence reads not written yet")
    check(DaySentenceRules.writingPreview(summary: "a slow start.") == "shown at the top",
          "a written sentence isn't repeated in the writing row")
}

func testThumbAdd() {
    section("today: the thumb-zone +")

    let now = Date()
    check(ThumbAddRules.applies(to: .day(now)) && ThumbAddRules.applies(to: .week(now))
            && ThumbAddRules.applies(to: .month(now)),
          "the + adds to a day, a week or a month")
    check(!ThumbAddRules.applies(to: .inbox), "never on the caught pile")
    check(!ThumbAddRules.isShown(keyboardUp: true) && ThumbAddRules.isShown(keyboardUp: false),
          "hidden while the keyboard is up, back when it goes")
    check(ThumbAddRules.lift(undoBarShowing: true) == 52 && ThumbAddRules.lift(undoBarShowing: false) == 0,
          "lifts above the undo bar by its height + 8, settles back after")
    check(ThumbAddRules.lift(undoBarShowing: true, barHeight: 70) == 78,
          "a taller (Dynamic Type) undo bar lifts it further")
    check(ThumbAddRules.pageBottomPadding(showsThumbAdd: true) == 96
            && ThumbAddRules.pageBottomPadding(showsThumbAdd: false) == 40,
          "pages leave 96 pt under the + and keep 40 without it")

    let week = PageRef.week(now)
    check(ThumbAddRules.accessibilityLabel(for: week) == "add to " + week.shortTitle
            && week.shortTitle.hasPrefix("week "),
          "VoiceOver names the week", ThumbAddRules.accessibilityLabel(for: week))
    let month = PageRef.month(now)
    check(ThumbAddRules.accessibilityLabel(for: month)
            == "add to " + now.formatted(.dateTime.month(.wide)).lowercased(),
          "VoiceOver names the month", ThumbAddRules.accessibilityLabel(for: month))
    check(ThumbAddRules.accessibilityLabel(for: .day(now)).hasPrefix("add to ")
            && ThumbAddRules.accessibilityLabel(for: .day(now))
                .contains(now.formatted(.dateTime.weekday(.wide)).lowercased()),
          "VoiceOver names the day with its weekday")
}

func testSectionHeaders() {
    section("today: one header affordance")

    check(HeaderDestination.accessibilityLabel(title: "Overdue", count: 14, destination: .overdueList)
            == "overdue, 14. opens the full list.",
          "a header that leads somewhere reads as one button with its place")
    check(HeaderDestination.accessibilityLabel(title: "habits", count: nil, destination: .habits)
            == "habits. opens habits.",
          "no count, no count in the label")
    check(HeaderDestination.accessibilityLabel(title: "log", count: 0, destination: nil) == "log",
          "a plain header is just its title")
    check(HeaderDestination.shown(.overdueList, pageLinksAllowed: true) == .overdueList,
          "overdue's header leads to the full list on Today")
    check(HeaderDestination.shown(.overdueList, pageLinksAllowed: false) == nil,
          "where page links are hidden (the ritual), overdue's header has no ›")
    check(HeaderDestination.shown(.caughtPile, pageLinksAllowed: false) == nil,
          "the ritual's caught header has no › either: nothing in it moves the journal")
    check(HeaderDestination.allCases.allSatisfy {
              HeaderDestination.shown($0, pageLinksAllowed: true) == $0 && !$0.place.isEmpty
          },
          "every destination shows on an ordinary page and names its place")
}

func testDayJumpChip() {
    section("today: the back chip after a day jump")

    let week = PageRef.week(Date())
    check(week.returnLabel == week.shortTitle && week.returnLabel.hasPrefix("week "),
          "a week's chip label is its short title", week.returnLabel)
    let month = PageRef.month(Date())
    check(DayJumpOrigin.page(month).label == month.shortTitle, "a month's chip label is its short title")
    check(DayJumpOrigin.history.label == "history", "History says history")
    check(DayJumpOrigin.page(week).accessibilityLabel == "back to " + week.shortTitle,
          "VoiceOver reads Back to week …")

    let short = DayJumpOrigin.habit("Read")
    check(short.label == "Read", "a short habit name is the label")
    let long = DayJumpOrigin.habit("Practise the cello every evening")
    check(long.label.count == DayJumpOrigin.labelLimit && long.label.hasSuffix("…"),
          "a long habit name truncates at 14 characters", long.label)
    check(long.accessibilityLabel == "back to Practise the cello every evening",
          "VoiceOver still reads the full habit name")

    // Tabs are strings here; the app uses AppTab.
    var trail = DayJumpTrail<String, [String]>(home: "today")
    check(!trail.showsChip, "a fresh launch has no chip")

    trail.dayOpened(from: "log", path: ["week 45"], origin: .page(week))
    check(trail.showsChip && trail.pending?.tab == "log" && trail.pending?.path == ["week 45"],
          "a day opened from the week remembers the Log tab and its stack")

    trail.tabChanged(to: "today")
    check(trail.showsChip, "arriving on Today keeps it (week-strip moves never touch it)")

    trail.dayOpened(from: "log", path: ["month"], origin: .page(month))
    check(trail.pending?.origin == .page(month), "a later jump replaces it: the chip names the latest origin")

    trail.dayOpened(from: "today", path: ["search"], origin: nil)
    check(trail.pending?.origin == .page(month),
          "a jump from Search or a page link makes no chip and keeps the one there was")
    var fresh = DayJumpTrail<String, [String]>(home: "today")
    fresh.dayOpened(from: "today", path: ["search"], origin: nil)
    check(!fresh.showsChip, "a jump from Search alone leaves no chip")

    trail.dayOpened(from: "today", path: ["history"], origin: .history)
    let back = trail.take()
    check(back?.tab == "today" && back?.path == ["history"] && !trail.showsChip,
          "tapping it hands back Today's stack with History, and it's gone")

    trail.dayOpened(from: "log", path: [], origin: .page(week))
    trail.tabChanged(to: "notes")
    check(!trail.showsChip, "switching tabs drops it, so it's gone when you come back")

    trail.dayOpened(from: "log", path: [], origin: .page(week))
    trail.homeReset()
    check(!trail.showsChip, "tapping Today again (pop to root, back to today) drops it")
    check(trail.take() == nil, "nothing to take once it's gone")
}

func testDayJumpRestore() {
    section("today: the chip restores the page you were on")

    // Routes are strings here: "page:<raw>" is a page, anything else isn't.
    let pageOf: (String) -> PageRef? = { $0.hasPrefix("page:") ? PageRef.week(Date()) : nil }
    let route: (PageRef) -> String = { "page:" + $0.raw }
    let pushed = PageRef.week(Date())
    let stepped = PageRef.week(Date().adding(-14, .day))

    let onTop = DayJumpRestore.path(["page:" + pushed.raw], origin: .page(stepped),
                                    pageOf: pageOf, route: route)
    check(onTop.path == ["page:" + stepped.raw] && onTop.rootPage == nil,
          "a week pushed then stepped comes back as the week you were on")

    let deeper = DayJumpRestore.path(["page:month", "page:" + pushed.raw], origin: .page(stepped),
                                     pageOf: pageOf, route: route)
    check(deeper.path == ["page:month", "page:" + stepped.raw],
          "only the top page is replaced; what's under it stays")

    let root = DayJumpRestore.path([String](), origin: .page(stepped), pageOf: pageOf, route: route)
    check(root.path.isEmpty && root.rootPage == stepped,
          "from the Log root, the root is told which week to show")

    let history = DayJumpRestore.path(["history"], origin: .history, pageOf: pageOf, route: route)
    check(history.path == ["history"] && history.rootPage == nil,
          "History comes back exactly as it was")
}

func testMacLibrary() {
    section("mac: library counts and command names")

    check(MacLibraryRules.overdueCount(0) == nil, "no overdue: the row shows no count")
    check(MacLibraryRules.overdueCount(1) == 1, "one overdue shows 1")
    check(MacLibraryRules.overdueCount(240) == 240, "the count is never capped")
    check(MacLibraryRules.addToTodayTitle == "add to today…"
            && MacLibraryRules.addToCaughtTitle == "add to caught…"
            && MacLibraryRules.addToTodayTitle != MacLibraryRules.addToCaughtTitle,
          "the two capture commands have names of their own")
}


// ------------------------------------------------- untitled notes (Phase 6)

func testUntitledNotes(_ root: URL) {
    section("notes: named in their own field, numbered \"(2)\" (owner, 21 Nov)")

    // Pure rules.
    check(NoteNaming.clipboardText(title: "Plan", body: "step one\nstep two")
            == "Plan\nstep one\nstep two", "copy puts the title on the first line, then the body")
    check(NoteNaming.clipboardText(title: "Groceries", body: "Groceries\nmilk")
            == "Groceries\nmilk", "copy doesn't repeat a title the first line already says")
    check(NoteNaming.clipboardText(title: "Trip", body: "# Trip\nbags")
            == "# Trip\nbags", "a heading that is the title counts as saying it")
    check(NoteNaming.clipboardText(title: "Empty", body: "") == "Empty",
          "an empty note copies its title alone")
    check(NoteNaming.isUntitled("untitled"), "\"untitled\" is untitled")
    check(NoteNaming.isUntitled("untitled (12)"), "\"untitled (12)\" is untitled")
    check(NoteNaming.isUntitled("untitled 12"), "Phase 6's \"untitled 12\" still is")
    check(!NoteNaming.isUntitled("Untitled"), "\"Untitled\" (an import's own name) is not")
    check(!NoteNaming.isUntitled("untitled ideas"), "\"untitled ideas\" is a real name")
    check(!NoteNaming.isUntitled("untitled ()"), "empty parentheses aren't a number")
    check(!NoteNaming.isUntitled("untitled "), "a trailing space alone isn't a number")

    let taken: Set<String> = ["groceries", "groceries (2)", "untitled"]
    check(NoteNaming.numbered("Groceries", taken: taken) == "Groceries (3)",
          "a clashing name gets the next free number, in parentheses")
    check(NoteNaming.numbered("GROCERIES", taken: ["groceries"]) == "GROCERIES (2)",
          "clashes are case-insensitive")
    check(NoteNaming.numbered("Fresh", taken: taken) == "Fresh", "a free name stays as it is")
    check(NoteNaming.withNumber("note", 2) == "note (2)", "the number reads \"note (2)\"")
    check(NoteNaming.fileName(for: "a/b") == "a-b", "a slash becomes a dash in the file name")
    check(NoteNaming.fileName(for: "..hidden") == "hidden", "a file name never starts hidden")

    // The store.
    let vaultRoot = root.appendingPathComponent("untitled-notes")
    let vault = VaultStore(root: vaultRoot)
    vault.createFolder("work")
    let first = vault.createUntitledNote(in: "work")
    check(first.title == "untitled" && first.path == "work/untitled",
          "a new note is \"untitled\" in the folder you're in", first.path)
    let second = vault.createUntitledNote(in: "")
    check(second.title == "untitled (2)", "a second one anywhere is \"untitled (2)\" (vault-wide)",
          second.title)
    check(second.path == "untitled (2)", "and its file follows the title", second.path)

    // Both creation paths share the rule.
    vault.save(NoteDoc(path: "Groceries", title: "Groceries"))
    let named = vault.createNote(titled: "groceries", in: "work")
    check(named.title == "groceries (2)", "a named creation is numbered the same way", named.title)

    // The body never names a note.
    guard var writing = vault.note(path: first.path) else { check(false, "seeded"); return }
    writing.body = "# Renew passport\nbook the appointment"
    vault.save(writing)
    check(vault.settleUntitledNote(first.path) == .kept, "leaving with text keeps the note")
    check(vault.note(path: first.path)?.title == "untitled",
          "and its first line doesn't name it: it stays untitled")

    // The title field names it; the file and links follow.
    vault.save(NoteDoc(path: "linker", title: "Linker"))
    if var linker = vault.note(path: "linker") {
        linker.body = "see [[work/untitled]]"
        vault.save(linker)
    }
    let retitled = vault.retitleNote(first.path, to: "  Passport  ")
    check(retitled == "work/Passport", "the title field names it, trimmed", "\(retitled ?? "nil")")
    let renamed = vault.note(path: "work/Passport")
    check(renamed?.title == "Passport", "the title is what was written")
    check(renamed?.body == "# Renew passport\nbook the appointment", "the body is untouched")
    check(vault.note(path: "work/untitled") == nil, "nothing is left at the old path")
    check(vault.note(path: "linker")?.body.contains("Passport") == true,
          "a link to it follows the new name")
    check(vault.retitleNote("work/Passport", to: "Passport") == nil, "the same name changes nothing")
    check(vault.retitleNote("work/Passport", to: "   ") == nil
            && vault.note(path: "work/Passport") != nil, "an empty name changes nothing")

    // A name another note has gets "(2)", never a refusal.
    let third = vault.createUntitledNote(in: "")
    let clash = vault.retitleNote(third.path, to: "groceries")
    check(clash == "groceries (3)", "a taken name is numbered past every match",
          "\(clash ?? "nil")")
    check(vault.note(path: "groceries (3)")?.title == "groceries (3)", "title and file agree")
    let renameClash = vault.retitleNote("work/Passport", to: "Groceries")
    check(renameClash == "work/Groceries (4)" && vault.note(path: "Groceries") != nil,
          "renaming onto a taken name numbers it and leaves the other note alone",
          "\(renameClash ?? "nil")")

    // Left empty: gone, not trashed.
    let trashBefore = vault.trashedNotes.count
    let empty = vault.createUntitledNote(in: "work")
    vault.flush()
    let emptyFile = vaultRoot.appendingPathComponent(empty.ref.relativePath)
    check(FileManager.default.fileExists(atPath: emptyFile.path), "a new note is on disk at once")
    check(vault.settleUntitledNote(empty.path, deletingEmpty: false) == .kept,
          "backgrounding never deletes the empty note on screen")
    check(vault.settleUntitledNote(empty.path) == .deleted, "an empty untitled note is deleted on leave")
    check(vault.note(path: empty.path) == nil, "it's gone from the store")
    check(vault.trashedNotes.count == trashBefore, "and never reaches the trash")
    check(!FileManager.default.fileExists(atPath: emptyFile.path), "and its file is gone")

    // A named empty note is never deleted silently.
    let blank = vault.createNote(titled: "Shopping", in: "")
    check(vault.settleUntitledNote(blank.path) == .kept && vault.note(path: blank.path) != nil,
          "an empty note with a real name is left alone")

    // A body that was never flushed by an editor is flushed before deciding.
    let drafted = vault.createUntitledNote(in: "")
    let editorID = UUID()
    vault.registerEditorDraftFlusher(id: editorID, relativePath: drafted.ref.relativePath) {
        if var live = vault.note(path: drafted.path) {
            live.body = "Typed just now"
            vault.save(live)
        }
    }
    check(vault.settleUntitledNote(drafted.path) == .kept && vault.note(path: drafted.path) != nil,
          "the editor's last keystrokes are flushed first, so it isn't deleted")
    vault.unregisterEditorDraftFlusher(id: editorID)

    // A long or emoji name stays within the disk's limit once numbered.
    let wide = vault.createUntitledNote(in: "")
    let wideName = "Family " + String(repeating: "👩‍👩‍👧‍👦", count: 10)
    check(vault.retitleNote(wide.path, to: wideName) != nil, "an emoji name is accepted")

    // A Phase 6 "untitled 3" note is still untitled: left empty, it goes.
    vault.save(NoteDoc(path: "untitled 3", title: "untitled 3"))
    check(vault.settleUntitledNote("untitled 3") == .deleted,
          "an old-style empty \"untitled 3\" is deleted on leave too")

    // It all survives a reload.
    vault.flush()
    let reloaded = VaultStore(root: vaultRoot)
    check(reloaded.note(path: "work/Groceries (4)")?.title == "Groceries (4)",
          "a named note survives a reload")
    check(reloaded.note(path: empty.path) == nil, "a deleted empty note stays deleted")
    check(reloaded.note(path: drafted.path)?.title == drafted.title,
          "an untitled note with text reloads untitled")
}


// ------------------------------------------------------ note find (Phase 6)

func testKeystrokeEdit() {
    section("editor: a keystroke is found from the drafts, not a stale cursor (TestFlight crash)")
    let any: (Character) -> Bool = { _ in true }
    func offset(_ i: String.Index, _ s: String) -> Int { s.utf16.distance(from: s.startIndex, to: i) }

    if let t = KeystrokeEdit.typed(old: "ab", new: "ab(", cursorHint: nil, wanted: any) {
        check(t.text[t.character] == "(" && offset(t.character.lowerBound, t.text) == 2,
              "a character typed at the end is found there")
    } else { check(false, "a character typed at the end is found there") }

    if let t = KeystrokeEdit.typed(old: "say hi", new: "say (hi", cursorHint: 9_999, wanted: any) {
        check(offset(t.character.lowerBound, t.text) == 4,
              "one place it could be needs no cursor, even a stale one")
    } else { check(false, "one place it could be needs no cursor, even a stale one") }

    // `*|*`, then `*`: "**" → "***" with the cursor after the middle one.
    let doubled = KeystrokeEdit.typed(old: "**", new: "***", cursorHint: 2, wanted: any)
    check(doubled.map { offset($0.character.lowerBound, $0.text) } == 1,
          "in a run, the cursor says which one was typed")
    check(KeystrokeEdit.typed(old: "**", new: "***", cursorHint: nil, wanted: any) == nil,
          "in a run with no cursor, nothing is guessed")
    check(KeystrokeEdit.typed(old: "**", new: "***", cursorHint: 40, wanted: any) == nil,
          "in a run with a stale cursor, nothing is guessed")

    // The crash: curly quotes (3 UTF-8 bytes, 1 UTF-16 unit) before a run,
    // the editor's index UTF-16. "“a” **" → "“a” ***", cursor after the 2nd.
    let curly = KeystrokeEdit.typed(old: "\u{201C}a\u{201D} **", new: "\u{201C}a\u{201D} ***",
                                    cursorHint: 6, wanted: any)
    check(curly.map { offset($0.character.lowerBound, $0.text) } == 5,
          "a UTF-16 cursor after curly quotes is read as UTF-16")

    let bridgedOld = String(NSString(string: "\u{201C}quote\u{201D} and more"))
    let bridgedNew = String(NSString(string: "\u{201C}quote\u{201D} and more("))
    if let t = KeystrokeEdit.typed(old: bridgedOld, new: bridgedNew, cursorHint: 9_999, wanted: any) {
        check(t.text[t.text.index(before: t.character.upperBound)] == "(",
              "bridged drafts come back native, their indices usable")
    } else { check(false, "bridged drafts come back native, their indices usable") }

    check(KeystrokeEdit.typed(old: "ab", new: "abcd", cursorHint: nil, wanted: any) == nil,
          "two characters at once (a paste) isn't a keystroke")
    check(KeystrokeEdit.typed(old: "abc", new: "xbcd", cursorHint: nil, wanted: any) == nil,
          "a replacement isn't a keystroke")
    check(KeystrokeEdit.typed(old: "ab", new: "abc", cursorHint: nil, wanted: { $0 == "(" }) == nil,
          "a character nobody wants is let through untouched")
    check(KeystrokeEdit.typed(old: "e", new: "e\u{301}", cursorHint: nil, wanted: any) == nil,
          "a combining accent changes a character, it doesn't type one")
    if let t = KeystrokeEdit.typed(old: "a", new: "a\u{1F389}", cursorHint: nil, wanted: any) {
        check(t.text[t.character] == "\u{1F389}", "an emoji is one character, all its bytes")
    } else { check(false, "an emoji is one character, all its bytes") }

    // Backspacing the opener of `"|"`: "\"\"" → "\"", cursor at 0.
    if let d = KeystrokeEdit.deleted(old: "\"\"", new: "\"", cursorHint: 0, wanted: any) {
        check(offset(d.character.lowerBound, d.old) == 0 && offset(d.position, d.new) == 0,
              "a deleted opener in a run is placed by the cursor")
    } else { check(false, "a deleted opener in a run is placed by the cursor") }
    check(KeystrokeEdit.deleted(old: "\"\"", new: "\"", cursorHint: 7, wanted: any) == nil,
          "a deletion in a run with a stale cursor does nothing")
    if let d = KeystrokeEdit.deleted(old: "x(y", new: "xy", cursorHint: nil, wanted: any) {
        check(d.old[d.character] == "(" && offset(d.position, d.new) == 1,
              "a single deletion needs no cursor")
    } else { check(false, "a single deletion needs no cursor") }
    check(KeystrokeEdit.deleted(old: "abcd", new: "ab", cursorHint: nil, wanted: any) == nil,
          "deleting a selection isn't a backspace")
}

func testShareAsMarkdown(_ root: URL) {
    section("notes: share one note or a folder as Markdown")
    let vault = VaultStore(root: root.appendingPathComponent("share-markdown"))
    var poem = vault.createNote(titled: "265", in: "writing/stories")
    poem.body = "the news is bad today"
    vault.save(poem)
    var deeper = vault.createNote(titled: "draft", in: "writing/stories/old")
    deeper.body = "older"
    vault.save(deeper)
    var secret = vault.createNote(titled: "diary", in: "writing/stories")
    secret.body = "private"
    vault.save(secret)
    if let stored = vault.note(path: secret.path) { vault.setLocked(true, note: stored) }
    _ = vault.createNote(titled: "elsewhere", in: "work")
    vault.flush()

    do {
        let file = try vault.shareableNoteFile(poem.path)
        let onDisk = try String(contentsOf: vault.root.appendingPathComponent(poem.ref.relativePath), encoding: .utf8)
        let shared = try String(contentsOf: file, encoding: .utf8)
        check(file.lastPathComponent == "265.md", "a note shares under its own file name", file.lastPathComponent)
        check(shared == onDisk, "the shared file is the note exactly as stored")
        check(!file.path.hasPrefix(vault.root.path), "the share is a copy, never the vault's file")
    } catch { check(false, "a note shares as a file", "\(error)") }

    func zipNames(_ url: URL) -> String {
        // Names sit uncompressed in a zip's headers.
        String(decoding: (try? Data(contentsOf: url)) ?? Data(), as: UTF8.self)
    }
    func shared(in folder: URL) -> [String] {
        let files = FileManager.default.enumerator(atPath: folder.path)?.compactMap { $0 as? String } ?? []
        return files.filter { $0.hasSuffix(".md") }.sorted()
    }
    do {
        check(try vault.shareableNotes([poem.path]).lastPathComponent == "265.md", "one chosen note is just its file")
        let near = try vault.shareableNotes([poem.path, deeper.path])
        check(near.lastPathComponent == "stories" && shared(in: near) == ["265.md", "old/draft.md"],
              "chosen notes share as a folder, named after the one they're in", "\(near.lastPathComponent) \(shared(in: near))")
        check(try String(contentsOf: near.appendingPathComponent("265.md"), encoding: .utf8).contains("the news is bad today"),
              "with their text")
        let far = try vault.shareableNotes([poem.path, "work/elsewhere"])
        check(far.lastPathComponent == "notes" && shared(in: far) == ["work/elsewhere.md", "writing/stories/265.md"],
              "from different folders, they keep them", "\(far.lastPathComponent) \(shared(in: far))")
        do { _ = try vault.shareableNotes([]); check(false, "nothing chosen refuses to share") }
        catch { check(true, "nothing chosen refuses to share") }
    } catch { check(false, "chosen notes share", "\(error)") }
    do {
        let folder = try vault.shareableNoteFolder("writing/stories", unlocked: false)
        check(folder.lastPathComponent == "stories", "a folder shares as a folder", folder.lastPathComponent)
        check(shared(in: folder) == ["265.md", "old/draft.md"],
              "its notes go, subfolders kept; the locked one and others stay out", "\(shared(in: folder))")
        check(shared(in: try vault.shareableNoteFolder("writing/stories", unlocked: true)).contains("diary.md"),
              "unlocked, the locked note goes too")
        let zip = try VaultStore.zipped(folder)
        let names = zipNames(zip)
        check(zip.lastPathComponent == "stories.zip" && names.hasPrefix("PK"), "it zips as <name>.zip")
        check(names.contains("stories/265.md") && names.contains("stories/old/draft.md"),
              "the zip holds the same folder")
    } catch { check(false, "a folder shares", "\(error)") }

    do {
        _ = try vault.shareableNoteFolder("nothing/here", unlocked: true)
        check(false, "an empty folder refuses to share")
    } catch { check(true, "an empty folder refuses to share") }
}

func testSyncBacklog() {
    section("sync: say when changes haven't reached iCloud (owner, 19 Dec)")
    let now = Date()
    let fresh = now.addingTimeInterval(-5)
    let stale = now.addingTimeInterval(-SyncBacklog.patience - 1)
    check(!SyncBacklog.shows(pending: 0, waitingSince: stale, blocker: .none, now: now),
          "nothing queued, nothing said")
    check(!SyncBacklog.shows(pending: 2, waitingSince: fresh, blocker: .none, now: now),
          "while sync keeps up (sent seconds ago), no flicker")
    check(SyncBacklog.shows(pending: 2, waitingSince: stale, blocker: .none, now: now),
          "queued with nothing sent for 20 s, it's said")
    check(SyncBacklog.shows(pending: 1, waitingSince: fresh, blocker: .notSignedIn, now: now),
          "signed out, it's said at once")
    check(SyncBacklog.shows(pending: 1, waitingSince: fresh, blocker: .failing, now: now),
          "failing, it's said at once")
    check(SyncBacklog.shows(pending: 1, waitingSince: nil, blocker: .none, now: now),
          "queued with no clock at all is said, never hidden")
    check(SyncBacklog.headline(pending: 1) == "1 change isn't in iCloud yet", "one change, singular")
    check(SyncBacklog.headline(pending: 4) == "4 changes aren't in iCloud yet", "several, plural")
    check(SyncBacklog.detail(.none).contains("tap to send"), "an ordinary wait offers Sync now")
    check(SyncBacklog.detail(.notSignedIn).contains("sign in"), "signed out says to sign in")
}

func testNoteFind() {
    section("notes: find goes both ways and counts (Phase 6 §5.3)")

    let text = "Milk, eggs. MILK again; and milk."
    let found = NoteFind.matches(of: "milk", in: text)
    check(found == [0..<4, 12..<16, 28..<32], "matches are case-insensitive, in order", "\(found)")
    check(NoteFind.matches(of: "", in: text).isEmpty, "an empty query matches nothing")
    check(NoteFind.matches(of: "aa", in: "aaaa").count == 2, "matches don't overlap")
    check(NoteFind.matches(of: "é", in: "café 🎉 é") == [3..<4, 8..<9],
          "offsets are UTF-16, the text view's own", "\(NoteFind.matches(of: "é", in: "café 🎉 é"))")

    // Stepping.
    let next = NoteFind.step(.next, matches: found, selection: 0..<4)
    check(next == NoteFind.Step(index: 1, wrapped: false), "next from a selected match goes one on")
    let wrapNext = NoteFind.step(.next, matches: found, selection: 28..<32)
    check(wrapNext == NoteFind.Step(index: 0, wrapped: true), "past the last lands on the first, wrapped")
    let wrapPrevious = NoteFind.step(.previous, matches: found, selection: 0..<4)
    check(wrapPrevious == NoteFind.Step(index: 2, wrapped: true), "before the first lands on the last, wrapped")
    check(NoteFind.step(.previous, matches: found, selection: 12..<16)
          == NoteFind.Step(index: 0, wrapped: false), "previous from a match goes one back")
    check(NoteFind.step(.fromCursor, matches: found, selection: 5..<5)
          == NoteFind.Step(index: 1, wrapped: false), "typing points at the first match after the cursor")
    check(NoteFind.step(.fromCursor, matches: found, selection: 12..<16)
          == NoteFind.Step(index: 1, wrapped: false), "a match at the cursor counts as after it")
    check(NoteFind.step(.next, matches: found, selection: 5..<5)
          == NoteFind.Step(index: 1, wrapped: false), "next from a cursor goes to the match after it")
    check(NoteFind.step(.next, matches: found, selection: 30..<30)
          == NoteFind.Step(index: 0, wrapped: true), "next from past the last match wraps")
    check(NoteFind.step(.previous, matches: found, selection: 20..<20)
          == NoteFind.Step(index: 1, wrapped: false), "previous from a cursor goes to the match before it")
    check(NoteFind.step(.next, matches: found, selection: nil)
          == NoteFind.Step(index: 0, wrapped: false), "with nothing selected, next starts at the top")
    check(NoteFind.step(.next, matches: [], selection: nil) == nil, "no matches, no step")
    let single = [3..<6]
    check(NoteFind.step(.next, matches: single, selection: 3..<6)
          == NoteFind.Step(index: 0, wrapped: true), "one match: next reselects it")
    check(NoteFind.step(.previous, matches: single, selection: 3..<6)
          == NoteFind.Step(index: 0, wrapped: true), "one match: previous reselects it")

    // The counter.
    check(NoteFind.counter(query: "milk", index: 2, count: 12) == "3 of 12", "the counter reads \"3 of 12\"")
    check(NoteFind.counter(query: "milk", index: nil, count: 0) == "none", "no match reads \"none\"")
    check(NoteFind.counter(query: "", index: nil, count: 0) == "", "an empty field shows nothing")
    check(NoteFind.counter(query: "a", index: 0, count: 1) == "1 of 1", "one match reads \"1 of 1\"")
    check(NoteFind.counter(query: "a", index: 1203, count: 4000) == "1204 of 999+",
          "a few thousand caps at 999+ and still steps one by one")
    check(NoteFind.wrapAnnouncement(.next) == "wrapped to the first"
          && NoteFind.wrapAnnouncement(.previous) == "wrapped to the last",
          "VoiceOver says which way it wrapped")

    // A long note and a common word.
    let long = String(repeating: "the cat and the hat. ", count: 2000)
    let many = NoteFind.matches(of: "the", in: long)
    check(many.count == 4000, "a long note counts every match", "\(many.count)")
    check(NoteFind.step(.next, matches: many, selection: many[1500])?.index == 1501,
          "and steps one by one past the cap")
}


// --------------------------------------------------- one move sheet (Phase 6)

func testMoveSubjects(_ root: URL) {
    section("notes: one move for a note, a set or a folder (Phase 6 §5.4)")

    let a = NoteDoc(path: "work/Groceries", title: "Groceries")
    let b = NoteDoc(path: "home/Plan", title: "Plan")
    check(NoteMoveSummary.subjectTitle(notes: [a]) == "Groceries", "one note is named")
    check(NoteMoveSummary.subjectTitle(notes: [a, b, a]) == "3 notes", "a set reads \"3 notes\"")
    check(NoteMoveSummary.folderTitle("archive/Recipes") == "folder · Recipes",
          "a folder reads \"folder · Recipes\"")
    check(NoteMoveSummary.location(folders: ["work", "home"]) == "from 2 folders",
          "a mixed set says \"from 2 folders\"")
    check(NoteMoveSummary.location(folders: ["work"]) == "currently in work", "one folder is named")
    check(NoteMoveSummary.location(folders: [""]) == "currently at the top level", "the top level")
    check(NoteMoveSummary.startFolder(folders: ["work", "home"]) == "",
          "a mixed set starts browsing at the top")
    check(NoteMoveSummary.isAlreadyIn("work", folders: ["work"]), "\"Already here\" when all are here")
    check(!NoteMoveSummary.isAlreadyIn("work", folders: ["work", "home"]),
          "not while any item is elsewhere")

    check(NoteMoveSummary.alert(for: [.moved("x"), .alreadyThere]) == nil,
          "everything moved: no alert")
    let partial = NoteMoveSummary.alert(for: [.moved("x"), .moved("y"),
                                               .failed(title: "Groceries", reason: "is no longer there")])
    check(partial?.title == "2 of 3 moved", "a partial move says \"2 of 3 moved\"", partial?.title ?? "nil")
    check(partial?.message == "Groceries is no longer there", "and names the one that didn't, and why")
    check(NoteMoveSummary.alert(for: [.failed(title: "A", reason: "r")])?.title == "nothing was moved",
          "none moved: \"Nothing was moved\"")

    // The store moves what it can.
    let vault = VaultStore(root: root.appendingPathComponent("move-subjects"))
    vault.createFolder("work"); vault.createFolder("home"); vault.createFolder("recipes")
    vault.save(NoteDoc(path: "work/Groceries", title: "Groceries"))
    vault.save(NoteDoc(path: "home/Plan", title: "Plan"))
    vault.save(NoteDoc(path: "recipes/Soup", title: "Soup"))
    vault.save(NoteDoc(path: "recipes/Plan", title: "Old plan"))
    let gone = NoteDoc(path: "work/Gone", title: "Gone")
    let set = [vault.note(path: "work/Groceries")!, vault.note(path: "home/Plan")!,
               vault.note(path: "recipes/Soup")!, gone]
    let outcomes = vault.moveNotes(set, toFolder: "recipes")
    check(outcomes[0] == .moved("recipes/Groceries"), "a note moves", "\(outcomes[0])")
    check(outcomes[1] == .moved("recipes/Plan (2)"), "a clashing file gets \"(2)\", as a single move does",
          "\(outcomes[1])")
    check(outcomes[2] == .alreadyThere, "a note already there is left alone")
    check(outcomes[3] == .failed(title: "Gone", reason: "is no longer there"),
          "a note that's gone is reported, not invented")
    check(vault.note(path: "recipes/Plan")?.title == "Old plan", "the note it clashed with is untouched")
    check(NoteMoveSummary.alert(for: outcomes)?.title == "2 of 3 moved",
          "the sheet would say \"2 of 3 moved\": the one already there counts on neither side (R-8)")
}


// --------------------------------------------- Mac New Note command (Phase 6)

func testMacNewNote() {
    section("mac: New Note ⌥⌘N lands in the folder you're browsing (Phase 6 §5.5)")
    check(MacLibraryRules.newNoteTitle == "new note", "the command reads \"new note\"")
    check(MacLibraryRules.newNoteTitle != MacLibraryRules.addToTodayTitle
          && MacLibraryRules.newNoteTitle != MacLibraryRules.addToCaughtTitle,
          "and doesn't take a capture command's name")
    check(MacLibraryRules.newNoteFolder(stack: []) == "", "an empty Notes stack: the top level")
    check(MacLibraryRules.newNoteFolder(stack: ["work", "work/term"]) == "work/term",
          "the innermost folder you opened")
    check(MacLibraryRules.newNoteFolder(stack: ["work", nil]) == "work",
          "a route that isn't a folder doesn't count")
    check(MacLibraryRules.newNoteFolder(stack: ["work", "recipes"]) == "recipes",
          "a note's own folder wins when you're in a note")
}


// ------------------------------------------- settings in seven groups (Phase 6)

func testLittleCommons() {
    check(LittleCommons.others.map(\.name) == ["demora", "roce", "ladera", "abcdash", "dot remote", "so la", "pinza"],
          "the other little commons apps, in order, without dian")
    check(LittleCommons.others.map(\.url.absoluteString) == [
            "https://littlecommons.org/demora/", "https://littlecommons.org/roce/",
            "https://littlecommons.org/ladera/", "https://littlecommons.org/abcdash/",
            "https://littlecommons.org/dot-remote/", "https://littlecommons.org/so-la/",
            "https://littlecommons.org/pinza/"],
          "each links to its own page, with nothing added")
    check(LittleCommons.site.absoluteString == "https://littlecommons.org", "the little commons site")
    check([LittleCommons.contact, LittleCommons.source, LittleCommons.privacy].map(\.absoluteString) == [
            "mailto:hello@littlecommons.org?subject=dian", "https://github.com/littlecommons/dian",
            "https://littlecommons.org/dian/privacy"],
          "contact, source code and privacy policy")
}

func testSettingsSummary() {
    section("settings: seven groups with one-line summaries (Phase 6 §5.6)")

    check(SettingsGroup.allCases.map(\.title) == ["capture", "rituals", "calendar & apple",
                                                  "notifications", "notes lock", "sync & data", "look"],
          "seven groups, in the spec's order")

    check(SettingsSummary.capture(defaultKind: .task, opensOnReturn: true, repromptSeconds: 5)
          == "new entries are tasks · quick catch after 5s away", "capture: kind and return delay")
    check(SettingsSummary.capture(defaultKind: .event, opensOnReturn: true, repromptSeconds: 120)
          == "new entries are events · quick catch after 2 min away", "whole minutes read as minutes")
    check(SettingsSummary.capture(defaultKind: .note, opensOnReturn: true, repromptSeconds: 0)
          == "new entries are notes · quick catch on every return", "zero means every return")
    check(SettingsSummary.capture(defaultKind: .task, opensOnReturn: false, repromptSeconds: 5)
          == "new entries are tasks · opens to the journal", "return off")
    check(SettingsSummary.capture(defaultKind: .task, opensOnReturn: nil, repromptSeconds: 5)
          == "new entries are tasks", "the Mac has no return setting to summarise")

    check(SettingsSummary.rituals(morningBrief: true, eveningReview: false, rewriteToMigrate: true)
          == "morning brief on · evening review off · rewrite to migrate", "rituals")
    check(SettingsSummary.rituals(morningBrief: false, eveningReview: true, rewriteToMigrate: false)
          .hasSuffix("migrate with a tap"), "the rewrite toggle is summarised as it is, not changed")

    check(SettingsSummary.rituals(morningBrief: true, eveningReview: true, eveningReviewDays: 0,
                                  rewriteToMigrate: true).contains("evening review off"),
          "an evening review with no days set reads off")
    check(SettingsSummary.calendar(appleCalendar: true, reminders: false)
          == "apple calendar on · reminders off", "calendar & apple")

    check(SettingsSummary.notifications(dailySummary: true, dailySummaryMinute: 450,
                                        timed: true, leadMinutes: 10)
          == "daily summary 07:30 · timed tasks 10 min before", "notifications")
    check(SettingsSummary.notifications(dailySummary: false, dailySummaryMinute: 450,
                                        timed: true, leadMinutes: 0)
          == "daily summary off · timed tasks at the start", "no lead time reads \"at the start\"")
    check(SettingsSummary.notifications(dailySummary: false, dailySummaryMinute: 0,
                                        timed: false, leadMinutes: 10)
          == "daily summary off · timed tasks off", "both off")

    check(SettingsSummary.notesLock(method: .device, wholeTab: false, lockedFolders: 0, lockedNotes: 0)
          == "off", "no locks: off")
    check(SettingsSummary.notesLock(method: .device, wholeTab: false, lockedFolders: 2, lockedNotes: 0)
          == "biometrics · 2 folders locked", "biometrics and two folders")
    check(SettingsSummary.notesLock(method: .passcode, wholeTab: true, lockedFolders: 2, lockedNotes: 1)
          == "dian passcode · everything locked", "the whole tab")
    check(SettingsSummary.notesLock(method: .biometricPasscode, wholeTab: false, lockedFolders: 1,
                                    lockedNotes: 3)
          == "biometrics + dian passcode · 1 folder, 3 notes locked", "folders and notes")

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let never = SettingsSummary.syncData(conflicts: 0, problem: nil, lastSyncedAt: nil, now: now)
    check(never.conflict == nil && never.status == "not synced yet", "sync never ran: \"not synced yet\"")
    let recent = SettingsSummary.syncData(conflicts: 1, problem: nil,
                                          lastSyncedAt: now.addingTimeInterval(-120), now: now)
    check(recent.conflict == "1 conflict" && recent.status == "synced 2 min ago",
          "a conflict leads, then the last sync", "\(recent)")
    check(SettingsSummary.syncData(conflicts: 2, problem: "not signed in", lastSyncedAt: nil,
                                   now: now).status == "not signed in",
          "a sync problem speaks for itself")
    check(SettingsSummary.syncData(conflicts: 2, problem: nil, lastSyncedAt: now, now: now).conflict
          == "2 conflicts", "conflicts are counted")
    check(SettingsSummary.relative(now.addingTimeInterval(-10), now: now) == "just now", "just now")
    check(SettingsSummary.relative(now.addingTimeInterval(-7200), now: now) == "2 h ago", "hours")
    check(SettingsSummary.relative(now.addingTimeInterval(-3 * 86_400), now: now).hasPrefix("on "),
          "older reads as a date")

    check(SettingsSummary.look(accentName: "Crimson") == "crimson", "look: the accent's name")
}

// ----------------------------------------------------------------- widgets

func widgetDate(_ day: String, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    let start = DateKey.date(fromDay: day) ?? Date()
    return Calendar.current.date(byAdding: .minute, value: hour * 60 + minute, to: start) ?? start
}

func widgetBytes(_ snapshot: WidgetSnapshot) -> String {
    snapshot.encoded().flatMap { String(data: $0, encoding: .utf8) } ?? ""
}

func testWidgetSnapshot(_ base: URL) {
    section("widgets: the 14-day snapshot")

    let vault = VaultStore(root: base.appendingPathComponent("widget-snapshot"))
    let today = widgetDate("2026-11-20")            // Friday
    let morning = widgetDate("2026-11-20", 10)
    let wed18 = widgetDate("2026-11-18"), mon16 = widgetDate("2026-11-16")
    let sun1 = widgetDate("2026-11-01")

    // Overdue: two on Wed 18, one on Mon 16, one on week 46, one in October,
    // and one in an area that keeps its quick tasks out of the journal.
    vault.add(Entry(id: "od-wed-a", kind: .task, title: "Send the invoice"), to: .day(wed18))
    vault.add(Entry(id: "od-wed-b", kind: .task, title: "Book the car service"), to: .day(wed18))
    vault.add(Entry(id: "od-mon", kind: .task, title: "Reply to Ana"), to: .day(mon16))
    vault.add(Entry(id: "od-week", kind: .task, title: "Week debt"), to: .week(widgetDate("2026-11-11")))
    vault.add(Entry(id: "od-month", kind: .task, title: "October debt"), to: .month(widgetDate("2026-10-10")))
    var hiddenArea = Area(id: "hidden-area", name: "Work")
    hiddenArea.showsCalendar = false
    hiddenArea.showsQuickTasks = false
    vault.save(hiddenArea)
    var areaDebt = Entry(id: "od-area", kind: .task, title: "Area debt")
    areaDebt.areaId = "hidden-area"
    vault.add(areaDebt, to: .day(sun1))
    var oldDone = Entry(id: "od-done", kind: .task, title: "Finished long ago")
    oldDone.state = .done
    vault.add(oldDone, to: .day(wed18))
    var oldStruck = Entry(id: "od-struck", kind: .task, title: "Struck long ago")
    oldStruck.state = .irrelevant
    vault.add(oldStruck, to: .day(wed18))

    // Today: two events, two tasks (one with a private description), a note
    // line, closed lines, and area-hidden things.
    var standup = Entry(id: "ev-standup", kind: .event, title: "Stand-up")
    standup.startMinute = 9 * 60; standup.durationMinutes = 30
    vault.add(standup, to: .day(today))
    var dentist = Entry(id: "ev-dentist", kind: .event, title: "Dentist")
    dentist.startMinute = 14 * 60 + 30; dentist.durationMinutes = 60
    vault.add(dentist, to: .day(today))
    vault.add(Entry(id: "t-bank", kind: .task, title: "Call the bank"), to: .day(today))
    var rent = Entry(id: "t-rent", kind: .task, title: "Pay rent")
    rent.detail = "SECRET-DETAIL-account-4411"
    vault.add(rent, to: .day(today))
    vault.add(Entry(id: "n-idea", kind: .note, title: "NOTE-ENTRY-TITLE"), to: .day(today))
    var done = Entry(id: "t-done", kind: .task, title: "Already done")
    done.state = .done
    vault.add(done, to: .day(today))
    var struck = Entry(id: "t-struck", kind: .task, title: "Struck today")
    struck.state = .irrelevant
    vault.add(struck, to: .day(today))
    var areaTask = Entry(id: "t-area", kind: .task, title: "Area task")
    areaTask.areaId = "hidden-area"
    vault.add(areaTask, to: .day(today))
    var areaEvent = Entry(id: "ev-area", kind: .event, title: "Area meeting")
    areaEvent.areaId = "hidden-area"; areaEvent.startMinute = 11 * 60
    vault.add(areaEvent, to: .day(today))

    // A migrated tombstone on today, an open task visiting from the 25th,
    // and tomorrow's own task.
    var moved = Entry(id: "t-moved", kind: .task, title: "Moved away")
    moved.state = .migrated
    vault.add(moved, to: .day(today))
    var ranged = Entry(id: "open-tax", kind: .task, title: "Tax return")
    ranged.notBefore = today
    vault.add(ranged, to: .day(widgetDate("2026-11-25")))
    vault.add(Entry(id: "t-tomorrow", kind: .task, title: "Water the plants"),
              to: .day(widgetDate("2026-11-21")))

    // A locked note with a recognisable title and body.
    vault.createFolder("private")
    var diary = NoteDoc(path: "private/diary", title: "LOCKED-NOTE-TITLE")
    diary.body = "LOCKED-NOTE-BODY"
    vault.save(diary)
    vault.setLocked(true, folder: "private")
    check(vault.isLocked(notePath: "private/diary"), "widgets: the test note is locked")

    let snapshot = vault.widgetSnapshot(asOf: morning, accent: "forest")
    check(snapshot.schema == 1 && snapshot.days.count == 14,
          "widgets: schema 1, fourteen days")
    check(snapshot.horizonStart == "2026-11-20" && snapshot.horizonEnd == "2026-12-03",
          "widgets: the horizon has explicit bounds", "\(snapshot.horizonStart)…\(snapshot.horizonEnd)")
    check(snapshot.accent == "forest", "widgets: the accent travels in the snapshot")

    // Per-day overdue counts are Today's own, at each midnight.
    var everyDayMatches = true
    for (offset, day) in snapshot.days.enumerated() {
        let moment = today.adding(offset, .day)
        if day.day != DateKey.day(moment) || day.overdueCount != vault.overdueEntries(asOf: moment).count {
            everyDayMatches = false
        }
    }
    check(everyDayMatches, "widgets: each day's overdue count is overdueEntries(asOf:) at that midnight")

    guard let friday = snapshot.day(for: morning),
          let saturday = snapshot.day(for: widgetDate("2026-11-21", 8)) else {
        check(false, "widgets: today and tomorrow are in the snapshot"); return
    }
    check(friday.overdueCount == 6, "widgets: today's overdue counts every debt, area ones too",
          "\(friday.overdueCount)")
    check(saturday.overdueCount == 6 + 3,
          "widgets: tomorrow's count already includes today's unfinished tasks",
          "\(saturday.overdueCount)")
    check(friday.overdueSample.map(\.id) == ["od-wed-a", "od-wed-b", "od-mon", "od-week", "od-area", "od-month"],
          "widgets: the overdue sample is the most recently missed, in Today's order",
          "\(friday.overdueSample.map(\.id))")
    let sampleDues = friday.overdueSample.compactMap { vault.entry(id: $0.id)?.due }
    check(sampleDues == vault.overdueEntries(asOf: today).compactMap(\.due),
          "widgets: the sample follows overdueEntries' most-recent-first order")
    check(friday.overdueSample.map(\.page) == ["wed 18", "wed 18", "mon 16", "w46", "sun 1", "oct"],
          "widgets: sample rows carry their page", "\(friday.overdueSample.map(\.page))")
    check(friday.overdueNotShown == 0, "widgets: a short pile is all in the sample")
    check(VaultStore.widgetPageLabel(.week(widgetDate("2026-11-11")), today: today) == "w46"
          && VaultStore.widgetPageLabel(.month(widgetDate("2026-10-10")), today: today) == "oct"
          && VaultStore.widgetPageLabel(.month(widgetDate("2025-10-10")), today: today) == "oct 2025",
          "widgets: week and month page labels")

    // Today's own live-log order (DayView sorts by weight, ties in calendar
    // order): today's tasks, whose deadline is now, lead the events.
    // (The widget's set is the day calendar's, which hides area-hidden
    // lines; Today's log section lists the page's own lines unfiltered.)
    let todayLive = VaultStore.liveLogOrder(vault.entries(on: .day(today)).filter {
        $0.state.isOutstanding && $0.kind != .note && $0.areaId != "hidden-area"
    })
    check(friday.items.map(\.id) == todayLive.map(\.id),
          "widgets: today's items are in Today's own log order",
          "\(friday.items.map(\.id)) vs \(todayLive.map(\.id))")
    check(friday.items.map(\.id) == ["t-bank", "t-rent", "ev-standup", "ev-dentist"],
          "widgets: …tasks by weight, then events by start", "\(friday.items.map(\.id))")
    var starred = Entry(id: "t-star", kind: .task, title: "Starred")
    starred.signifiers = [.priority]
    let starredOrder = VaultStore.liveLogOrder([vault.entry(id: "ev-standup")!, vault.entry(id: "t-bank")!, starred])
    check(starredOrder.map(\.id) == ["t-star", "t-bank", "ev-standup"],
          "widgets: a priority task leads, as in Today")
    let ids = Set(snapshot.days.flatMap { $0.items.map(\.id) })
    check(!ids.contains("t-done") && !ids.contains("t-struck") && !ids.contains("t-moved"),
          "widgets: done, struck and migrated lines are absent")
    check(!ids.contains("n-idea"), "widgets: note lines are absent")
    check(!ids.contains("t-area") && !ids.contains("ev-area"),
          "widgets: area-hidden tasks and events are absent where Today hides them")
    check(vault.calendarEntriesByDay(in: DateInterval(start: today, end: today.adding(1, .day)))[
            "2026-11-20"]?.contains { $0.id == "t-area" } == false,
          "widgets: …and Today hides them too")
    check(friday.leftCount == friday.items.count && friday.leftCount == 4,
          "widgets: left today counts tasks and events at midnight")
    check(saturday.items.map(\.id) == ["t-tomorrow"], "widgets: tomorrow's page is ready offline")
    check(friday.openTasks.map(\.id) == ["open-tax"] && friday.openTasks.first?.due == "due wed 25",
          "widgets: a visiting open task carries its due day", "\(friday.openTasks)")

    // Time of day: events drop off at their end, `now` while they run.
    check(friday.remaining(at: morning).map(\.id) == ["t-bank", "t-rent", "ev-dentist"],
          "widgets: an ended event drops off")
    check(friday.remaining(at: widgetDate("2026-11-20", 23, 59)).map(\.id) == ["t-bank", "t-rent"],
          "widgets: tasks stay all day")
    let dentistItem = friday.items.first { $0.id == "ev-dentist" }
    check(dentistItem?.isNow(atMinute: 14 * 60 + 45) == true
          && dentistItem?.isNow(atMinute: 15 * 60 + 30) == false
          && dentistItem?.timeLabel == "14:30",
          "widgets: a running event reads now, an ended one doesn't")
    check(WidgetItem(id: "x", kind: .event, title: "x", startMinute: 600).endMinute == 630
          && WidgetItem(id: "y", kind: .task, title: "y", startMinute: 600).endMinute == nil,
          "widgets: an event without a duration lasts 30 min; a timed task never ends")

    // Privacy, on the encoded bytes.
    let json = widgetBytes(snapshot)
    check(!json.isEmpty, "widgets: the snapshot encodes")
    check(!json.contains("LOCKED-NOTE-TITLE") && !json.contains("LOCKED-NOTE-BODY")
          && !json.contains("private/diary") && !json.contains("diary"),
          "widgets: no note title, body or path anywhere in the JSON")
    check(!json.contains("SECRET-DETAIL"), "widgets: no entry detail anywhere in the JSON")
    check(!json.contains("NOTE-ENTRY-TITLE"), "widgets: no note line anywhere in the JSON")

    // Decoding and display states.
    let data = snapshot.encoded()
    let decoded = data.flatMap { try? WidgetSnapshot.decoder().decode(WidgetSnapshot.self, from: $0) }
    check(decoded == snapshot, "widgets: the snapshot survives the file")
    check(WidgetDisplay.resolve(nil, at: morning) == .noSnapshot,
          "widgets: a missing snapshot is the open-dian-once state, not zeros")
    check(WidgetDisplay.resolve(Data("{nope".utf8), at: morning) == .noSnapshot,
          "widgets: an unreadable file is the same state")
    var future = snapshot; future.schema = 2
    check(WidgetDisplay.resolve(future.encoded(), at: morning) == .noSnapshot,
          "widgets: a newer schema is never misread")
    if case .current(let day, let accent) = WidgetDisplay.resolve(data, at: widgetDate("2026-11-21", 0, 0)) {
        check(day.day == "2026-11-21" && accent == "forest",
              "widgets: at midnight the next precomputed day applies")
    } else { check(false, "widgets: at midnight the next precomputed day applies") }
    check(!snapshot.isStale(at: widgetDate("2026-12-03", 23, 59)), "widgets: the last horizon day is current")
    check(snapshot.isStale(at: widgetDate("2026-12-04")) && snapshot.isStale(at: widgetDate("2026-11-19")),
          "widgets: outside the horizon is stale")
    if case .stale(let last, let savedAt, _) = WidgetDisplay.resolve(data, at: widgetDate("2026-12-04", 9)) {
        check(last?.day == "2026-12-03" && last?.overdueCount == snapshot.days.last?.overdueCount,
              "widgets: stale shows the last known counts")
        check(WidgetDisplay.staleLabel(savedAt: savedAt) == "saved 20 nov · open dian",
              "widgets: stale says when it was saved", WidgetDisplay.staleLabel(savedAt: savedAt))
    } else { check(false, "widgets: past the horizon is stale") }

    // Timeline moments.
    let dates = snapshot.timelineDates(from: morning)
    check(dates.first == morning && dates == dates.sorted() && Set(dates).count == dates.count,
          "widgets: timeline starts now, sorted, unique")
    check(dates.contains(widgetDate("2026-11-20", 15, 30)), "widgets: an entry at the dentist's end")
    check(dates.contains(widgetDate("2026-11-20", 14, 30)),
          "widgets: an entry at the dentist's start, so it reads now")
    check(!dates.contains(widgetDate("2026-11-20", 9)), "widgets: no entry for a start already past")
    check(!dates.contains(widgetDate("2026-11-20", 9, 30)), "widgets: no entry for an end already past")
    check(dates.contains(widgetDate("2026-11-21")) && dates.contains(widgetDate("2026-11-22")),
          "widgets: an entry at each midnight")
    check(dates.allSatisfy { $0 <= morning.addingTimeInterval(48 * 3600) }, "widgets: 48 hours at most")
    let staleDates = snapshot.timelineDates(from: widgetDate("2026-12-03", 12))
    check(staleDates.contains(widgetDate("2026-12-04")),
          "widgets: the timeline reaches the midnight it turns stale")

    // Unchanged vault, unchanged bytes.
    let again = vault.widgetSnapshot(asOf: morning, accent: "forest")
    check(again.encoded() == snapshot.encoded(), "widgets: an unchanged vault encodes to identical bytes")
    let evening = vault.widgetSnapshot(asOf: widgetDate("2026-11-20", 17, 5), accent: "forest")
    check(evening.hasSameContent(as: snapshot),
          "widgets: later the same day, nothing to rewrite or reload")
    var shopping = NoteDoc(path: "shopping", title: "Shopping")
    shopping.body = "milk"
    vault.save(shopping)
    check(vault.widgetSnapshot(asOf: morning, accent: "forest").encoded() == snapshot.encoded(),
          "widgets: a note edit changes nothing on the widget")
    check(!vault.widgetSnapshot(asOf: morning, accent: "plum").hasSameContent(as: snapshot),
          "widgets: an accent change rewrites")
    vault.add(Entry(id: "t-new", kind: .task, title: "New today"), to: .day(today))
    check(!vault.widgetSnapshot(asOf: morning, accent: "forest").hasSameContent(as: snapshot),
          "widgets: a new task rewrites")
    vault.flush()
    let fresh = VaultStore(root: base.appendingPathComponent("widget-snapshot"))
    check(fresh.widgetSnapshot(asOf: morning, accent: "forest").encoded()
          == vault.widgetSnapshot(asOf: morning, accent: "forest").encoded(),
          "widgets: the same vault on another launch encodes to the same bytes")

    // An empty vault is zeros (it's known), unlike a missing snapshot.
    let empty = VaultStore(root: base.appendingPathComponent("widget-empty"))
    let emptySnapshot = empty.widgetSnapshot(asOf: morning)
    check(emptySnapshot.days.allSatisfy { $0.overdueCount == 0 && $0.items.isEmpty && $0.leftCount == 0 },
          "widgets: an empty vault gives a snapshot with zero counts")
    if case .current(let day, _) = WidgetDisplay.resolve(emptySnapshot.encoded(), at: morning) {
        check(day.overdueCount == 0, "widgets: …which displays as a real zero")
    } else { check(false, "widgets: an empty vault displays as current") }
}

func testWidgetHugePile(_ base: URL) {
    section("widgets: the pile is never capped")
    let vault = VaultStore(root: base.appendingPathComponent("widget-pile"))
    let past = widgetDate("2026-10-02")
    for index in 0..<1_400 {
        vault.add(Entry(id: "pile-\(index)", kind: .task, title: "debt \(index)"), to: .day(past))
    }
    let snapshot = vault.widgetSnapshot(asOf: widgetDate("2026-11-20", 10), horizonDays: 2)
    check(snapshot.days.first?.overdueCount == 1_400, "widgets: 1 400 overdue is 1 400")
    check(snapshot.days.first?.overdueSample.count == 8 && snapshot.days.first?.overdueNotShown == 1_392,
          "widgets: eight titles and exactly how many more")
}

func testWidgetChangeHook(_ base: URL) {
    section("widgets: the disk boundary tells the bridge")
    let vault = VaultStore(root: base.appendingPathComponent("widget-hook"))
    var widgetCalls = 0, watchCalls = 0
    vault.widgetChangeHandler = { widgetCalls += 1 }
    vault.watchChangeHandler = { watchCalls += 1 }
    vault.add(Entry(kind: .task, title: "Hook task"), to: .day(Date()))
    vault.flush()
    check(widgetCalls > 0, "widgets: a local write reaches the widget hook")
    check(widgetCalls == watchCalls, "widgets: …at exactly the same boundary as the Watch")
    let before = widgetCalls
    if let entry = vault.entries(on: .day(Date())).first {
        vault.delete(entry)
        vault.flush()
    }
    check(widgetCalls > before, "widgets: a delete reaches it too")
    check(WidgetSnapshot.fileURL(bundle: Bundle(for: BundleToken.self)) == nil,
          "widgets: without an App Group in Info.plist there's nowhere to write")
}

final class BundleToken {}

func testWidgetCopy() {
    section("widgets: what the widgets say")
    func item(_ id: String, _ kind: WidgetItem.Kind, _ start: Int? = nil, _ dur: Int? = nil) -> WidgetItem {
        WidgetItem(id: id, kind: kind, title: id, startMinute: start, durationMinutes: dur)
    }
    let seven = (1...7).map { item("t\($0)", .task) }
    let fitSmall = WidgetDay.fit(seven, limit: 3)
    check(fitSmall.shown.count == 2 && fitSmall.more == 5,
          "widgets: when rows overflow, the last line becomes \"+ n more\"")
    let fitAll = WidgetDay.fit(Array(seven.prefix(3)), limit: 3)
    check(fitAll.shown.count == 3 && fitAll.more == 0, "widgets: rows that fit all show, no more line")
    check(WidgetDay.fit(seven, limit: 0).shown.isEmpty && WidgetDay.fit(seven, limit: 0).more == 7,
          "widgets: a one-line budget is just the more line")
    let thirty = (1...30).map { item("t\($0)", .task) }
    let fitThirty = WidgetDay.fit(thirty, limit: 6)
    check(fitThirty.shown.count + fitThirty.more == 30, "widgets: shown plus more is everything")

    let day = WidgetDay(day: "2026-11-20", overdueCount: 12, overdueSample: [],
                        items: [item("Stand-up", .event, 540, 30), item("Dentist", .event, 870, 60),
                                item("Call the bank", .task), item("Pay rent", .task),
                                item("Water the plants", .task)],
                        openTasks: [], leftCount: 5)
    let ten = widgetDate("2026-11-20", 10)
    check(day.lockLine(at: ten) == "12 overdue · 4 left", "widgets: the Lock Screen line",
          day.lockLine(at: ten))
    let taskFirst = WidgetDay(day: "2026-11-20", overdueCount: 0, overdueSample: [],
                              items: [item("Call the bank", .task), item("Dentist", .event, 870, 60)],
                              openTasks: [], leftCount: 2)
    check(taskFirst.lockRows(at: ten).map(\.id) == ["Dentist", "Call the bank"],
          "widgets: the rectangle leads with the event even when a task leads the log")
    check(day.lockRows(at: ten).map(\.id) == ["Dentist", "Call the bank"],
          "widgets: the rectangle shows the next event, then the first task")
    check(day.lockRows(at: widgetDate("2026-11-20", 18)).map(\.id) == ["Call the bank", "Pay rent"],
          "widgets: with no event left, the next two tasks")
    check(day.spokenSummary(dateLabel: "friday 20 november", at: ten)
          == "dian, friday 20 november. 12 overdue. 4 left today: Dentist at 14:30, Call the bank, Pay rent, and 1 more.",
          "widgets: VoiceOver reads the spec's sentence", day.spokenSummary(dateLabel: "friday 20 november", at: ten))
    let empty = WidgetDay(day: "2026-11-20", overdueCount: 0, overdueSample: [], items: [],
                          openTasks: [], leftCount: 0)
    check(empty.spokenSummary(dateLabel: "friday 20 november", at: ten)
          == "dian, friday 20 november. 0 overdue. nothing left today.",
          "widgets: an empty day still says the overdue count")
    check(empty.lockLine(at: ten) == "0 overdue · 0 left", "widgets: zeros are said, not hidden")
    check(WidgetDay.spokenOverdue(12) == "12 overdue tasks in dian."
          && WidgetDay.spokenOverdue(1) == "1 overdue task in dian.",
          "widgets: the Overdue circle's VoiceOver")
    let huge = WidgetDay(day: "2026-11-20", overdueCount: 1_400, overdueSample: [], items: [],
                         openTasks: [], leftCount: 0)
    check(huge.lockLine(at: ten).hasPrefix("1400 overdue"), "widgets: the Lock Screen count isn't capped")

    // Overdue tasks fill what today leaves.
    var piled = day
    piled.overdueSample = (1...8).map { WidgetOverdueItem(id: "o\($0)", title: "late \($0)", page: "w46") }
    check(piled.overdueFilling(limit: 3, used: 1).map(\.id) == ["o1", "o2"],
          "widgets: overdue fills the lines today leaves")
    check(piled.overdueFilling(limit: 3, used: 3).isEmpty && piled.overdueFilling(limit: 3, used: 5).isEmpty,
          "widgets: a full day leaves no line for overdue")
    check(piled.overdueFilling(limit: 4, used: 0).count == 3,
          "widgets: \"nothing left today\" keeps its own line above overdue")
    check(piled.spokenSummary(dateLabel: "friday 20 november", at: ten,
                              overdue: piled.overdueFilling(limit: 3, used: 1))
          .hasPrefix("dian, friday 20 november. 12 overdue: late 1, late 2, and 10 more. 4 left today: "),
          "widgets: VoiceOver reads the overdue titles that show")

    // The medium's events: today's by time, then the next seven days'.
    func eventDay(_ key: String, _ items: [WidgetItem]) -> WidgetDay {
        WidgetDay(day: key, overdueCount: 0, overdueSample: [], items: items, openTasks: [], leftCount: items.count)
    }
    let week = WidgetSnapshot(generatedAt: ten, horizonStart: "2026-11-20", horizonEnd: "2026-12-03", accent: "",
                              days: [eventDay("2026-11-20", [item("late", .event, 1_200), item("task", .task),
                                                             item("over", .event, 540, 30), item("early", .event, 870)]),
                                     eventDay("2026-11-21", [item("tomorrow's task", .task)]),
                                     eventDay("2026-11-22", [item("sun", .event, 600), item("sun all day", .event)]),
                                     eventDay("2026-11-27", [item("seventh", .event, 600)]),
                                     eventDay("2026-11-28", [item("eighth", .event, 600)])])
    let coming = week.comingEvents(at: ten)
    check(coming.map(\.day) == ["2026-11-20", "2026-11-22", "2026-11-27"],
          "widgets: events reach seven days ahead and no further", "\(coming.map(\.day))")
    check(coming.map(\.label) == [nil, "sun 22", "fri 27"], "widgets: later days carry their name, today doesn't")
    check(coming.first?.events.map(\.id) == ["early", "late"],
          "widgets: today's events are by time, without tasks or ended ones")
    check(week.comingEvents(at: widgetDate("2026-11-21", 9)).map(\.day) == ["2026-11-22", "2026-11-27", "2026-11-28"],
          "widgets: tomorrow the window moves on by itself")
    check(week.comingEvents(at: widgetDate("2026-11-29", 9)).isEmpty,
          "widgets: with no event in the next seven days, tasks take the full width")
    check(WidgetEventLine.lines(coming, limit: 4).map(\.id)
          == ["2026-11-20-early", "2026-11-20-late", "day-sun 22", "2026-11-22-sun"],
          "widgets: later events use the lines today's leave", "\(WidgetEventLine.lines(coming, limit: 4).map(\.id))")
    check(WidgetEventLine.lines(coming, limit: 3).map(\.id) == ["2026-11-20-early", "2026-11-20-late"],
          "widgets: a day's name never shows without an event")
    let packed = WidgetEventDay(day: "2026-11-20", label: nil,
                                events: (1...6).map { item("e\($0)", .event, 600 + $0) })
    check(WidgetEventLine.lines([packed] + coming.dropFirst(), limit: 4).last == .more(3),
          "widgets: today's events that don't fit are counted")
    check(WidgetEventLine.lines([], limit: 4).isEmpty, "widgets: no events, no column")

    let snapshot = WidgetSnapshot(generatedAt: ten, horizonStart: "2026-11-20", horizonEnd: "2026-11-20",
                                  accent: "plum", days: [day])
    check(WidgetDisplay.resolve(snapshot: snapshot, at: ten) == WidgetDisplay.resolve(snapshot.encoded(), at: ten),
          "widgets: resolving the decoded snapshot equals resolving its bytes")
    var newer = snapshot; newer.schema = 99
    check(newer.encoded().flatMap(WidgetSnapshot.decodeCurrent) == nil
          && snapshot.encoded().flatMap(WidgetSnapshot.decodeCurrent) == snapshot,
          "widgets: only this schema decodes")
}

func testDayLine() {
    print("\n== the calendar's day line")
    typealias Span = DayLine.Span
    typealias Row = DayLine.Row
    let morning = [Span(id: "a", start: 510, end: 570), Span(id: "b", start: 600, end: 690)]

    check(DayLine.rows(for: [], now: nil).isEmpty, "an empty day has no rows")
    check(DayLine.rows(for: morning, now: nil)
          == [.block(id: "a", join: .none, moment: .plain), .gap(from: 570, to: 600),
              .block(id: "b", join: .none, moment: .plain)],
          "open time between two blocks is one row")
    check(DayLine.rows(for: [Span(id: "a", start: 510, end: 570), Span(id: "b", start: 580, end: 600)], now: nil).count == 2,
          "ten minutes between things isn't a gap")
    check(DayLine.rows(for: Array(morning.reversed()), now: nil) == DayLine.rows(for: morning, now: nil),
          "rows come out in time order")

    let three = [Span(id: "a", start: 600, end: 690), Span(id: "b", start: 630, end: 675),
                 Span(id: "c", start: 680, end: 720), Span(id: "d", start: 720, end: 750)]
    check(DayLine.rows(for: three, now: nil)
          == [.block(id: "a", join: .none, moment: .plain), .block(id: "b", join: .overlapNamed, moment: .plain),
              .block(id: "c", join: .overlap, moment: .plain), .block(id: "d", join: .none, moment: .plain)],
          "a run of overlaps is named once, and touching isn't overlapping")
    let same = [Span(id: "x", start: 600, end: 660), Span(id: "y", start: 600, end: 660)]
    check(DayLine.rows(for: same, now: nil).first == .block(id: "x", join: .none, moment: .plain),
          "equal starts keep the order they came in")
    let inside = [Span(id: "long", start: 540, end: 720), Span(id: "short", start: 560, end: 580),
                  Span(id: "after", start: 740, end: 760)]
    check(DayLine.rows(for: inside, now: nil).contains(.gap(from: 720, to: 740)),
          "a gap is measured from the longest thing still running")

    check(DayLine.rows(for: morning, now: 585)
          == [.block(id: "a", join: .none, moment: .past), .now(minute: 585, untilNext: 15),
              .block(id: "b", join: .none, moment: .ahead)],
          "now replaces the gap it falls in")
    check(DayLine.rows(for: morning, now: 480).first == .now(minute: 480, untilNext: 30),
          "before the first thing, now leads")
    check(DayLine.rows(for: morning, now: 620)
          == [.block(id: "a", join: .none, moment: .past), .gap(from: 570, to: 600),
              .block(id: "b", join: .none, moment: .running(minutesLeft: 70))],
          "inside a block, the block says now and there's no second mark")
    check(DayLine.rows(for: morning, now: 900).last == .now(minute: 900, untilNext: nil),
          "after the last thing, now closes the day")
    let nowRows = DayLine.rows(for: three, now: 700).filter { if case .now = $0 { true } else { false } }
    check(nowRows.isEmpty, "a later overlap still running counts as now")
    check(DayLine.rows(for: [Span(id: "z", start: 600, end: 600)], now: 600).count == 2,
          "a zero-length entry is over at once, not running")
    check(DayLine.rows(for: [Span(id: "late", start: 1380, end: 1500)], now: 1400)
          == [.block(id: "late", join: .none, moment: .running(minutesLeft: 40))],
          "a day ends at midnight")

    check(DayLine.rangeLabel(start: 1260, duration: 240) == "21:00–01:00", "a range past midnight wraps")
    check(DayLine.blockHeight(minutes: 0) == 44 && DayLine.blockHeight(minutes: 1440) == 104,
          "a block is always tappable and never takes the screen")
    check(DayLine.addMinute(fromNow: 872) == 885 && DayLine.addMinute(fromNow: 870) == 870
          && DayLine.addMinute(fromNow: 1439) == 1425, "adding now starts on a quarter hour, today")
}

func testCalendarWeeks() {
    print("\n== the calendar's weeks")
    guard let day = DateKey.date(fromDay: "2026-12-30"), let next = DateKey.date(fromDay: "2027-01-01"),
          let february = DateKey.date(fromDay: "2027-02-10") else {
        check(false, "calendar dates parse")
        return
    }
    let week = CalendarWeeks.week(of: day).map(DateKey.day)
    check(week.first == "2026-12-28" && week.last == "2027-01-03", "a week runs Monday to Sunday")
    check(CalendarWeeks.week(of: day).allSatisfy { DateKey.week($0) == DateKey.week(day) },
          "the strip is exactly the week page's week")
    let month = CalendarWeeks.month(of: day)
    check(month.count == 5 && month.first?.first.map(DateKey.day) == "2026-11-30"
          && month.last?.last.map(DateKey.day) == "2027-01-03", "December 2026 is five whole weeks")
    check(!CalendarWeeks.isInMonth(next, of: day), "1 January isn't a December day")
    check(CalendarWeeks.month(of: february).count == 4, "February 2027 is exactly four weeks")
    check(CalendarWeeks.restOfWeek(from: day).map(DateKey.day)
          == ["2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02", "2027-01-03"],
          "the line runs on to Sunday")
    let far = CalendarWeeks.week(of: february)
    check(CalendarWeeks.landing(in: far, from: february) == DateKey.date(fromDay: "2027-02-10"),
          "the day you were on is kept")
    check(CalendarWeeks.landing(in: far, from: day) == far.first, "another week opens on its first day")
}

func testRaycastEntryCommands(_ root: URL) {
    section("raycast: complete, strike and open one entry (28 Dec)")
    func request(_ url: String) -> RaycastEntryRequest? {
        guard let parts = URLComponents(string: url) else { return nil }
        return RaycastEntryRequest(command: parts.host ?? "", components: parts)
    }
    check(request("dian://complete?id=t_1&request=ab-1")?.command == .complete, "a complete link is read")
    check(request("dian://strike?id=t_1&request=a%2Fb%20c")?.requestID == "abc",
          "a request id keeps only safe characters")
    check(request("dian://complete?request=x") == nil, "no entry id, no request")
    check(request("dian://delete?id=t_1") == nil, "nothing else is a command")

    let cal = Calendar.current
    let now = Date()
    let today = PageRef.day(now)
    let past = PageRef.day(cal.date(byAdding: .day, value: -3, to: now)!)
    let vault = VaultStore(root: root.appendingPathComponent("raycast-commands"))
    vault.add(Entry(id: "ray_task", kind: .task, title: "call"), to: today)
    vault.add(Entry(id: "ray_late", kind: .task, title: "late"), to: past)
    vault.add(Entry(id: "ray_event", kind: .event, title: "lunch"), to: today)
    vault.add(Entry(id: "ray_strike", kind: .task, title: "no"), to: today)
    func run(_ command: String, _ id: String) -> (outcome: RaycastEntryOutcome, undo: EntryUndo?) {
        vault.performRaycast(request("dian://\(command)?id=\(id)&request=r")!)
    }

    let late = run("complete", "ray_late")
    check(late.outcome == .overdue && late.undo == nil && vault.entry(id: "ray_late")?.state == .open,
          "an overdue task is refused and stays open")
    let done = run("complete", "ray_task")
    check(done.outcome == .completed && vault.entry(id: "ray_task")?.state == .done, "a task completes")
    check(done.undo.map { vault.undo($0) } == true && vault.entry(id: "ray_task")?.state == .open,
          "and can be undone like a tap")
    _ = run("complete", "ray_task")
    check(run("complete", "ray_task").outcome == .alreadyClosed, "a repeated link changes nothing")
    check(run("strike", "ray_task").outcome == .alreadyClosed, "a done task isn't struck over")
    check(run("complete", "ray_event").outcome == .notATask
          && vault.entry(id: "ray_event")?.state == .open, "an event can't be completed")
    check(run("strike", "ray_strike").outcome == .struck
          && vault.entry(id: "ray_strike")?.state == .irrelevant, "a task strikes")
    check(run("strike", "ray_nope").outcome == .missing, "an unknown id is said")

    if let original = vault.entry(id: "ray_late"),
       let moved = try? vault.migrate(original, to: today, copiedTitle: "late again", copiedDetail: nil) {
        check(run("complete", "ray_late").outcome == .moved
              && run("strike", "ray_late").outcome == .moved
              && vault.entry(id: "ray_late")?.state == .migrated, "a > mark is never changed")
        if case .success(let target) = vault.raycastDetailsTarget(request("dian://details?id=ray_late")!) {
            check(target.id == moved.id, "details of a > mark open its live copy")
        } else { check(false, "details of a > mark open its live copy") }
    } else { check(false, "the late task migrates for the > checks") }
    check(vault.raycastDetailsTarget(request("dian://details?id=ray_nope")!)
          == .failure(RaycastDetailsRefusal(outcome: .missing)), "details of nothing are refused")

    var log = RaycastResultLog()
    for n in 0..<25 {
        log.append(RaycastEntryResult(request("dian://strike?id=e&request=r\(n)")!, .struck))
    }
    check(log.results.count == RaycastResultLog.limit && log.results.last?.request == "r24",
          "only the newest answers are kept")

    let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
    let data = (try? encoder.encode(RaycastTodaySnapshot(package: vault.watchTodayPackage()))) ?? Data()
    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    check(json?["commands"] as? [String] == ["complete", "strike", "details"]
          && json?["schema"] as? Int == WatchTodayPackage.currentSchema,
          "today.json lists the commands, its schema unchanged")
    check((try? decoder.decode(WatchTodayPackage.self, from: data)) != nil,
          "and still reads as the package it was")
}

// ----------------------------------------------------------------- run

let testRoot = URL.temporaryDirectory.appendingPathComponent("dian-test-" + UUID().uuidString)

testMarkdown()
testEntryCodec()
testBulletMarkers()

let store = testPersistence(testRoot)
testExport(store)
testMarkdownNoteImport(testRoot)
testMigration(store)
testDescriptionStaysBehind(store)
testFutureScheduling(store)

let afterHabits = testHabits(store, root: testRoot)
testLongTasks(afterHabits, root: testRoot)
testPlacementDeadlines(afterHabits)
testIndexAndNotes(afterHabits, root: testRoot)
testNoteTrash(testRoot)
testNoteLibrary(testRoot)
testTaskAlarms(testRoot)
testTaskDateRanges(testRoot)
testCompletionAndOpenTaskRules(testRoot)
testDateSelectionAndPeriodLists(testRoot)
testDateRowRules()
testDeleteCascade(testRoot)
testOverdue(testRoot)
testOverdueReview(testRoot)
testOverdueReviewQueue()
testHabitSlots(testRoot)
testRecurringValidation()
testNoteMoving(testRoot)
testPerPeriodPlan(testRoot)
testNoteLocks(testRoot)
testPromptSchedule()
testRitualDay()
testVaultSync(testRoot)
testConflictMerge(testRoot)
testWatchTodayPackage(testRoot)
testAppleCalendarFilterSettings()
testEntryActionRules()
testPlacementLine()
testEntryEditCarriesOnlyChanges()
testEntryUndo(testRoot)
testTodayLayout()
testThumbAdd()
testSectionHeaders()
testDayJumpChip()
testDayJumpRestore()
testMacLibrary()
testUntitledNotes(testRoot)
testNoteFind()
testKeystrokeEdit()
testShareAsMarkdown(testRoot)
testSyncBacklog()
testMoveSubjects(testRoot)
testMacNewNote()
testSettingsSummary()
testLittleCommons()
testWidgetSnapshot(testRoot)
testWidgetHugePile(testRoot)
testWidgetChangeHook(testRoot)
testWidgetCopy()
testRaycastEntryCommands(testRoot)
testDayLine()
testCalendarWeeks()

print("")
print("\(checks - failures)/\(checks) checks passed")
try? FileManager.default.removeItem(at: testRoot)
if failures > 0 {
    print("\(failures) FAILED")
    exit(1)
}
print("vault layer is sound")
