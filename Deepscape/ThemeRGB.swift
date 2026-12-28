//
//  ThemeRGB.swift
//  Deepscape
//
//  Color arithmetic for themes: mixing two colors, and measuring and enforcing WCAG contrast.
//  Free of AppKit, so theme files can be parsed and converted without a color space or a view.
//

import Foundation

/// An opaque sRGB color with 0…1 components.
struct ThemeRGB: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    static let black = ThemeRGB(red: 0, green: 0, blue: 0)
    static let white = ThemeRGB(red: 1, green: 1, blue: 1)

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Parses `#rrggbb`; the `#` is optional, as in Ghostty's theme files.
    init?(hex: String) {
        var digits = Substring(hex.trimmingCharacters(in: .whitespacesAndNewlines))
        if digits.hasPrefix("#") { digits = digits.dropFirst() }
        // `Int(_:radix:)` also accepts a sign, so the digits are checked on their own.
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = Int(digits, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255,
                  green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }

    /// Lowercase `#rrggbb`.
    var hex: String {
        let byte = { (component: Double) in Int((min(max(component, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(red), byte(green), byte(blue))
    }

    /// This color moved `amount` (0…1) of the way to `other`.
    func mixed(with other: ThemeRGB, _ amount: Double) -> ThemeRGB {
        ThemeRGB(red: red + (other.red - red) * amount,
                 green: green + (other.green - green) * amount,
                 blue: blue + (other.blue - blue) * amount)
    }

    /// WCAG relative luminance: 0 for black, 1 for white.
    var luminance: Double {
        let linear = { (c: Double) in c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio, 1…21.
    func contrast(with other: ThemeRGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Black or white, whichever stands out more against this color.
    var strongestContrast: ThemeRGB {
        contrast(with: .white) >= contrast(with: .black) ? .white : .black
    }

    /// This color moved toward black or white by the least that gives it `ratio` contrast on
    /// `background`; unchanged when it already has it.
    func readable(on background: ThemeRGB, ratio: Double) -> ThemeRGB {
        let pole = background.strongestContrast
        for step in 0...20 {
            let candidate = mixed(with: pole, Double(step) / 20)
            if candidate.contrast(with: background) >= ratio { return candidate }
        }
        return pole
    }
}
