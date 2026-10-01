//
//  GhosttyConfigSync.swift
//  Deepscape
//

import Foundation
import GhosttyKit

/// Renders Deepscape's terminal settings into Ghostty config text, held in memory and loaded
/// by `TerminalApp` via `ghostty_config_load_string` (Deepscape's libghostty overlay, see
/// `ghostty-ext/`). Main-thread only: settings changes arrive there, and `TerminalApp` reads
/// the rendered text there.
enum GhosttyConfigSync {

    /// Posted (on the main thread) when `sync()` finds the rendered config or the base variant
    /// changed, so `TerminalApp` reloads.
    static let didChange = Notification.Name("GhosttyConfigSync.didChange")

    /// Per-variant configs applied to individual surfaces so a tab set to light renders
    /// a light terminal while a dark tab beside it stays dark.
    static let variants = ["light", "dark"]

    /// Rendered config text keyed by variant.
    private static var rendered: [String: String] = [:]

    /// The variant used for the app-level base config: the defaults a surface uses before its
    /// per-tab theme override is applied. The global terminal style is always light or dark, so
    /// the base config is one of the variants rather than a third rendering that could drift.
    private(set) static var baseVariant = "dark"

    /// The rendered config text for `variant`, or nil before the first successful `sync()`.
    static func config(for variant: String) -> String? {
        dispatchPrecondition(condition: .onQueue(.main))
        return rendered[variant]
    }

    /// `terminalStyle`, falling back to the global `style` when it's set to "inherit".
    private static func globalVariant() -> String {
        var variant = SettingsStore.shared.string(forKey: "terminalStyle")
        if variant == "inherit" {
            variant = SettingsStore.shared.string(forKey: "style")
        }
        return variant
    }

    /// Re-render every variant from the template and the current settings. Posts `didChange`
    /// and returns true when the rendered text or the base variant changed, so a settings write
    /// that doesn't affect the terminal doesn't reload every surface.
    @discardableResult
    static func sync() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        // An app-wide libghostty switch rather than a config option (the overlay's, see
        // ghostty-ext/src/osc8_hover.zig), so it's set directly; settings changes reach here.
        ghostty_deepscape_set_osc8_hover(
            SettingsStore.shared.bool(forKey: "terminal.hoverLinksInPrograms"))
        guard let templateURL = Bundle.main.resourceURL?
            .appendingPathComponent("resources/settings/ghostty.conf.template"),
              let template = try? String(contentsOf: templateURL, encoding: .utf8)
        else {
            sessionLog("GhosttyConfigSync: template not found")
            return false
        }

        let derived = derivedValues()
        var next: [String: String] = [:]
        for variant in variants {
            next[variant] = ResourceServer.renderTemplate(template, variant: variant,
                                                          derived: derived)
        }
        let nextBase = globalVariant() == "light" ? "light" : "dark"
        guard next != rendered || nextBase != baseVariant else { return false }

        rendered = next
        baseVariant = nextBase
        sessionLog("GhosttyConfigSync: rendered config changed (base variant \(nextBase))")
        NotificationCenter.default.post(name: didChange, object: nil)
        return true
    }
}
