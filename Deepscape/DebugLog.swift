//
//  DebugLog.swift
//  Deepscape
//

import Foundation

private let debugLogURL: URL = {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".deepscape")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("debug.log")
    try? Data().write(to: url) // clear on launch
    return url
}()

private let debugLogFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss.SSS"
    return f
}()

/// Appends a timestamped line to ~/.deepscape/debug.log.
/// The file is cleared on each app launch.
func debugLog(_ message: String) {
    let line = "\(debugLogFormatter.string(from: Date())): \(message)\n"
    if let data = line.data(using: .utf8) {
        if let handle = try? FileHandle(forWritingTo: debugLogURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        } else {
            try? data.write(to: debugLogURL)
        }
    }
}
