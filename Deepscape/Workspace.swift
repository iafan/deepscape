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
    /// `WindowConfig.resolveForConfigFile`). Nil, and logged, when the file is missing or invalid.
    static func loadConfigFile(at path: String) -> [WindowConfig]? {
        guard let data = FileManager.default.contents(atPath: path) else {
            sessionLog("Workspace: config file missing: \(path)")
            return nil
        }
        do {
            return try JSONDecoder().decode(Workspace.self, from: data).windows.map { window in
                var window = window
                window.resolveForConfigFile(at: path, resolvePathsForApp: PluginManager.shared.resolvePathsFor)
                return window
            }
        } catch {
            sessionLog("Workspace: failed to parse config at \(path): \(error)")
            return nil
        }
    }
}

extension Encodable {
    /// This value as JSON, formatted the one way Deepscape writes every layout — the session,
    /// exported windows and tabs, and the clipboard — so they all read the same.
    func layoutJSON() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try? encoder.encode(self)
    }
}
