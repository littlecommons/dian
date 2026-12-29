import Foundation

/// Sharing notes as Markdown: one note as its `.md` file, several (or a
/// Notes folder) as one folder with its subfolders. Each share is staged in a
/// fresh temporary folder, so the share sheet never holds the vault's own files.
/// The bytes are the note exactly as stored, frontmatter included: the
/// plain-Markdown-you-can-walk-away-with promise, one note at a time.
/// Settings' Export a copy still hands over the whole vault.
enum NoteExportError: Error {
    case missing
    case empty
}

extension VaultStore {
    /// One note, under its own file name. Open drafts are written first, so
    /// what you share is what you're looking at.
    func shareableNoteFile(_ path: String) throws -> URL {
        flush()
        guard let note = note(path: path) else { throw NoteExportError.missing }
        let source = root.appendingPathComponent(note.ref.relativePath)
        let staging = try Self.freshShareFolder()
        let destination = staging.appendingPathComponent(source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    /// The chosen notes: one is just its file, more are a folder.
    func shareableNotes(_ paths: [String]) throws -> URL {
        if paths.count == 1 { return try shareableNoteFile(paths[0]) }
        flush()
        let chosen = Set(paths)
        let members = notes.filter { chosen.contains($0.path) }
        // Named after the folder they share, if they share one.
        var common = (members.first?.folder ?? "").split(separator: "/")
        for note in members {
            let folder = note.folder.split(separator: "/")
            common = Array(zip(common, folder).prefix { $0 == $1 }.map(\.0))
        }
        return try stage(members, in: common.joined(separator: "/"))
    }

    /// A Notes folder (the top level when `folder` is empty): every note under
    /// it, in its subfolders. Locked notes are left out unless this visit is
    /// unlocked, as everywhere else.
    func shareableNoteFolder(_ folder: String, unlocked: Bool) throws -> URL {
        flush()
        return try stage(visibleNotes(notes.filter { note in
            folder.isEmpty
                ? note.ref.relativePath.hasPrefix("notes/")
                : note.path.hasPrefix(folder + "/")
        }, unlocked: unlocked), in: folder)
    }

    private func stage(_ members: [NoteDoc], in folder: String) throws -> URL {
        guard !members.isEmpty else { throw NoteExportError.empty }
        let prefix = folder.isEmpty ? "" : folder + "/"
        let name = folder.isEmpty ? "notes" : (folder as NSString).lastPathComponent
        let top = try Self.freshShareFolder().appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        for note in members {
            let source = root.appendingPathComponent(note.ref.relativePath)
            let inside = String(note.path.dropFirst(prefix.count)) + ".md"
            let destination = top.appendingPathComponent(inside)
            try fm.createDirectory(at: destination.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: destination)
        }
        return top
    }

    /// `<its name>.zip` beside a staged folder, for what can't take a folder.
    /// The system's own zip (what Files uses for "Compress"), no library.
    nonisolated static func zipped(_ directory: URL) throws -> URL {
        let destination = directory.deletingLastPathComponent()
            .appendingPathComponent(directory.lastPathComponent + ".zip")
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: directory, options: .forUploading,
                                       error: &coordinationError) { zipped in
            // The zip only lives for this block.
            do { try FileManager.default.copyItem(at: zipped, to: destination) }
            catch { copyError = error }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        return destination
    }

    private static func freshShareFolder() throws -> URL {
        let folder = URL.temporaryDirectory
            .appendingPathComponent("dian-share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
