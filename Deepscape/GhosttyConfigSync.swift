//
//  GhosttyConfigSync.swift
//  Deepscape
//

import Foundation

enum GhosttyConfigSync {

    private static func path(for name: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return home + "/.deepscape/" + name
    }

    /// App-level base config (rendered for the global terminal variant). Provides the
    /// defaults a surface uses before its per-tab theme override is applied, plus the
    /// shared non-color settings (font, padding).
    static let basePath = path(for: "ghostty.conf")
    /// Per-variant configs applied to individual surfaces so a tab set to light renders
    /// a light terminal while a dark tab beside it stays dark.
    static let lightPath = path(for: "ghostty-light.conf")
    static let darkPath = path(for: "ghostty-dark.conf")

    /// Every managed config file, so callers (the file watcher) can react to any of them.
    static let managedPaths = [basePath, lightPath, darkPath]

    /// The variant used for the app-level base config: `terminalStyle`, falling back to
    /// the global `style` when it's set to "inherit".
    private static func globalVariant() -> String {
        var variant = SettingsStore.shared.string(forKey: "terminalStyle")
        if variant == "inherit" {
            variant = SettingsStore.shared.string(forKey: "style")
        }
        return variant
    }

    /// Render the base and both light/dark config files from the template. Each file is
    /// written only if its content changed. Returns true if any file was written.
    @discardableResult
    static func sync() -> Bool {
        guard let templateURL = Bundle.main.resourceURL?
            .appendingPathComponent("resources/settings/ghostty.conf.template"),
              let template = try? String(contentsOf: templateURL, encoding: .utf8)
        else {
            debugLog("GhosttyConfigSync: template not found")
            return false
        }

        var changed = false
        changed = write(template, variant: globalVariant(), to: basePath) || changed
        changed = write(template, variant: "light", to: lightPath) || changed
        changed = write(template, variant: "dark", to: darkPath) || changed
        return changed
    }

    /// Render `template` for `variant` and write it to `path`, but only if the rendered
    /// content differs from what's already on disk. Returns true if it wrote the file.
    private static func write(_ template: String, variant: String, to path: String) -> Bool {
        let rendered = ResourceServer.renderTemplate(template, variant: variant)

        let existing = try? String(contentsOfFile: path, encoding: .utf8)
        guard rendered != existing else { return false }

        let dir = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

        do {
            try rendered.write(toFile: path, atomically: true, encoding: .utf8)
            debugLog("GhosttyConfigSync: wrote \(path)")
            return true
        } catch {
            debugLog("GhosttyConfigSync: write failed for \(path): \(error)")
            return false
        }
    }
}
