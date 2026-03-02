//
//  KeySpec.swift
//  Deepscape
//

import Foundation

/// A parsed key specification: a macOS hardware keycode plus optional modifier flags.
/// Decodes from either a JSON string (`"ctrl+enter"`) or a JSON number (`36`).
struct KeySpec: Equatable, Codable {
    enum Modifier: String, CaseIterable {
        case ctrl, shift, alt, cmd
    }

    let keycode: UInt32
    let modifiers: Set<Modifier>

    init(keycode: UInt32, modifiers: Set<Modifier> = []) {
        self.keycode = keycode
        self.modifiers = modifiers
    }

    // MARK: - Parsing

    /// Parse a string like `"ctrl+enter"` or `"a"` into a KeySpec.
    /// Last `+`-separated segment is the key name; preceding segments are modifiers.
    static func parse(_ input: String) -> KeySpec? {
        let parts = input.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }

        let keyName = parts.last!
        let modParts = parts.dropLast()

        var mods = Set<Modifier>()
        for part in modParts {
            guard let mod = modifierAliases[part] else { return nil }
            mods.insert(mod)
        }

        guard let code = keyNameToCode[keyName] else { return nil }
        return KeySpec(keycode: code, modifiers: mods)
    }

    // MARK: - Codable

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let code = try? container.decode(UInt32.self) {
            self.keycode = code
            self.modifiers = []
        } else {
            let str = try container.decode(String.self)
            guard let spec = Self.parse(str) else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Invalid key spec: \(str)")
            }
            self.keycode = spec.keycode
            self.modifiers = spec.modifiers
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if modifiers.isEmpty {
            // Find the name for this keycode, or fall back to raw number
            if let name = Self.codeToKeyName[keycode] {
                try container.encode(name)
            } else {
                try container.encode(keycode)
            }
        } else {
            let modStr = modifiers.sorted(by: { $0.rawValue < $1.rawValue }).map(\.rawValue).joined(separator: "+")
            let keyStr = Self.codeToKeyName[keycode] ?? "\(keycode)"
            try container.encode("\(modStr)+\(keyStr)")
        }
    }

    // MARK: - Mappings

    private static let modifierAliases: [String: Modifier] = [
        "ctrl": .ctrl, "control": .ctrl,
        "shift": .shift,
        "alt": .alt, "opt": .alt, "option": .alt,
        "cmd": .cmd, "super": .cmd, "command": .cmd,
    ]

    static let keyNameToCode: [String: UInt32] = [
        // Special keys
        "enter": 36, "return": 36,
        "tab": 48,
        "space": 49,
        "backspace": 51, "delete": 51,
        "escape": 53, "esc": 53,
        "forwarddelete": 117,

        // Arrow keys
        "up": 126, "down": 125, "left": 123, "right": 124,

        // Navigation
        "home": 115, "end": 119,
        "pageup": 116, "pagedown": 121,

        // Letters a-z
        "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3,
        "g": 5, "h": 4, "i": 34, "j": 38, "k": 40, "l": 37,
        "m": 46, "n": 45, "o": 31, "p": 35, "q": 12, "r": 15,
        "s": 1, "t": 17, "u": 32, "v": 9, "w": 13, "x": 7,
        "y": 16, "z": 6,

        // Digits 0-9
        "0": 29, "1": 18, "2": 19, "3": 20, "4": 21,
        "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,

        // Symbols
        "-": 27, "=": 24,
        "[": 33, "]": 30,
        "\\": 42,
        ";": 41, "'": 39,
        ",": 43, ".": 47, "/": 44,
        "`": 50,

        // Modifier keys (left variants)
        "shift": 56, "ctrl": 59, "control": 59,
        "alt": 58, "opt": 58, "option": 58,
        "cmd": 55, "command": 55, "super": 55,

        // Function keys
        "f1": 122, "f2": 120, "f3": 99, "f4": 118,
        "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    private static let codeToKeyName: [UInt32: String] = {
        // Build reverse mapping, preferring primary names over aliases
        var map: [UInt32: String] = [:]
        let preferred: [String] = [
            "enter", "tab", "space", "backspace", "escape", "forwarddelete",
            "up", "down", "left", "right", "home", "end", "pageup", "pagedown",
        ]
        // First pass: add all entries
        for (name, code) in keyNameToCode {
            if map[code] == nil || preferred.contains(name) {
                map[code] = name
            }
        }
        return map
    }()
}
