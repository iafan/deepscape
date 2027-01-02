//
//  Workspace.swift
//  Deepscape
//

import Foundation

/// A list of windows, back-to-front (the last ends up on top): the shape of `session.json`,
/// project configs (`.deepscape/*.json`) and exported window layouts.
struct Workspace: Codable {
    var windows: [WindowConfig]

    /// The windows of the config file at `path`, each settled against the file (see
    /// `WindowConfig.resolveForConfigFile`). Throws when the file can't be read or is invalid.
    static func loadConfigFile(at path: String) throws -> [WindowConfig] {
        try read(from: Data(contentsOf: URL(fileURLWithPath: path))).windows.map { window in
            var window = window
            window.resolveForConfigFile(at: path, pathKeysForApp: PluginManager.shared.pathKeys)
            return window
        }
    }
}

extension Encodable {
    /// This value as JSON, formatted the one way Deepscape writes every layout — the session,
    /// exported windows and tabs, and the clipboard — so they all read the same.
    /// `sortedKeys` makes equal values give equal text.
    func layoutJSON(sortedKeys: Bool = false) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if sortedKeys { encoder.outputFormatting.insert(.sortedKeys) }
        return try? encoder.encode(self)
    }
}
