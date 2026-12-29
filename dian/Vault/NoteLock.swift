//
//  NoteLock.swift
//  dian
//
//  Putting notes behind a lock.
//
//  Three things can be locked, and they compose: the whole Notes tab, any
//  folder (with everything under it), and any individual note. A note is behind
//  the lock if *any* of those says so — locks add, they never cancel out.
//
//  What this is, precisely: a gate on the screen. The markdown on disk is
//  unchanged and unencrypted, so a device backup or the app's own container
//  still reads plainly, and `exportCopy()` still hands over a readable vault.
//  That's deliberate — "the vault is plain markdown you can walk away with" is
//  the promise the whole app is built on, and encrypting a subset of it would
//  quietly break that for exactly the files the user cares most about.
//
//  Whose lock rules live where:
//    · the whole-tab switch and the locked-folder list  → settings.md
//    · a note's own flag                                → that note's frontmatter
//
//  A note's flag riding in its own file is what makes a locked note stay locked
//  when it's moved, renamed, or exported and read back in.
//
//  Proving it's you is the App layer's job (NoteLockService) — this file is
//  pure rules, so the harness can exercise them without an authentication
//  prompt in sight.
//

import Foundation

// MARK: - How the user proves it's them

enum NoteLockMethod: String, CaseIterable, Identifiable, Codable {
    /// Face ID / Touch ID, falling back to the device passcode. Nothing to
    /// remember, nothing for dian to store.
    case device
    /// A dian-only passcode. Independent of the device — and unrecoverable if
    /// forgotten, since there's nobody to appeal to.
    case passcode
    /// Face ID / Touch ID, falling back to the dian passcode rather than the
    /// device one. For when the people who know your phone passcode are exactly
    /// the people you're locking the notes against.
    case biometricPasscode

    var id: String { rawValue }

    var label: String {
        switch self {
        case .device:           return "face id, then device passcode"
        case .passcode:         return "a dian passcode"
        case .biometricPasscode: return "face id, then dian passcode"
        }
    }

    var blurb: String {
        switch self {
        case .device:
            return "uses whatever unlocks your device. nothing extra to remember, and dian never stores a secret."
        case .passcode:
            return "a code only dian knows. anyone who can unlock your device still can't open your notes — and neither can you if you forget it."
        case .biometricPasscode:
            return "your face or fingerprint, and a dian code when that fails. the device passcode won't open these notes."
        }
    }

    /// Does this method ever ask the biometric sensor?
    var usesBiometrics: Bool { self != .passcode }

    /// Does this method need a dian passcode to have been set?
    var needsStoredPasscode: Bool { self != .device }
}

// MARK: - What's locked

extension VaultStore {

    /// Is anything at all behind a lock? Used to decide whether the app should
    /// mention locking in the interface.
    var hasAnyNoteLock: Bool {
        settings.notesLockWholeTab || !settings.lockedFolders.isEmpty
            || notes.contains(where: \.isLocked)
    }

    /// Is this folder locked — itself, an ancestor of it, or everything?
    ///
    /// `folder` is a path relative to `notes/` ("" is the notes root). An
    /// area's own notes folder is passed as its full `areas/<slug>/notes` path,
    /// which can't collide with anything under `notes/`.
    func isLocked(folder: String) -> Bool {
        if settings.notesLockWholeTab { return true }
        return settings.lockedFolders.contains { locked in
            folder == locked || folder.hasPrefix(locked + "/")
        }
    }

    /// Is this note behind the lock? Its own flag, any locked folder above it,
    /// or the whole-tab switch — any one of them is enough.
    func isLocked(note: NoteDoc) -> Bool {
        if note.isLocked { return true }
        if settings.notesLockWholeTab { return true }
        return isLocked(folder: note.folder)
    }

    func isLocked(notePath path: String) -> Bool {
        guard let note = note(path: path) else {
            // An unknown path can still sit under a locked folder — say so
            // rather than opening a door on a note that hasn't loaded yet.
            let folder = path.contains("/")
                ? path.split(separator: "/").dropLast().joined(separator: "/")
                : ""
            return settings.notesLockWholeTab || isLocked(folder: folder)
        }
        return isLocked(note: note)
    }

    /// Notes the user may see right now. Everything when unlocked; only the
    /// open ones otherwise.
    func visibleNotes(_ candidates: [NoteDoc], unlocked: Bool) -> [NoteDoc] {
        unlocked ? candidates : candidates.filter { !isLocked(note: $0) }
    }

    // MARK: Changing what's locked

    /// Lock or unlock one note, wherever it lives.
    func setLocked(_ locked: Bool, note: NoteDoc) {
        guard var stored = self.note(path: note.path), stored.isLocked != locked else { return }
        stored.isLocked = locked
        save(stored)
    }

    /// Lock or unlock a folder and, with it, everything underneath.
    func setLocked(_ locked: Bool, folder: String) {
        guard !folder.isEmpty else { return }
        var folders = settings.lockedFolders
        if locked {
            guard !folders.contains(folder) else { return }
            // A folder inside an already-locked one adds nothing.
            guard !isLocked(folder: folder) || settings.notesLockWholeTab else { return }
            folders.append(folder)
            // Anything locked *under* this is now redundant.
            folders.removeAll { $0 != folder && $0.hasPrefix(folder + "/") }
        } else {
            guard folders.contains(folder) else { return }
            folders.removeAll { $0 == folder }
        }
        folders.sort()
        settings.lockedFolders = folders
    }

    /// Folder locks follow the folder when it's moved, and go when it's deleted.
    /// Called by `moveFolder` / `deleteFolder`, which own the paths.
    func relocateFolderLocks(from oldPath: String, to newPath: String) {
        guard !settings.lockedFolders.isEmpty else { return }
        var folders = settings.lockedFolders
        var changed = false
        for index in folders.indices {
            let current = folders[index]
            guard current == oldPath || current.hasPrefix(oldPath + "/") else { continue }
            folders[index] = newPath + String(current.dropFirst(oldPath.count))
            changed = true
        }
        guard changed else { return }
        folders.sort()
        settings.lockedFolders = folders
    }

    func removeFolderLocks(under path: String) {
        guard !settings.lockedFolders.isEmpty else { return }
        let remaining = settings.lockedFolders.filter {
            $0 != path && !$0.hasPrefix(path + "/")
        }
        guard remaining.count != settings.lockedFolders.count else { return }
        settings.lockedFolders = remaining
    }

    /// Locked folders that no longer exist — a folder deleted outside the app,
    /// say. Surfaced in settings so the list can't quietly rot.
    var strandedFolderLocks: [String] {
        settings.lockedFolders.filter { locked in
            !noteFolders.contains(locked) && !notes.contains { $0.folder == locked }
        }
    }
}
