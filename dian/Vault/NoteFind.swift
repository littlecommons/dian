//
//  NoteFind.swift
//  dian
//
//  Find in a note: every
//  case-insensitive match, which one you're on, previous/next with the wrap
//  said out loud, and the "3 of 12" counter. Pure: it reads the editor's text
//  and never rewrites it. Positions are UTF-16 offsets, the currency of the
//  text views, so a long note with a common word is matched in one pass.
//

import Foundation

enum NoteFind {
    enum Direction: Equatable {
        /// The first match at or after the cursor, without moving anything.
        /// What typing a query does.
        case fromCursor
        case next
        case previous
    }

    /// Where a step landed.
    struct Step: Equatable {
        let index: Int
        /// The step went past the last match to the first, or before the
        /// first to the last.
        let wrapped: Bool
    }

    /// What the find bar shows: which match (nil before one is chosen) of
    /// how many.
    struct Status: Equatable {
        var index: Int?
        var count: Int
        static let empty = Status(index: nil, count: 0)
    }

    /// The counter caps its display here; stepping still goes one by one.
    static let displayCap = 999

    /// Every non-overlapping, case-insensitive match of `query`, in order.
    static func matches(of query: String, in text: String) -> [Range<Int>] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        let haystack = text as NSString
        var found: [Range<Int>] = []
        var searchStart = 0
        while searchStart < haystack.length {
            let range = haystack.range(of: query, options: [.caseInsensitive],
                                       range: NSRange(location: searchStart,
                                                      length: haystack.length - searchStart))
            guard range.location != NSNotFound, range.length > 0 else { break }
            found.append(range.location..<(range.location + range.length))
            searchStart = range.location + range.length
        }
        return found
    }

    /// The match a step lands on, from what's selected now (nil: nothing,
    /// the cursor at the start). With a match selected, next and previous go
    /// one along; otherwise next goes to the first match at or after the
    /// cursor and previous to the last one before it. Nil with no matches.
    static func step(_ direction: Direction, matches: [Range<Int>],
                     selection: Range<Int>?) -> Step? {
        guard !matches.isEmpty else { return nil }
        let last = matches.count - 1
        if direction != .fromCursor, let selection,
           let current = matches.firstIndex(of: selection) {
            switch direction {
            case .next:
                return current == last ? Step(index: 0, wrapped: true)
                                       : Step(index: current + 1, wrapped: false)
            case .previous:
                return current == 0 ? Step(index: last, wrapped: true)
                                    : Step(index: current - 1, wrapped: false)
            case .fromCursor:
                break
            }
        }
        let cursor = selection?.lowerBound ?? 0
        switch direction {
        case .fromCursor, .next:
            if let index = matches.firstIndex(where: { $0.lowerBound >= cursor }) {
                return Step(index: index, wrapped: false)
            }
            return Step(index: 0, wrapped: direction == .next)
        case .previous:
            if let index = matches.lastIndex(where: { $0.lowerBound < cursor }) {
                return Step(index: index, wrapped: false)
            }
            return Step(index: last, wrapped: true)
        }
    }

    /// "3 of 12", "3 of 999+", "none", or nothing for an empty query. With
    /// matches but none chosen yet, just the count: "12".
    static func counter(query: String, index: Int?, count: Int) -> String {
        guard !query.isEmpty else { return "" }
        guard count > 0 else { return "none" }
        let total = count > displayCap ? "\(displayCap)+" : "\(count)"
        guard let index else { return total }
        return "\(index + 1) of \(total)"
    }

    /// What VoiceOver says when a step wraps.
    static func wrapAnnouncement(_ direction: Direction) -> String {
        direction == .previous ? "wrapped to the last" : "wrapped to the first"
    }
}
