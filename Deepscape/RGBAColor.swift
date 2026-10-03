//
//  RGBAColor.swift
//  Deepscape
//
//  An sRGB color with alpha stored as a `#RRGGBBAA` string: a window's personalization
//  colors (`Personalization`) and plugin apps' `rgbColor`/`rgbaColor` properties
//  (`AppPropertyFields`).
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
