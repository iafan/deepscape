//
//  GhosttyConfigSync.swift
//  Deepscape
//

import CoreText
import Foundation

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
        guard let templateURL = Bundle.main.resourceURL?
            .appendingPathComponent("resources/settings/ghostty.conf.template"),
              let template = try? String(contentsOf: templateURL, encoding: .utf8)
        else {
            sessionLog("GhosttyConfigSync: template not found")
            return false
        }

        let derived = fontValues().merging(keyboardValues()) { _, new in new }
        var next: [String: String] = [:]
        for variant in variants {
            next[variant] = ResourceServer.renderTemplate(template, variant: variant, derived: derived)
        }
        let nextBase = globalVariant() == "light" ? "light" : "dark"
        guard next != rendered || nextBase != baseVariant else { return false }

        rendered = next
        baseVariant = nextBase
        sessionLog("GhosttyConfigSync: rendered config changed (base variant \(nextBase))")
        NotificationCenter.default.post(name: didChange, object: nil)
        return true
    }

    // MARK: - Keyboard

    /// Template values derived from the keyboard settings:
    /// - `ghostty.optionAsAlt`: `terminal.optionAsAlt`, with "auto" as an empty value — an empty
    ///   `macos-option-as-alt` stays unset, which lets Ghostty pick by keyboard layout.
    private static func keyboardValues() -> [String: Any] {
        let optionAsAlt = SettingsStore.shared.string(forKey: "terminal.optionAsAlt")
        return ["ghostty.optionAsAlt": optionAsAlt == "auto" ? "" : optionAsAlt]
    }

    // MARK: - Font

    /// Line height of Ghostty's built-in JetBrains Mono, as a multiple of the font size
    /// (hhea ascent + descent). Ghostty draws with it when the configured family is generic
    /// or not installed, so it's the baseline `adjust-cell-height` scales from in that case.
    private static let builtInLineHeight = 1.32

    /// Template values derived from the terminal typography settings:
    /// - `ghostty.fontFamily`: the first family in `typography.fontMono`, or empty for a
    ///   generic stack — an empty `font-family` leaves Ghostty on its built-in font.
    /// - `ghostty.adjustCellHeight`: `typography.terminalLineHeight` (a CSS multiple of the
    ///   font size) as a percentage change of the font's natural line height, which is what
    ///   Ghostty's cell height starts from. A percentage, unlike a pixel delta, holds at every
    ///   font size and backing scale.
    private static func fontValues() -> [String: Any] {
        let store = SettingsStore.shared
        let family = ThemeFont.family(fromStack: store.string(forKey: "typography.fontMono"))
        let lineHeight = store.double(forKey: "typography.terminalLineHeight")
        var adjust = 0.0
        if lineHeight > 0 {
            adjust = (lineHeight / naturalLineHeight(family: family) - 1) * 100
        }
        return [
            "ghostty.fontFamily": family ?? "",
            "ghostty.adjustCellHeight": String(format: "%.1f%%", adjust),
        ]
    }

    /// The natural line height of `family` as a multiple of its size, falling back to the
    /// built-in font's when the family is unset or CoreText substitutes another one for it.
    private static func naturalLineHeight(family: String?) -> Double {
        guard let family else { return builtInLineHeight }
        let size: CGFloat = 100
        let font = CTFontCreateWithName(family as CFString, size, nil)
        guard (CTFontCopyFamilyName(font) as String).caseInsensitiveCompare(family) == .orderedSame
        else { return builtInLineHeight }
        return Double(CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)) / Double(size)
    }
}
