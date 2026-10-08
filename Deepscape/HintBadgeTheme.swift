//
//  HintBadgeTheme.swift
//  Deepscape
//
//  The look of keyboard hint navigation's badges, resolved once from the theme for both of its
//  renderers: a page's content script draws them as DOM elements (`json`, sent by
//  `HintNavigationController`), and a terminal draws them natively (`style`, for `HintBadgeView`
//  via `TerminalHintController`). The renderers differ because a page's badges must live inside
//  each frame's own document; their look comes only from here.
//

import AppKit
import SwiftUI

struct HintBadgeTheme {
    /// Find-match colors (`MatchColors`), as bare `#`+hex CSS literals.
    let background: String
    let foreground: String
    /// The regular UI font's CSS-style family stack.
    let fontStack: String
    /// 0.75× the regular UI font size, in points.
    let fontSize: Int

    /// The theme's badge look for `view`'s resolved light/dark appearance.
    init(for view: NSView?) {
        let colors = MatchColors(for: view)
        let store = SettingsStore.shared
        background = colors.bg
        foreground = colors.fg
        fontStack = store.string(forKey: "typography.fontRegular")
        let baseSize = store.integer(forKey: "typography.fontSizeRegular")
        fontSize = max(1, Int((Double(baseSize) * 0.75).rounded()))
    }

    /// `{bg,fg,font,fontSize}` as a JS object literal, for the page's content script.
    /// JSON-encoded so the font stack's quotes can't break the embedding.
    var json: String {
        let style: [String: Any] = [
            "bg": background,
            "fg": foreground,
            "font": fontStack,
            "fontSize": fontSize,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: style),
              let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    /// The same look for a native badge, bold like the page's.
    var style: HintBadgeStyle {
        HintBadgeStyle(
            background: RGBAColor(hex: background)?.color ?? .yellow,
            foreground: RGBAColor(hex: foreground)?.color ?? .black,
            font: ThemeFont.resolve(stack: fontStack, size: CGFloat(fontSize),
                                    weight: .bold, design: .default))
    }
}
