//
//  GhosttyTheme.swift
//  Deepscape
//
//  Turns a Ghostty theme file into a Deepscape theme's colors. A Ghostty theme covers the
//  terminal — background, foreground, cursor, selection and the 16 ANSI colors — so the rest
//  (headings, links, code, search matches, syntax) is derived from those.
//

import Foundation

enum GhosttyTheme {
    /// The theme's colors by Deepscape key, or nil without a background and foreground, which
    /// everything else builds on. `fallback` supplies ANSI colors the theme leaves out.
    static func colors(from text: String, fallback: (_ dark: Bool) -> [String: Any]) -> [String: Any]? {
        var options: [String: ThemeRGB] = [:]
        var palette: [Int: ThemeRGB] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].hasPrefix("#") else { continue }
            if parts[0] == "palette" {
                let entry = parts[1].split(separator: "=", maxSplits: 1)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if entry.count == 2, let index = Int(entry[0]), let color = ThemeRGB(hex: entry[1]) {
                    palette[index] = color
                }
            } else if let color = ThemeRGB(hex: parts[1]) {
                options[parts[0]] = color
            }
        }
        guard let bg = options["background"], let fg = options["foreground"] else { return nil }

        let defaults = fallback(bg.luminance < fg.luminance)
        let ansi = (0..<16).map { index in
            palette[index]
                ?? (defaults["terminalAnsi\(index)"] as? String).flatMap { ThemeRGB(hex: $0) }
                ?? fg
        }
        var colors = derived(bg: bg, fg: fg, ansi: ansi)
        colors["bg"] = bg
        colors["fg"] = fg
        colors["terminalCursor"] = options["cursor-color"] ?? fg
        colors["terminalCursorText"] = options["cursor-text"] ?? bg
        colors["selectionBg"] = options["selection-background"] ?? fg
        colors["selectionFg"] = options["selection-foreground"] ?? bg
        for (index, color) in ansi.enumerated() { colors["terminalAnsi\(index)"] = color }
        return colors.mapValues(\.hex)
    }

    /// The colors a Ghostty theme has no option for. Syntax and link colors keep the palette's
    /// hues, adjusted where one would be too faint: an ANSI color is meant to sit beside others,
    /// and some themes' bright black nearly matches the background.
    private static func derived(bg: ThemeRGB, fg: ThemeRGB, ansi: [ThemeRGB]) -> [String: ThemeRGB] {
        let codeBg = bg.mixed(with: fg, 0.04)
        let inlineCodeBg = bg.mixed(with: fg, 0.09)
        let orange = ansi[1].mixed(with: ansi[3], 0.5)
        let secondary = fg.mixed(with: bg, 0.4).readable(on: bg, ratio: 4.5)
        let syntax = { (color: ThemeRGB) in color.readable(on: codeBg, ratio: 3) }

        let matchBg = ansi[3]
        // One text color serves both match backgrounds, so it's the one whose weaker case is best.
        let matchFg = [ThemeRGB.black, .white].max {
            min($0.contrast(with: matchBg), $0.contrast(with: orange))
                < min($1.contrast(with: matchBg), $1.contrast(with: orange))
        } ?? .black

        return [
            "heading": fg.mixed(with: bg.strongestContrast, 0.3),
            "textSecondary": secondary,
            "link": ansi[4].readable(on: bg, ratio: 4.5),
            "inlineCodeBg": inlineCodeBg,
            "inlineCodeFg": ansi[5].readable(on: inlineCodeBg, ratio: 4.5),
            "codeBg": codeBg,
            "codeBorder": bg.mixed(with: fg, 0.16),
            "matchFg": matchFg,
            "matchBg": matchBg,
            "matchActiveBg": orange,
            "syntaxKeyword": syntax(ansi[5]),
            "syntaxString": syntax(ansi[2]),
            "syntaxComment": syntax(ansi[8]),
            "syntaxFunction": syntax(ansi[4]),
            "syntaxVariable": syntax(fg),
            "syntaxType": syntax(ansi[6]),
            "syntaxConstant": syntax(orange),
            "syntaxNumber": syntax(orange),
            "syntaxOperator": syntax(secondary),
            "syntaxPunctuation": syntax(fg.mixed(with: bg, 0.45)),
            "syntaxProperty": syntax(ansi[12]),
            "syntaxAttribute": syntax(ansi[3]),
            "syntaxTag": syntax(ansi[1]),
            "syntaxEscape": syntax(ansi[9]),
            "syntaxRegex": syntax(ansi[10]),
            "syntaxNamespace": syntax(ansi[13]),
            "syntaxBuiltin": syntax(ansi[14]),
            "syntaxParameter": syntax(fg.mixed(with: orange, 0.35)),
            "syntaxConstructor": syntax(ansi[11]),
            "syntaxLabel": syntax(ansi[12]),
        ]
    }
}
