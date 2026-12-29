//
//  NoteViews.swift
//  dian
//
//  Notes: plain markdown files in nested folders, linked to each other with
//  [[wiki links]]. Any note or folder can be pinned onto the Index, so "School"
//  can sit in the front of the notebook next to Monthly Log.
//

import SwiftUI
import UniformTypeIdentifiers

private enum NoteDeletionTarget: Identifiable {
    case note(NoteDoc)
    case folder(String)

    var id: String {
        switch self {
        case .note(let note): return "note-\(note.path)"
        case .folder(let path): return "folder-\(path)"
        }
    }

    var title: String {
        switch self {
        case .note: return "delete note?"
        case .folder: return "delete folder and its notes?"
        }
    }

    var message: String {
        switch self {
        case .note(let note): return "“\(note.title)” will stay in trash for 30 days."
        case .folder:
            return "the folder will be removed. its notes will stay in trash for 30 days."
        }
    }
}

// MARK: - Folder browser

struct NotesFolderView: View {
    /// "" is the notes root.
    let folder: String

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(NoteLockService.self) private var lock
    @State private var query = ""
    @State private var selection = NoteSelection()

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NoteLockGate(subject: folder.isEmpty ? "your notes" : "these notes",
                     isLocked: vault.isLocked(folder: folder)) {
            content
        }
        .navigationTitle(folder.isEmpty ? "notes" : (folder as NSString).lastPathComponent)
        .dianInlineTitle(!folder.isEmpty)
        .searchable(text: $query, prompt: "name, folder, or contents")
        .toolbar { searchLockToolbar }
    }

    private var content: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            ScrollView {
                NoteListPanel(folder: folder,
                              title: folder.isEmpty ? "notes" : (folder as NSString).lastPathComponent,
                              showsSubfolders: true,
                              query: query,
                              selection: $selection)
                    .padding(20)
                    .frame(maxWidth: 1000)
                    .frame(maxWidth: .infinity)
            }
            .noteSelectionBar($selection)
        }
    }

    /// Unlocking here keeps the visit open while a result is followed, so the
    /// note can be searched and opened as one continuous action.
    @ToolbarContentBuilder
    private var searchLockToolbar: some ToolbarContent {
        if isSearching && vault.hasAnyNoteLock {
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

/// The reusable folder listing — also used inside an area.
struct NoteListPanel: View {
    let folder: String
    let title: String
    var showsSubfolders: Bool = true
    var query = ""
    /// Owned by the screen, which shows the actions (`noteSelectionBar`).
    @Binding var selection: NoteSelection

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(NoteLockService.self) private var lock

    @AppStorage("notesSortOrder") private var sortRaw = NoteSortOrder.name.rawValue
    @State private var browseScope: NoteBrowseScope = .folders
    private var sortOrder: NoteSortOrder { NoteSortOrder(rawValue: sortRaw) ?? .name }

    @State private var showNewFolder = false
    @State private var newName = ""
    @State private var moving: MoveSheet.Subject?
    @State private var showImporter = false
    @State private var importMessage: String?
    @State private var isImporting = false
    @State private var deleting: NoteDeletionTarget?
    @State private var showTrash = false
    @State private var renaming: NoteDoc?
    @State private var renameText = ""
    @State private var noteNameError: String?
    @State private var renamingFolder: String?
    @State private var folderRenameError: String?
    @State private var sharing: NoteShareRequest?

    private var subfolders: [String] {
        guard showsSubfolders, browseScope == .folders,
              query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return vault.subfolders(of: folder)
    }

    private var notes: [NoteDoc] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let recursive = browseScope != .folders || !needle.isEmpty
        let candidates = vault.notes.filter { note in
            let inScope = recursive
                ? folder.isEmpty || note.path.hasPrefix(folder + "/")
                : note.folder == folder
            guard inScope, browseScope != .pinned || note.isPinned else { return false }
            if !needle.isEmpty {
                guard lock.isUnlocked || !vault.isLocked(note: note) else { return false }
                return note.title.localizedCaseInsensitiveContains(needle)
                    || note.path.localizedCaseInsensitiveContains(needle)
                    || note.body.localizedCaseInsensitiveContains(needle)
            }
            return true
        }
        return sortOrder.ordered(candidates)
    }

    var body: some View {
        let listedNotes = notes
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title.lowercased())
                    .font(Theme.label())
                    .foregroundStyle(Theme.faintInk)
                Spacer()

                if selection.isActive {
                    selectionHeader(listedNotes)
                } else {
                    Button(action: createNote) {
                        Label("new note", systemImage: "square.and.pencil")
                            .font(Theme.label(.caption))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(Theme.accent.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                }

                if !selection.isActive, showsSubfolders || !selectable(listedNotes).isEmpty {
                    Menu {
                        if showsSubfolders {
                            Button {
                                newName = ""
                                showNewFolder = true
                            } label: { Label("new folder", systemImage: "folder.badge.plus") }
                            Button { showImporter = true } label: {
                                Label("import markdown…", systemImage: "square.and.arrow.down")
                            }
                            .disabled(isImporting)
                            Divider()
                        }
                        if !selectableNotes.isEmpty {
                            Button {
                                // Every note is inside a folder here: show
                                // them, or there'd be nothing to tap.
                                if selectable(listedNotes).isEmpty { browseScope = .all }
                                selection.begin()
                            } label: {
                                Label("select notes…", systemImage: "checkmark.circle")
                            }
                        }
                        if showsSubfolders, folder.isEmpty {
                            Divider()
                            Button { showTrash = true } label: {
                                Label("trash", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.faintInk)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                }
            }

            HStack {
                // A menu picker ignores the font, so its label is ours.
                Menu {
                    Picker("browse", selection: $browseScope) {
                        ForEach(NoteBrowseScope.allCases) { Text($0.label).tag($0) }
                    }
                } label: {
                    Label(browseScope.label, systemImage: "folder")
                        .font(Theme.label(.caption))
                        .frame(minHeight: 44)
                }
                .accessibilityLabel("browse. \(browseScope.label)")
                Spacer(minLength: 4)
                Menu {
                    Picker("sort notes", selection: $sortRaw) {
                        ForEach(NoteSortOrder.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                } label: {
                    Label(sortOrder.label, systemImage: "arrow.up.arrow.down")
                        .font(Theme.label(.caption))
                }
                .accessibilityLabel("sort notes. \(sortOrder.label)")
            }
            .font(Theme.label(.caption))
            Text("\(listedNotes.count) note\(listedNotes.count == 1 ? "" : "s") · pinned notes first")
                .font(Theme.label(.caption2)).foregroundStyle(Theme.faintInk)

            if isImporting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("reading markdown…")
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                }
            }

            if subfolders.isEmpty && listedNotes.isEmpty {
                Text(!query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? "no matching notes. try another search."
                     : browseScope == .pinned ? "pin a note to keep it within easy reach."
                     : "no notes here yet. start a note or import markdown.")
                    .font(Theme.label(.footnote))
                    .foregroundStyle(Theme.faintInk)
                    .padding(.vertical, 14)
            }

            LazyVStack(spacing: 0) {
                ForEach(subfolders, id: \.self) { sub in
                Button {
                    Haptics.tap()
                    navigator.push(.notes(sub))
                } label: {
                    rowLabel(symbol: "folder",
                             title: (sub as NSString).lastPathComponent,
                             detail: countLabel(for: sub),
                             isLocked: vault.isLocked(folder: sub))
                }
                .buttonStyle(.plain)
                .noteSharing(shareRequest(forFolder: sub))
                // Folders aren't part of a selection; they keep their
                // place so the list doesn't jump.
                .disabled(selection.isActive)
                .opacity(selection.isActive ? 0.4 : 1)
                .contextMenu {
                    if vault.isLocked(folder: sub) && !lock.isUnlocked {
                        Button {
                            navigator.push(.notes(sub))
                        } label: { Label("open to unlock", systemImage: "lock.open") }
                    } else {
                        Button {
                            renameText = (sub as NSString).lastPathComponent
                            renamingFolder = sub
                        } label: { Label("rename folder…", systemImage: "pencil") }
                        Button {
                            moving = .folder(sub)
                        } label: { Label("move to…", systemImage: "folder") }
                        lockToggle(forFolder: sub)
                        Button {
                            sharing = .folder(sub, unlocked: lock.isUnlocked)
                        } label: { Label("share as markdown", systemImage: "square.and.arrow.up") }
                        Button(role: .destructive) {
                            deleting = .folder(sub)
                        } label: { Label("delete folder", systemImage: "trash") }
                    }
                }
                Rectangle().fill(Theme.hairline).frame(height: 1)
                }

                ForEach(Array(listedNotes.enumerated()), id: \.element.id) { index, note in
                if selection.isActive {
                    selectionRow(note)
                } else {
                HStack(spacing: 0) {
                    Button {
                        Haptics.tap()
                        navigator.push(.note(note.path))
                    } label: {
                        rowLabel(symbol: note.isPinned ? "pin.fill" : "doc.text",
                                 title: note.title,
                                 detail: preview(of: note),
                                 isLocked: vault.isLocked(note: note),
                                 showsChevron: false)
                    }
                    .buttonStyle(.plain)

                    if !vault.isLocked(note: note) || lock.isUnlocked {
                        Button {
                            renaming = note
                            renameText = note.title
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.faintInk)
                                .frame(width: 42, height: 42)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("rename \(note.title)")
                    }
                }
                .contextMenu {
                    if vault.isLocked(note: note) && !lock.isUnlocked {
                        Button {
                            navigator.push(.note(note.path))
                        } label: { Label("open to unlock", systemImage: "lock.open") }
                    } else {
                        Button {
                            selection.begin(with: note.path)
                            Haptics.soft()
                        } label: { Label("select", systemImage: "checkmark.circle") }
                        Button {
                            vault.setPinned(!note.isPinned, note: note)
                        } label: { Label(note.isPinned ? "unpin note" : "pin note", systemImage: note.isPinned ? "pin.slash" : "pin") }
                        Button {
                            renaming = note
                            renameText = note.title
                        } label: { Label("rename", systemImage: "pencil") }
                        Button {
                            moving = .note(note)
                        } label: { Label("move to…", systemImage: "folder") }
                        lockToggle(forNote: note)
                        Button {
                            if !vault.indexRows.contains(where: { $0.destination == .note(note.path) }) {
                                vault.indexRows.append(IndexRow(title: note.title, destination: .note(note.path)))
                            }
                            Haptics.success()
                        } label: { Label("add to index", systemImage: "text.book.closed") }
                        Button(role: .destructive) {
                            deleting = .note(note)
                        } label: { Label("delete", systemImage: "trash") }
                    }
                }
                }
                if index < listedNotes.count - 1 {
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard()
        .alert("new folder", isPresented: $showNewFolder) {
            TextField("name", text: $newName)
            Button("cancel", role: .cancel) { newName = "" }
            Button("create") { createFolder() }
        }
        .alert("rename note", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("name", text: $renameText)
            Button("cancel", role: .cancel) { renaming = nil }
            Button("rename") { renameSelectedNote() }
        }
        .alert("rename folder", isPresented: Binding(
            get: { renamingFolder != nil },
            set: { if !$0 { renamingFolder = nil } }
        )) {
            TextField("name", text: $renameText)
            Button("cancel", role: .cancel) { renamingFolder = nil }
            Button("rename") { renameSelectedFolder() }
        }
        .alert("that folder name can't be used", isPresented: Binding(
            get: { folderRenameError != nil },
            set: { if !$0 { folderRenameError = nil } }
        )) {
            Button("ok", role: .cancel) {}
        } message: {
            Text(folderRenameError ?? "")
        }
        .sheet(item: $moving) { subject in
            MoveSheet(subject: subject)
        }
        .sheet(isPresented: $showTrash) {
            NoteTrashView()
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: markdownImportTypes,
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                isImporting = true
                Task {
                    let prepared = await Task.detached(priority: .userInitiated) {
                        MarkdownNoteImportScanner.prepare(from: urls)
                    }.value
                    let report = await vault.importNotesInBackground(prepared, into: folder)
                    isImporting = false
                    importMessage = report.message
                    if report.importedFiles > 0 { Haptics.success() }
                }
            case .failure(let error):
                importMessage = "couldn't import: \(error.localizedDescription)"
            }
        }
        .alert("markdown import", isPresented: Binding(
            get: { importMessage != nil },
            set: { if !$0 { importMessage = nil } }
        )) {
            Button("ok") { importMessage = nil }
        } message: {
            Text(importMessage ?? "")
        }
        .alert("that note name is already used", isPresented: Binding(
            get: { noteNameError != nil },
            set: { if !$0 { noteNameError = nil } }
        )) {
            Button("ok", role: .cancel) {}
        } message: {
            Text(noteNameError ?? "choose a different name so links and search stay unambiguous.")
        }
        .alert(item: $deleting) { target in
            Alert(
                title: Text(target.title),
                message: Text(target.message),
                primaryButton: .destructive(Text("delete")) {
                    switch target {
                    case .note(let note): vault.delete(note)
                    case .folder(let path): vault.deleteFolder(path)
                    }
                    Haptics.tap()
                },
                secondaryButton: .cancel()
            )
        }
    }

    /// `UTType.markdown` is only exposed by the newest SDKs. Building the
    /// types from their extensions keeps the same importer behavior on older
    /// supported OS releases.
    private var markdownImportTypes: [UTType] {
        var types: [UTType] = [.folder]
        for filenameExtension in ["md", "markdown"] {
            if let type = UTType(filenameExtension: filenameExtension) {
                types.append(type)
            }
        }
        return types
    }

    /// Selection reaches through every descendant folder. Locked notes stay
    /// visible in the browser, but cannot be mass-operated on through a shut
    /// lock boundary.
    private var selectableNotes: [NoteDoc] {
        vault.notes.filter { note in
            let isInScope = folder.isEmpty || note.path.hasPrefix(folder + "/")
            return isInScope && (!vault.isLocked(note: note) || lock.isUnlocked)
        }
    }

    private func selectable(_ listed: [NoteDoc]) -> [NoteDoc] {
        vault.visibleNotes(listed, unlocked: lock.isUnlocked)
    }

    /// "all" takes what's listed, so a search or a folder narrows it.
    private func selectionHeader(_ listed: [NoteDoc]) -> some View {
        let paths = selectable(listed).map(\.path)
        let hasAll = !paths.isEmpty && selection.paths.isSuperset(of: paths)
        return HStack(spacing: 4) {
            Button(hasAll ? "none" : "all") {
                if hasAll { selection.remove(paths) } else { selection.add(paths) }
                Haptics.soft()
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .foregroundStyle(Theme.ink)
            .disabled(paths.isEmpty)
            .accessibilityLabel(hasAll ? "select none" : "select all")
            Button("done") { selection.end() }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .foregroundStyle(Theme.accent)
        }
        .font(Theme.label(.caption))
        .buttonStyle(.plain)
    }

    /// Only the folder being shared answers, so the sheet points at its row.
    private func shareRequest(forFolder folder: String) -> Binding<NoteShareRequest?> {
        Binding {
            if case .folder(folder, _) = sharing { sharing } else { nil }
        } set: { sharing = $0 }
    }

    private func selectionRow(_ note: NoteDoc) -> some View {
        let isShut = vault.isLocked(note: note) && !lock.isUnlocked
        let isChosen = !isShut && selection.paths.contains(note.path)
        return Button {
            selection.toggle(note.path)
            Haptics.soft()
        } label: {
            rowLabel(symbol: isChosen ? "checkmark.circle.fill" : "circle",
                     symbolColor: isChosen ? Theme.accent : Theme.faintInk,
                     title: note.title,
                     detail: preview(of: note),
                     isLocked: vault.isLocked(note: note),
                     showsChevron: false)
        }
        .buttonStyle(.plain)
        .disabled(isShut)
        .opacity(isShut ? 0.4 : 1)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    /// Locking a note, from the list. Only offered once there's a way to
    /// unlock — otherwise it's a door with no key.
    @ViewBuilder
    private func lockToggle(forNote note: NoteDoc) -> some View {
        if canLock {
            if note.isLocked {
                Button {
                    vault.setLocked(false, note: note)
                    Haptics.tap()
                } label: { Label("unlock this note", systemImage: "lock.open") }
            } else if !vault.isLocked(note: note) {
                Button {
                    vault.setLocked(true, note: note)
                    Haptics.soft()
                } label: { Label("lock this note", systemImage: "lock") }
            }
        }
    }

    @ViewBuilder
    private func lockToggle(forFolder path: String) -> some View {
        if canLock {
            if vault.settings.lockedFolders.contains(path) {
                Button {
                    vault.setLocked(false, folder: path)
                    Haptics.tap()
                } label: { Label("unlock this folder", systemImage: "lock.open") }
            } else if !vault.isLocked(folder: path) {
                Button {
                    vault.setLocked(true, folder: path)
                    Haptics.soft()
                } label: { Label("lock this folder", systemImage: "lock") }
            }
        }
    }

    /// A dian passcode has to exist before a lock that needs one can be set.
    private var canLock: Bool {
        !vault.settings.notesLockMethod.needsStoredPasscode || lock.hasPasscode
    }

    /// Locked rows keep their title and place in the notebook. The lock mark
    /// replaces the old behavior of silently removing them from the list.
    private func rowLabel(symbol: String, symbolColor: Color = Theme.faintInk,
                          title: String, detail: String,
                          isLocked: Bool = false,
                          showsChevron: Bool = true) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(symbolColor)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.ink)
                if !detail.isEmpty {
                    Text(detail)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                        .lineLimit(2)
                }
            }

            Spacer()

            if isLocked {
                Image(systemName: "lock")
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.faintInk)
            }

            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.faintInk)
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func countLabel(for sub: String) -> String {
        let count = vault.notes.filter { $0.path.hasPrefix(sub + "/") }.count
        return count == 0 ? "empty" : "\(count) note\(count == 1 ? "" : "s")"
    }

    private func preview(of note: NoteDoc) -> String {
        if vault.isLocked(note: note) && !lock.isUnlocked { return "locked" }
        let line = note.previewText
        let location = note.folder.isEmpty ? "notes" : note.folder
        let date = note.modified.formatted(date: .abbreviated, time: .shortened).lowercased()
        return "\(location) · \(date)\n\(line.prefix(140))"
    }

    /// No name first: the note opens "untitled", on its title field.
    private func createNote() {
        vault.flush()
        let note = vault.createUntitledNote(in: folder)
        Haptics.success()
        navigator.push(.note(note.path))
    }

    /// A name another note has gets " (2)", as every other way of naming a
    /// note does, rather than being refused.
    private func renameSelectedNote() {
        guard let note = renaming else { return }
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        guard !trimmed.isEmpty else { return }
        vault.flush()
        if let newPath = vault.retitleNote(note.path, to: trimmed) {
            navigator.retargetNote(from: note.path, to: newPath)
            Haptics.success()
        } else if trimmed != note.title {
            noteNameError = "“\(trimmed)” couldn't be used as a file name here."
        }
    }

    private func renameSelectedFolder() {
        guard let path = renamingFolder else { return }
        renamingFolder = nil
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        guard !trimmed.isEmpty, trimmed != (path as NSString).lastPathComponent else { return }
        guard vault.renameFolder(path, to: trimmed) else {
            folderRenameError = "“\(trimmed)” is taken here, or isn't a usable folder name."
            return
        }
        Haptics.success()
    }

    private func createFolder() {
        let trimmed = newName.trimmingCharacters(in: .whitespaces)
        newName = ""
        guard !trimmed.isEmpty else { return }
        let safe = trimmed.replacingOccurrences(of: "/", with: "-")
        vault.createFolder(folder.isEmpty ? safe : "\(folder)/\(safe)")
        browseScope = .folders
        Haptics.success()
    }
}

// MARK: - Dian note trash

struct NoteTrashView: View {
    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var deleting: NoteDoc?
    @State private var confirmEmpty = false

    private var notes: [NoteDoc] {
        vault.trashedNotes.sorted {
            ($0.trashedAt ?? .distantPast) > ($1.trashedAt ?? .distantPast)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()
                if notes.isEmpty {
                    EmptyNote(text: "trash is empty.")
                } else {
                    List(notes) { note in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(note.title)
                                .font(.system(.body, design: .serif))
                                .foregroundStyle(Theme.ink)
                            Text(trashDetail(note))
                                .font(Theme.label(.caption2))
                                .foregroundStyle(Theme.faintInk)
                            HStack(spacing: 14) {
                                Button {
                                    vault.restore(note)
                                    Haptics.success()
                                } label: {
                                    Label("restore", systemImage: "arrow.uturn.backward")
                                }
                                Button(role: .destructive) {
                                    deleting = note
                                } label: {
                                    Label("delete now", systemImage: "trash.slash")
                                }
                            }
                            .font(Theme.label(.caption))
                            .buttonStyle(.borderless)
                        }
                        .padding(.vertical, 5)
                        .listRowBackground(Theme.paper)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle("trash")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("done") { dismiss() }
                }
                if !notes.isEmpty {
                    ToolbarItem(placement: .dianTrailing) {
                        Button("empty", role: .destructive) { confirmEmpty = true }
                    }
                }
            }
            .alert("delete this note now?", isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            )) {
                Button("cancel", role: .cancel) { deleting = nil }
                Button("delete permanently", role: .destructive) {
                    if let deleting { vault.permanentlyDelete(deleting) }
                    deleting = nil
                }
            } message: {
                Text("this cannot be undone.")
            }
            .alert("empty trash?", isPresented: $confirmEmpty) {
                Button("cancel", role: .cancel) {}
                Button("delete everything", role: .destructive) { vault.emptyNoteTrash() }
            } message: {
                Text("every note in trash will be permanently deleted.")
            }
        }
        .tint(Theme.accent)
        .dianMacSheetFrame(minWidth: 560, idealWidth: 680,
                           minHeight: 480, idealHeight: 640)
    }

    private func trashDetail(_ note: NoteDoc) -> String {
        let source = note.originalPath ?? note.title
        guard let date = note.trashedAt else { return source }
        let elapsed = Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0
        let remaining = max(0, 30 - elapsed)
        return "from \(source) · deletes in \(remaining) day\(remaining == 1 ? "" : "s")"
    }
}

// MARK: - Note editor

struct NoteEditorView: View {
    let path: String

    @Environment(VaultStore.self) private var vault
    @Environment(Navigator.self) private var navigator
    @Environment(NoteLockService.self) private var lock

    @Environment(\.scenePhase) private var scenePhase

    @State private var moving: MoveSheet.Subject?
    @State private var showDeleteConfirmation = false
    @State private var showLinks = false
    @State private var sharing: NoteShareRequest?
    /// The name as it's being written, apart from the body. It's given to
    /// the note when you leave it, make a new one, move it or background the
    /// app (`commitTitle`), never per keystroke: naming moves the file, and
    /// that would rebuild the screen under the keyboard.
    @State private var titleDraft = ""
    @State private var titleLoaded = false
    @FocusState private var titleFocused: Bool
    /// The note's tools (toolbar and folder line) folded away behind one
    /// button, remembered on this device.
    @State private var showsFind = false
    @State private var showsPreview = false
    @AppStorage("noteToolsCollapsed") private var toolsCollapsed = false
    @State private var showsOutline = false
    /// The copy button shows a tick for a moment after copying.
    @State private var justCopied = false
    @State private var findQuery = ""
    @State private var findRequest: EditorFindRequest?
    @State private var findStatus = NoteFind.Status.empty
    @State private var findCountTask: Task<Void, Never>?
    @FocusState private var findFocused: Bool

    private var note: NoteDoc? { vault.note(path: path) }

    var body: some View {
        NoteLockGate(subject: "this note", isLocked: vault.isLocked(notePath: path)) {
            editor
        }
        .navigationTitle(lockedTitle)
        .dianInlineTitle()
        .toolbar { toolbarContent }
        .keyboardDone()
        // Under the … menu, where the share sheet should point.
        .overlay(alignment: .topTrailing) {
            Color.clear.frame(width: 44, height: 1)
                .noteSharing($sharing)
                .allowsHitTesting(false)
        }
        .sheet(item: $moving) { subject in
            MoveSheet(subject: subject)
        }
        .sheet(isPresented: $showLinks) {
            NavigationStack {
                ZStack {
                    Theme.paper.ignoresSafeArea()
                    ScrollView {
                        if let note { linksCard(note).padding(20) }
                    }
                }
                .navigationTitle("links")
                .dianInlineTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("done") { showLinks = false }
                    }
                }
            }
            .dianMacSheetFrame()
        }
        .sheet(isPresented: $showsPreview) {
            NavigationStack {
                ScrollView {
                    if let note, !vault.isLocked(note: note) || lock.isUnlocked {
                        MarkdownRenderer(text: note.body, onWikiLink: { target in
                            showsPreview = false
                            openLink(target)
                        })
                        .textSelection(.enabled)
                        .padding(24)
                        .frame(maxWidth: 800)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
                .background(Theme.paper)
                .navigationTitle(note?.title ?? "reading view")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("done") { showsPreview = false } } }
            }.dianMacSheetFrame()
        }
        .sheet(isPresented: $showsOutline) {
            NavigationStack {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach((!vault.isLocked(notePath: path) || lock.isUnlocked) ? note?.outline ?? [] : []) { heading in
                            Button {
                                findRequest = EditorFindRequest(query: String(repeating: "#", count: heading.level) + " " + heading.title, line: heading.line)
                                showsOutline = false
                            } label: {
                                HStack {
                                    Text(heading.title).padding(.leading, CGFloat(heading.level - 1) * 12)
                                    Spacer()
                                    Image(systemName: "arrow.up.left").font(Theme.label(.caption2))
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            RowDivider()
                        }
                    }.padding(24)
                }
                .navigationTitle("outline")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("done") { showsOutline = false } } }
            }.dianMacSheetFrame()
        }
        .alert("delete note?", isPresented: $showDeleteConfirmation) {
            Button("cancel", role: .cancel) {}
            Button("delete", role: .destructive) {
                guard let note else { return }
                vault.delete(note)
                navigator.pop()
            }
        } message: {
            Text("this note will stay in trash for 30 days.")
        }
        .onAppear(perform: loadTitle)
        .onChange(of: path) { _, _ in
            // The same screen moved to the renamed note's path.
            titleLoaded = false
            loadTitle()
        }
        .onChange(of: note?.title) { _, _ in
            // Renamed somewhere else (the list, another pane): follow it,
            // unless you're writing the name here.
            guard !titleFocused else { return }
            titleLoaded = false
            loadTitle()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { commitTitle() }
        }
        // Leaving gives the note the name in its title field, then deletes it
        // if it's still "untitled" and empty.
        .onDisappear {
            let current = commitTitle()
            settle(current)
        }
    }

    private func settle(_ notePath: String) {
        if vault.settleUntitledNote(notePath) == .deleted {
            navigator.forgetNote(notePath)
        }
    }

    /// An untitled note shows an empty field (its placeholder says "title")
    /// and takes the keyboard there when it's new.
    private func loadTitle() {
        guard !titleLoaded, let note else { return }
        titleLoaded = true
        let untitled = NoteNaming.isUntitled(note.title)
        titleDraft = untitled ? "" : note.title
        if untitled, note.body.isEmpty, !vault.isLocked(note: note) || lock.isUnlocked {
            DispatchQueue.main.async { titleFocused = true }
        }
        if navigator.pendingNoteMove == path {
            navigator.pendingNoteMove = nil
            moving = .note(note)
        }
    }

    /// Gives the note the name written in its field: numbered "(2)" if
    /// another note has it, the file and links following (`retitleNote`).
    /// An empty field leaves the name as it was. Returns the note's path
    /// afterwards.
    @discardableResult
    private func commitTitle() -> String {
        guard titleLoaded, let current = vault.note(path: path) else { return path }
        let wanted = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else {
            if !NoteNaming.isUntitled(current.title) { titleDraft = current.title }
            return path
        }
        guard wanted != current.title,
              let newPath = vault.retitleNote(path, to: wanted) else { return path }
        titleDraft = vault.note(path: newPath)?.title ?? wanted
        navigator.retargetNote(from: path, to: newPath)
        return newPath
    }

    private var lockedTitle: String {
        let draft = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty { return draft }
        return note?.title ?? "note"
    }

    private var editor: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()

            if let note {
                VStack(alignment: .leading, spacing: 10) {
                    if !toolsCollapsed {
                        Button {
                            vault.flush()
                            navigator.tab = .notes
                            navigator.notesPath = note.folder.isEmpty ? [] : [.notes(note.folder)]
                        } label: {
                            Label(note.folder.isEmpty ? "notes" : "notes / " + note.folder, systemImage: "folder")
                                .font(Theme.label(.caption)).foregroundStyle(Theme.faintInk)
                        }
                        .buttonStyle(.plain)
                        .transition(.opacity)
                    }
                    if showsFind { findBar }
                    titleField
                    BufferedNoteBodyEditor(
                    path: path,
                    title: note.title,
                    initialBody: note.body,
                    placeholder: "start writing… use [[double brackets]] to link another note.",
                    startsFocused: note.body.isEmpty && !NoteNaming.isUntitled(note.title),
                    minHeight: 0,
                    findRequest: findRequest,
                    onFindResult: { findStatus = $0 },
                    onWikiLink: openLink,
                    onCommit: saveBody
                )
                .id(path)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .frame(maxWidth: 900, maxHeight: .infinity, alignment: .top)
            } else {
                EmptyNote(text: "this note is gone.")
            }
            if toolsCollapsed {
                // ⌘F still opens Find while its button is folded away.
                Button(action: toggleFind) { EmptyView() }
                    .keyboardShortcut("f", modifiers: .command)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The name, written apart from the body. Return goes on to the body.
    private var titleField: some View {
        TextField("title", text: $titleDraft)
            .textFieldStyle(.plain)
            .font(.system(.title2, design: .serif).weight(.semibold))
            .foregroundStyle(Theme.ink)
            .focused($titleFocused)
            .submitLabel(.next)
            .onSubmit {
                titleFocused = false
                findRequest = EditorFindRequest(query: "", direction: .fromCursor,
                                                focusesEditor: true)
            }
            .accessibilityLabel("note title")
    }

    private func toggleFind() {
        if showsFind {
            closeFind()
        } else {
            showsFind = true
            findFocused = true
            countFind(findQuery)
        }
    }

    /// One row (spec §5.3): the field, "3 of 12", previous, next, close.
    /// Return and ⌘G go forward, ⇧Return and ⇧⌘G back, while the bar is open.
    private var findBar: some View {
        HStack(spacing: 4) {
            TextField("find in this note", text: $findQuery)
                .textFieldStyle(.plain)
                .focused($findFocused)
                .onSubmit { stepFind(.next) }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    stepFind(.previous)
                    return .handled
                }
                .onChange(of: findQuery) { _, query in countFind(query) }
            Text(NoteFind.counter(query: findQuery, index: findStatus.index, count: findStatus.count))
                .font(Theme.label(.caption))
                .monospacedDigit()
                .foregroundStyle(Theme.faintInk)
                .lineLimit(1)
                .fixedSize()
            findButton("chevron.up", label: "previous match") { stepFind(.previous) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            findButton("chevron.down", label: "next match") { stepFind(.next) }
                .keyboardShortcut("g", modifiers: .command)
            Button(action: closeFind) {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.faintInk)
            .accessibilityLabel("close find")
        }
        .font(Theme.label(.subheadline))
    }

    private func findButton(_ symbol: String, label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(findStatus.count == 0 ? Theme.faintInk : Theme.accent)
        .disabled(findStatus.count == 0)
        .accessibilityLabel(label)
    }

    /// A step selects the match. From the find field (Return, ⇧Return, a
    /// chevron or ⌘G while typing) the keyboard stays there, so Return steps
    /// again instead of replacing the match in the note.
    private func stepFind(_ direction: NoteFind.Direction) {
        guard !findQuery.isEmpty else { return }
        findCountTask?.cancel()
        findRequest = EditorFindRequest(query: findQuery, direction: direction,
                                        focusesEditor: !findFocused)
    }

    /// × closes the bar and keeps the selection; with a match chosen, the
    /// note takes the keyboard there, so you land on what you found.
    private func closeFind() {
        findCountTask?.cancel()
        let landsOnMatch = findStatus.index != nil
        showsFind = false
        findStatus = .empty
        findRequest = EditorFindRequest(query: "", direction: .fromCursor,
                                        focusesEditor: landsOnMatch)
    }

    /// Recounted as you type, 150 ms after the last keystroke, on the
    /// editor's live text. It points at the first match after the cursor;
    /// Return selects it.
    private func countFind(_ query: String) {
        findCountTask?.cancel()
        guard !query.isEmpty else {
            findStatus = .empty
            return
        }
        findCountTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            findRequest = EditorFindRequest(query: query, direction: .fromCursor,
                                            focusesEditor: false)
        }
    }

    /// Every one of these acts on the note's contents or its name, so none of
    /// them is offered while the note is shut. The fold, three buttons and
    /// the menu are all an iPhone's bar holds (owner, 12 December 2026): with
    /// a sixth, iOS folds the last ones into its own overflow, which hid Copy
    /// and put this menu a second tap away. Everything else lives in the menu.
    /// An upright iPad has its tabs in the same row and room for only four, so
    /// there the fold sits beside the back button.
    /// They're labels, not bare images: a narrow iPad window still overflows,
    /// and the system leaves out of its menu any button that has no name.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if let note, !vault.isLocked(note: note) || lock.isUnlocked {
            ToolbarItem(placement: .noteFold) {
                Button {
                    withAnimation(.snappy(duration: 0.25)) { toolsCollapsed.toggle() }
                    Haptics.tap()
                } label: {
                    Label(toolsCollapsed ? "show note tools" : "hide note tools",
                          systemImage: toolsCollapsed ? "chevron.left.circle" : "chevron.right.circle")
                }
                .help(toolsCollapsed ? "show note tools" : "hide note tools")
            }
        }
        if let note, !toolsCollapsed, !vault.isLocked(note: note) || lock.isUnlocked {
            ToolbarItem(placement: .dianTrailing) {
                Button(action: toggleFind) { Label("find in note", systemImage: "magnifyingglass") }
                    .keyboardShortcut("f", modifiers: .command)
            }
            ToolbarItem(placement: .dianTrailing) {
                Button(action: createSiblingNote) {
                    Label("new note in this folder", systemImage: "square.and.pencil")
                }
                .tint(Theme.accent)
            }
            ToolbarItem(placement: .dianTrailing) {
                Button(action: copyNote) {
                    Label("copy title and text", systemImage: justCopied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                .help("copy title and text")
            }

            ToolbarItem(placement: .noteMenu) {
                Menu {
                    Button { vault.flush(); showsOutline = true } label: {
                        Label(note.outline.isEmpty ? "outline: no headings yet" : "outline",
                              systemImage: "list.bullet.indent")
                    }
                    .disabled(note.outline.isEmpty)
                    Button { vault.flush(); showsPreview = true } label: {
                        Label("reading view", systemImage: "eyeglasses")
                    }
                    Button { sharing = .notes([path]) } label: {
                        Label("share as markdown", systemImage: "square.and.arrow.up")
                    }
                    if linkCount(for: note) > 0 {
                        Button {
                            showLinks = true
                        } label: {
                            Label("links & backlinks", systemImage: "link")
                        }
                    }
                    Divider()
                    Button { vault.setPinned(!note.isPinned, note: note) } label: {
                        Label(note.isPinned ? "unpin note" : "pin note", systemImage: note.isPinned ? "pin.slash" : "pin")
                    }
                    Button {
                        vault.flush()
                        let current = commitTitle()
                        if current == path {
                            if let live = vault.note(path: path) { moving = .note(live) }
                        } else {
                            // Naming it moved the file; the editor comes
                            // back on the new path and opens the sheet there.
                            navigator.pendingNoteMove = current
                        }
                    } label: { Label("move to…", systemImage: "folder") }
                    if canLock {
                        if note.isLocked {
                            Button {
                                vault.flush()
                                guard let current = vault.note(path: path) else { return }
                                vault.setLocked(false, note: current)
                                Haptics.tap()
                            } label: { Label("unlock this note", systemImage: "lock.open") }
                        } else if !vault.isLocked(note: note) {
                            Button {
                                vault.flush()
                                guard let current = vault.note(path: path) else { return }
                                vault.setLocked(true, note: current)
                                Haptics.soft()
                            } label: { Label("lock this note", systemImage: "lock") }
                        }
                    }
                    Button {
                        if !vault.indexRows.contains(where: { $0.destination == .note(note.path) }) {
                            vault.indexRows.append(IndexRow(title: note.title, destination: .note(note.path)))
                        }
                        Haptics.success()
                    } label: { Label("add to index", systemImage: "text.book.closed") }
                    Divider()
                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: { Label("delete", systemImage: "trash") }
                } label: {
                    Label("more", systemImage: "ellipsis.circle")
                }
                .tint(Theme.accent)
            }
        }
    }

    /// Quick export: the title, then the body, as plain text on the clipboard.
    /// Hidden with the rest of the toolbar while the note is shut.
    private func copyNote() {
        vault.flush()
        guard let current = vault.note(path: path) else { return }
        let draft = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = draft.isEmpty && NoteNaming.isUntitled(current.title) ? "" : (draft.isEmpty ? current.title : draft)
        Pasteboard.copy(title.isEmpty
            ? current.body
            : NoteNaming.clipboardText(title: title, body: current.body))
        Haptics.success()
        AccessibilityNotification.Announcement("copied").post()
        justCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            justCopied = false
        }
    }

    private var canLock: Bool {
        !vault.settings.notesLockMethod.needsStoredPasscode || lock.hasPasscode
    }

    private func linkCount(for note: NoteDoc) -> Int {
        note.outboundLinks.compactMap { vault.resolveLink($0) }.count
            + vault.backlinks(to: note).count
    }

    /// Follow a [[link]] — creating the note if it doesn't exist yet, which is
    /// how a wiki is supposed to work.
    private func openLink(_ target: String) {
        vault.flush()
        if let existing = vault.resolveLink(target) {
            navigator.push(.note(existing.path))
            return
        }
        let folder = note?.folder ?? ""
        let newPath = folder.isEmpty ? target : "\(folder)/\(target)"
        vault.save(NoteDoc(path: newPath, title: target))
        Haptics.success()
        navigator.push(.note(newPath))
    }

    private func saveBody(_ body: String) {
        guard var current = vault.note(path: path), current.body != body else { return }
        current.body = body
        vault.save(current)
    }

    /// A new untitled note beside this one, opened at once. This one is given
    /// its title and settled first (it's the one you're leaving), and the
    /// live draft is committed on the way.
    private func createSiblingNote() {
        let folder = note?.folder ?? (path as NSString).deletingLastPathComponent
        vault.flush()
        settle(commitTitle())
        let sibling = vault.createUntitledNote(in: folder)
        Haptics.success()
        navigator.push(.note(sibling.path))
    }

    /// Links are a side door into a note's title, so locked ones are left out
    /// of both lists until the notes are open.
    @ViewBuilder
    private func linksCard(_ note: NoteDoc) -> some View {
        let outbound = vault.visibleNotes(note.outboundLinks.compactMap { vault.resolveLink($0) },
                                          unlocked: lock.isUnlocked)
        let inbound = vault.visibleNotes(vault.backlinks(to: note), unlocked: lock.isUnlocked)

        if !outbound.isEmpty || !inbound.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if !outbound.isEmpty {
                    linkGroup("links out", notes: outbound, symbol: "arrow.up.right")
                }
                if !inbound.isEmpty {
                    linkGroup("linked from", notes: inbound, symbol: "arrow.down.left")
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperCard()
        }
    }

    private func linkGroup(_ title: String, notes: [NoteDoc], symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(Theme.label(.caption2))
                .foregroundStyle(Theme.faintInk)
            ForEach(notes) { linked in
                Button {
                    Haptics.tap()
                    navigator.push(.note(linked.path))
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: symbol)
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.faintInk)
                        Text(linked.title)
                            .font(.system(.subheadline, design: .serif))
                            .foregroundStyle(Theme.accent)
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Keeps keyboard-speed edits out of the observable vault. Updating the
/// shared notes array for every character made every live notes screen and
/// backlink calculation refresh, which becomes very visible after importing a
/// few hundred Markdown files.
private struct BufferedNoteBodyEditor: View {
    let path: String
    let title: String
    let initialBody: String
    let placeholder: String
    let startsFocused: Bool
    let minHeight: CGFloat
    var findRequest: EditorFindRequest?
    var onFindResult: ((NoteFind.Status) -> Void)?
    var onWikiLink: ((String) -> Void)?
    let onCommit: (String) -> Void

    @Environment(VaultStore.self) private var vault
    @Environment(\.scenePhase) private var scenePhase

    @State private var draft: String
    @State private var isDirty = false
    @State private var isApplyingExternalBody = false
    @State private var saveTask: Task<Void, Never>?
    @State private var flusherID = UUID()

    init(path: String,
         title: String,
         initialBody: String,
         placeholder: String,
         startsFocused: Bool,
         minHeight: CGFloat,
         findRequest: EditorFindRequest? = nil,
         onFindResult: ((NoteFind.Status) -> Void)? = nil,
         onWikiLink: ((String) -> Void)?,
         onCommit: @escaping (String) -> Void) {
        self.path = path
        self.title = title
        self.initialBody = initialBody
        self.placeholder = placeholder
        self.startsFocused = startsFocused
        self.minHeight = minHeight
        self.findRequest = findRequest
        self.onFindResult = onFindResult
        self.onWikiLink = onWikiLink
        self.onCommit = onCommit
        _draft = State(initialValue: initialBody)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
        MarkdownSection(
            title: title,
            text: $draft,
            placeholder: placeholder,
            minHeight: minHeight,
            showsTitle: false,
            onWikiLink: onWikiLink,
            persistentEditor: true,
            startsFocused: startsFocused,
            fillsAvailableSpace: true,
            usesCard: false,
            autoPairsEnabled: false,
            findRequest: findRequest,
            onFindResult: onFindResult
        )
        HStack {
            Text("\(initialBody.wordCount) words")
            Spacer()
            Text(isDirty ? "saving…" : "autosave on")
        }
        .font(Theme.label(.caption2)).foregroundStyle(Theme.faintInk)
        }
        .onAppear {
            vault.registerEditorDraftFlusher(
                id: flusherID,
                relativePath: PageRef.note(path).relativePath,
                commitDraft
            )
        }
        .onDisappear {
            saveTask?.cancel()
            commitDraft()
            vault.unregisterEditorDraftFlusher(id: flusherID)
        }
        .onChange(of: draft) { _, _ in
            guard !isApplyingExternalBody else { return }
            isDirty = true
            scheduleCommit()
        }
        .onChange(of: initialBody) { _, newBody in
            guard !isDirty, newBody != draft else { return }
            isApplyingExternalBody = true
            draft = newBody
            DispatchQueue.main.async { isApplyingExternalBody = false }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { commitDraft() }
        }
    }

    private func scheduleCommit() {
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            commitDraft()
        }
    }

    private func commitDraft() {
        guard isDirty else { return }
        isDirty = false
        onCommit(draft)
    }
}
