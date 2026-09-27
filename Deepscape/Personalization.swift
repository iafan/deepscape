//
//  Personalization.swift
//  Deepscape
//
//  A per-window personalization of the chrome around top-level toolbars: a `background`
//  fill drawn behind the strip (a solid color, a two-color gradient, a cover-fit image, or a
//  plugin app running as a wallpaper, bleeding slightly toward the content) and per-color
//  `tabBar` overrides for the top-level tab bar. Each part is optional; when everything
//  resolves to nothing there is nothing to draw and nothing to serialize.
//

import SwiftUI
import AppKit

/// An sRGB color with alpha, serialized as a `#RRGGBBAA` hex string.
struct RGBAColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Fully transparent colors contribute nothing.
    var isTransparent: Bool { alpha <= 0 }

    // MARK: - SwiftUI / AppKit bridging

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    init(_ nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.init(red: Double(c.redComponent),
                  green: Double(c.greenComponent),
                  blue: Double(c.blueComponent),
                  alpha: Double(c.alphaComponent))
    }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green),
                blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    // MARK: - Codable (as "#RRGGBBAA")

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let str = try container.decode(String.self)
        guard let parsed = RGBAColor(hex: str) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid color: \(str). Expected \"#RRGGBBAA\" or \"#RRGGBB\".")
        }
        self = parsed
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hexString)
    }

    /// Parses `#RRGGBB` (opaque) or `#RRGGBBAA`.
    init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("#") { h.removeFirst() }
        guard let int = UInt64(h, radix: 16) else { return nil }
        switch h.count {
        case 6:
            red = Double((int >> 16) & 0xFF) / 255
            green = Double((int >> 8) & 0xFF) / 255
            blue = Double(int & 0xFF) / 255
            alpha = 1
        case 8:
            red = Double((int >> 24) & 0xFF) / 255
            green = Double((int >> 16) & 0xFF) / 255
            blue = Double((int >> 8) & 0xFF) / 255
            alpha = Double(int & 0xFF) / 255
        default:
            return nil
        }
    }

    var hexString: String {
        let r = Int(round(red * 255))
        let g = Int(round(green * 255))
        let b = Int(round(blue * 255))
        let a = Int(round(alpha * 255))
        return String(format: "#%02x%02x%02x%02x", r, g, b, a)
    }
}

/// A two-color gradient. Either color may be absent; an absent color resolves to the
/// theme background at full transparency. Rendered from `start` (nearest the toolbar
/// edge) toward `end` (nearest the content), so a single color fades into nothing.
struct GradientColors: Codable, Equatable {
    var start: RGBAColor?
    var end: RGBAColor?

    init(start: RGBAColor? = nil, end: RGBAColor? = nil) {
        self.start = start
        self.end = end
    }

    private enum CodingKeys: String, CodingKey { case start, end }

    /// Nothing to render when both colors are missing or fully transparent.
    var isEffectivelyEmpty: Bool {
        let startBlank = start.map(\.isTransparent) ?? true
        let endBlank = end.map(\.isTransparent) ?? true
        return startBlank && endBlank
    }
}

/// A plugin app drawn as a toolbar fill, and the args it runs with. The app's manifest
/// declares `wallpaperMode`; its page fills the strip like an image would, without taking
/// input. Serialized as `{ "app": …, "args": { … } }`, with `args` omitted when empty.
struct AppWallpaper: Codable, Equatable {
    var app: String
    var args: [String: String]

    init(app: String, args: [String: String] = [:]) {
        self.app = app
        self.args = args
    }

    private enum CodingKeys: String, CodingKey { case app, args }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        app = try c.decode(String.self, forKey: .app)
        args = try c.decodeIfPresent([String: String].self, forKey: .args) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(app, forKey: .app)
        if !args.isEmpty { try c.encode(args, forKey: .args) }
    }
}

/// The fill drawn behind a window's top-level toolbars. One of a solid color, a two-color
/// gradient, an external image (cover-fit), or a plugin app running as a wallpaper.
/// Serialized as the `background` object of `personalize`, whose single present key selects
/// the kind.
enum PersonalizationBackground: Equatable {
    /// A flat fill of one color (with alpha).
    case solid(RGBAColor)
    /// A gradient running from the toolbar edge toward the content.
    case gradient(GradientColors)
    /// An external image, cover-fit (stretched to fill, cropped to fit). The path is
    /// absolute, or relative to the config file's directory (resolved on load).
    case image(String)
    /// A plugin app rendered in the strip (see `AppWallpaper`).
    case wallpaper(AppWallpaper)

    /// Nothing to render: a transparent solid, an empty gradient, a blank path, or no app.
    var isEffectivelyEmpty: Bool {
        switch self {
        case .solid(let color):
            return color.isTransparent
        case .gradient(let gradient):
            return gradient.isEffectivelyEmpty
        case .image(let path):
            return path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .wallpaper(let wallpaper):
            return wallpaper.app.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// The fill normalized for serialization: `nil` when there is nothing to draw.
    var normalized: PersonalizationBackground? { isEffectivelyEmpty ? nil : self }
}

// MARK: - Codable (as `{ "solid" | "gradient" | "image" | "wallpaper": … }`)

extension PersonalizationBackground: Codable {
    private enum CodingKeys: String, CodingKey { case solid, gradient, image, wallpaper }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let wallpaper = try container.decodeIfPresent(AppWallpaper.self, forKey: .wallpaper) {
            self = .wallpaper(wallpaper)
        } else if let path = try container.decodeIfPresent(String.self, forKey: .image) {
            self = .image(path)
        } else if let gradient = try container.decodeIfPresent(GradientColors.self, forKey: .gradient) {
            self = .gradient(gradient)
        } else if let solid = try container.decodeIfPresent(RGBAColor.self, forKey: .solid) {
            self = .solid(solid)
        } else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Empty background object. Expected one of \"solid\", \"gradient\", \"image\", \"wallpaper\"."))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .solid(let color): try container.encode(color, forKey: .solid)
        case .gradient(let gradient): try container.encode(gradient, forKey: .gradient)
        case .image(let path): try container.encode(path, forKey: .image)
        case .wallpaper(let wallpaper): try container.encode(wallpaper, forKey: .wallpaper)
        }
    }
}

/// Per-window color overrides for the top-level tab bar. Each color is optional: an absent
/// color keeps the theme default, so a present color is an explicit override. Serialized as
/// the `tabBar` object of `personalize` — synthesized `Codable` omits the absent (nil)
/// keys, so a disabled override is simply not written.
struct TabBarColors: Codable, Equatable {
    /// The area behind all the tab buttons (replaces the default darkening wash).
    var background: RGBAColor?
    /// The rest fill behind each non-selected tab (there is none by default).
    var inactiveButtonBackground: RGBAColor?
    /// The label color of non-selected tabs.
    var inactiveButtonText: RGBAColor?
    /// The selected tab's pill fill.
    var activeButtonBackground: RGBAColor?
    /// The selected tab's label color.
    var activeButtonText: RGBAColor?

    init(background: RGBAColor? = nil,
         inactiveButtonBackground: RGBAColor? = nil,
         inactiveButtonText: RGBAColor? = nil,
         activeButtonBackground: RGBAColor? = nil,
         activeButtonText: RGBAColor? = nil) {
        self.background = background
        self.inactiveButtonBackground = inactiveButtonBackground
        self.inactiveButtonText = inactiveButtonText
        self.activeButtonBackground = activeButtonBackground
        self.activeButtonText = activeButtonText
    }

    /// Nothing overridden — every color falls back to the theme default.
    var isEffectivelyEmpty: Bool {
        background == nil && inactiveButtonBackground == nil && inactiveButtonText == nil
            && activeButtonBackground == nil && activeButtonText == nil
    }

    /// Normalized for serialization: `nil` when no color is overridden.
    var normalized: TabBarColors? { isEffectivelyEmpty ? nil : self }
}

/// A window's personalization: the fill behind its top-level toolbars (`background`) and
/// per-color overrides for the top-level tab bar (`tabBar`). Serialized as the
/// `personalize` object. For backward compatibility a `personalize` that holds a bare
/// `solid`/`gradient`/`image` (the pre-`tabBar` shape) still decodes as the background.
struct Personalization: Equatable {
    var background: PersonalizationBackground?
    var tabBar: TabBarColors?

    init(background: PersonalizationBackground? = nil, tabBar: TabBarColors? = nil) {
        self.background = background
        self.tabBar = tabBar
    }

    /// Nothing to draw and nothing overridden.
    var isEffectivelyEmpty: Bool {
        (background?.isEffectivelyEmpty ?? true) && (tabBar?.isEffectivelyEmpty ?? true)
    }

    /// The personalization normalized for serialization: `nil` when it is effectively empty,
    /// with each part independently dropped when empty.
    var normalized: Personalization? {
        let nb = background?.normalized
        let nt = tabBar?.normalized
        if nb == nil && nt == nil { return nil }
        return Personalization(background: nb, tabBar: nt)
    }
}

// MARK: - Codable (as `{ "background": {…}, "tabBar": {…} }`, with legacy fallback)

extension Personalization: Codable {
    private enum CodingKeys: String, CodingKey { case background, tabBar }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let bg = try container.decodeIfPresent(PersonalizationBackground.self, forKey: .background)
        let tb = try container.decodeIfPresent(TabBarColors.self, forKey: .tabBar)
        if bg == nil && tb == nil {
            // Legacy shape: the fill enum sat directly under `personalize` as
            // `{ "solid" | "gradient" | "image": … }`. Decode it as the background.
            background = try? PersonalizationBackground(from: decoder)
        } else {
            background = bg
        }
        tabBar = tb
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(background, forKey: .background)
        try container.encodeIfPresent(tabBar, forKey: .tabBar)
    }
}
