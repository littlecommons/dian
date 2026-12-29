//
//  SearchViews.swift
//  dian
//
//  Two searches: one inside Notes (name, folder, contents) and one in the
//  Index that reaches everything in the vault.
//

import SwiftUI

// MARK: - Result row

struct SearchHitRow: View {
    let hit: SearchHit
    var onOpen: (() -> Void)?
    var onOpenEntry: ((Entry) -> Void)?

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Button {
            Haptics.tap()
            if case .entry(let entry) = hit.kind, let onOpenEntry {
                onOpenEntry(entry)
            } else {
                onOpen?()
                open()
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: hit.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faintInk)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.title)
                        .font(.system(.subheadline, design: .serif))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(hit.subtitle)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.faintInk.opacity(0.7))
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Send the user wherever the thing actually lives.
    private func open() {
        switch hit.kind {
        case .entry(let entry):
            navigator.open(entry.home)
        case .note(let note):
            navigator.tab = .notes
            navigator.popToRoot(.notes)
            navigator.notesPath.append(.note(note.path))
        case .longTask(let task):
            navigator.push(.longTask(task.id))
        case .area(let area):
            navigator.push(.area(area.slug))
        case .habit:
            navigator.push(.habits)
        case .recurring:
            navigator.push(.recurring)
        case .daySummary(let ref, _):
            navigator.open(ref)
        case .writing(let ref, let heading):
            navigator.push(.writing(ref, heading))
        }
    }
}

// MARK: - Global search screen

/// How Search shows an entry's details. In a sheet of its own (capture's
/// Search) they push inside it, so sheets never go three deep (spec 5.6).
enum SearchEntryPresentation {
    case sheet
    case push
}

struct GlobalSearchView: View {
    var entryDetails: SearchEntryPresentation = .sheet
    var onOpenResult: (() -> Void)?
    @Environment(VaultStore.self) private var vault
    @Environment(NoteLockService.self) private var lock
    @State private var query = ""
    @State private var category = SearchCategory.all
    @State private var selectedEntry: Entry?
    @State private var pushedEntry: Entry?
    @Environment(Navigator.self) private var navigator

    private var hits: [SearchHit] { vault.search(query, includeLocked: lock.isUnlocked, category: category) }

    var body: some View {
        let results = hits
        return ZStack {
            Theme.paper.ignoresSafeArea()

            VStack(spacing: 0) {
            // A menu picker ignores the font, so its label is ours.
            Menu {
                Picker("search in", selection: $category) {
                    ForEach(SearchCategory.allCases) { Text($0.label).tag($0) }
                }
            } label: {
                Label(category.label, systemImage: "line.3.horizontal.decrease")
                    .font(Theme.label(.caption))
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("search in. \(category.label)")
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            if query.trimmingCharacters(in: .whitespaces).count < 2 {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.faintInk)
                    Text("search everything")
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.faintInk)
                    Text("tasks, events, notes, projects, areas, habits,\nday summaries, preludes and reflections")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk.opacity(0.8))
                        .multilineTextAlignment(.center)
                    if vault.hasAnyNoteLock {
                        Text(lock.isUnlocked
                             ? "locked notes are included."
                             : "locked notes are left out — open them from the toolbar.")
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk.opacity(0.8))
                            .multilineTextAlignment(.center)
                            .padding(.top, 6)
                    }
                }
                .padding(30)
            } else if results.isEmpty {
                EmptyNote(text: "nothing matches “\(query)”.")
            } else {
                ScrollView {
                    SectionBlock(title: "\(results.count) result\(results.count == 1 ? "" : "s")") {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, hit in
                                SearchHitRow(hit: hit, onOpen: onOpenResult, onOpenEntry: openEntry)
                                if index < results.count - 1 { RowDivider() }
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                }
            }
        }
        // Without it the filter floats mid-page until there are results.
        .frame(maxHeight: .infinity, alignment: .top)
        }
        .navigationTitle("search")
        .dianInlineTitle()
        .dianSearchable(text: $query, prompt: "search the whole journal")
        .toolbar { lockToolbar }
        .sheet(item: $selectedEntry) { entry in
            // Migrate pushes inside details, so this is the only sheet.
            EntryDetailSheet(entry: entry).dianMacSheetFrame()
        }
        .navigationDestination(item: $pushedEntry) { entry in
            EntryDetailContent(entry: entry, showsClose: false, onClose: { pushedEntry = nil })
        }
    }

    /// An entry result opens its live copy's details — a tombstone included
    /// (D7) — and never closes Search.
    private func openEntry(_ entry: Entry) {
        let live = vault.liveEntry(following: entry) ?? vault.entry(id: entry.id) ?? entry
        switch entryDetails {
        case .sheet: selectedEntry = live
        case .push:  pushedEntry = live
        }
    }

    /// Search reaches into note bodies, so locked notes stay out of it until
    /// you say otherwise — right here, without a trip to the Notes tab.
    @ToolbarContentBuilder
    private var lockToolbar: some ToolbarContent {
        if vault.hasAnyNoteLock {
            ToolbarItem(placement: .dianTrailing) {
                Button {
                    Haptics.tap()
                    if lock.isUnlocked {
                        lock.lock()
                    } else {
                        Task { await lock.unlock(method: vault.settings.notesLockMethod,
                                                 reason: "search your locked notes") }
                    }
                } label: {
                    Image(systemName: lock.isUnlocked ? "lock.open" : "lock")
                }
                .accessibilityLabel(lock.isUnlocked
                                    ? "exclude locked notes"
                                    : "search locked notes")
                .tint(Theme.accent)
            }
        }
    }
}
