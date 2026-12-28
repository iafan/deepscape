//
//  ThemePreset.swift
//  Deepscape
//
//  A theme preset — a set of colors, or a set of typography values — and the rules for reading
//  one from JSON. Files may come from other people, and their values end up in stylesheets and
//  Ghostty's config, so every value is checked before it's used.
//

import Foundation

enum ThemePresetKind: String, CaseIterable {
    case colors, typography

    /// What this kind's setting keys start with. Preset files hold the keys without it.
    var keyPrefix: String { rawValue + "." }
}

struct ThemePreset {
    /// The filename without `.json` for a user preset; prefixed for the others (see
    /// `ThemePresetStore`).
    let id: String
    let kind: ThemePresetKind
    let name: String
    /// Every value of the kind, by key without its prefix.
    let values: [String: Any]
    /// The file's `meta` fields that Deepscape shows (`ThemePresetFile.metaFields`).
    let meta: [String: String]
}

/// The built-in presets' values and the choices each picker offers: what a file's values are
/// checked against, and what stands in for a missing or invalid one.
struct ThemePresetRules {
    let light: [String: Any]
    let dark: [String: Any]
    let typography: [String: Any]
    /// A typography key's allowed values, for keys that have a fixed list.
    let choices: [String: [String]]

    /// The defaults for a preset of `kind`. A theme's come from the Default theme whose
    /// background is closer in brightness to its own, so a filled-in color suits the rest.
    func defaults(for kind: ThemePresetKind, given values: [String: Any]) -> [String: Any] {
        guard kind == .colors else { return typography }
        guard let background = Self.luminance(values),
              let lightBackground = Self.luminance(light),
              let darkBackground = Self.luminance(dark) else { return dark }
        return abs(background - lightBackground) < abs(background - darkBackground) ? light : dark
    }

    private static func luminance(_ colors: [String: Any]) -> Double? {
        (colors["bg"] as? String).flatMap { ThemeRGB(hex: $0) }?.luminance
    }

    /// `value` in its stored form, or nil when `key` can't hold it.
    func normalized(_ value: Any, key: String, kind: ThemePresetKind) -> Any? {
        if kind == .colors { return (value as? String).flatMap { ThemeRGB(hex: $0) }?.hex }

        if let allowed = choices[key] {
            // A weight may be written as a bare number.
            let text = value as? String ?? Self.number(value).map { String(format: "%g", $0) }
            return text.flatMap { allowed.contains($0) ? $0 : nil }
        }
        if typography[key] is String {
            guard let text = value as? String, Self.isFontStack(text) else { return nil }
            return text
        }
        guard let number = Self.number(value), number.isFinite else { return nil }
        let inRange = key.contains("Margin") ? abs(number) <= 20 : (number > 0 && number <= 200)
        return inRange ? value : nil
    }

    /// A JSON number, leaving out booleans, which also bridge to `Double`.
    private static func number(_ value: Any) -> Double? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.doubleValue
    }

    /// A comma-separated list of font families, each quoted or a plain name. Anything else could
    /// end the CSS declaration or the Ghostty config line the value is written into.
    private static func isFontStack(_ text: String) -> Bool {
        let family = #"\s*(?:'[^'"\\\r\n;{}<>]+'|"[^'"\\\r\n;{}<>]+"|[\p{L}\p{N}_. -]+)\s*"#
        return text.contains(where: { !$0.isWhitespace })
            && text.range(of: "^\(family)(?:,\(family))*$", options: .regularExpression) != nil
    }
}

enum ThemePresetFile {
    /// The `meta` fields the theme editor shows. Any others stay in the file.
    static let metaFields = ["author", "url", "license", "description"]

    struct Contents {
        let name: String?
        let values: [String: Any]
        let meta: [String: String]
        /// One line per value the file holds but that can't be used.
        let problems: [String]
    }

    struct ReadError: LocalizedError {
        let errorDescription: String?
    }

    /// The file's JSON object as is, for a save that has to keep the fields it doesn't know.
    static func object(from data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ReadError(errorDescription: "the file doesn't hold a JSON object")
        }
        return object
    }

    static func read(_ data: Data, kind: ThemePresetKind, rules: ThemePresetRules) throws -> Contents {
        let object = try object(from: data)
        guard let stored = object[kind.rawValue] as? [String: Any] else {
            throw ReadError(errorDescription: "the file has no \"\(kind.rawValue)\" object")
        }
        let (values, problems) = complete(stored, kind: kind, rules: rules)
        let meta = (object["meta"] as? [String: Any] ?? [:])
            .filter { metaFields.contains($0.key) }
            .compactMapValues { $0 as? String }
            .filter { !$0.value.isEmpty }
        return Contents(name: object["name"] as? String, values: values, meta: meta, problems: problems)
    }

    /// `stored` reduced to the known keys, with a default for each missing or invalid value.
    static func complete(_ stored: [String: Any], kind: ThemePresetKind, rules: ThemePresetRules)
        -> (values: [String: Any], problems: [String]) {
        let defaults = rules.defaults(for: kind, given: stored)
        var values = defaults
        var problems: [String] = []
        for key in defaults.keys.sorted() {
            guard let raw = stored[key] else { continue }
            if let value = rules.normalized(raw, key: key, kind: kind) {
                values[key] = value
            } else {
                problems.append("invalid value for \(key): \(raw)")
            }
        }
        return (values, problems)
    }
}
