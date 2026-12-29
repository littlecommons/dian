//
//  ThemeTokens.swift
//  dian
//
//  The colour tokens and the accent palette, in one file the app and the
//  `dianWidgets` extension both compile (spec D8), so the widgets can't
//  drift from the app's paper and ink. `Theme` (Theme.swift) is still the
//  API the app uses; it reads these. Nothing here touches UserDefaults:
//  the user's accent choice is read in Settings.swift (`AccentChoice.current`)
//  and travels to the widgets inside their snapshot.
//

import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

enum DianPalette {
    /// Warm off-white paper (#FDFBF7) in light, true black in dark.
    static let paper = Color(light: Color(hex: 0xFDFBF7), dark: Color(hex: 0x000000))
    /// Slightly recessed surface for cards / drawers.
    static let surface = Color(light: Color(hex: 0xF6F2EA), dark: Color(hex: 0x0E0E0E))
    /// Charcoal/graphite ink (#2B2B2B) in light, muted gray in dark.
    static let ink = Color(light: Color(hex: 0x2B2B2B), dark: Color(white: 0.74))
    /// Faded pencil — secondary text & icons.
    static let faintInk = Color(light: Color(hex: 0x2B2B2B).opacity(0.45),
                                dark: Color(white: 0.74).opacity(0.45))
    /// Hairline rules, like a ruled notebook.
    static let hairline = Color(light: Color(hex: 0x2B2B2B).opacity(0.12),
                                dark: Color(white: 1.0).opacity(0.14))
}

enum AccentChoice: String, CaseIterable, Identifiable {
    case crimson      // default
    case blueprint
    case forest
    case amber
    case plum
    case graphite

    var id: String { rawValue }
    var label: String { rawValue.lowercased() }

    /// Adaptive colour for light/dark.
    var color: Color {
        switch self {
        case .crimson:   return Color(light: Color(hex: 0x9B2226), dark: Color(hex: 0xCB5C5C))
        case .blueprint: return Color(light: Color(hex: 0x2A4D9B), dark: Color(hex: 0x6E8FE0))
        case .forest:    return Color(light: Color(hex: 0x2F6D4F), dark: Color(hex: 0x67B08A))
        case .amber:     return Color(light: Color(hex: 0xB5730F), dark: Color(hex: 0xE0A83C))
        case .plum:      return Color(light: Color(hex: 0x6D2A6B), dark: Color(hex: 0xB06EAE))
        case .graphite:  return Color(light: Color(hex: 0x3A3A3A), dark: Color(hex: 0xAAAAAA))
        }
    }
}

// MARK: - Colour helpers

extension Color {
    /// Build a colour from a 0xRRGGBB hex literal.
    init(hex: UInt, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    /// Dynamic colour resolving differently for light vs. dark appearance.
    init(light: Color, dark: Color) {
        #if canImport(UIKit)
        self.init(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
        #elseif canImport(AppKit)
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? NSColor(dark) : NSColor(light)
        })
        #else
        self = light
        #endif
    }
}
