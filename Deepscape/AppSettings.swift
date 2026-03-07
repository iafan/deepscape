//
//  AppSettings.swift
//  Deepscape
//

import Foundation

class AppSettings {
    static let shared = AppSettings()

    // MARK: - Settings

    let controlTrafficLightsSeparately = Setting(key: "controlTrafficLightsSeparately", control: .toggle(default: false))
    let toolbarStyle = Setting(key: "toolbarStyle", control: .string(default: "large"))
    let defaultWindowX = Setting(key: "defaultWindowX", control: .integer(default: 25))
    let defaultWindowY = Setting(key: "defaultWindowY", control: .integer(default: 25))
    let defaultWindowWidth = Setting(key: "defaultWindowWidth", control: .integer(default: 50))
    let defaultWindowHeight = Setting(key: "defaultWindowHeight", control: .integer(default: 50))
    let dimInactiveWindowTabs = Setting(key: "dimInactiveWindowTabs", control: .toggle(default: true))
    let highlightActiveTab = Setting(key: "highlightActiveTab", control: .toggle(default: false))
    let highlightColor = Setting(key: "highlightColor", control: .color(default: "#007AFF"))
    let showShadow = Setting(key: "showShadow", control: .toggle(default: true))
    let windowInset = Setting(key: "windowInset", control: .integer(default: 1))
    let leaderKeyModifier = Setting(key: "leaderKeyModifier", control: .string(default: "command"))
    let zoomSize = Setting(key: "zoomSize", control: .integer(default: 95, range: 60...100))
    let zoomAnimate = Setting(key: "zoomAnimate", control: .toggle(default: true))
    let zoomLightbox = Setting(key: "zoomLightbox", control: .toggle(default: true))
    let highlightWhenNavigating = Setting(key: "highlightWhenNavigating", control: .toggle(default: true))
    let showNavigationCursor = Setting(key: "showNavigationCursor", control: .toggle(default: false))

    // MARK: - Init

    private lazy var allSettings: [Setting] = [
        controlTrafficLightsSeparately, toolbarStyle,
        defaultWindowX, defaultWindowY, defaultWindowWidth, defaultWindowHeight,
        dimInactiveWindowTabs, highlightActiveTab, highlightColor, showShadow,
        windowInset, leaderKeyModifier,
        zoomSize, zoomAnimate, zoomLightbox,
        highlightWhenNavigating, showNavigationCursor,
    ]

    init() {
        let store = SettingsStore.shared

        // Read existing settings.json (no-op if file doesn't exist yet)
        store.load()

        // Build defaults from setting descriptors and register them
        var defaults: [String: Any] = [:]
        for setting in allSettings {
            defaults[setting.id] = setting.defaultValue
        }
        store.registerDefaults(defaults)

        // Log any unrecognized keys from the JSON file
        store.reportUnknownKeys(knownKeys: Set(defaults.keys))

        // Create/update the file so all keys are present on disk
        store.save()

        // Begin watching for external edits
        store.startWatching()
    }
}
