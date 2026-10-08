//
//  MatchColors.swift
//  Deepscape
//
//  The theme's search-match colors (`colors.matchFg`, `colors.matchBg`,
//  `colors.matchActiveBg`) for a view's resolved light/dark appearance, as bare `#`+hex
//  CSS literals, for the overlays that mark matches: find's match boxes
//  (`TabViewStore+Find`) and hint navigation's badges — a page's (`HintNavigationController`)
//  and a terminal's (`TerminalHintController`, parsed back through `RGBAColor`).
//  `TabContentContainerView` keeps `webView.appearance` in sync with the content theme, so the
//  appearance picks the variant the page itself is shown in.
//

import AppKit

struct MatchColors {
    let fg: String
    let bg: String
    let activeBg: String

    init(for view: NSView?) {
        let dark = view?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let suffix = dark ? "dark" : "light"
        let store = SettingsStore.shared
        fg = Self.cssHex(store.string(forKey: "colors.matchFg.\(suffix)"))
        bg = Self.cssHex(store.string(forKey: "colors.matchBg.\(suffix)"))
        activeBg = Self.cssHex(store.string(forKey: "colors.matchActiveBg.\(suffix)"))
    }

    /// The colors as a JS object, `{fg, bg, activeBg}`.
    var dictionary: [String: String] {
        ["fg": fg, "bg": bg, "activeBg": activeBg]
    }

    /// Reduce a stored color to a bare `#`+hex CSS literal, dropping anything else so the value
    /// can't break out of the JS or CSS it's embedded in. Falls back to a visible color if
    /// non-hex.
    private static func cssHex(_ raw: String) -> String {
        let hex = raw.filter { $0.isHexDigit }
        return hex.count >= 3 ? "#" + hex : "#888888"
    }
}
