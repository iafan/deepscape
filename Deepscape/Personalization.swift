//
//  Personalization.swift
//  Deepscape
//
//  A per-window personalization that tints the chrome behind top-level toolbars. It can
//  be a solid color, a two-color gradient, or an external image (cover-fit). The fill is
//  drawn in the toolbar-strip region and bleeds slightly toward the content. When it
//  resolves to nothing (a transparent color, an empty gradient, or a missing path) there
//  is nothing to draw.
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

/// A window's personalization: the fill drawn behind its top-level toolbars. One of a
/// solid color, a two-color gradient, or an external image (cover-fit). Serialized as a
/// `personalize` object whose single present key selects the kind.
enum Personalization: Equatable {
    /// A flat fill of one color (with alpha).
    case solid(RGBAColor)
    /// A gradient running from the toolbar edge toward the content.
    case gradient(GradientColors)
    /// An external image, cover-fit (stretched to fill, cropped to fit). The path is
    /// absolute, or relative to the config file's directory (resolved on load).
    case image(String)

    /// Nothing to render: a transparent solid, an empty gradient, or a blank path.
    var isEffectivelyEmpty: Bool {
        switch self {
        case .solid(let color):
            return color.isTransparent
        case .gradient(let gradient):
            return gradient.isEffectivelyEmpty
        case .image(let path):
            return path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// The personalization normalized for serialization: `nil` when there is nothing to draw.
    var normalized: Personalization? { isEffectivelyEmpty ? nil : self }
}

// MARK: - Codable (as `{ "solid" | "gradient" | "image": … }`)

extension Personalization: Codable {
    private enum CodingKeys: String, CodingKey { case solid, gradient, image }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let path = try container.decodeIfPresent(String.self, forKey: .image) {
            self = .image(path)
        } else if let gradient = try container.decodeIfPresent(GradientColors.self, forKey: .gradient) {
            self = .gradient(gradient)
        } else if let solid = try container.decodeIfPresent(RGBAColor.self, forKey: .solid) {
            self = .solid(solid)
        } else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Empty personalize object. Expected one of \"solid\", \"gradient\", \"image\"."))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .solid(let color): try container.encode(color, forKey: .solid)
        case .gradient(let gradient): try container.encode(gradient, forKey: .gradient)
        case .image(let path): try container.encode(path, forKey: .image)
        }
    }
}
