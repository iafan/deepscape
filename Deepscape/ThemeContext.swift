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

import AppKit
import SwiftUI
import WebKit

extension ColorScheme {
    /// The AppKit appearance Deepscape forces for this scheme. Windows and plain NSViews can't
    /// inherit a SwiftUI `ColorScheme`, so every site that pins the app's light/dark style
    /// (dialogs, tool windows, the About box, standalone overlays, web views) maps through here
    /// rather than re-deriving `.aqua`/`.darkAqua` itself.
    var nsAppearance: NSAppearance? { NSAppearance(named: self == .light ? .aqua : .darkAqua) }
}

extension NSAppearance {
    /// The light/dark scheme this appearance renders in — the inverse of
    /// `ColorScheme.nsAppearance`, for AppKit views that draw SwiftUI in their own style.
    var colorScheme: ColorScheme { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light }
}

extension NSView {
    /// Pins a hosted surface to `scheme`: this view (for AppKit/SwiftUI chrome inside it, such
    /// as an error overlay or a launch card) and its direct `WKWebView` child, whose appearance
    /// drives the page's `prefers-color-scheme` — reached through a `SurfaceHostView` to the
    /// page it holds. A web view otherwise keeps the style it was created with. Setting only on
    /// a change avoids a redundant restyle on every SwiftUI update.
    func applyColorScheme(_ scheme: ColorScheme) {
        let desired = scheme.nsAppearance
        if appearance?.name != desired?.name { appearance = desired }
        if let webView = subviews.first(where: { $0 is WKWebView }),
           webView.appearance?.name != desired?.name {
            webView.appearance = desired
        }
        (self as? SurfaceHostView)?.content?.applyColorScheme(scheme)
    }
}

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

    /// This theme's forced AppKit appearance — for pinning a window or view to the resolved
    /// light/dark style (see `ColorScheme.nsAppearance`).
    var appearance: NSAppearance? { scheme.nsAppearance }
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

    /// The theme for context-free chrome that follows the global style only (no window /
    /// tab override) — the About window, dialogs, standalone overlays. Equivalent to the
    /// no-scheme `themeColor(_:)`, bundled so those sites read colors the same way.
    var globalTheme: ThemeContext {
        ThemeContext(scheme: style.stringValue == "light" ? .light : .dark)
    }
}

/// A view that renders themed chrome/content and resolves the theme for its context.
/// Conformers supply only the two inputs that vary by host — the selected tab and the
/// inherited override scheme — and get the resolved themes (and their schemes) for free,
/// so the resolution wrappers aren't copied into every host (ContentView, PaneView, …).
protocol ThemeResolvingHost {
    /// The tab whose style drives this context's theme (nil for chrome with no selected tab).
    var themeSelectedTab: Tab? { get }
    /// The override forced onto this subtree by an ancestor (window / parent tab), or nil
    /// on a pure-inherit chain. See `PaneTreeView.inheritedScheme`.
    var themeInheritedScheme: ColorScheme? { get }
}

extension ThemeResolvingHost {
    /// Resolved theme for this context's content region (the selected tab's content).
    var contentTheme: ThemeContext {
        AppSettings.shared.contentTheme(forSelectedTab: themeSelectedTab, inherited: themeInheritedScheme)
    }
    /// Resolved theme for this context's toolbar/chrome.
    var toolbarTheme: ThemeContext {
        AppSettings.shared.toolbarTheme(forSelectedTab: themeSelectedTab, inherited: themeInheritedScheme)
    }
    var contentColorScheme: ColorScheme { contentTheme.scheme }
    var toolbarColorScheme: ColorScheme { toolbarTheme.scheme }
}

extension View {
    /// Apply a resolved theme to this subtree: pushes its scheme into the environment so
    /// system-adaptive colors we don't set explicitly — TextField placeholders, secondary
    /// text, focus rings — follow the theme rather than the window's OS appearance. The
    /// canonical place to consume a `ThemeContext` alongside its explicit `.bg`/`.fg`.
    func themed(_ theme: ThemeContext) -> some View {
        environment(\.colorScheme, theme.scheme)
    }
}
