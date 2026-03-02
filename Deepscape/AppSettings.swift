//
//  AppSettings.swift
//  Deepscape
//

import Foundation

class AppSettings {
    static let shared = AppSettings()

    // MARK: - Settings

    let controlTrafficLightsSeparately = Setting(
        key: "controlTrafficLightsSeparately",
        name: "Control traffic lights separately",
        description: "When off, hiding the toolbar also hides the traffic lights.\n\nWhen on, adds a separate \"Show/Hide traffic lights\" option to the toolbar context menu.",
        control: .toggle(default: false)
    )

    let toolbarStyle = Setting(
        key: "toolbarStyle",
        name: "Default style",
        description: "The toolbar style used for new windows",
        control: .picker(default: "large", options: [
            (label: "Large", value: "large"),
            (label: "Compact", value: "compact"),
            (label: "Tiny", value: "tiny"),
        ])
    )

    let defaultWindowX = Setting(
        key: "defaultWindowX",
        name: "X",
        description: "Horizontal position of new windows",
        control: .integer(default: 25, unit: "%")
    )

    let defaultWindowY = Setting(
        key: "defaultWindowY",
        name: "Y",
        description: "Vertical position of new windows",
        control: .integer(default: 25, unit: "%")
    )

    let defaultWindowWidth = Setting(
        key: "defaultWindowWidth",
        name: "Width",
        description: "Default width of new windows",
        control: .integer(default: 50, unit: "%")
    )

    let defaultWindowHeight = Setting(
        key: "defaultWindowHeight",
        name: "Height",
        description: "Default height of new windows",
        control: .integer(default: 50, unit: "%")
    )

    let dimInactiveWindowTabs = Setting(
        key: "dimInactiveWindowTabs",
        name: "Dim tabs on inactive windows",
        description: "When enabled, the tab bar on unfocused windows is rendered at reduced opacity.",
        control: .toggle(default: true)
    )

    let highlightActiveTab = Setting(
        key: "highlightActiveTab",
        name: "Highlight active tab in focused window",
        description: "When enabled, the selected tab in the focused window uses a colored highlight instead of the default white capsule.",
        control: .toggle(default: false)
    )

    let highlightColor = Setting(
        key: "highlightColor",
        name: "Highlight color",
        description: "The color used to highlight the active tab in the focused window.",
        control: .color(default: "#007AFF")
    )

    let showShadow = Setting(
        key: "showShadow",
        name: "Show shadow",
        description: "Draws a subtle shadow below the toolbar to add depth.",
        control: .toggle(default: true)
    )

    let windowInset = Setting(
        key: "windowInset",
        name: "Window inset",
        description: "Shrinks each window by this many points on all sides.\n\nThe default of 1 pt gives flush tiling. Setting to 0 will cause a slight overlap because windows have a 1 pt outline.",
        control: .integer(default: 1, unit: "pt")
    )

    let leaderKeyModifier = Setting(
        key: "leaderKeyModifier",
        name: "Leader key combination",
        description: "The key combination that activates command mode.",
        control: .picker(default: "command", options: [
            (label: "⌘ Esc", value: "command"),
            (label: "⌥ Esc", value: "option"),
            (label: "⌃ Esc", value: "control"),
        ])
    )

    let zoomSize = Setting(
        key: "zoomSize",
        name: "Size",
        description: "Percentage of the screen. Default: 95%. Range: 60–100%.",
        control: .integer(default: 95, unit: "%", range: 60...100)
    )

    let zoomAnimate = Setting(
        key: "zoomAnimate",
        name: "Animate",
        description: "Smoothly animate the window resize.",
        control: .toggle(default: true)
    )

    let zoomLightbox = Setting(
        key: "zoomLightbox",
        name: "Lightbox",
        description: "Dim other windows with a semi-transparent overlay.",
        control: .toggle(default: true)
    )

    let highlightWhenNavigating = Setting(
        key: "highlightWhenNavigating",
        name: "Highlight when navigating",
        description: "Show a border around the focused window when navigating with keyboard in command mode.",
        control: .toggle(default: true)
    )

    let showNavigationCursor = Setting(
        key: "showNavigationCursor",
        name: "Window navigation dot indicator",
        description: "Show a dot at the virtual cursor position used by spatial navigation in command mode.",
        control: .toggle(default: false)
    )

    // MARK: - Groups

    lazy var groups: [SettingGroup] = [
        SettingGroup(name: "Toolbar Appearance", settings: [toolbarStyle, showShadow, controlTrafficLightsSeparately, dimInactiveWindowTabs, highlightActiveTab, highlightColor]),
        SettingGroup(name: "Default Window Geometry", settings: [
            defaultWindowX, defaultWindowY, defaultWindowWidth, defaultWindowHeight,
        ]),
        SettingGroup(name: "Window Appearance", settings: [windowInset, highlightWhenNavigating]),
        SettingGroup(name: "Leader Key (􀪗)", settings: [leaderKeyModifier]),
        SettingGroup(name: "Window Zoom (􀪗 Enter)", settings: [zoomSize, zoomAnimate, zoomLightbox]),
        SettingGroup(name: "Debug", settings: [showNavigationCursor]),
    ]

    // MARK: - Init

    init() {
        let store = SettingsStore.shared

        // Read existing settings.json (no-op if file doesn't exist yet)
        store.load()

        // Build defaults from setting descriptors and register them
        var defaults: [String: Any] = [:]
        for group in groups {
            for setting in group.settings {
                defaults[setting.id] = setting.defaultValue
            }
        }
        store.registerDefaults(defaults)

        // Log any unrecognized keys from the JSON file
        store.reportUnknownKeys(knownKeys: Set(defaults.keys))

        // Create/update the file so all keys are present on disk
        store.save()

        // Begin watching for external edits
        store.startWatching()
    }

    // MARK: - Convenience

    var allSettings: [Setting] {
        groups.flatMap(\.settings)
    }

    func search(_ query: String) -> [Setting] {
        let q = query.lowercased()
        return allSettings.filter {
            $0.name.lowercased().contains(q) || $0.description.lowercased().contains(q)
        }
    }
}
