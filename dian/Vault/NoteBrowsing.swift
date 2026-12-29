import Foundation

enum NoteSortOrder: String, CaseIterable, Identifiable {
    case name, nameDescending, editedNewest, editedOldest, createdNewest
    var id: String { rawValue }
    var label: String {
        switch self {
        case .name: return "name · a–z"
        case .nameDescending: return "name · z–a"
        case .editedNewest: return "edited · newest first"
        case .editedOldest: return "edited · oldest first"
        case .createdNewest: return "created · newest first"
        }
    }
    func ordered(_ notes: [NoteDoc]) -> [NoteDoc] {
        notes.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            switch self {
            case .name: return NoteDoc.naturalOrder(lhs, rhs)
            case .nameDescending: return NoteDoc.naturalOrder(rhs, lhs)
            case .editedNewest: if lhs.modified != rhs.modified { return lhs.modified > rhs.modified }
            case .editedOldest: if lhs.modified != rhs.modified { return lhs.modified < rhs.modified }
            case .createdNewest: if lhs.created != rhs.created { return lhs.created > rhs.created }
            }
            return NoteDoc.naturalOrder(lhs, rhs)
        }
    }
}

enum NoteBrowseScope: String, CaseIterable, Identifiable {
    case folders, all, pinned
    var id: String { rawValue }
    var label: String {
        switch self {
        case .folders: return "folders"
        case .all: return "all notes"
        case .pinned: return "pinned"
        }
    }
}

struct NoteOutlineItem: Identifiable, Equatable {
    let line: Int
    let level: Int
    let title: String
    var id: Int { line }
}

extension NoteDoc {
    var previewText: String {
        let lines = body.components(separatedBy: .newlines)
        return lines.first {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return !line.isEmpty && !line.hasPrefix("#") && !line.hasPrefix("```") && !line.hasPrefix("~~~")
        }?.trimmingCharacters(in: .whitespaces) ?? (body.isEmpty ? "empty note" : "no preview")
    }

    /// Only actual Markdown headings participate, not examples inside fences.
    var outline: [NoteOutlineItem] {
        var fence: Character?
        return body.components(separatedBy: .newlines).enumerated().compactMap { index, raw in
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("```") || text.hasPrefix("~~~") {
                if fence == nil { fence = text.first }
                else if fence == text.first { fence = nil }
                return nil
            }
            guard fence == nil else { return nil }
            let hashes = text.prefix { $0 == "#" }.count
            guard (1...6).contains(hashes), text.dropFirst(hashes).first == " " else { return nil }
            let title = text.dropFirst(hashes + 1).trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return nil }
            return NoteOutlineItem(line: index + 1, level: hashes, title: title)
        }
    }
}

extension String {
    /// Rewrite complete wiki targets only; unrelated text and surrounding
    /// Markdown remain byte-for-byte unchanged.
    func rewritingWikiLinks(_ replacements: [String: String]) -> String {
        guard !replacements.isEmpty else { return self }
        var rest = self[...]
        var result = ""
        while let opening = rest.range(of: "[["),
              let closing = rest.range(of: "]]", range: opening.upperBound..<rest.endIndex) {
            result += rest[..<opening.lowerBound]
            let target = String(rest[opening.upperBound..<closing.lowerBound]).trimmingCharacters(in: .whitespaces)
            if let replacement = replacements[target] {
                result += "[[" + replacement + "]]"
            } else { result += rest[opening.lowerBound..<closing.upperBound] }
            rest = rest[closing.upperBound...]
        }
        return result + rest
    }
}
