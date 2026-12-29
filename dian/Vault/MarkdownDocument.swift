//
//  MarkdownDocument.swift
//  dian
//
//  Every page in dian is a markdown file. This is the codec: a small,
//  loss-tolerant parser for "frontmatter + `##` sections" documents.
//
//  The vault is app-owned, so we control both ends of this pipe — but the
//  format is deliberately plain so an exported vault opens cleanly in any
//  markdown reader.
//
//      ---
//      type: day
//      date: 2026-07-28
//      ---
//
//      ## Prelude
//
//      Woke up early.
//
//      ## Log
//
//      - [ ] Do homework <!--dian id=t_a1b2-->
//

import Foundation

// MARK: - Document

struct MarkdownDocument {
    /// Ordered frontmatter keys, so round-tripping doesn't shuffle the file.
    private(set) var keyOrder: [String] = []
    private var values: [String: String] = [:]

    /// Body sections in file order. A section with an empty heading is the
    /// preamble (content that appears before the first `##`).
    var sections: [Section] = []

    struct Section {
        var heading: String
        var body: String
    }

    init() {}

    // MARK: Frontmatter access

    subscript(key: String) -> String? {
        get { values[key] }
        set {
            if let newValue {
                if values[key] == nil { keyOrder.append(key) }
                values[key] = newValue
            } else {
                values[key] = nil
                keyOrder.removeAll { $0 == key }
            }
        }
    }

    func bool(_ key: String, default fallback: Bool = false) -> Bool {
        guard let raw = values[key] else { return fallback }
        return raw == "true" || raw == "yes" || raw == "1"
    }

    func int(_ key: String) -> Int? {
        guard let raw = values[key] else { return nil }
        return Int(raw)
    }

    func date(_ key: String) -> Date? {
        guard let raw = values[key] else { return nil }
        return DateKey.date(fromDay: raw)
    }

    mutating func set(_ key: String, _ value: String?) { self[key] = value }
    mutating func set(_ key: String, bool value: Bool) { self[key] = value ? "true" : "false" }
    mutating func set(_ key: String, int value: Int?) { self[key] = value.map(String.init) }
    mutating func set(_ key: String, day value: Date?) { self[key] = value.map(DateKey.day) }

    // MARK: Section access

    /// Read/write a section's body by heading. Writing to a heading that
    /// doesn't exist appends it; writing empty text leaves the section in
    /// place (headings are structural, not content).
    func body(of heading: String) -> String {
        sections.first { $0.heading.caseInsensitiveCompare(heading) == .orderedSame }?.body ?? ""
    }

    mutating func setBody(_ text: String, of heading: String) {
        if let idx = sections.firstIndex(where: {
            $0.heading.caseInsensitiveCompare(heading) == .orderedSame
        }) {
            sections[idx].body = text
        } else {
            sections.append(Section(heading: heading, body: text))
        }
    }

    /// Guarantee the given headings exist, in this order, after any preamble.
    mutating func ensureSections(_ headings: [String]) {
        for heading in headings where !sections.contains(where: {
            $0.heading.caseInsensitiveCompare(heading) == .orderedSame
        }) {
            sections.append(Section(heading: heading, body: ""))
        }
    }

    /// Non-empty lines of a section, with leading/trailing blank lines dropped.
    func lines(of heading: String) -> [String] {
        body(of: heading)
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    // MARK: - Parsing

    static func parse(_ text: String) -> MarkdownDocument {
        var doc = MarkdownDocument()
        var rest = Substring(text)

        // --- Frontmatter -------------------------------------------------
        if rest.hasPrefix("---\n") || rest.hasPrefix("---\r\n") {
            let afterOpen = rest.drop(while: { $0 != "\n" }).dropFirst()
            if let closeRange = afterOpen.range(of: "\n---") {
                let block = afterOpen[afterOpen.startIndex..<closeRange.lowerBound]
                for line in block.components(separatedBy: .newlines) {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    let key = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces)
                    guard !key.isEmpty else { continue }
                    let raw = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    doc[key] = unescape(raw)
                }
                // Skip past the closing fence and its newline.
                var after = afterOpen[closeRange.upperBound...]
                if after.hasPrefix("-") { after = after.drop(while: { $0 == "-" }) }
                if after.hasPrefix("\r") { after = after.dropFirst() }
                if after.hasPrefix("\n") { after = after.dropFirst() }
                rest = after
            }
        }

        // --- Sections ----------------------------------------------------
        var currentHeading = ""
        var buffer: [String] = []
        var inFence = false

        func flush() {
            // Serializing writes a blank line after each `## `, so parsing has
            // to drop it again or bodies grow a leading newline per round trip.
            let body = buffer.joined(separator: "\n").trimmingSurroundingBlankLines()
            // Drop an empty preamble; keep every explicit `##` section.
            if !(currentHeading.isEmpty && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                doc.sections.append(Section(heading: currentHeading, body: body))
            }
            buffer.removeAll()
        }

        for line in String(rest).components(separatedBy: .newlines) {
            // Never treat a `##` inside a fenced code block as a heading.
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inFence.toggle() }

            if !inFence, line.hasPrefix("## "), !line.hasPrefix("### ") {
                flush()
                currentHeading = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
            } else {
                buffer.append(line)
            }
        }
        flush()

        return doc
    }

    // MARK: - Serialising

    func serialize() -> String {
        var out = ""

        if !keyOrder.isEmpty {
            out += "---\n"
            for key in keyOrder {
                out += "\(key): \(Self.escape(values[key] ?? ""))\n"
            }
            out += "---\n\n"
        }

        for section in sections {
            if !section.heading.isEmpty {
                out += "## \(section.heading)\n\n"
            }
            let body = section.body.trimmingTrailingNewlines()
            if !body.isEmpty { out += body + "\n" }
            out += "\n"
        }

        return out.trimmingTrailingNewlines() + "\n"
    }

    /// Frontmatter is one-line-per-key, so newlines are escaped on write.
    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    private static func unescape(_ value: String) -> String {
        var out = ""
        var iterator = value.makeIterator()
        while let ch = iterator.next() {
            guard ch == "\\" else { out.append(ch); continue }
            switch iterator.next() {
            case "n":  out.append("\n")
            case "\\": out.append("\\")
            case let other?: out.append(other)
            case nil: out.append("\\")
            }
        }
        return out
    }
}

// MARK: - Date keys

/// The vault's canonical date formats. Fixed locale/timezone-independent
/// formatting so a vault written in one region reads identically in another.
enum DateKey {
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f
    }()

    /// "2026-07-28"
    static func day(_ date: Date) -> String { dayFormatter.string(from: date) }
    static func date(fromDay key: String) -> Date? { dayFormatter.date(from: key) }

    /// "2026-07"
    static func month(_ date: Date) -> String { monthFormatter.string(from: date) }
    static func date(fromMonth key: String) -> Date? { monthFormatter.date(from: key) }

    /// "2026-W31" — ISO week-of-year, so weeks are stable across locales.
    static func week(_ date: Date) -> String {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "%04d-W%02d", comps.yearForWeekOfYear ?? 0, comps.weekOfYear ?? 0)
    }

    static func date(fromWeek key: String) -> Date? {
        let parts = key.components(separatedBy: "-W")
        guard parts.count == 2, let year = Int(parts[0]), let week = Int(parts[1]) else { return nil }
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        var comps = DateComponents()
        comps.yearForWeekOfYear = year
        comps.weekOfYear = week
        comps.weekday = cal.firstWeekday
        return cal.date(from: comps)
    }

    /// "14:30" — minutes since midnight, for event times.
    static func time(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    static func minutes(fromTime key: String) -> Int? {
        let parts = key.components(separatedBy: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        return h * 60 + m
    }
}

// MARK: - String helpers

extension String {
    func trimmingTrailingNewlines() -> String {
        var s = self
        while s.hasSuffix("\n") || s.hasSuffix("\r") { s.removeLast() }
        return s
    }

    /// Drop blank lines at both ends, leaving interior blank lines alone —
    /// they're paragraph breaks and belong to the text.
    func trimmingSurroundingBlankLines() -> String {
        var lines = components(separatedBy: .newlines)
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }

    /// Collapse runs of whitespace and trim. What the rewrite rituals store, so
    /// a title typed with a stray double space doesn't carry it forever.
    var tidiedWhitespace: String {
        components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
