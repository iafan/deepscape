//
//  GhosttyThemeFiles.swift
//  Deepscape
//
//  Finds the theme files of an installed Ghostty: the ones inside the app, and the user's own in
//  `~/.config/ghostty/themes`. Files are read in place, so the list follows Ghostty's updates.
//

import AppKit

enum GhosttyThemeFiles {
    /// Every theme's file by name. As in Ghostty, a user theme hides a bundled one of the same name.
    /// Empty when Ghostty isn't installed.
    static func all() -> [String: URL] {
        guard let app = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: "com.mitchellh.ghostty") else { return [:] }
        let bundled = app.appendingPathComponent("Contents/Resources/ghostty/themes")
        let user = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/ghostty/themes")
        return files(in: bundled).merging(files(in: user)) { _, user in user }
    }

    private static func files(in directory: URL) -> [String: URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return Dictionary(urls.map { ($0.lastPathComponent, $0) }) { first, _ in first }
    }
}
