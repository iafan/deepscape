//
//  ThemeFont.swift
//  Deepscape
//
//  Resolves SwiftUI fonts from the theme's typography settings so in-pane chrome (run /
//  open cards, etc.) matches the configured families and sizes. Handles CSS-style font
//  stacks (first named family wins) and falls back to the matching system font when the
//  configured family is a generic keyword or unavailable.
//

import SwiftUI

enum ThemeFont {
    /// The regular UI font: `typography.fontRegular` at `typography.fontSizeRegular`.
    static func regular() -> Font {
        resolve(stack: SettingsStore.shared.string(forKey: "typography.fontRegular"),
                size: CGFloat(max(SettingsStore.shared.integer(forKey: "typography.fontSizeRegular"), 8)),
                weight: .regular,
                design: .default)
    }

    /// The terminal font: `typography.fontMono` at `typography.terminalFontSize` /
    /// `typography.terminalFontWeight`.
    static func terminal() -> Font {
        resolve(stack: SettingsStore.shared.string(forKey: "typography.fontMono"),
                size: CGFloat(max(SettingsStore.shared.integer(forKey: "typography.terminalFontSize"), 8)),
                weight: weight(SettingsStore.shared.string(forKey: "typography.terminalFontWeight")),
                design: .monospaced)
    }

    /// Build a font from a CSS-style family stack: the first named family is used, unless
    /// it's a generic keyword (or empty), in which case the system font of `design` is used.
    static func resolve(stack: String, size: CGFloat, weight: Font.Weight, design: Font.Design) -> Font {
        guard let family = family(fromStack: stack) else {
            return .system(size: size, weight: weight, design: design)
        }
        return .custom(family, fixedSize: size).weight(weight)
    }

    /// The first family named in a CSS-style font stack, or nil when it's a generic keyword
    /// (or empty) and the renderer's own default should be used. Shared with
    /// `GhosttyConfigSync`, so the terminal and the in-pane chrome read a stack the same way.
    static func family(fromStack stack: String) -> String? {
        let first = stack
            .split(separator: ",").first
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) } ?? ""
        let generics: Set<String> = ["", "monospace", "monospaced", "ui-monospace",
                                     "system-ui", "ui-sans-serif", "sans-serif", "serif"]
        return generics.contains(first.lowercased()) ? nil : first
    }

    /// Map a CSS numeric font-weight string ("100"…"900") to a SwiftUI `Font.Weight`.
    static func weight(_ value: String) -> Font.Weight {
        switch value {
        case "100": return .ultraLight
        case "200": return .thin
        case "300": return .light
        case "400": return .regular
        case "500": return .medium
        case "600": return .semibold
        case "700": return .bold
        case "800": return .heavy
        case "900": return .black
        default: return .regular
        }
    }
}
