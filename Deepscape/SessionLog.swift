//
//  SessionLog.swift
//  Deepscape
//

import Foundation

private let sessionLogURL: URL = {
    let url = AppEnvironment.logFile
    try? Data().write(to: url) // clear on launch
    return url
}()

private let sessionLogFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss.SSS"
    return f
}()

/// One long-lived write handle, seeked to end once, so a log line is a single write
/// instead of an open/seek/close per call.
private let sessionLogHandle: FileHandle? = {
    guard let handle = try? FileHandle(forWritingTo: sessionLogURL) else { return nil }
    handle.seekToEndOfFile()
    return handle
}()

/// Serializes writes so `sessionLog` can be called from any thread without interleaving
/// or racing on the shared handle.
private let sessionLogQueue = DispatchQueue(label: "com.deepscape.sessionlog")

/// Appends a timestamped line to the session log (~/.deepscape/session.log, or
/// session-debug.log for a debug build). The file is cleared on each app launch.
///
/// Logging is not gated on build configuration — a release build writes here too, which is
/// why the name is session-, not debug-scoped.
///
/// The message string is built on the caller (an `@autoclosure` so no separate closure is
/// needed at the call site), but the file write is dispatched onto a serial queue, keeping
/// the synchronous handle write off the caller's thread (often the main thread).
func sessionLog(_ message: @autoclosure () -> String) {
    let line = "\(sessionLogFormatter.string(from: Date())): \(message())\n"
    guard let data = line.data(using: .utf8) else { return }
    sessionLogQueue.async {
        if let handle = sessionLogHandle {
            handle.write(data)
        } else {
            try? data.write(to: sessionLogURL)
        }
    }
}
