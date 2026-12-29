import Foundation

enum SearchCategory: String, CaseIterable, Identifiable {
    case all, tasks, events, notes, projects, writing
    var id: String { rawValue }
    var label: String { rawValue.lowercased() }
    func includes(_ hit: SearchHit) -> Bool {
        if self == .all { return true }
        switch hit.kind {
        case .entry(let entry):
            return self == .tasks && entry.kind == .task || self == .events && entry.kind == .event
                || self == .notes && entry.kind == .note
        case .note: return self == .notes
        case .longTask: return self == .projects
        case .writing, .daySummary: return self == .writing
        default: return false
        }
    }
}

// MARK: - Result model

struct SearchHit: Identifiable {
    enum Kind {
        case entry(Entry)
        case note(NoteDoc)
        case longTask(LongTask)
        case area(Area)
        case habit(Habit)
        case recurring(RecurringTemplate)
        case daySummary(PageRef, String)
        case writing(PageRef, String)   // a prelude/reflection body
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let symbol: String
    /// Lower sorts first.
    let rank: Int
}

// MARK: - Searching the vault

extension VaultStore {

    /// Everything matching `query`, best matches first.
    ///
    /// - Parameter includeLocked: locked notes are left out unless the user has
    ///   opened them for this search. Their bodies are searched too, so a hit
    ///   with an excerpt would give away the contents of a shut note.
    func search(_ rawQuery: String, limit: Int = 80, includeLocked: Bool = false, category: SearchCategory = .all) -> [SearchHit] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return [] }

        var hits: [SearchHit] = []

        func rank(_ haystack: String) -> Int? {
            guard let range = haystack.range(of: query, options: .caseInsensitive) else { return nil }
            // Prefix matches beat mid-string matches.
            return haystack.distance(from: haystack.startIndex, to: range.lowerBound) == 0 ? 0 : 1
        }

        // --- Entries, wherever they live ---------------------------------
        for page in pages.values {
            for entry in page.entries {
                let titleRank = rank(entry.title)
                let detailRank = entry.detail.isEmpty ? nil : rank(entry.detail)
                guard let best = [titleRank, detailRank.map { $0 + 1 }].compactMap({ $0 }).min()
                else { continue }
                hits.append(SearchHit(
                    id: "entry-\(entry.id)",
                    kind: .entry(entry),
                    title: entry.title,
                    subtitle: "\(entry.kind.label.lowercased()) · \(entry.home.shortTitle)",
                    symbol: entry.kind.symbolName,
                    rank: best + (entry.state.isOutstanding ? 0 : 3)
                ))
            }
        }

        // --- Notes: name, folder, body -----------------------------------
        for note in visibleNotes(notes, unlocked: includeLocked) {
            let nameRank = rank(note.title) ?? rank(note.name)
            let folderRank = note.folder.isEmpty ? nil : rank(note.folder)
            let bodyRank = rank(note.body)
            guard let best = [nameRank, folderRank.map { $0 + 1 }, bodyRank.map { $0 + 2 }]
                .compactMap({ $0 }).min() else { continue }
            hits.append(SearchHit(
                id: "note-\(note.path)",
                kind: .note(note),
                title: note.title,
                subtitle: note.folder.isEmpty ? "note" : note.folder,
                symbol: "doc.text",
                rank: best
            ))
        }

        // --- Long tasks ---------------------------------------------------
        for task in longTasks {
            guard let best = [rank(task.title), rank(task.notes).map { $0 + 2 }]
                .compactMap({ $0 }).min() else { continue }
            hits.append(SearchHit(
                id: "long-\(task.id)",
                kind: .longTask(task),
                title: task.title,
                subtitle: "project · \(task.spanLabel)",
                symbol: "flag",
                rank: best
            ))
        }

        // --- Areas, habits, recurrences ------------------------------------
        for area in areas {
            guard let best = rank(area.name) else { continue }
            hits.append(SearchHit(id: "area-\(area.id)", kind: .area(area),
                                  title: area.name, subtitle: "area",
                                  symbol: area.symbolName, rank: best))
        }
        for habit in habits {
            guard let best = rank(habit.name) else { continue }
            hits.append(SearchHit(id: "habit-\(habit.id)", kind: .habit(habit),
                                  title: habit.name,
                                  subtitle: "\(habit.cadence.rawValue) habit · \(habit.targetLabel())",
                                  symbol: "repeat", rank: best))
        }
        for template in recurring {
            guard let best = rank(template.title) else { continue }
            hits.append(SearchHit(id: "recur-\(template.id)", kind: .recurring(template),
                                  title: template.title,
                                  subtitle: "recurring · \(template.rule.summary)",
                                  symbol: "repeat.circle", rank: best))
        }

        // --- Day summaries and long-form writing --------------------------
        for page in pages.values {
            if !page.summary.isEmpty, let best = rank(page.summary) {
                hits.append(SearchHit(
                    id: "summary-\(page.ref.raw)",
                    kind: .daySummary(page.ref, page.summary),
                    title: page.summary,
                    subtitle: "summary · \(page.ref.shortTitle)",
                    symbol: "text.quote",
                    rank: best + 1
                ))
            }
            for heading in ["Prelude", "Reflection", "Notes"] {
                let body = page.doc.body(of: heading)
                guard !body.isEmpty, let best = rank(body) else { continue }
                hits.append(SearchHit(
                    id: "writing-\(page.ref.raw)-\(heading)",
                    kind: .writing(page.ref, heading),
                    title: "\(heading.lowercased()) · \(page.ref.shortTitle)",
                    subtitle: excerpt(of: body, around: query),
                    symbol: "text.alignleft",
                    rank: best + 2
                ))
            }
        }

        return Array(hits.filter { category.includes($0) }
            .sorted { ($0.rank, $0.title.count, $0.id) < ($1.rank, $1.title.count, $1.id) }.prefix(limit))
    }

    /// Notes only — used by the Notes tab's search field, which filters the
    /// result against the lock itself.
    func searchNotes(_ rawQuery: String) -> [NoteDoc] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return notes.filter { note in
            note.title.localizedCaseInsensitiveContains(query)
                || note.name.localizedCaseInsensitiveContains(query)
                || note.folder.localizedCaseInsensitiveContains(query)
                || note.body.localizedCaseInsensitiveContains(query)
        }
        .sorted(by: NoteDoc.naturalOrder)
    }

    /// A window of text around the first match, for result subtitles.
    private func excerpt(of body: String, around query: String) -> String {
        guard let range = body.range(of: query, options: .caseInsensitive) else {
            return String(body.prefix(60))
        }
        let start = body.index(range.lowerBound, offsetBy: -30, limitedBy: body.startIndex) ?? body.startIndex
        let end = body.index(range.upperBound, offsetBy: 40, limitedBy: body.endIndex) ?? body.endIndex
        let slice = body[start..<end].replacingOccurrences(of: "\n", with: " ")
        return (start > body.startIndex ? "…" : "") + slice + (end < body.endIndex ? "…" : "")
    }
}

