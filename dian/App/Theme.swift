//
//  Theme.swift
//  dian
//
//  The "pencil-on-paper" tokens. All colours adapt to light/dark automatically.
//

import SwiftUI

enum Theme {
    // The colours are DianPalette's (ThemeTokens.swift), shared with the
    // widget extension so the two can't drift (widgets spec D8).
    /// Warm off-white paper (#FDFBF7) in light, true black in dark.
    static let paper = DianPalette.paper
    /// Slightly recessed surface for cards / drawers.
    static let surface = DianPalette.surface
    /// Charcoal/graphite ink (#2B2B2B) in light, muted gray in dark.
    static let ink = DianPalette.ink
    /// Faded pencil — secondary text & icons.
    static let faintInk = DianPalette.faintInk
    /// Hairline rules, like a ruled notebook.
    static let hairline = DianPalette.hairline
    /// The single sharp accent — user-selectable in Settings (default crimson).
    static var accent: Color { AccentChoice.current.color }

    /// Hand-written feeling serif for headlines.
    static let serif = Font.system(.title2, design: .serif)
    static let serifLarge = Font.system(.largeTitle, design: .serif).weight(.semibold)
    /// Monospaced body for that "drafting" feel.
    static let mono = Font.system(.body, design: .monospaced)

    static func label(_ size: Font.TextStyle = .caption) -> Font {
        .system(size, design: .monospaced)
    }
}

// MARK: - Date helpers

extension Date {
    var startOfDay: Date { Calendar.current.startOfDay(for: self) }

    func isSameDay(as other: Date) -> Bool {
        Calendar.current.isDate(self, inSameDayAs: other)
    }

    var dayKey: String { DateKey.day(self) }

    var startOfMonth: Date {
        Calendar.current.dateInterval(of: .month, for: self)?.start ?? startOfDay
    }

    func adding(_ value: Int, _ component: Calendar.Component) -> Date {
        Calendar.current.date(byAdding: component, value: value, to: self) ?? self
    }
}

extension String {
    /// Keep at most `n` whitespace-separated words.
    func cappedToWords(_ n: Int) -> String {
        let parts = split(whereSeparator: { $0 == " " || $0 == "\n" })
        guard parts.count > n else { return self }
        return parts.prefix(n).joined(separator: " ")
    }

    var wordCount: Int {
        split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).count
    }

    /// Trim to `n` characters, cutting at a word boundary where one is close
    /// enough that the sentence doesn't end mid-word.
    func cappedToCharacters(_ n: Int) -> String {
        guard count > n else { return self }
        let cut = prefix(n)
        if let lastSpace = cut.lastIndex(of: " "), cut.distance(from: lastSpace, to: cut.endIndex) < 12 {
            return String(cut[cut.startIndex..<lastSpace])
        }
        return String(cut)
    }
}
