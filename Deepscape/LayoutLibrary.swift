//
//  LayoutLibrary.swift
//  Deepscape
//
//  The user's reusable layouts: `~/.deepscape/layouts/<name>.json`, each made by `ReusableLayout`.
//

import Foundation

enum LayoutLibrary {
    static var folder: URL { AppEnvironment.supportFile("layouts") }

    static func file(named name: String) -> URL {
        folder.appendingPathComponent(name).appendingPathExtension("json")
    }

    static func names() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".") }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: file(named: name).path)
    }

    static func save(_ layout: PaneConfig, as name: String) throws {
        guard let data = layout.layoutJSON() else { throw LayoutError(message: "The layout can’t be saved.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file(named: name), options: .atomic)
    }

    /// Whether `url` is one of these layouts, whose paths mean nothing until a project is chosen.
    static func contains(_ url: URL) -> Bool {
        url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
    }

    /// The layout in `url` as a tab of the project in `projectFolder`, named after it.
    static func open(_ url: URL, projectFolder: String) throws -> PaneConfig {
        try LayoutFile.decode(from: Data(contentsOf: url), baseDir: projectFolder).asTabContent
            .titled((projectFolder as NSString).lastPathComponent)
    }
}
