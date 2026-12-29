//
//  NoteMoving.swift
//  dian
//
//  One move for a note, a set of notes, or a folder. A set moves everything it can and
//  says what didn't, and why.
//

import Foundation

/// What happened to one note of a set.
enum NoteMoveOutcome: Equatable {
    case moved(String)
    /// Already in the destination folder: nothing to do, and nothing wrong.
    case alreadyThere
    case failed(title: String, reason: String)

    var succeeded: Bool {
        if case .failed = self { return false }
        return true
    }
}

enum NoteMoveSummary {
    /// The header's subject line: the note's name, "3 notes" or
    /// "folder · Recipes".
    static func subjectTitle(notes: [NoteDoc]) -> String {
        notes.count == 1 ? notes[0].title : "\(notes.count) notes"
    }

    static func folderTitle(_ path: String) -> String {
        "folder · " + (path as NSString).lastPathComponent
    }

    /// "currently in Work", "currently at the top level", or, for a set from
    /// several folders, "from 2 folders".
    static func location(folders: Set<String>) -> String {
        if folders.count > 1 { return "from \(folders.count) folders" }
        let folder = folders.first ?? ""
        return folder.isEmpty ? "currently at the top level" : "currently in \(folder)"
    }

    /// Where the browser opens: the subject's own folder, or the top level
    /// for a set from several.
    static func startFolder(folders: Set<String>) -> String {
        folders.count == 1 ? folders.first ?? "" : ""
    }

    /// "Already here" only when every item is already in `folder`.
    static func isAlreadyIn(_ folder: String, folders: Set<String>) -> Bool {
        !folders.isEmpty && folders.allSatisfy { $0 == folder }
    }

    /// The alert after a set move, or nil when everything moved. "2 of 3
    /// moved", naming each note that didn't and why; "Nothing was moved"
    /// when none did. Notes already in the folder had nothing to do, so they
    /// count on neither side.
    static func alert(for outcomes: [NoteMoveOutcome]) -> (title: String, message: String)? {
        let failures = outcomes.compactMap { outcome -> String? in
            if case .failed(let title, let reason) = outcome { return "\(title) \(reason)" }
            return nil
        }
        guard !failures.isEmpty else { return nil }
        let attempted = outcomes.filter { $0 != .alreadyThere }.count
        let moved = attempted - failures.count
        let title = moved == 0 ? "nothing was moved" : "\(moved) of \(attempted) moved"
        return (title, failures.joined(separator: "\n"))
    }
}
