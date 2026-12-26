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
    let animateTabSelection = Setting(key: "animateTabSelection")
    let animateHighlightedTabs = Setting(key: "animateHighlightedTabs")
    let alwaysShowTabCloseButtons = Setting(key: "alwaysShowTabCloseButtons")
    let tintNonPinnedTabs = Setting(key: "tintNonPinnedTabs")
    let highlightRecentlyUsedTabs = Setting(key: "highlightRecentlyUsedTabs")
    let windowInset = Setting(key: "windowInset")
    let topEdgeGlow = Setting(key: "topEdgeGlow")
    let leaderKeyModifier = Setting(key: "leaderKeyModifier")
    let zoomSize = Setting(key: "zoomSize")
    let highlightWhenNavigating = Setting(key: "highlightWhenNavigating")
    let showNavigationCursor = Setting(key: "showNavigationCursor")
    let visualizeDragAreas = Setting(key: "visualizeDragAreas")
    let downgradeAudioCapabilities = Setting(key: "downgradeAudioCapabilities")
    let style = Setting(key: "style")
    let terminalStyle = Setting(key: "terminalStyle")
    let replaceLastTabWithNewTab = Setting(key: "replaceLastTabWithNewTab")
    let confirmMultiTabClose = Setting(key: "confirmMultiTabClose")
    let newWindowTab = Setting(key: "newWindowTab")
    let roundedPaneCorners = Setting(key: "roundedPaneCorners")
    let showSplitLines = Setting(key: "showSplitLines")
    let enableAdblock = Setting(key: "enableAdblock")
    let unwrapTrackingURLs = Setting(key: "unwrapTrackingURLs")
    let showLinkURLOnHover = Setting(key: "showLinkURLOnHover")
    let loadBackgroundTabs = Setting(key: "loadBackgroundTabs")
    let tabFocusesLinks = Setting(key: "tabFocusesLinks")
    let tabCyclesWithinTab = Setting(key: "tabCyclesWithinTab")
    let keyboardHintNavigation = Setting(key: "keyboardHintNavigation")
    let customUserAgentEnabled = Setting(key: "customUserAgent.enabled")
    let customUserAgent = Setting(key: "customUserAgent.value")
    let searchEnginePrefix = Setting(key: "searchEngine.prefix")
    let silentRedirectPatterns = Setting(key: "silentRedirect.patterns")
    let silentRedirectAbortPatterns = Setting(key: "silentRedirect.abortPatterns")
    let silentRedirectTimeout = Setting(key: "silentRedirect.timeout")
    let useSystemNotifications = Setting(key: "notifications.useSystem")
    let allowNotificationsWhenActive = Setting(key: "notifications.allowWhenActive")
    let updateChannel = Setting(key: "updateChannel")
    let suspendUnderPressure = Setting(key: "memory.suspendUnderPressure")
    let tabMemoryLimitEnabled = Setting(key: "memory.tabLimitEnabled")
    let tabMemoryLimitGB = Setting(key: "memory.tabLimitGB")
    let automationEnabled = Setting(key: "automation.enabled")

    // MARK: - Helpers

    func themeColor(_ baseKey: String, for colorScheme: ColorScheme) -> Color {
        let suffix = colorScheme == .light ? "light" : "dark"
        let hex = SettingsStore.shared.string(forKey: "\(baseKey).\(suffix)")
        return Color(hex: hex) ?? .gray
    }

    /// Maps a stored style-override string to an explicit color scheme, or `nil` when
    /// it defers to inheritance. `"light"`/`"dark"` force that scheme; `"inherit"`, `nil`,
    /// and anything else mean "no override — keep inheriting." Shared by the window- and
    /// tab-level overrides that seed `inheritedScheme` down the pane tree.
    func schemeOverride(_ value: String?) -> ColorScheme? {
        switch value {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    /// The color scheme for a tab bar / toolbar. The toolbar always follows the
    /// enclosing container's resolved theme, never the kind of content a tab holds:
    /// a terminal is rendered inside a container, so its own theme belongs to the
    /// tab's content, not to the chrome around it.
    ///
    /// `inherited` is the explicit style override an ancestor forced onto this subtree
    /// (the window override, or a parent tab's `styleOverride`), propagated unchanged
    /// through nodes that don't override. It's nil when nothing in the chain — window or
    /// any ancestor tab — has overridden, i.e. a pure "inherit" chain, where the global
    /// style is the base.
    func toolbarColorScheme(forSelectedTab tab: Tab? = nil, inherited: ColorScheme? = nil) -> ColorScheme {
        // An inherited scheme means an ancestor explicitly themed this subtree ("everything
        // inside is <scheme>"). That intent wins over the global default for every
        // descendant until one redefines its own style.
        if let inherited { return inherited }
        return style.stringValue == "light" ? .light : .dark
    }

    /// The color scheme for tab content, given the selected tab. A per-tab style
    /// override wins; otherwise a terminal uses the default terminal theme, and any
    /// other content follows the container's resolved theme (`toolbarColorScheme`).
    func contentColorScheme(forSelectedTab tab: Tab?, inherited: ColorScheme? = nil) -> ColorScheme {
        if let override = tab?.styleOverride {
            return override == "light" ? .light : .dark
        }
        // A terminal with no explicit override uses the default terminal theme — but only
        // on a pure-inherit chain (no window or ancestor-tab override), which takes
        // precedence. `inherited` carries only an actual override, so this now fires at
        // any depth of an all-inherit chain, not just at the window root.
        if inherited == nil, tab?.surface?.app == .terminal {
            var variant = terminalStyle.stringValue
            if variant == "inherit" { variant = style.stringValue }
            return variant == "light" ? .light : .dark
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
        var choices: [String: [String]] = [:]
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

                    if let options = entry["options"] as? [[String: Any]] {
                        choices[key] = options.compactMap { $0["value"] as? String }
                    }
                }
            }
        }

        store.registerDefaults(defaults)
        store.registerChoices(choices)

        // Log any unrecognized keys from the JSON file
        store.reportUnknownKeys(knownKeys: knownKeys)

        // Create/update the file so all keys are present on disk
        store.save()

        // Notify all window controllers when any setting changes
        store.onExternalChange = {
            GhosttyConfigSync.sync()
            DispatchQueue.main.async {
                BrowserSettingsSync.shared.settingsDidChange()
                // Reflect a notifications-enabled toggle into the "Allow Notifications…" menu item.
                SystemNotificationForwarder.shared.refreshAuthorization()
                TabUsageTracker.shared.settingsDidChange()
                AutomationServer.shared.settingsDidChange()
                for wc in WindowController.allControllers {
                    wc.objectWillChange.send()
                }
            }
        }

        // Begin watching for external edits
        store.startWatching()
    }
}
