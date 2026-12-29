import Foundation

/// Sharing notes as Markdown: one note as its `.md` file, or a folder of
/// them zipped with its subfolders. Each share is staged in a fresh
/// temporary folder, so the share sheet never holds the vault's own files.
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

    /// A Notes folder (the top level when `folder` is empty) as
    /// `<its name>.zip`: every note under it, in its subfolders. Locked
    /// notes are left out unless this visit is unlocked, as everywhere else.
    func shareableNoteFolder(_ folder: String, unlocked: Bool) throws -> URL {
        flush()
        let prefix = folder.isEmpty ? "" : folder + "/"
        let members = visibleNotes(notes.filter { note in
            folder.isEmpty
                ? note.ref.relativePath.hasPrefix("notes/")
                : note.path.hasPrefix(prefix)
        }, unlocked: unlocked)
        guard !members.isEmpty else { throw NoteExportError.empty }

        let staging = try Self.freshShareFolder()
        let name = folder.isEmpty ? "notes" : (folder as NSString).lastPathComponent
        let top = staging.appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        for note in members {
            let source = root.appendingPathComponent(note.ref.relativePath)
            let inside = String(note.path.dropFirst(prefix.count)) + ".md"
            let destination = top.appendingPathComponent(inside)
            try fm.createDirectory(at: destination.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try fm.copyItem(at: source, to: destination)
        }
        return try Self.zip(top, into: staging)
    }

    /// The system's own zip (what Files uses for "Compress"), no library.
    private static func zip(_ directory: URL, into staging: URL) throws -> URL {
        let destination = staging.appendingPathComponent(directory.lastPathComponent + ".zip")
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
