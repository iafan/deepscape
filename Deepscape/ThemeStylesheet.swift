//
//  ThemeStylesheet.swift
//  Deepscape
//
//  Keeps open pages' `deepscape://theme.css` current. A page that links it copies the theme's
//  colors once, as it loads, so a theme selected or saved later would otherwise reach only pages
//  loaded afterwards. When a settings write changes the rendered stylesheet, this posts
//  `.themeStylesheetChanged` with a new `version`, and each web view's
//  `ThemeStylesheetController` has its frames that link theme.css re-fetch it as
//  `deepscape://theme.css?v=<version>` (see `resources/injected-scripts/theme-stylesheet`).
//  A light/dark switch needs none of this: both variants are in the one stylesheet.
//
//  The script runs in an isolated content world (`world`), in every frame — a plugin app's own
//  page may be an iframe inside it (a wallpaper pack's page) — so page scripts can't reach its
//  message handler or its refresh function; it still sees, and swaps, the page's links.
//

import WebKit

extension Notification.Name {
    /// The rendered `deepscape://theme.css` changed; `object` is the new version (`Int`).
    static let themeStylesheetChanged = Notification.Name("ThemeStylesheetChanged")
}

enum ThemeStylesheet {
    /// The world the script defines `__dsThemeRefresh` in, which native's refresh eval and the
    /// message handler share.
    static let world = WKContentWorld.world(name: "DeepscapeThemeStylesheet")

    /// The message-handler name a frame that links theme.css posts `register` to.
    static let handlerName = "themeStylesheet"

    /// At document end, once the page's own `<link>`s are parsed, so a frame can tell whether
    /// it links theme.css before registering.
    static let userScript = WKUserScript(
        source: JSPreprocessor.loadScript("theme-stylesheet"),
        injectionTime: .atDocumentEnd,
        forMainFrameOnly: false,
        in: world
    )

    /// Bumped on each change, so each refresh fetches a URL WebKit hasn't cached.
    private static var version = 0
    /// The stylesheet as last served. Nil until a page first loads it — until then there's
    /// no page to refresh.
    private static var lastServed: Data?

    /// Records the stylesheet `ResourceServer` served, as the baseline a change is measured from.
    static func served(_ data: Data) {
        lastServed = data
    }

    /// Called when settings change (`ResourceServer.invalidateTemplateCache`): posts
    /// `.themeStylesheetChanged` when the rendered stylesheet differs from the one served.
    /// Any settings write lands here, and most leave the theme's colors alone.
    static func settingsChanged() {
        guard let lastServed, let current = render(), current != lastServed else { return }
        self.lastServed = current
        version += 1
        sessionLog("ThemeStylesheet: theme.css changed, refreshing pages (v\(version))")
        NotificationCenter.default.post(name: .themeStylesheetChanged, object: version)
    }

    /// The stylesheet with these values in place of the selected presets', for previewing a theme
    /// that isn't saved. The one set of colors serves as both variants, so the result looks the
    /// same in a light and a dark page. Keys come without their prefix, as in a preset file.
    static func render(colors: [String: Any], typography: [String: Any]) -> String? {
        var values: [String: Any] = [:]
        for (slot, preset) in [(ThemeSlot.light, colors), (.dark, colors), (.typography, typography)] {
            for (key, value) in preset { values[slot.valueKey(key)] = value }
        }
        return template().map { ResourceServer.renderTemplate($0, derived: values) }
    }

    private static func render() -> Data? {
        template().map { Data(ResourceServer.renderTemplate($0).utf8) }
    }

    private static func template() -> String? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("resources/theme.css.template")
        else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
