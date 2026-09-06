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

/// One long-lived write handle, seeked to end once, so a log line is a single write
/// instead of an open/seek/close per call.
private let debugLogHandle: FileHandle? = {
    guard let handle = try? FileHandle(forWritingTo: debugLogURL) else { return nil }
    handle.seekToEndOfFile()
    return handle
}()

/// Serializes writes so `debugLog` can be called from any thread without interleaving
/// or racing on the shared handle.
private let debugLogQueue = DispatchQueue(label: "com.deepscape.debuglog")

/// Appends a timestamped line to ~/.deepscape/debug.log.
/// The file is cleared on each app launch.
///
/// The message string is built on the caller (an `@autoclosure` so no separate closure is
/// needed at the call site), but the file write is dispatched onto a serial queue — so the
/// synchronous open/seek/write/close no longer runs on the caller's thread (often the main
/// thread) on every log line.
func debugLog(_ message: @autoclosure () -> String) {
    let line = "\(debugLogFormatter.string(from: Date())): \(message())\n"
    guard let data = line.data(using: .utf8) else { return }
    debugLogQueue.async {
        if let handle = debugLogHandle {
            handle.write(data)
        } else {
            try? data.write(to: debugLogURL)
        }
    }
}
