//
//  AppSettings.swift
//  Deepscape
//

import Foundation

class AppSettings {
    static let shared = AppSettings()

    init() {
        UserDefaults.standard.register(defaults: [
            "toolbarStyle": ToolbarStyle.large.rawValue,
            "defaultWindowX": 25,
            "defaultWindowY": 25,
            "defaultWindowWidth": 50,
            "defaultWindowHeight": 50,
            "windowInset": 1,
        ])
    }

    var toolbarStyle: ToolbarStyle {
        let stored = UserDefaults.standard.string(forKey: "toolbarStyle") ?? ""
        return ToolbarStyle(rawValue: stored) ?? {
            // Migrate legacy compactToolbar bool
            if UserDefaults.standard.bool(forKey: "compactToolbar") { return .compact }
            return .large
        }()
    }

    var defaultWindowX: Int {
        get { UserDefaults.standard.integer(forKey: "defaultWindowX") }
        set { UserDefaults.standard.set(newValue, forKey: "defaultWindowX") }
    }

    var defaultWindowY: Int {
        get { UserDefaults.standard.integer(forKey: "defaultWindowY") }
        set { UserDefaults.standard.set(newValue, forKey: "defaultWindowY") }
    }

    var defaultWindowWidth: Int {
        get { UserDefaults.standard.integer(forKey: "defaultWindowWidth") }
        set { UserDefaults.standard.set(newValue, forKey: "defaultWindowWidth") }
    }

    var defaultWindowHeight: Int {
        get { UserDefaults.standard.integer(forKey: "defaultWindowHeight") }
        set { UserDefaults.standard.set(newValue, forKey: "defaultWindowHeight") }
    }

    var windowInset: CGFloat {
        CGFloat(UserDefaults.standard.integer(forKey: "windowInset"))
    }
}
