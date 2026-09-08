//
//  ThemeContext.swift
//  Deepscape
//
//  A fully-resolved theme for one rendering context: the effective color scheme
//  (after window / tab overrides and the terminal-default special case) together
//  with the theme colors that scheme implies.
//
//  The resolution rules live in `AppSettings` (`schemeOverride` / `toolbarColorScheme`
//  / `contentColorScheme`). This type is the single value those rules produce, so a
//  view is handed one resolved theme and never re-derives the scheme or refetches a
//  color by string key. Build one with `AppSettings.contentTheme(...)` /
//  `toolbarTheme(...)` and pass it down.
//

import SwiftUI

/// The resolved theme for a context: its effective `ColorScheme` plus the colors it
/// implies. Only `scheme` is stored (so equality is by scheme); colors are read live
/// from `AppSettings`, staying current if the palette settings change.
struct ThemeContext: Equatable {
    /// The effective scheme after all overrides — what colors are resolved against.
    let scheme: ColorScheme

    /// The context background (`colors.bg`) at the resolved scheme.
    var bg: Color { AppSettings.shared.themeColor("colors.bg", for: scheme) }
    /// The context foreground (`colors.fg`) at the resolved scheme.
    var fg: Color { AppSettings.shared.themeColor("colors.fg", for: scheme) }

    /// Any theme color pair (e.g. `"colors.bg"`) resolved at this scheme — for the
    /// less common colors that don't warrant a named accessor.
    func color(_ baseKey: String) -> Color {
        AppSettings.shared.themeColor(baseKey, for: scheme)
    }

    /// The scheme as the `"light"`/`"dark"` string some AppKit-facing APIs expect.
    var styleName: String { scheme == .light ? "light" : "dark" }
}

extension AppSettings {
    /// The resolved content theme for a context (the selected tab's content region),
    /// bundling `contentColorScheme(forSelectedTab:inherited:)` with its colors.
    func contentTheme(forSelectedTab tab: Tab?, inherited: ColorScheme? = nil) -> ThemeContext {
        ThemeContext(scheme: contentColorScheme(forSelectedTab: tab, inherited: inherited))
    }

    /// The resolved toolbar/chrome theme for a context, bundling
    /// `toolbarColorScheme(forSelectedTab:inherited:)` with its colors.
    func toolbarTheme(forSelectedTab tab: Tab? = nil, inherited: ColorScheme? = nil) -> ThemeContext {
        ThemeContext(scheme: toolbarColorScheme(forSelectedTab: tab, inherited: inherited))
    }
}
