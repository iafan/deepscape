//
//  AppSettings.swift
//  Deepscape
//

import Combine
import Foundation
import SwiftUI

class AppSettings {
    static let shared = AppSettings()

    // MARK: - Settings

    let toolbarStyle = Setting(key: "toolbarStyle")
    let defaultWindowX = Setting(key: "defaultWindowX")
    let defaultWindowY = Setting(key: "defaultWindowY")
    let defaultWindowWidth = Setting(key: "defaultWindowWidth")
    let defaultWindowHeight = Setting(key: "defaultWindowHeight")
    let dimInactiveWindowTabs = Setting(key: "dimInactiveWindowTabs")
    let highlightActiveTab = Setting(key: "highlightActiveTab")
    let animateTabButtons = Setting(key: "animateTabButtons")
    let showShadow = Setting(key: "showShadow")
    let windowInset = Setting(key: "windowInset")
    let leaderKeyModifier = Setting(key: "leaderKeyModifier")
    let zoomSize = Setting(key: "zoomSize")
    let zoomAnimate = Setting(key: "zoomAnimate")
    let zoomLightbox = Setting(key: "zoomLightbox")
    let highlightWhenNavigating = Setting(key: "highlightWhenNavigating")
    let showNavigationCursor = Setting(key: "showNavigationCursor")
    let style = Setting(key: "style")
    let terminalStyle = Setting(key: "terminalStyle")
    let adaptiveToolbarTheme = Setting(key: "adaptiveToolbarTheme")
    let roundedPaneCorners = Setting(key: "roundedPaneCorners")
    let showSplitLines = Setting(key: "showSplitLines")

    // MARK: - Helpers

    func themeColor(_ baseKey: String) -> Color {
        let suffix = style.stringValue == "light" ? "light" : "dark"
        let hex = SettingsStore.shared.string(forKey: "\(baseKey).\(suffix)")
        return Color(hex: hex) ?? .gray
    }

    func themeColor(_ baseKey: String, for colorScheme: ColorScheme) -> Color {
        let suffix = colorScheme == .light ? "light" : "dark"
        let hex = SettingsStore.shared.string(forKey: "\(baseKey).\(suffix)")
        return Color(hex: hex) ?? .gray
    }

    /// The color scheme for a tab bar / toolbar, given the currently selected tab.
    /// Shared by the window's tab bar (ContentView) and split-pane tab bars (PaneView)
    /// so the theming rules can't drift between them. A per-tab `styleOverride` applies
    /// only to the tab's content (see `contentColorScheme`), not the tab bar around it.
    ///
    /// `inherited` is the scheme of the enclosing container (the parent tab's content
    /// scheme, for a nested pane), used as the base instead of the global style. It's
    /// nil at the top level, where the global style is the base.
    func toolbarColorScheme(forSelectedTab tab: Tab?, inherited: ColorScheme? = nil) -> ColorScheme {
        // An inherited scheme means an ancestor explicitly themed this subtree ("everything
        // inside is <scheme>"). That intent wins over the global defaults — including the
        // per-terminal default — for every descendant until one redefines its own style.
        if let inherited { return inherited }

        let base: ColorScheme = style.stringValue == "light" ? .light : .dark
        guard adaptiveToolbarTheme.boolValue else {
            return base
        }
        if tab?.surface?.app == .terminal {
            var variant = terminalStyle.stringValue
            if variant == "inherit" { variant = style.stringValue }
            return variant == "light" ? .light : .dark
        }
        return base
    }

    /// The color scheme for tab content, given the selected tab. A per-tab style
    /// override wins; otherwise it follows the toolbar scheme (which inherits from the
    /// enclosing container via `inherited`).
    func contentColorScheme(forSelectedTab tab: Tab?, inherited: ColorScheme? = nil) -> ColorScheme {
        if let override = tab?.styleOverride {
            return override == "light" ? .light : .dark
        }
        return toolbarColorScheme(forSelectedTab: tab, inherited: inherited)
    }

    // MARK: - Init

    init() {
        let store = SettingsStore.shared

        // Read existing settings.json (no-op if file doesn't exist yet)
        store.load()

        // Load defaults from the settings schema (covers all settings including
        // color-pairs and typography that have no Swift-side Setting mapping)
        var defaults: [String: Any] = [:]
        var knownKeys = Set<String>()
        if let schemaURL = Bundle.main.resourceURL?
            .appendingPathComponent("resources/settings/settings.json"),
           let data = try? Data(contentsOf: schemaURL),
           let groups = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for group in groups {
                guard let settings = group["settings"] as? [[String: Any]] else { continue }
                for entry in settings {
                    guard let key = entry["key"] as? String,
                          let defaultValue = entry["default"] else { continue }

                    // Color-pair entries with suffixes: expand the default array
                    // into flat keys (e.g. "colors.bg" + ["light","dark"] →
                    // "colors.bg.light" and "colors.bg.dark")
                    if let suffixes = entry["suffixes"] as? [String],
                       let values = defaultValue as? [Any],
                       suffixes.count == values.count {
                        for (i, suffix) in suffixes.enumerated() {
                            let flatKey = "\(key).\(suffix)"
                            defaults[flatKey] = values[i]
                            knownKeys.insert(flatKey)
                        }
                    } else {
                        defaults[key] = defaultValue
                        knownKeys.insert(key)
                    }
                }
            }
        }

        store.registerDefaults(defaults)

        // Log any unrecognized keys from the JSON file
        store.reportUnknownKeys(knownKeys: knownKeys)

        // Create/update the file so all keys are present on disk
        store.save()

        // Notify all window controllers when any setting changes
        store.onExternalChange = {
            GhosttyConfigSync.sync()
            DispatchQueue.main.async {
                for wc in WindowController.allControllers {
                    wc.objectWillChange.send()
                }
            }
        }

        // Begin watching for external edits
        store.startWatching()
    }
}
