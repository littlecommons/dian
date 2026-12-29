//
//  IndexView.swift
//  dian
//
//  The Index — the front of the notebook. In the book it's the thing that
//  makes a journal navigable: everything is reachable from here, and you can
//  add your own lines pointing at your own collections.
//
//  The tab bar covers the daily paths; this is the complete directory.
//

import SwiftUI

struct IndexView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(NoteLockService.self) private var lock

    @State private var showSettings = false
    @State private var showAddRow = false

    private var visibleRows: [IndexRow] {
        vault.indexRows.filter { !$0.isHidden }
    }

    /// A pinned row names its note or folder right on the front page, so a row
    /// pointing at something locked comes off the Index until it's opened.
    private var customRows: [IndexRow] {
        visibleRows.filter { row in
            guard !row.isBuiltIn else { return false }
            guard !lock.isUnlocked else { return true }
            switch row.destination {
            case .note(let path):     return !vault.isLocked(notePath: path)
            case .folder(let path):   return !vault.isLocked(folder: path)
            default:                  return true
            }
        }
    }

    private var builtInRows: [IndexRow] {
        visibleRows.filter { $0.isBuiltIn }
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    todayCard
                    sectionsBlock
                    if !customRows.isEmpty { yoursBlock }
                    addRow
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
        }
        .navigationTitle("index")
        .dianInlineTitle(false)
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .dianLeading) {
                Button { showSettings = true } label: { Label("settings", systemImage: "gearshape").labelStyle(.iconOnly) }
                    .tint(Theme.accent)
            }
            #endif
        }
        .sheet(isPresented: $showSettings) {
            SettingsView().dianMacSheetFrame(minWidth: 780, idealWidth: 880,
                                             minHeight: 680, idealHeight: 820)
        }
        .sheet(isPresented: $showAddRow) { AddIndexRowSheet().dianMacSheetFrame() }
    }

    // MARK: Today

    /// The Index shouldn't be a detour on the way to the day.
    private var todayCard: some View {
        Button {
            Haptics.tap()
            navigator.goToToday()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "sun.max")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.accent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased())
                        .font(.system(.title3, design: .serif))
                        .foregroundStyle(Theme.ink)
                    Text(todayDetail)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperCard()
        }
        .buttonStyle(.plain)
    }

    private var todayDetail: String {
        let open = vault.openEntries(on: .day(Date())).count
        return open == 0 ? "a clear page" : "\(open) open"
    }

    // MARK: Sections

    private var sectionsBlock: some View {
        SectionBlock(title: "sections") {
            VStack(spacing: 0) {
                ForEach(Array(builtInRows.enumerated()), id: \.element.id) { index, row in
                    indexRowButton(row)
                    if index < builtInRows.count - 1 { RowDivider() }
                }
            }
        }
    }

    private var yoursBlock: some View {
        SectionBlock(title: "yours") {
            VStack(spacing: 0) {
                ForEach(Array(customRows.enumerated()), id: \.element.id) { index, row in
                    indexRowButton(row)
                    if index < customRows.count - 1 { RowDivider() }
                }
            }
        }
    }

    private func indexRowButton(_ row: IndexRow) -> some View {
        Button {
            Haptics.tap()
            open(row)
        } label: {
            DisclosureRow(title: row.displayTitle, detail: row.subtitle, symbol: row.symbolName)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                hideOrRemove(row)
            } label: {
                Label(row.isBuiltIn ? "hide from index" : "remove", systemImage: "eye.slash")
            }
        }
    }

    private var addRow: some View {
        Button {
            Haptics.tap()
            showAddRow = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                Text("add a section")
                Spacer()
            }
            .font(Theme.label(.subheadline))
            .foregroundStyle(Theme.accent)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperCard()
        }
        .buttonStyle(.plain)
    }

    // MARK: Actions

    private func open(_ row: IndexRow) {
        switch row.destination {
        case .monthlyLog:
            navigator.goToMonthlyLog()
        case .futureLog:
            navigator.push(.futureLog)
        case .projects:
            navigator.push(.projects)
        case .quickCatch:
            navigator.tab = .inbox
            navigator.popToRoot(.inbox)
        case .areas:
            navigator.push(.areas)
        case .notes:
            navigator.tab = .notes
            navigator.popToRoot(.notes)
        case .history:
            navigator.push(.history)
        case .habits:
            navigator.push(.habits)
        case .recurring:
            navigator.push(.recurring)
        case .search:
            navigator.push(.search)
        case .overdue:
            navigator.push(.overdue)
        case .note(let path):
            navigator.push(.note(path))
        case .folder(let path):
            navigator.push(.notes(path))
        case .area(let slug):
            navigator.push(.area(slug))
        }
    }

    private func hideOrRemove(_ row: IndexRow) {
        var rows = vault.indexRows
        if row.isBuiltIn {
            // Built-ins can be hidden, never removed.
            if let idx = rows.firstIndex(where: { $0.id == row.id }) { rows[idx].isHidden = true }
        } else {
            rows.removeAll { $0.id == row.id }
        }
        vault.indexRows = rows
        Haptics.soft()
    }
}

// MARK: - Adding a section

struct AddIndexRowSheet: View {
    @Environment(VaultStore.self) private var vault
    @Environment(NoteLockService.self) private var noteLock
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var kind: Kind = .note
    @State private var selectedNote: String?
    @State private var selectedFolder: String = ""
    @State private var selectedArea: String?

    enum Kind: String, CaseIterable, Identifiable {
        case note, folder, area
        var id: String { rawValue }
        var label: String { rawValue.lowercased() }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("name") {
                    TextField("school", text: $title)
                        .font(.system(.body, design: .serif))
                }

                Section("points at") {
                    Picker("kind", selection: $kind) {
                        ForEach(Kind.allCases) { k in Text(k.label).tag(k) }
                    }
                    .pickerStyle(.segmented)

                    switch kind {
                    case .note:
                        if availableNotes.isEmpty {
                            Text("no available notes — make one in notes first, or unlock this visit.")
                                .font(Theme.label(.footnote))
                                .foregroundStyle(Theme.faintInk)
                        } else {
                            NoteLibrarySelectionField(
                                label: "note",
                                selection: $selectedNote,
                                notes: availableNotes,
                                emptyLabel: "choose…"
                            )
                        }
                    case .folder:
                        NoteFolderSelectionField(
                            label: "folder",
                            selection: $selectedFolder,
                            folders: availableFolders
                        )
                    case .area:
                        if vault.areas.isEmpty {
                            Text("no areas yet.")
                                .font(Theme.label(.footnote))
                                .foregroundStyle(Theme.faintInk)
                        } else {
                            Picker("area", selection: $selectedArea) {
                                Text("choose…").tag(String?.none)
                                ForEach(vault.areas) { area in
                                    Text(area.name).tag(String?.some(area.slug))
                                }
                            }
                        }
                    }
                }

                if !hiddenRows.isEmpty {
                    Section("hidden sections") {
                        ForEach(hiddenRows) { row in
                            Button {
                                restore(row)
                            } label: {
                                Label("bring back \(row.displayTitle)", systemImage: "arrow.uturn.backward")
                                    .font(Theme.label(.footnote))
                            }
                        }
                    }
                }
            }
            .navigationTitle("new section")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("add") { add() }
                        .disabled(!canAdd)
                        .fontWeight(.semibold)
                }
            }
        }
        .tint(Theme.accent)
        .keyboardDone()
    }

    private var allFolders: [String] {
        var folders: Set<String> = []
        for note in vault.notes where !note.folder.isEmpty {
            var parts = note.folder.split(separator: "/").map(String.init)
            while !parts.isEmpty {
                folders.insert(parts.joined(separator: "/"))
                parts.removeLast()
            }
        }
        for folder in vault.noteFolders { folders.insert(folder) }
        return folders.sorted()
    }

    private var availableNotes: [NoteDoc] {
        vault.visibleNotes(vault.notes, unlocked: noteLock.isUnlocked)
            .sorted(by: NoteDoc.naturalOrder)
    }

    private var availableFolders: [String] {
        allFolders.filter { noteLock.isUnlocked || !vault.isLocked(folder: $0) }
    }

    private var hiddenRows: [IndexRow] {
        vault.indexRows.filter { $0.isHidden }
    }

    private var canAdd: Bool {
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        switch kind {
        case .note:   return selectedNote != nil
        case .folder: return true
        case .area:   return selectedArea != nil
        }
    }

    private func add() {
        let destination: IndexRow.Destination
        switch kind {
        case .note:   destination = .note(selectedNote ?? "")
        case .folder: destination = .folder(selectedFolder)
        case .area:   destination = .area(selectedArea ?? "")
        }
        vault.indexRows.append(IndexRow(title: title.trimmingCharacters(in: .whitespaces),
                                        destination: destination))
        Haptics.success()
        dismiss()
    }

    private func restore(_ row: IndexRow) {
        var rows = vault.indexRows
        if let idx = rows.firstIndex(where: { $0.id == row.id }) {
            rows[idx].isHidden = false
            vault.indexRows = rows
        }
        Haptics.tap()
        dismiss()
    }
}
