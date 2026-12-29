import Foundation

/// What one keystroke did to an editor's draft, found by comparing the text
/// before and after it.
///
/// The text view's selection can't be trusted for this. Inside
/// `onChange(of: text)` it can still hold an index into the editor's own
/// (UTF-16) copy of an earlier draft. Using that index on the new string
/// traps in the standard library: TestFlight builds 12 to 16 crashed at
/// `String.index(before:)` in `MarkdownTextEditor.handleInsertion`. So the
/// edit comes from the two strings themselves, and the cursor is only a hint
/// for picking a position inside a run of identical characters (`*|*` then
/// another `*`). A hint that fits no candidate leaves the keystroke alone.
///
/// Every index handed back belongs to the native copy handed back with it.
enum KeystrokeEdit {
    struct Typed {
        /// The draft after the keystroke, as a native string.
        let text: String
        /// The one character typed, in `text`.
        let character: Range<String.Index>
    }

    struct Deleted {
        /// The draft before the keystroke, as a native string.
        let old: String
        /// The draft after it, as a native string.
        let new: String
        /// The one character deleted, in `old`.
        let character: Range<String.Index>
        /// Where it was, in `new`: the cursor after the deletion.
        let position: String.Index
    }

    /// A character is a few bytes at most. Anything bigger is a paste, a
    /// note switch or a replacement, never one keystroke.
    static let largestCharacter = 64
    /// How far into a run of identical characters to look for the cursor.
    static let longestRun = 256

    /// If `new` is `old` with one character typed into it, and `wanted`
    /// accepts that character, where it is.
    static func typed(old: String, new: String, cursorHint: Int?,
                      wanted: (Character) -> Bool) -> Typed? {
        var shorter = old
        var longer = new
        guard let found = candidates(shorter: &shorter, longer: &longer) else { return nil }
        let matching = found.offsets.compactMap { offset -> Range<String.Index>? in
            guard let range = character(at: offset, width: found.width, in: longer),
                  wanted(longer[range.lowerBound]) else { return nil }
            return range
        }
        guard let range = pick(matching, hint: cursorHint, in: longer, cursorAt: { $0.upperBound })
        else { return nil }
        return Typed(text: longer, character: range)
    }

    /// If `new` is `old` with one character deleted from it, and `wanted`
    /// accepts that character, where it was.
    static func deleted(old: String, new: String, cursorHint: Int?,
                        wanted: (Character) -> Bool) -> Deleted? {
        var shorter = new
        var longer = old
        guard let found = candidates(shorter: &shorter, longer: &longer) else { return nil }
        let matching = found.offsets.compactMap { offset -> (Range<String.Index>, String.Index)? in
            guard let range = character(at: offset, width: found.width, in: longer),
                  wanted(longer[range.lowerBound]),
                  let position = index(atUTF8: offset, in: shorter) else { return nil }
            return (range, position)
        }
        guard let chosen = pick(matching, hint: cursorHint, in: shorter, cursorAt: { $0.1 })
        else { return nil }
        return Deleted(old: longer, new: shorter, character: chosen.0, position: chosen.1)
    }

    // MARK: Internals

    /// UTF-8 offsets at which `longer` is `shorter` with `width` bytes
    /// inserted, last first. Both strings come back native, so offsets turn
    /// into indices cheaply and stay valid for them.
    private static func candidates(shorter: inout String,
                                   longer: inout String) -> (offsets: [Int], width: Int)? {
        let width = longer.utf8.count - shorter.utf8.count
        guard width > 0, width <= largestCharacter else { return nil }

        let (prefix, suffix) = shorter.withUTF8 { s in
            longer.withUTF8 { l -> (Int, Int) in
                let n = s.count
                var p = 0
                while p < n, s[p] == l[p] { p += 1 }
                var q = 0
                while q < n, s[n - 1 - q] == l[l.count - 1 - q] { q += 1 }
                return (p, q)
            }
        }
        // `i` works when the bytes before it are unchanged (i <= prefix) and
        // so are the bytes after the insertion (shorter's tail from i <= suffix).
        let low = shorter.utf8.count - suffix
        let high = prefix
        guard low <= high else { return nil }
        let offsets = Array(stride(from: high, through: max(low, high - longestRun), by: -1))
        return (offsets, width)
    }

    /// The range at `offset` if exactly one whole character sits there.
    private static func character(at offset: Int, width: Int,
                                  in text: String) -> Range<String.Index>? {
        guard let start = index(atUTF8: offset, in: text),
              let end = index(atUTF8: offset + width, in: text),
              start < text.endIndex, text.index(after: start) == end else { return nil }
        return start..<end
    }

    /// The character boundary `offset` UTF-8 bytes in, if it is one.
    private static func index(atUTF8 offset: Int, in text: String) -> String.Index? {
        let utf8 = text.utf8
        guard offset >= 0, offset <= utf8.count else { return nil }
        return utf8.index(utf8.startIndex, offsetBy: offset).samePosition(in: text)
    }

    /// One candidate needs no hint. Several (a run of the same character)
    /// need the cursor to say which, read as UTF-16 or UTF-8: the editor's
    /// index may be in either.
    private static func pick<T>(_ options: [T], hint: Int?, in text: String,
                                cursorAt: (T) -> String.Index) -> T? {
        if options.count == 1 { return options[0] }
        guard let hint else { return nil }
        return options.first { option in
            let cursor = cursorAt(option)
            return text.utf16.distance(from: text.startIndex, to: cursor) == hint
                || text.utf8.distance(from: text.startIndex, to: cursor) == hint
        }
    }
}
