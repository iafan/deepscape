//
//  ThemeSlot.swift
//  Deepscape
//
//  What theme presets are selected for, and how each selection maps to setting keys.
//

/// The three places a preset is selected for.
enum ThemeSlot: String, CaseIterable {
    case light = "theme.light"
    case dark = "theme.dark"
    case typography = "theme.typography"

    /// The setting holding the selected preset's id.
    var settingKey: String { rawValue }

    var kind: ThemePresetKind { self == .typography ? .typography : .colors }

    var defaultID: String {
        switch self {
        case .light: "builtin:default-light"
        case .dark: "builtin:default-dark"
        case .typography: "builtin:default"
        }
    }

    /// The setting key a preset's value is read under, e.g. `colors.bg.dark`.
    func valueKey(_ key: String) -> String {
        switch self {
        case .light: "colors.\(key).light"
        case .dark: "colors.\(key).dark"
        case .typography: "typography.\(key)"
        }
    }
}
