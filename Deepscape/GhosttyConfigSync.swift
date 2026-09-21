//
//  GhosttyConfigSync.swift
//  Deepscape
//

import Foundation

enum GhosttyConfigSync {

    /// A debug build renders its own `ghostty-<variant>-debug.conf` so its terminal tweaks
    /// don't overwrite a stable copy's configs in the shared ~/.deepscape.
    private static func path(for name: String) -> String {
        AppEnvironment.perBuildSupportFile(name).path
    }

    /// Per-variant configs applied to individual surfaces so a tab set to light renders
    /// a light terminal while a dark tab beside it stays dark.
    static let lightPath = path(for: "ghostty-light.conf")
    static let darkPath = path(for: "ghostty-dark.conf")

    /// App-level base config: the defaults a surface uses before its per-tab theme
    /// override is applied. The global terminal style is always light or dark, so the
    /// base is byte-identical to one of the variant files — it aliases that file rather
    /// than writing a third copy that could drift.
    static var basePath: String { globalVariant() == "light" ? lightPath : darkPath }

    /// Every managed config file, so callers (the file watcher) can react to any of them.
    static let managedPaths = [lightPath, darkPath]

    /// The variant used for the app-level base config: `terminalStyle`, falling back to
    /// the global `style` when it's set to "inherit".
    private static func globalVariant() -> String {
        var variant = SettingsStore.shared.string(forKey: "terminalStyle")
        if variant == "inherit" {
            variant = SettingsStore.shared.string(forKey: "style")
        }
        return variant
    }

    /// Render both light/dark config files from the template. Each file is written only if
    /// its content changed. Returns true if any file was written. The app-level base config
    /// is not a separate file — `basePath` aliases whichever variant matches the global
    /// terminal style.
    @discardableResult
    static func sync() -> Bool {
        guard let templateURL = Bundle.main.resourceURL?
            .appendingPathComponent("resources/settings/ghostty.conf.template"),
              let template = try? String(contentsOf: templateURL, encoding: .utf8)
        else {
            sessionLog("GhosttyConfigSync: template not found")
            return false
        }

        var changed = false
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
            sessionLog("GhosttyConfigSync: wrote \(path)")
            return true
        } catch {
            sessionLog("GhosttyConfigSync: write failed for \(path): \(error)")
            return false
        }
    }
}
