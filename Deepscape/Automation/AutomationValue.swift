//
//  AutomationValue.swift
//  Deepscape
//
//  Reads the JSON values of an automation request, with the errors a program gets for wrong ones.
//

import Foundation

enum AutomationValue {
    /// Trimmed text; nil for `null` or blank text, which clear a property.
    static func text(_ value: Any, _ key: String) throws -> String? {
        if value is NSNull { return nil }
        guard let text = value as? String else { throw badValue(key, "a string or null") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func flag(_ value: Any, _ key: String) throws -> Bool {
        guard isBoolean(value), let flag = value as? Bool else { throw badValue(key, "true or false") }
        return flag
    }

    /// Tells `true` from `1`, which both cast to `Bool` and to `NSNumber`.
    static func isBoolean(_ value: Any) -> Bool {
        CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
    }

    /// A program's relative path would resolve against Deepscape's own working directory.
    static func absolutePath(_ path: String, _ key: String) throws -> String {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { throw badValue(key, "a full path, or one starting with ~") }
        return expanded
    }

    static func badValue(_ key: String, _ expected: String) -> AutomationError {
        AutomationError(code: "bad-value", message: "“\(key)” must be \(expected)")
    }
}
