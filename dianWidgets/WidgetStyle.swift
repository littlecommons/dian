//
//  WidgetStyle.swift
//  dianWidgets
//
//  dian's paper and ink on the home screen. The colours are the app's own
//  tokens (`ThemeTokens.swift`, compiled by both targets, D8); this file only
//  adds the widget's fonts and the small read-only glyphs.
//

import SwiftUI
import WidgetKit

enum WidgetStyle {
    static let paper = DianPalette.paper
    static let surface = DianPalette.surface
    static let ink = DianPalette.ink
    static let faintInk = DianPalette.faintInk
    static let hairline = DianPalette.hairline

    /// The accent travels in the snapshot: the extension can't read the
    /// app's defaults.
    static func accent(_ raw: String) -> Color {
        (AccentChoice(rawValue: raw) ?? .crimson).color
    }

    static func serif(_ style: Font.TextStyle) -> Font { .system(style, design: .serif) }
    static func label(_ style: Font.TextStyle = .caption) -> Font { .system(style, design: .monospaced) }

    static let weekdayDay = formatter("EEE d")
    static let longDay = formatter("EEEE d MMMM")

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        // dian writes in lowercase, and so do its days and months.
        f.weekdaySymbols = f.weekdaySymbols.map { $0.lowercased() }
        f.shortWeekdaySymbols = f.shortWeekdaySymbols.map { $0.lowercased() }
        f.monthSymbols = f.monthSymbols.map { $0.lowercased() }
        f.shortMonthSymbols = f.shortMonthSymbols.map { $0.lowercased() }
        return f
    }
}

/// The same read-only shapes `BulletGlyph` draws for an open task and an
/// event. Sharing `BulletGlyph` itself would drag `Entry` and the row into
/// the extension, so this repeats its two shapes at its proportions.
struct WidgetGlyph: View {
    let kind: WidgetItem.Kind
    var size: CGFloat = 12

    var body: some View {
        Group {
            switch kind {
            case .task:
                Circle()
                    .fill(WidgetStyle.ink)
                    .frame(width: size * 0.5, height: size * 0.5)
            case .event:
                Circle()
                    .strokeBorder(WidgetStyle.ink, lineWidth: 1.2)
                    .frame(width: size * 0.72, height: size * 0.72)
            }
        }
        .frame(width: size + 2, height: size)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Paper on the home screen; nothing behind the Lock Screen's vibrant
    /// families. Removable, so tinted and clear home screens take it away.
    func dianBackground(for family: WidgetFamily) -> some View {
        containerBackground(for: .widget) {
            switch family {
            case .systemSmall, .systemMedium, .systemLarge, .systemExtraLarge:
                WidgetStyle.paper
            default:
                Color.clear
            }
        }
    }
}

/// Row limits shrink at large text sizes; `+ n more` absorbs the rest.
enum WidgetRowBudget {
    static func rows(_ base: Int, for size: DynamicTypeSize) -> Int {
        if size >= .accessibility3 { return max(1, base - 2) }
        if size >= .accessibility1 { return max(1, base - 1) }
        return base
    }
}
