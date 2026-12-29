import Foundation

enum ConflictResolutionError: LocalizedError {
    case changed
    case invalid
    var errorDescription: String? {
        switch self {
        case .changed: return "a version changed while you were reviewing it. reload both versions and review the latest changes."
        case .invalid: return "the merged file changes its identity or protected journal records. reload and merge the writing or settings again."
        }
    }
}

/// A linear comparison of line occurrences, retaining their source order.
/// Reordering is reported separately rather than presented as missing writing.
struct ConflictReview {
    let currentOnly: [String]
    let preservedOnly: [String]
    let identical: Bool

    init(current: String?, preserved: String) {
        let currentLines = current?.components(separatedBy: "\n") ?? []
        let preservedLines = preserved.components(separatedBy: "\n")
        func unmatched(_ source: [String], _ other: [String]) -> [String] {
            var counts = other.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
            return source.filter { line in
                if counts[line, default: 0] > 0 {
                    counts[line, default: 0] -= 1
                    return false
                }
                return true
            }
        }
        currentOnly = unmatched(currentLines, preservedLines)
        preservedOnly = unmatched(preservedLines, currentLines)
        identical = current == preserved
    }
}

/// A reviewable merge: differing fields are chosen individually, and writing
/// can be combined without exposing the already-merged journal bullets.
struct ConflictMergeDraft {
    struct Field: Identifiable {
        var id: String { key }
        let key: String
        let current: String?
        let alternate: String?
        var useAlternate = false
        var label: String {
            key.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).lowercased()
        }
    }
    struct Writing: Identifiable {
        var id: String { heading }
        let heading: String
        let current: String
        let alternate: String
        var result: String
    }
    var fields: [Field]
    var writing: [Writing]
    let protectedHeading: String?
    private let base: MarkdownDocument

    init(current: String?, alternate: String) {
        let ours = MarkdownDocument.parse(current ?? alternate)
        let theirs = MarkdownDocument.parse(alternate)
        base = ours
        protectedHeading = Self.entryHeading(type: ours["type"])
        let identity = Set(["type", "id", "date", "week", "month", "created", "vaultFormat", "minimumReader", "writerBuild"])
        let keys = ours.keyOrder + theirs.keyOrder.filter { !ours.keyOrder.contains($0) }
        fields = keys.filter { !identity.contains($0) && ours[$0] != theirs[$0] }.map {
            Field(key: $0, current: ours[$0], alternate: theirs[$0])
        }
        var headings: [String] = []
        for section in ours.sections + theirs.sections where !headings.contains(section.heading) {
            headings.append(section.heading)
        }
        let protected = protectedHeading
        writing = headings.filter {
            $0.caseInsensitiveCompare(protected ?? "\u{0}") != .orderedSame
                && ours.body(of: $0) != theirs.body(of: $0)
        }.map {
            Writing(heading: $0, current: ours.body(of: $0), alternate: theirs.body(of: $0),
                    result: ours.body(of: $0))
        }
    }

    func document() -> MarkdownDocument {
        var result = base
        for field in fields { result[field.key] = field.useAlternate ? field.alternate : field.current }
        for section in writing { result.setBody(section.result, of: section.heading) }
        return result
    }

    static func entryHeading(type: String?) -> String? {
        switch type {
        case "day": return "Log"
        case "week", "month", "area": return "Tasks"
        case "project": return "Subtasks"
        case "inbox": return "Caught"
        case "rituals": return "Seen"
        default: return nil
        }
    }
}
