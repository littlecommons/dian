//
//  NoteNaming.swift
//  dian
//
//  How a note gets its name. A new note is created "untitled" and opens
//  straight into the editor, on its title field: the name is written there,
//  apart from the body, and the body never names the note (owner, 21 November
//  2026, replacing UX Phase 6's first-line naming). An untitled note left
//  empty is deleted outright. Every way of creating, renaming or moving a
//  note numbers a clashing name the same way: "note (2)", "note (3)"…
//
//  The pure rules live here; the store applies them
//  (`VaultStore.createNote(titled:in:)`, `createUntitledNote(in:)`,
//  `retitleNote(_:to:)`, `settleUntitledNote(_:deletingEmpty:)`).
//

import Foundation

enum NoteNaming {
    /// The placeholder title every new note starts with. Lowercase on purpose:
    /// matching is case-sensitive, so a note someone deliberately called
    /// "Untitled" (Obsidian's default, say, in an imported vault) is never
    /// renamed or deleted behind their back.
    static let untitled = "untitled"

    /// A name taken from a first line is cut to this many characters, on a
    /// word boundary where there is one.
    static let maxNameLength = 60

    /// And to this many UTF-8 bytes, so the file name (plus " (99)" and ".md")
    /// stays under the disk's 255-byte limit even for a line of emoji.
    static let maxNameBytes = 200

    /// "untitled", "untitled (2)", "untitled (3)"…: the titles nobody has
    /// written yet. "untitled 2" (how Phase 6 numbered them) still counts, so
    /// notes made before the change behave the same.
    static func isUntitled(_ title: String) -> Bool {
        if title == untitled { return true }
        let prefix = untitled + " "
        guard title.hasPrefix(prefix) else { return false }
        var number = Substring(title.dropFirst(prefix.count))
        if number.hasPrefix("("), number.hasSuffix(")"), number.count > 2 {
            number = number.dropFirst().dropLast()
        }
        return !number.isEmpty && number.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The one way a clashing name is numbered: "note (2)".
    static func withNumber(_ base: String, _ number: Int) -> String {
        "\(base) (\(number))"
    }

    /// The name a body's first line gives a note, or nil while no line has
    /// words yet. Leading `#`s and spaces are trimmed; a line that's only `#`s,
    /// spaces or Markdown furniture (`---`, `***`) doesn't count, so the next
    /// line with a letter or a number names it. `[[`, `]]` and `|` are
    /// dropped. Over 60 characters (or 200 bytes), the name is cut on a word
    /// boundary. The body itself is never touched.
    /// What a note's quick copy puts on the clipboard: the title on the first
    /// line, then the body. A note whose first line already says its title
    /// (one named by it, or a `# Title` heading) isn't titled twice.
    static func clipboardText(title: String, body: String) -> String {
        if nameFromFirstLine(body) == title { return body }
        guard !body.isEmpty else { return title }
        return title + "\n" + body
    }

    static func nameFromFirstLine(_ body: String) -> String? {
        for raw in body.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            // Link brackets and the alias bar would make the name itself
            // impossible to wiki-link to.
            var line = raw.replacingOccurrences(of: "\t", with: " ")
                .replacingOccurrences(of: "[[", with: "")
                .replacingOccurrences(of: "]]", with: "")
                .replacingOccurrences(of: "|", with: " ")
                .trimmingCharacters(in: .whitespaces)
            while line.hasPrefix("#") { line.removeFirst() }
            line = line.trimmingCharacters(in: .whitespaces)
            guard line.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains) else {
                continue
            }
            return cut(line)
        }
        return nil
    }

    private static func cut(_ line: String) -> String {
        var name = cutToLength(line)
        while name.utf8.count > maxNameBytes { name.removeLast() }
        return name.trimmingCharacters(in: .whitespaces)
    }

    private static func cutToLength(_ line: String) -> String {
        guard line.count > maxNameLength else { return line }
        let end = line.index(line.startIndex, offsetBy: maxNameLength)
        let prefix = line[..<end]
        if line[end].isWhitespace {
            return String(prefix).trimmingCharacters(in: .whitespaces)
        }
        if let space = prefix.lastIndex(where: \.isWhitespace) {
            let word = prefix[..<space].trimmingCharacters(in: .whitespaces)
            if !word.isEmpty { return word }
        }
        return String(prefix)
    }

    /// `base` if no title in `taken` matches it in any capitalisation,
    /// otherwise `base (2)`, `base (3)`… `taken` holds lowercased titles, built
    /// once, so a vault of a few hundred notes is scanned once and the loop
    /// runs at most once per clashing title.
    static func numbered(_ base: String, taken: Set<String>) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let wanted = trimmed.isEmpty ? untitled : trimmed
        guard taken.contains(wanted.lowercased()) else { return wanted }
        var counter = 2
        while taken.contains(withNumber(wanted, counter).lowercased()) { counter += 1 }
        return withNumber(wanted, counter)
    }

    /// The file name a title is saved under: `/` becomes `-` (as rename and
    /// creation always did), and leading dots go, because a hidden file would
    /// never sync.
    static func fileName(for title: String) -> String {
        var name = title.replacingOccurrences(of: "/", with: "-")
        while name.hasPrefix(".") { name.removeFirst() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "note" : name
    }
}

/// What leaving an untitled note did to it.
enum UntitledSettlement: Equatable {
    /// Nothing: it has a name, or it holds something (it stays "untitled").
    case kept
    /// It was empty and is gone (not trashed: there was nothing to recover).
    case deleted
}
