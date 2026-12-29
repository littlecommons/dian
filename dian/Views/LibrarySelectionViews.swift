//
//  LibrarySelectionViews.swift
//  dian
//
//  Searchable selectors for collections that can grow far beyond the size of
//  a Picker menu. Notes retain their folder shape instead of becoming one
//  enormous alphabetic list.
//

import SwiftUI

struct SearchableSelectionOption: Identifiable, Hashable {
    let id: String
    let title: String
    var subtitle: String? = nil
}

struct SearchableSelectionField: View {
    let label: String
    @Binding var selection: String?
    let options: [SearchableSelectionOption]
    var emptyLabel = "choose…"
    var searchPrompt = "search"
    var allowsNone = true

    @State private var isPresented = false

    private var selectedOption: SearchableSelectionOption? {
        options.first { $0.id == selection }
    }

    var body: some View {
        Button { isPresented = true } label: {
            SelectionFieldLabel(
                label: label,
                value: selectedOption?.title ?? emptyLabel,
                detail: selectedOption?.subtitle
            )
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isPresented) {
            SearchableSelectionSheet(
                title: "choose \(label.lowercased())",
                selection: $selection,
                options: options,
                emptyLabel: emptyLabel,
                searchPrompt: searchPrompt,
                allowsNone: allowsNone
            )
        }
    }
}

/// A project is a relationship, not a place an entry has to live. Keeping the
/// picker in one component gives Quick Catch, migration and entry editing the
/// same searchable behaviour even with a very large project library.
struct ProjectSelectionField: View {
    let label: String
    @Binding var selection: String?
    let projects: [LongTask]
    var emptyLabel = "no project"

    private var options: [SearchableSelectionOption] {
        projects
            .filter { !$0.isArchived }
            .map {
                SearchableSelectionOption(
                    id: $0.id,
                    title: $0.title,
                    subtitle: $0.spanLabel
                )
            }
    }

    var body: some View {
        SearchableSelectionField(
            label: label,
            selection: $selection,
            options: options,
            emptyLabel: emptyLabel,
            searchPrompt: "search projects"
        )
    }
}

private struct SearchableSelectionSheet: View {
    let title: String
    @Binding var selection: String?
    let options: [SearchableSelectionOption]
    let emptyLabel: String
    let searchPrompt: String
    let allowsNone: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filteredOptions: [SearchableSelectionOption] {
        let sorted = options.sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return sorted }
        return sorted.filter {
            $0.title.localizedCaseInsensitiveContains(needle)
                || ($0.subtitle?.localizedCaseInsensitiveContains(needle) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if allowsNone && query.isEmpty {
                    selectionRow(id: nil, title: emptyLabel, subtitle: nil)
                }

                ForEach(filteredOptions) { option in
                    selectionRow(id: option.id, title: option.title, subtitle: option.subtitle)
                }

                if filteredOptions.isEmpty && !(allowsNone && query.isEmpty) {
                    EmptyHint(text: "nothing matches that search")
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(title)
            .dianInlineTitle()
            .searchable(text: $query, prompt: searchPrompt)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") { dismiss() }
                }
            }
        }
        .tint(Theme.accent)
    }

    private func selectionRow(id: String?, title: String, subtitle: String?) -> some View {
        Button {
            selection = id
            dismiss()
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.ink)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Theme.label(.caption2))
                            .foregroundStyle(Theme.faintInk)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                if selection == id {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Theme.accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct NoteLibrarySelectionField: View {
    let label: String
    @Binding var selection: String?
    let notes: [NoteDoc]
    var emptyLabel = "choose a note…"
    var unavailableSelectionLabel = "unavailable note"
    var allowsNone = true

    @State private var isPresented = false

    private var selectedNote: NoteDoc? {
        notes.first { $0.path == selection }
    }

    private var selectedTitle: String {
        if let selectedNote { return selectedNote.title }
        return selection == nil ? emptyLabel : unavailableSelectionLabel
    }

    private var selectedDetail: String? {
        guard let selectedNote, !selectedNote.folder.isEmpty else { return nil }
        return selectedNote.folder
    }

    var body: some View {
        Button { isPresented = true } label: {
            SelectionFieldLabel(label: label, value: selectedTitle, detail: selectedDetail)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isPresented) {
            NoteLibraryPickerSheet(
                selection: $selection,
                notes: notes,
                emptyLabel: emptyLabel,
                allowsNone: allowsNone
            )
        }
    }
}

struct NoteFolderSelectionField: View {
    let label: String
    @Binding var selection: String
    let folders: [String]

    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            SelectionFieldLabel(
                label: label,
                value: selection.isEmpty ? "all notes" : folderName(selection),
                detail: selection.isEmpty ? nil : parentFolder(selection)
            )
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isPresented) {
            NoteFolderPickerSheet(selection: $selection, folders: folders)
        }
    }
}

private struct SelectionFieldLabel: View {
    let label: String
    let value: String
    let detail: String?

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 1) {
                Text(value)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(Theme.label(.caption2))
                        .foregroundStyle(Theme.faintInk)
                        .lineLimit(1)
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.faintInk)
        }
        .contentShape(Rectangle())
    }
}

private struct NoteLibraryPickerSheet: View {
    @Binding var selection: String?
    let notes: [NoteDoc]
    let emptyLabel: String
    let allowsNone: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var folders: [String] {
        noteFolderTree(notes.map(\.folder).filter { !$0.isEmpty })
    }

    var body: some View {
        NavigationStack {
            NoteLibraryFolderList(
                folder: "",
                selection: $selection,
                notes: notes,
                folders: folders,
                query: $query,
                emptyLabel: emptyLabel,
                allowsNone: allowsNone,
                dismiss: { dismiss() }
            )
            .navigationDestination(for: NoteFolderRoute.self) { route in
                NoteLibraryFolderList(
                    folder: route.path,
                    selection: $selection,
                    notes: notes,
                    folders: folders,
                    query: $query,
                    emptyLabel: emptyLabel,
                    allowsNone: false,
                    dismiss: { dismiss() }
                )
            }
        }
        .searchable(text: $query, prompt: "search titles or folders")
        .tint(Theme.accent)
    }
}

private struct NoteFolderRoute: Hashable {
    let path: String
}

private struct NoteLibraryFolderList: View {
    let folder: String
    @Binding var selection: String?
    let notes: [NoteDoc]
    let folders: [String]
    @Binding var query: String
    let emptyLabel: String
    let allowsNone: Bool
    let dismiss: () -> Void

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var visibleNotes: [NoteDoc] {
        let candidates: [NoteDoc]
        if isSearching {
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            candidates = notes.filter {
                $0.title.localizedCaseInsensitiveContains(needle)
                    || $0.path.localizedCaseInsensitiveContains(needle)
            }
        } else {
            candidates = notes.filter { $0.folder == folder }
        }
        return candidates.sorted(by: NoteDoc.naturalOrder)
    }

    private var childFolders: [String] {
        guard !isSearching else { return [] }
        return immediateChildFolders(of: folder, in: folders)
    }

    var body: some View {
        List {
            if allowsNone && !isSearching {
                Button {
                    selection = nil
                    dismiss()
                } label: {
                    Label(emptyLabel, systemImage: "xmark.circle")
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.ink)
                }
            }

            if !childFolders.isEmpty {
                Section("folders") {
                    ForEach(childFolders, id: \.self) { child in
                        NavigationLink(value: NoteFolderRoute(path: child)) {
                            Label(folderName(child), systemImage: "folder")
                                .font(.system(.body, design: .serif))
                                .foregroundStyle(Theme.ink)
                        }
                    }
                }
            }

            if !visibleNotes.isEmpty {
                Section(isSearching ? "results" : "notes") {
                    ForEach(visibleNotes) { note in
                        Button {
                            selection = note.path
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "doc.text")
                                    .foregroundStyle(Theme.faintInk)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(note.title)
                                        .font(.system(.body, design: .serif))
                                        .foregroundStyle(Theme.ink)
                                    if isSearching && !note.folder.isEmpty {
                                        Text(note.folder)
                                            .font(Theme.label(.caption2))
                                            .foregroundStyle(Theme.faintInk)
                                    }
                                }
                                Spacer(minLength: 8)
                                if selection == note.path {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Theme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if childFolders.isEmpty && visibleNotes.isEmpty {
                EmptyHint(text: isSearching ? "no notes match that search" : "no notes here")
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(isSearching || folder.isEmpty ? "choose a note" : folderName(folder))
        .dianInlineTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("cancel") { dismiss() }
            }
        }
    }
}

private struct NoteFolderPickerSheet: View {
    @Binding var selection: String
    let folders: [String]

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var completeFolders: [String] { noteFolderTree(folders) }

    var body: some View {
        NavigationStack {
            NoteFolderList(
                folder: "",
                selection: $selection,
                folders: completeFolders,
                query: $query,
                dismiss: { dismiss() }
            )
            .navigationDestination(for: NoteFolderRoute.self) { route in
                NoteFolderList(
                    folder: route.path,
                    selection: $selection,
                    folders: completeFolders,
                    query: $query,
                    dismiss: { dismiss() }
                )
            }
        }
        .searchable(text: $query, prompt: "search folders")
        .tint(Theme.accent)
    }
}

private struct NoteFolderList: View {
    let folder: String
    @Binding var selection: String
    let folders: [String]
    @Binding var query: String
    let dismiss: () -> Void

    private var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var displayedFolders: [String] {
        if isSearching {
            let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            return folders.filter { $0.localizedCaseInsensitiveContains(needle) }
        }
        return immediateChildFolders(of: folder, in: folders)
    }

    var body: some View {
        List {
            if !isSearching {
                Button {
                    selection = folder
                    dismiss()
                } label: {
                    HStack {
                        Label(folder.isEmpty ? "all notes" : "choose this folder",
                              systemImage: folder.isEmpty ? "tray.full" : "folder.badge.checkmark")
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Theme.ink)
                        Spacer()
                        if selection == folder {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            ForEach(displayedFolders, id: \.self) { candidate in
                if isSearching {
                    Button {
                        selection = candidate
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Label(folderName(candidate), systemImage: "folder")
                                    .font(.system(.body, design: .serif))
                                    .foregroundStyle(Theme.ink)
                                let parent = parentFolder(candidate)
                                if !parent.isEmpty {
                                    Text(parent)
                                        .font(Theme.label(.caption2))
                                        .foregroundStyle(Theme.faintInk)
                                }
                            }
                            Spacer()
                            if selection == candidate {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    NavigationLink(value: NoteFolderRoute(path: candidate)) {
                        Label(folderName(candidate), systemImage: "folder")
                            .font(.system(.body, design: .serif))
                            .foregroundStyle(Theme.ink)
                    }
                }
            }

            if displayedFolders.isEmpty && isSearching {
                EmptyHint(text: "no folders match that search")
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(folder.isEmpty ? "choose a folder" : folderName(folder))
        .dianInlineTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("cancel") { dismiss() }
            }
        }
    }
}

private func noteFolderTree(_ paths: [String]) -> [String] {
    var folders: Set<String> = []
    for path in paths where !path.isEmpty {
        var parts = path.split(separator: "/").map(String.init)
        while !parts.isEmpty {
            folders.insert(parts.joined(separator: "/"))
            parts.removeLast()
        }
    }
    return folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

private func immediateChildFolders(of parent: String, in folders: [String]) -> [String] {
    let prefix = parent.isEmpty ? "" : parent + "/"
    return folders.filter { candidate in
        guard candidate.hasPrefix(prefix), candidate != parent else { return false }
        let suffix = candidate.dropFirst(prefix.count)
        return !suffix.isEmpty && !suffix.contains("/")
    }
    .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

private func folderName(_ path: String) -> String {
    String(path.split(separator: "/").last ?? "")
}

private func parentFolder(_ path: String) -> String {
    let parts = path.split(separator: "/")
    guard parts.count > 1 else { return "" }
    return parts.dropLast().joined(separator: "/")
}
