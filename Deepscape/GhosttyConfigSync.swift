//
//  GhosttyConfigSync.swift
//  Deepscape
//

import Foundation

enum GhosttyConfigSync {

    private static let configPath: String = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return home + "/.deepscape/ghostty.conf"
    }()

    /// Render ghostty.conf.template with the current terminalStyle variant.
    /// Compare against current file on disk. Write only if content changed.
    /// Returns true if the file was actually written (i.e. content changed).
    @discardableResult
    static func sync() -> Bool {
        guard let templateURL = Bundle.main.resourceURL?
            .appendingPathComponent("resources/settings/ghostty.conf.template"),
              let template = try? String(contentsOf: templateURL, encoding: .utf8)
        else {
            debugLog("GhosttyConfigSync: template not found")
            return false
        }

        var variant = SettingsStore.shared.string(forKey: "terminalStyle")
        if variant == "inherit" {
            variant = SettingsStore.shared.string(forKey: "style")
        }
        let rendered = ResourceServer.renderTemplate(template, variant: variant)

        // Read current file on disk
        let existing = try? String(contentsOfFile: configPath, encoding: .utf8)

        guard rendered != existing else {
            debugLog("GhosttyConfigSync: no change")
            return false
        }

        // Ensure directory exists
        let dir = (configPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        do {
            try rendered.write(toFile: configPath, atomically: true, encoding: .utf8)
            debugLog("GhosttyConfigSync: wrote \(configPath)")
            return true
        } catch {
            debugLog("GhosttyConfigSync: write failed: \(error)")
            return false
        }
    }
}
