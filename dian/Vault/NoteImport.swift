//
//  NoteImport.swift
//  dian
//
//  A one-time bridge from ordinary Markdown folders into dian-owned notes.
//  Discovery and reads can happen away from the UI; committing is one batch.
//

import Foundation

struct NoteImportReport: Equatable, Sendable {
    var importedFiles = 0
    var skippedFiles = 0
    var failedFiles = 0
    var renamedRoots = 0

    var message: String {
        guard importedFiles > 0 else {
            if failedFiles > 0 {
                return "no markdown files could be imported. \(failedFiles) could not be read."
            }
            return "no markdown files were found. choose .md or .markdown files, or a folder containing them."
        }
        var parts = ["imported \(importedFiles) note\(importedFiles == 1 ? "" : "s")."]
        if skippedFiles > 0 {
            parts.append("skipped \(skippedFiles) non-markdown file\(skippedFiles == 1 ? "" : "s").")
        }
        if failedFiles > 0 {
            parts.append("\(failedFiles) markdown file\(failedFiles == 1 ? "" : "s") could not be read.")
        }
        if renamedRoots > 0 {
            parts.append("existing names were preserved; imported folders received a numbered suffix.")
        }
        parts.append("these are independent copies; later changes to the originals will not follow them.")
        return parts.joined(separator: " ")
    }
}

struct PreparedNoteImport: Sendable {
    struct Selection: Sendable {
        /// Nil for individually selected files; a name for a selected directory.
        var rootName: String?
        var files: [File]
    }

    struct File: Sendable {
        var relativeFolder: String
        var stem: String
        var markdown: String
        var created: Date?
        var modified: Date?
    }

    var selections: [Selection] = []
    var skippedFiles = 0
    var failedFiles = 0
}

private struct NoteImportPlan {
    var report: NoteImportReport
    var notes: [NoteDoc]
}

enum MarkdownNoteImportScanner {
    /// This method touches only selected external URLs and value types, so the
    /// UI calls it from a detached task for large vaults.
    nonisolated static func prepare(from sourceURLs: [URL]) -> PreparedNoteImport {
        var prepared = PreparedNoteImport()
        for source in sourceURLs {
            let gainedAccess = source.startAccessingSecurityScopedResource()
            defer { if gainedAccess { source.stopAccessingSecurityScopedResource() } }

            let values = try? source.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            if values?.isDirectory == true {
                prepared.selections.append(scanDirectory(source, prepared: &prepared))
            } else if values?.isRegularFile == true {
                var selection = PreparedNoteImport.Selection(rootName: nil, files: [])
                scanFile(source, relativeFolder: "", into: &selection, prepared: &prepared)
                prepared.selections.append(selection)
            }
        }
        return prepared
    }

    nonisolated private static func scanDirectory(
        _ sourceRoot: URL,
        prepared: inout PreparedNoteImport
    ) -> PreparedNoteImport.Selection {
        var selection = PreparedNoteImport.Selection(rootName: sourceRoot.lastPathComponent,
                                                      files: [])
        let keys: [URLResourceKey] = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
            .creationDateKey, .contentModificationDateKey
        ]
        guard let enumerator = FileManager.default.enumerator(
            at: sourceRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return selection }

        let rootComponents = sourceRoot.standardizedFileURL.pathComponents
        while let candidate = enumerator.nextObject() as? URL {
            let values = try? candidate.resourceValues(forKeys: Set(keys))
            if values?.isSymbolicLink == true {
                if values?.isDirectory == true { enumerator.skipDescendants() }
                continue
            }
            guard values?.isRegularFile == true else { continue }
            let components = candidate.standardizedFileURL.pathComponents
            guard components.count > rootComponents.count,
                  Array(components.prefix(rootComponents.count)) == rootComponents
            else { continue }
            let relativeFolder = components
                .dropFirst(rootComponents.count)
                .dropLast()
                .joined(separator: "/")
            scanFile(candidate, relativeFolder: relativeFolder,
                     dates: (values?.creationDate, values?.contentModificationDate),
                     into: &selection, prepared: &prepared)
        }
        return selection
    }

    nonisolated private static func scanFile(
        _ source: URL,
        relativeFolder: String,
        dates: (Date?, Date?)? = nil,
        into selection: inout PreparedNoteImport.Selection,
        prepared: inout PreparedNoteImport
    ) {
        let ext = source.pathExtension.lowercased()
        guard ext == "md" || ext == "markdown" else {
            prepared.skippedFiles += 1
            return
        }
        guard let data = try? Data(contentsOf: source),
              let markdown = String(data: data, encoding: .utf8)
        else {
            prepared.failedFiles += 1
            return
        }
        selection.files.append(.init(
            relativeFolder: relativeFolder,
            stem: source.deletingPathExtension().lastPathComponent,
            markdown: markdown,
            created: dates?.0 ?? fileDate(source, key: .creationDateKey),
            modified: dates?.1 ?? fileDate(source, key: .contentModificationDateKey)
        ))
    }

    nonisolated private static func fileDate(_ url: URL, key: URLResourceKey) -> Date? {
        let values = try? url.resourceValues(forKeys: [key])
        return key == .creationDateKey ? values?.creationDate : values?.contentModificationDate
    }
}

extension VaultStore {
    /// Synchronous convenience used by the headless harness. The app prepares
    /// external files off-main and calls the prepared overload instead.
    func importNotes(from sourceURLs: [URL], into destinationFolder: String = "") -> NoteImportReport {
        importNotes(MarkdownNoteImportScanner.prepare(from: sourceURLs), into: destinationFolder)
    }

    func importNotes(_ prepared: PreparedNoteImport,
                     into destinationFolder: String = "") -> NoteImportReport {
        var plan = makeNoteImportPlan(prepared, into: destinationFolder)
        let failedWrites = commitImportedNotes(plan.notes)
        plan.report.importedFiles -= failedWrites
        plan.report.failedFiles += failedWrites
        return plan.report
    }

    /// Large UI imports write the already-read Markdown away from the main
    /// actor and publish one completed batch when disk work finishes.
    func importNotesInBackground(_ prepared: PreparedNoteImport,
                                 into destinationFolder: String = "") async -> NoteImportReport {
        var plan = makeNoteImportPlan(prepared, into: destinationFolder)
        let failedWrites = await commitImportedNotesInBackground(plan.notes)
        plan.report.importedFiles -= failedWrites
        plan.report.failedFiles += failedWrites
        return plan.report
    }

    private func makeNoteImportPlan(_ prepared: PreparedNoteImport,
                                    into destinationFolder: String) -> NoteImportPlan {
        var report = NoteImportReport(importedFiles: 0,
                                      skippedFiles: prepared.skippedFiles,
                                      failedFiles: prepared.failedFiles,
                                      renamedRoots: 0)
        var occupiedNotes = Set(notes.map(\.path))
        var occupiedFolders = Set(noteFolders)
        var pending: [NoteDoc] = []

        for selection in prepared.selections {
            let importRoot: String
            if let rootName = selection.rootName {
                let requested = joinedNotePath(destinationFolder, rootName)
                importRoot = uniqueImportFolder(requested,
                                                notes: occupiedNotes,
                                                folders: occupiedFolders)
                if importRoot != requested { report.renamedRoots += 1 }
                occupiedFolders.insert(importRoot)
            } else {
                importRoot = destinationFolder
            }

            for file in selection.files {
                let folder = joinedNotePath(importRoot, file.relativeFolder)
                addFolderAndAncestors(folder, to: &occupiedFolders)
                let requested = joinedNotePath(folder, file.stem)
                let path = uniqueImportedNotePath(requested, occupied: occupiedNotes)
                occupiedNotes.insert(path)

                var note = NoteDoc(path: path, title: file.stem)
                note.body = file.markdown.trimmingCharacters(in: .newlines)
                note.created = file.created ?? Date()
                note.modified = file.modified ?? note.created
                pending.append(note)
                report.importedFiles += 1
            }
        }

        return NoteImportPlan(report: report, notes: pending)
    }

    private func uniqueImportFolder(_ desired: String,
                                    notes: Set<String>,
                                    folders: Set<String>) -> String {
        guard folders.contains(desired) || notes.contains(desired) else { return desired }
        var counter = 2
        while folders.contains(NoteNaming.withNumber(desired, counter))
                || notes.contains(NoteNaming.withNumber(desired, counter)) {
            counter += 1
        }
        return NoteNaming.withNumber(desired, counter)
    }

    private func uniqueImportedNotePath(_ desired: String, occupied: Set<String>) -> String {
        guard occupied.contains(desired) else { return desired }
        var counter = 2
        while occupied.contains(NoteNaming.withNumber(desired, counter)) { counter += 1 }
        return NoteNaming.withNumber(desired, counter)
    }

    private func addFolderAndAncestors(_ folder: String, to folders: inout Set<String>) {
        let components = folder.split(separator: "/").map(String.init)
        guard !components.isEmpty else { return }
        for count in 1...components.count {
            folders.insert(components.prefix(count).joined(separator: "/"))
        }
    }

    private func joinedNotePath(_ lhs: String, _ rhs: String) -> String {
        let cleanRight = rhs.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !lhs.isEmpty else { return cleanRight }
        guard !cleanRight.isEmpty else { return lhs }
        return "\(lhs)/\(cleanRight)"
    }
}
