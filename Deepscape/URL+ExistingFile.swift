//
//  URL+ExistingFile.swift
//  Deepscape
//
//  Reading a path found in text as a file on disk, shared by links in the terminal's output
//  (`TerminalContainer`) and paths pasted into a blank tab (`InputResolver`).
//

import Foundation

extension URL {
    /// `path` as an existing file or folder: `~/` expanded, a relative path joined to
    /// `directory`. Nil when nothing is there, or for a relative path without a `directory`.
    static func existingFile(atPath path: String, relativeTo directory: String? = nil) -> URL? {
        let expanded = (path as NSString).expandingTildeInPath
        let absolute: String
        if expanded.hasPrefix("/") {
            absolute = expanded
        } else if let directory {
            absolute = (directory as NSString).appendingPathComponent(expanded)
        } else {
            return nil
        }
        let standardized = (absolute as NSString).standardizingPath
        guard FileManager.default.fileExists(atPath: standardized) else { return nil }
        return URL(fileURLWithPath: standardized)
    }
}
