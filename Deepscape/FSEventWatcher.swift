//
//  FSEventWatcher.swift
//  Deepscape
//

import CoreServices

// FSEvents C callback — must be a non-capturing closure
let fsEventCallback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
    guard let info else { return }
    let handler = Unmanaged<FSWatchHandler>.fromOpaque(info).takeUnretainedValue()
    let cPaths = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
    var paths: [String] = []
    for i in 0..<numEvents {
        paths.append(String(cString: cPaths[i]))
    }
    handler.callback(paths)
}

final class FSWatchHandler: @unchecked Sendable {
    let callback: ([String]) -> Void
    init(_ callback: @escaping ([String]) -> Void) {
        self.callback = callback
    }
}

/// Encapsulates an FSEvent stream watching a single directory path.
class FSEventWatcher {
    private var stream: FSEventStreamRef?
    private var watchHandler: FSWatchHandler?

    /// Start watching a directory for file-level events.
    /// Calls `handler` on the main queue with an array of changed paths.
    func start(path: String, handler: @escaping ([String]) -> Void) {
        stop()

        let watchHandler = FSWatchHandler(handler)
        self.watchHandler = watchHandler

        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(watchHandler).toOpaque()

        let cfPaths = [path as CFString] as CFArray
        guard let stream = FSEventStreamCreate(
            nil,
            fsEventCallback,
            &context,
            cfPaths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.0,
            UInt32(kFSEventStreamCreateFlagFileEvents)
        ) else {
            self.watchHandler = nil
            return
        }

        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    /// Stop watching and release the stream.
    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        self.watchHandler = nil
    }

    var isRunning: Bool { stream != nil }

    deinit { stop() }
}
