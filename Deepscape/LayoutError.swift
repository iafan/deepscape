//
//  LayoutError.swift
//  Deepscape
//
//  Why a layout or config file can't be opened, in words for the person or program that wrote it:
//  where the problem is, what's there and what should be. It covers JSON that doesn't decode, and
//  layouts that decode but would leave part of a window empty. The session restored at launch skips
//  that second check: a flaw in one window mustn't lose the others.
//

import Foundation

struct LayoutError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

extension Workspace {
    /// The windows in `data`, checked.
    static func read(from data: Data) throws -> Workspace {
        let workspace = try LayoutError.decode(Workspace.self, from: data)
        for (index, window) in workspace.windows.enumerated() {
            let path: [CodingKey] = [PathKey("windows"), PathKey(index), PathKey("scene")]
            if case .surface? = window.scene {
                throw LayoutError.surfaceWithoutGroup(at: path, in: data)
            }
            if let bare = window.scene?.surfaceInSplit(from: path) {
                throw LayoutError.surfaceWithoutGroup(at: bare, in: data)
            }
        }
        return workspace
    }
}

extension PaneConfig {
    /// The tab content in `data`, checked.
    static func read(from data: Data) throws -> PaneConfig {
        let pane = try LayoutError.decode(PaneConfig.self, from: data)
        if let bare = pane.surfaceInSplit(from: []) {
            throw LayoutError.surfaceWithoutGroup(at: bare, in: data)
        }
        return pane
    }

    /// The path of the first surface that's a split's own child, given this node's `path`. Only a
    /// group's tabs show surfaces, so it would be an empty pane.
    fileprivate func surfaceInSplit(from path: [CodingKey]) -> [CodingKey]? {
        for (index, child) in children.enumerated() {
            let childPath = path + [PathKey("children"), PathKey(index)]
            if case .split = self, case .surface = child { return childPath }
            if let found = child.surfaceInSplit(from: childPath) { return found }
        }
        return nil
    }
}

private struct PathKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(_ name: String) { (stringValue, intValue) = (name, nil) }
    init(_ index: Int) { (stringValue, intValue) = (String(index), index) }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { self.init(intValue) }
}

extension LayoutError {
    /// The values of the fields that take one of a few.
    private static let choices: [String: [String]] = [
        "type": PaneConfig.NodeType.allCases.map(\.rawValue),
        "orientation": PaneOrientation.allCases.map(\.rawValue),
        "toolbarStyle": ToolbarStyle.allCases.map(\.rawValue),
        "toolbarPosition": ToolbarPosition.allCases.map(\.rawValue),
    ]

    fileprivate static func surfaceWithoutGroup(at path: [CodingKey], in data: Data) -> LayoutError {
        LayoutError(message: place(path, in: data) + " is a surface with no group around it, so it has no tab "
            + "to show it in. Put it in a group: {\"type\": \"group\", \"children\": [the surface]}.")
    }

    fileprivate static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch let error as DecodingError {
            throw LayoutError(message: describe(error, in: data))
        }
    }

    private static func describe(_ error: DecodingError, in data: Data) -> String {
        switch error {
        case .keyNotFound(let key, let context):
            if context.codingPath.isEmpty, key.stringValue == "windows" {
                return "It has neither “windows”, a list of windows, nor a “type”, "
                    + "which makes it a tab’s layout."
            }
            return place(context.codingPath, in: data) + " has no “\(key.stringValue)”." + hint(key.stringValue)
        case .typeMismatch(let type, let context), .valueNotFound(let type, let context):
            return place(context.codingPath, in: data) + " must be \(name(of: type))"
                + (found(context.codingPath, in: data).map { ", not \($0)." } ?? ".")
                + hint(context.codingPath.last?.stringValue ?? "")
        case .dataCorrupted(let context):
            guard let key = context.codingPath.last else {
                let reason = (context.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
                return "It isn’t valid JSON." + (reason.map { " " + $0 } ?? "")
            }
            let place = place(context.codingPath, in: data)
            guard let found = found(context.codingPath, in: data) else {
                return "\(place): \(context.debugDescription)"
            }
            if context.debugDescription.contains("UUID") {
                return "\(place) must be a UUID, as `uuidgen` makes, not \(found)."
            }
            guard choices[key.stringValue] != nil else { return "\(place): \(context.debugDescription)" }
            return "\(place) can’t be \(found)." + hint(key.stringValue)
        @unknown default:
            return error.localizedDescription
        }
    }

    private static func hint(_ field: String) -> String {
        guard let values = choices[field]?.map({ "\"\($0)\"" }), let last = values.last else { return "" }
        return " Use " + values.dropLast().joined(separator: ", ") + " or " + last + "."
    }

    private static func name(of type: Any.Type) -> String {
        switch type {
        case is Bool.Type: return "true or false"
        case is String.Type: return "a string"
        case is any BinaryInteger.Type: return "a whole number"
        case is any BinaryFloatingPoint.Type: return "a number"
        default: return "\(type)".hasPrefix("Array") ? "a list" : "an object"
        }
    }

    /// What's at `path`, short enough to quote.
    private static func found(_ path: [CodingKey], in data: Data) -> String? {
        guard let text = JSONLocator.locate(path, in: data)?.text else { return nil }
        if text.hasPrefix("{") { return "an object" }
        if text.hasPrefix("[") { return "a list" }
        return text.count > 60 ? text.prefix(60) + "…" : text
    }

    /// `Line 14: windows[0].scene.children[1]`. JSON on a single line, as a program sends it, has no
    /// line worth naming.
    private static func place(_ path: [CodingKey], in data: Data) -> String {
        let name = path.reduce("") { name, key in
            if let index = key.intValue { return name + "[\(index)]" }
            return name.isEmpty ? key.stringValue : name + "." + key.stringValue
        }
        let isMultiline = data.contains(UInt8(ascii: "\n"))
        let line = isMultiline ? JSONLocator.locate(path, in: data).map { "Line \($0.line): " } : nil
        return (line ?? "") + (name.isEmpty ? "The layout" : name)
    }
}
