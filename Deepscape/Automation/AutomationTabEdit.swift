//
//  AutomationTabEdit.swift
//  Deepscape
//
//  The `edit-tab` command's properties: the Edit dialog's, under the names the config file format
//  uses. Properties left out keep their values and `null` clears one, so the reply, which holds
//  them all, can be sent back as it is.
//
//  An app stores its settings as text, but `bool` and `number` ones travel as JSON booleans and
//  numbers, like a tab's own properties.
//

import Foundation

enum AutomationTabEdit {
    /// Request keys that aren't properties.
    private static let envelope: Set<String> = ["id", "cmd", "tab"]

    static func edit(_ tab: Tab, in group: TabGroup, _ controller: WindowController,
                     _ parameters: [String: Any]) throws -> [String: Any] {
        var properties = controller.tabProperties(of: tab)
        let settings = declaredSettings(of: tab, controller)
        for (key, value) in parameters where !envelope.contains(key) {
            switch (key, properties.content) {
            case ("title", _):
                properties.title = try text(value, key)?.joiningLines() ?? ""
            case ("initialUrl", .browser(_, let autoOpen)):
                let url = try text(value, key).flatMap { InputResolver.resolve($0)?.url }
                properties.content = .browser(initialUrl: url, autoOpen: autoOpen)
            case ("autoOpen", .browser(let url, _)):
                properties.content = .browser(initialUrl: url, autoOpen: try flag(value, key))
            case ("initialDir", .terminal(_, let command, let autorun)):
                let dir = try text(value, key).map { try absolutePath($0, key) }
                properties.content = .terminal(initialDir: dir, command: command, autorun: autorun)
            case ("command", .terminal(let dir, _, let autorun)):
                properties.content = .terminal(initialDir: dir, command: try text(value, key), autorun: autorun)
            case ("autorun", .terminal(let dir, let command, _)):
                properties.content = .terminal(initialDir: dir, command: command, autorun: try flag(value, key))
            case ("args", .plugin(let args)):
                properties.content = .plugin(args: try merge(value, into: args, settings))
            default:
                let known = describe(properties, settings).keys.sorted().joined(separator: ", ")
                throw AutomationError(code: "unknown-property",
                                      message: "this tab has no “\(key)” to edit, only: \(known)")
            }
        }
        controller.applyTabProperties(properties, toTab: tab.id, in: group)
        return describe(properties, settings)
    }

    private static func describe(_ properties: TabProperties, _ settings: [AppProperty]) -> [String: Any] {
        var result: [String: Any] = ["title": properties.title.isEmpty ? NSNull() : properties.title]
        switch properties.content {
        case .browser(let initialUrl, let autoOpen):
            result["initialUrl"] = initialUrl?.absoluteString ?? NSNull()
            result["autoOpen"] = autoOpen
        case .terminal(let initialDir, let command, let autorun):
            result["initialDir"] = initialDir ?? NSNull()
            result["command"] = command ?? NSNull()
            result["autorun"] = autorun
        case .plugin(let args):
            result["args"] = settings.reduce(into: [String: Any]()) { result, setting in
                result[setting.key] = args[setting.key].map { json($0, for: setting) }
            }
        case .titleOnly:
            break
        }
        return result
    }

    // MARK: - App settings

    /// The settings a tab's app declares; empty for any other tab.
    private static func declaredSettings(of tab: Tab, _ controller: WindowController) -> [AppProperty] {
        guard case .plugin(let app) = tab.surface?.app else { return [] }
        return PluginManager.shared.properties(appName: app, projectDir: controller.initialDir)
    }

    /// `changes` laid over `args`, as the args the Edit dialog would store.
    private static func merge(_ changes: Any, into args: [String: String],
                              _ declared: [AppProperty]) throws -> [String: String] {
        guard let changes = changes as? [String: Any] else { throw badValue("args", "an object") }
        var values = AppPropertyFields.seed(declared, from: args)
        for (key, value) in changes {
            guard let property = declared.first(where: { $0.key == key }) else {
                let known = declared.map(\.key).joined(separator: ", ")
                throw AutomationError(code: "unknown-property",
                                      message: "the app has no setting “\(key)”, only: \(known)")
            }
            values[key] = try stored(value, for: property)
        }
        guard let merged = AppPropertyFields.args(declared, from: values) else {
            let missing = declared.filter { $0.required == true && (values[$0.key] ?? "").isEmpty }
            throw AutomationError(code: "bad-value",
                                  message: "the app requires: \(missing.map(\.key).joined(separator: ", "))")
        }
        return merged
    }

    /// The JSON value of a stored setting: the inverse of `stored`. Text that a hand-edited config
    /// left in a `bool` or `number` setting stays text.
    private static func json(_ value: String, for property: AppProperty) -> Any {
        switch property.type {
        case .bool: return Bool(value) ?? value
        // JSON can't hold the infinities and NaN that `Double` parses.
        case .number: return Int(value) ?? Double(value).flatMap { $0.isFinite ? $0 : nil } ?? value
        default: return value
        }
    }

    /// The text to store for a JSON value, empty for a cleared setting. Refuses what the dialog's
    /// field for `property` couldn't hold, except that a dynamic enum takes any value, since only
    /// the running app knows its choices.
    private static func stored(_ json: Any, for property: AppProperty) throws -> String {
        if json is NSNull { return "" }
        switch property.type {
        case .bool:
            return String(try flag(json, property.key))
        case .number:
            guard let number = json as? NSNumber, !isBoolean(json) else { throw badValue(property.key, "a number") }
            return number.stringValue
        default:
            return try text(json, property.key).map { try check($0, for: property) } ?? ""
        }
    }

    private static func check(_ value: String, for property: AppProperty) throws -> String {
        switch property.type {
        case .string, .bool, .number:
            break
        case .enum, .font:
            let choices = property.choices.map(\.value)
            guard property.hasDynamicOptions || choices.contains(value) else {
                throw badValue(property.key, "one of: " + choices.joined(separator: ", "))
            }
        case .file, .folder:
            return try absolutePath(value, property.key)
        case .time:
            guard value.wholeMatch(of: /([01][0-9]|2[0-3]):[0-5][0-9]/) != nil else {
                throw badValue(property.key, "a time as HH:MM")
            }
        case .rgbColor:
            guard value.wholeMatch(of: /#[0-9a-fA-F]{6}/) != nil else { throw badValue(property.key, "#rrggbb") }
        case .rgbaColor:
            guard value.wholeMatch(of: /#[0-9a-fA-F]{8}/) != nil else { throw badValue(property.key, "#rrggbbaa") }
        }
        return value
    }

    // MARK: - Values

    /// Trimmed text; nil for `null` or blank text, which clear a property.
    private static func text(_ value: Any, _ key: String) throws -> String? {
        if value is NSNull { return nil }
        guard let text = value as? String else { throw badValue(key, "a string or null") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func flag(_ value: Any, _ key: String) throws -> Bool {
        guard isBoolean(value), let flag = value as? Bool else { throw badValue(key, "true or false") }
        return flag
    }

    /// Tells `true` from `1`, which both cast to `Bool` and to `NSNumber`.
    private static func isBoolean(_ value: Any) -> Bool {
        CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
    }

    /// A program's relative path would resolve against Deepscape's own working directory.
    private static func absolutePath(_ path: String, _ key: String) throws -> String {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { throw badValue(key, "a full path, or one starting with ~") }
        return expanded
    }

    private static func badValue(_ key: String, _ expected: String) -> AutomationError {
        AutomationError(code: "bad-value", message: "“\(key)” must be \(expected)")
    }
}
