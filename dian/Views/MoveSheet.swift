//
//  MoveSheet.swift
//  dian
//
//  Moving notes and folders around: one sheet for a note, a set of notes, or
//  a folder (UX Phase 6, spec §5.4).
//
//  No transcription here, deliberately. Migrating a task asks you to rewrite it
//  because the question is "is this still worth my time" — but dragging a note
//  into a folder isn't a commitment, it's shelving. Friction there would buy
//  nothing.
//

import SwiftUI

struct MoveSheet: View {
    enum Subject: Identifiable {
        case note(NoteDoc)
        case notes([NoteDoc])
        case folder(String)

        var id: String {
            switch self {
            case .note(let note):   return "note-" + note.path
            case .notes(let notes): return "notes-" + notes.map(\.path).sorted().joined(separator: "|")
            case .folder(let path): return "folder-" + path
            }
        }

        /// "Renew passport", "3 notes", "folder · Recipes".
        var name: String {
            switch self {
            case .note(let note):   return note.title
            case .notes(let notes): return NoteMoveSummary.subjectTitle(notes: notes)
            case .folder(let path): return NoteMoveSummary.folderTitle(path)
            }
        }

        /// The folder name alone, for the folder-clash message.
        var folderName: String {
            if case .folder(let path) = self { return (path as NSString).lastPathComponent }
            return name
        }

        var symbol: String {
            switch self {
            case .note:   return "doc.text"
            case .notes:  return "doc.on.doc"
            case .folder: return "folder"
            }
        }

        /// The path to exclude from targets — you can't move a folder into itself.
        var excludedPath: String {
            switch self {
            case .note, .notes:     return ""
            case .folder(let path): return path
            }
        }

        /// Every folder the subject is in now (several for a mixed set).
        var currentFolders: Set<String> {
            switch self {
            case .note(let note):   return [note.folder]
            case .notes(let notes): return Set(notes.map(\.folder))
            case .folder(let path): return [(path as NSString).deletingLastPathComponent]
            }
        }
    }

    let subject: Subject
    /// Called once the move is done (a set's selection clears).
    var onMoved: (() -> Void)? = nil

    @Environment(VaultStore.self) private var vault
    @Environment(\.dismiss) private var dismiss

    @State private var browserFolder = ""
    @State private var newFolderName = ""
    @State private var showNewFolder = false
    @State private var moveError: String?
    @State private var partial: (title: String, message: String)?

    private var childFolders: [String] {
        let excluded = subject.excludedPath
        return vault.subfolders(of: browserFolder).filter {
            excluded.isEmpty || ($0 != excluded && !$0.hasPrefix(excluded + "/"))
        }
    }

    private var isAlreadyHere: Bool {
        NoteMoveSummary.isAlreadyIn(browserFolder, folders: subject.currentFolders)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.paper.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header

                        SectionBlock(title: browserFolder.isEmpty ? "notes" : browserFolder) {
                            VStack(spacing: 0) {
                                if !browserFolder.isEmpty {
                                    Button {
                                        browserFolder = (browserFolder as NSString).deletingLastPathComponent
                                        Haptics.tap()
                                    } label: {
                                        folderRow(symbol: "arrow.up", title: "up one folder",
                                                  detail: parentLabel)
                                    }
                                    .buttonStyle(.plain)
                                    RowDivider()
                                }

                                Button(action: move) {
                                    Label(isAlreadyHere ? "already here" : "move here",
                                          systemImage: "scope")
                                        .font(Theme.label(.caption))
                                        .foregroundStyle(isAlreadyHere ? Theme.faintInk : Theme.accent)
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(isAlreadyHere)

                                ForEach(childFolders, id: \.self) { folder in
                                    RowDivider()
                                    Button {
                                        browserFolder = folder
                                        Haptics.tap()
                                    } label: {
                                        folderRow(symbol: "folder", title: (folder as NSString).lastPathComponent,
                                                  detail: "open folder")
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Button {
                            Haptics.tap()
                            showNewFolder = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "folder.badge.plus")
                                Text("new folder")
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
                    .padding(18)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("move")
            .dianInlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("move") { move() }
                        .disabled(isAlreadyHere)
                        .fontWeight(.semibold)
                }
            }
            .alert("new folder", isPresented: $showNewFolder) {
                TextField("name", text: $newFolderName)
                Button("cancel", role: .cancel) { newFolderName = "" }
                Button("create") { createFolder() }
            }
            .alert("nothing was moved", isPresented: Binding(
                get: { moveError != nil },
                set: { if !$0 { moveError = nil } }
            )) {
                Button("ok", role: .cancel) {}
            } message: {
                Text(moveError ?? "")
            }
            .alert(partial?.title ?? "", isPresented: Binding(
                get: { partial != nil },
                set: { if !$0 { finishPartialMove() } }
            )) {
                Button("ok", role: .cancel) {}
            } message: {
                Text(partial?.message ?? "")
            }
        }
        .tint(Theme.accent)
        .keyboardDone()
        .dianMacSheetFrame()
        .onAppear { browserFolder = NoteMoveSummary.startFolder(folders: subject.currentFolders) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: subject.symbol)
                .font(.system(size: 15))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(subject.name)
                    .font(.system(.title3, design: .serif))
                    .foregroundStyle(Theme.ink)
                Text(NoteMoveSummary.location(folders: subject.currentFolders))
                    .font(Theme.label(.caption2))
                    .foregroundStyle(Theme.faintInk)
            }
            Spacer()
        }
    }

    private var parentLabel: String {
        let parent = (browserFolder as NSString).deletingLastPathComponent
        return parent.isEmpty ? "notes" : parent
    }

    private func folderRow(symbol: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(Theme.faintInk)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(.body, design: .serif)).foregroundStyle(Theme.ink)
                Text(detail).font(Theme.label(.caption2)).foregroundStyle(Theme.faintInk)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.faintInk)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func createFolder() {
        let trimmed = newFolderName.trimmingCharacters(in: .whitespaces)
        newFolderName = ""
        guard !trimmed.isEmpty else { return }
        let safe = trimmed.replacingOccurrences(of: "/", with: "-")
        let base = browserFolder
        let path = base.isEmpty ? safe : "\(base)/\(safe)"
        vault.createFolder(path)
        browserFolder = path
        Haptics.success()
    }

    private func move() {
        switch subject {
        case .note(let note):
            guard vault.move(note, toFolder: browserFolder) else {
                moveError = "the disk refused the move. the note is where it was."
                return
            }
        case .notes(let notes):
            let outcomes = vault.moveNotes(notes, toFolder: browserFolder)
            if let alert = NoteMoveSummary.alert(for: outcomes) {
                if outcomes.contains(where: \.succeeded) {
                    // Some moved: say which didn't, then close.
                    Haptics.tap()
                    partial = alert
                } else {
                    moveError = alert.message
                }
                return
            }
        case .folder(let path):
            guard vault.moveFolder(path, into: browserFolder) else {
                moveError = "this folder already has one called “\(subject.folderName)” (in any capitals), or the disk refused the move."
                return
            }
        }
        Haptics.success()
        onMoved?()
        dismiss()
    }

    private func finishPartialMove() {
        partial = nil
        onMoved?()
        dismiss()
    }
}
