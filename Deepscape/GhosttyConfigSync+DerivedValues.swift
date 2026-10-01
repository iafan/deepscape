//
//  GhosttyConfigSync+DerivedValues.swift
//  Deepscape
//
//  Template values `GhosttyConfigSync` computes from settings rather than reading them as
//  stored: a setting whose Ghostty form differs from its own (an "auto" that must leave the
//  option unset, a CSS line height turned into a cell-height percentage) or that drives
//  several options at once. The template refers to them under the `ghostty.` prefix.
//

import CoreText
import Foundation

extension GhosttyConfigSync {
    /// Every derived template value, keyed by its `ghostty.*` placeholder.
    static func derivedValues() -> [String: Any] {
        [fontValues(), keyboardValues(), cursorValues(), clipboardValues()]
            .reduce(into: [:]) { $0.merge($1) { _, new in new } }
    }

    // MARK: - Keyboard

    /// Template values derived from the keyboard settings:
    /// - `ghostty.optionAsAlt`: `terminal.optionAsAlt`, with "auto" as an empty value — an empty
    ///   `macos-option-as-alt` stays unset, which lets Ghostty pick by keyboard layout.
    private static func keyboardValues() -> [String: Any] {
        let optionAsAlt = SettingsStore.shared.string(forKey: "terminal.optionAsAlt")
        return ["ghostty.optionAsAlt": optionAsAlt == "auto" ? "" : optionAsAlt]
    }

    // MARK: - Cursor

    /// Template values derived from the cursor settings:
    /// - `ghostty.cursorStyle`: `terminal.cursorStyle`, with "auto" as an empty value, which
    ///   leaves `cursor-style` at Ghostty's block.
    /// - `ghostty.cursorBlink`: empty while `terminal.cursorBlink` is on — unset, unlike `true`,
    ///   still lets programs turn blinking off with DEC mode 12 — and `false` when it's off.
    /// - `ghostty.shellIntegrationFeatures`: always `ssh-terminfo` and `ssh-env`, so ssh to a
    ///   host without the `xterm-ghostty` terminfo still works. `no-cursor` joins them for an
    ///   explicit shape, because shell integration otherwise draws a bar at every prompt
    ///   whatever `cursor-style` says. "auto" keeps that bar: it's the shape Auto stands for.
    private static func cursorValues() -> [String: Any] {
        let store = SettingsStore.shared
        let style = store.string(forKey: "terminal.cursorStyle")
        let explicit = style != "auto"
        var features = ["ssh-terminfo", "ssh-env"]
        if explicit { features.append("no-cursor") }
        return [
            "ghostty.cursorStyle": explicit ? style : "",
            "ghostty.cursorBlink": store.bool(forKey: "terminal.cursorBlink") ? "" : "false",
            "ghostty.shellIntegrationFeatures": features.joined(separator: ","),
        ]
    }

    // MARK: - Clipboard

    /// Template values derived from the clipboard settings:
    /// - `ghostty.copyOnSelect`: `terminal.copyOnSelect` as `clipboard` or `none`, since a bool
    ///   would render as `1`/`0`, which this enum option rejects. `clipboard` is the only mode
    ///   that copies on macOS, which has no `primary` selection.
    private static func clipboardValues() -> [String: Any] {
        let copyOnSelect = SettingsStore.shared.bool(forKey: "terminal.copyOnSelect")
        return ["ghostty.copyOnSelect": copyOnSelect ? "clipboard" : "none"]
    }

    // MARK: - Font

    /// Line height of Ghostty's built-in JetBrains Mono, as a multiple of the font size
    /// (hhea ascent + descent). Ghostty draws with it when the configured family is generic
    /// or not installed, so it's the baseline `adjust-cell-height` scales from in that case.
    private static let builtInLineHeight = 1.32

    /// Template values derived from the terminal typography settings:
    /// - `ghostty.fontFamily`: the first family in `typography.fontMono`, or empty for a
    ///   generic stack — an empty `font-family` leaves Ghostty on its built-in font.
    /// - `ghostty.adjustCellHeight`: `typography.terminalLineHeight` (a CSS multiple of the
    ///   font size) as a percentage change of the font's natural line height, which is what
    ///   Ghostty's cell height starts from. A percentage, unlike a pixel delta, holds at every
    ///   font size and backing scale.
    private static func fontValues() -> [String: Any] {
        let store = SettingsStore.shared
        let family = ThemeFont.family(fromStack: store.string(forKey: "typography.fontMono"))
        let lineHeight = store.double(forKey: "typography.terminalLineHeight")
        var adjust = 0.0
        if lineHeight > 0 {
            adjust = (lineHeight / naturalLineHeight(family: family) - 1) * 100
        }
        return [
            "ghostty.fontFamily": family ?? "",
            "ghostty.adjustCellHeight": String(format: "%.1f%%", adjust),
        ]
    }

    /// The natural line height of `family` as a multiple of its size, falling back to the
    /// built-in font's when the family is unset or CoreText substitutes another one for it.
    private static func naturalLineHeight(family: String?) -> Double {
        guard let family else { return builtInLineHeight }
        let size: CGFloat = 100
        let font = CTFontCreateWithName(family as CFString, size, nil)
        guard (CTFontCopyFamilyName(font) as String).caseInsensitiveCompare(family) == .orderedSame
        else { return builtInLineHeight }
        let height = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
        return Double(height / size)
    }
}
