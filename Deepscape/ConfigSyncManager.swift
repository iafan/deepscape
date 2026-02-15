//
//  ConfigSyncManager.swift
//  Deepscape
//

import CoreServices
import SwiftUI

// FSEvents C callback — must be a non-capturing closure
private let fsEventCallback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
    guard let info else { return }
    let handler = Unmanaged<FSWatchHandler>.fromOpaque(info).takeUnretainedValue()
    let cPaths = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
    var paths: [String] = []
    for i in 0..<numEvents {
        paths.append(String(cString: cPaths[i]))
    }
    handler.callback(paths)
}

private final class FSWatchHandler: @unchecked Sendable {
    let callback: ([String]) -> Void
    init(_ callback: @escaping ([String]) -> Void) {
        self.callback = callback
    }
}

class ConfigSyncManager {
    static let shared = ConfigSyncManager()

    var openWindowAction: OpenWindowAction?
    private(set) var pendingConfigs: [(config: WindowConfig, configPath: String)] = []
    private let debouncer = FSEventDebouncer()
    private var streams: [String: FSEventStreamRef] = [:]
    private var watchHandlers: [FSWatchHandler] = []

    // MARK: - URL Handling

    func handleURL(_ url: URL, isInitialLaunch: Bool = false) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == "open" else {
            NSLog("[Deepscape] Ignoring URL (not deepscape://open)")
            return
        }

        let queryItems = components.queryItems ?? []
        let cwd = queryItems.first(where: { $0.name == "cwd" })?.value
        let name = queryItems.first(where: { $0.name == "name" })?.value
        let explicitConfig = queryItems.first(where: { $0.name == "config" })?.value
        NSLog("[Deepscape] handleURL cwd=%@, name=%@, config=%@",
              cwd ?? "(nil)", name ?? "(nil)", explicitConfig ?? "(nil)")

        var directory: String?
        var configs: [(config: WindowConfig, configPath: String)] = []

        if let explicitConfig {
            configs = loadConfigs(paths: [explicitConfig])
        } else if let name, let cwd {
            let path = (cwd as NSString).appendingPathComponent(".deepscape/\(name).json")
            configs = loadConfigs(paths: [path])
        } else if let cwd {
            let dir = (cwd as NSString).appendingPathComponent(".deepscape")
            directory = dir
            configs = enumerateConfigs(in: dir)
        }

        syncWindows(directory: directory, configs: configs, isInitialLaunch: isInitialLaunch)

        if configs.isEmpty && !isInitialLaunch {
            if let existing = ToolbarMenuManager.allManagers.first(where: { $0.window != nil }) {
                existing.window?.makeKeyAndOrderFront(nil)
            } else {
                openWindowAction?(id: "main")
            }
        }

        NSApp.activate(ignoringOtherApps: true)

        // Start watching
        if let directory {
            startDirectoryWatch(directory: directory)
        } else if let explicitConfig {
            startFileWatch(filePath: explicitConfig)
        } else if let name, let cwd {
            let path = (cwd as NSString).appendingPathComponent(".deepscape/\(name).json")
            startFileWatch(filePath: path)
        }
    }

    private var defaultWindowFrame: WindowConfig.WindowFrame {
        func pct(_ key: String, fallback: Int) -> DimensionValue {
            .percent(Double(UserDefaults.standard.object(forKey: key) as? Int ?? fallback))
        }
        return WindowConfig.WindowFrame(
            x: pct("defaultWindowX", fallback: 25),
            y: pct("defaultWindowY", fallback: 25),
            width: pct("defaultWindowWidth", fallback: 50),
            height: pct("defaultWindowHeight", fallback: 50)
        )
    }

    /// Fills in any missing window frame fields from the user's default geometry settings.
    func applyDefaultWindowFrame(to config: inout WindowConfig) {
        let defaults = defaultWindowFrame
        var frame = config.window ?? WindowConfig.WindowFrame()
        frame.x = frame.x ?? defaults.x
        frame.y = frame.y ?? defaults.y
        frame.width = frame.width ?? defaults.width
        frame.height = frame.height ?? defaults.height
        config.window = frame
    }

    func claimNextPendingConfig() -> (config: WindowConfig, configPath: String)? {
        guard !pendingConfigs.isEmpty else { return nil }
        let entry = pendingConfigs.removeFirst()
        if !pendingConfigs.isEmpty {
            openWindowAction?(id: "main")
        }
        return entry
    }

    // MARK: - Config Loading

    private func loadConfig(at path: String) -> WindowConfig? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        do {
            var config = try JSONDecoder().decode(WindowConfig.self, from: data)
            config.resolveTabURLs(configPath: path)
            return config
        } catch {
            NSLog("Failed to parse config at %@: %@", path, String(describing: error))
            return nil
        }
    }

    private func loadConfigs(paths: [String]) -> [(config: WindowConfig, configPath: String)] {
        paths.compactMap { path in
            loadConfig(at: path).map { (config: $0, configPath: path) }
        }
    }

    private func enumerateConfigs(in directory: String) -> [(config: WindowConfig, configPath: String)] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: directory) else { return [] }
        let jsonFiles = entries.filter { $0.hasSuffix(".json") }.sorted()
        let paths = jsonFiles.map { (directory as NSString).appendingPathComponent($0) }
        return loadConfigs(paths: paths)
    }

    // MARK: - Sync

    private func syncWindows(
        directory: String?,
        configs: [(config: WindowConfig, configPath: String)],
        isInitialLaunch: Bool
    ) {
        let pendingPaths = Set(pendingConfigs.map(\.configPath))
        var unmatched: [(config: WindowConfig, configPath: String)] = []

        // 1. Update: matching windows by configPath
        for entry in configs {
            if pendingPaths.contains(entry.configPath) { continue }
            if let manager = ToolbarMenuManager.allManagers.first(where: {
                $0.window != nil && $0.configPath == entry.configPath
            }) {
                NSLog("[Deepscape] Updating existing window for %@", entry.configPath)
                manager.apply(entry.config)
            } else {
                unmatched.append(entry)
            }
        }

        // 2. Close: windows from this directory not in config list
        if let directory {
            let validPaths = Set(configs.map(\.configPath)).union(pendingPaths)
            for manager in ToolbarMenuManager.allManagers {
                guard let path = manager.configPath, let window = manager.window else { continue }
                if (path as NSString).deletingLastPathComponent == directory && !validPaths.contains(path) {
                    NSLog("[Deepscape] Closing window for removed config %@", path)
                    window.close()
                }
            }
        }

        // 3. Reuse: blank windows for unmatched configs
        var remaining: [(config: WindowConfig, configPath: String)] = []
        for entry in unmatched {
            if let blank = ToolbarMenuManager.allManagers.first(where: {
                $0.window != nil && $0.configPath == nil && $0.tabs.isEmpty
            }) {
                NSLog("[Deepscape] Reusing blank window for %@", entry.configPath)
                blank.configPath = entry.configPath
                blank.apply(entry.config)
            } else {
                remaining.append(entry)
            }
        }

        // 4. Create: remaining configs via pendingConfigs + openWindowAction
        if !remaining.isEmpty {
            NSLog("[Deepscape] Queuing %d configs for new windows", remaining.count)
            pendingConfigs.append(contentsOf: remaining)
            if !isInitialLaunch {
                openWindowAction?(id: "main")
            }
        }
    }

    // MARK: - Watching

    private func startDirectoryWatch(directory: String) {
        let key = "dir:\(directory)"
        guard streams[key] == nil else { return }

        // Remove file watches subsumed by this directory
        for (k, stream) in streams where k.hasPrefix("file:") {
            let filePath = String(k.dropFirst(5))
            if (filePath as NSString).deletingLastPathComponent == directory {
                NSLog("[Deepscape] Removing subsumed file watch for %@", filePath)
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                streams.removeValue(forKey: k)
            }
        }

        NSLog("[Deepscape] Starting directory watch on %@", directory)
        guard let stream = createFSEventStream(path: directory, handler: { [weak self] changedPaths in
            guard let self else { return }
            guard changedPaths.contains(where: { ($0 as NSString).pathExtension == "json" }) else { return }
            self.debouncer.debounce(path: directory) {
                NSLog("[Deepscape] Directory change detected, re-syncing %@", directory)
                let configs = self.enumerateConfigs(in: directory)
                self.syncWindows(directory: directory, configs: configs, isInitialLaunch: false)
            }
        }) else { return }

        streams[key] = stream
    }

    private func startFileWatch(filePath: String) {
        let directory = (filePath as NSString).deletingLastPathComponent

        // If directory is already watched, skip
        if streams["dir:\(directory)"] != nil { return }

        let key = "file:\(filePath)"
        guard streams[key] == nil else { return }

        let fileName = (filePath as NSString).lastPathComponent
        NSLog("[Deepscape] Starting file watch on %@", filePath)
        guard let stream = createFSEventStream(path: directory, handler: { [weak self] changedPaths in
            guard let self else { return }
            guard changedPaths.contains(where: { ($0 as NSString).lastPathComponent == fileName }) else { return }
            self.debouncer.debounce(path: filePath) {
                if FileManager.default.fileExists(atPath: filePath) {
                    NSLog("[Deepscape] File changed: %@", filePath)
                    if let config = self.loadConfig(at: filePath),
                       let manager = ToolbarMenuManager.allManagers.first(where: {
                           $0.configPath == filePath && $0.window != nil
                       }) {
                        manager.apply(config)
                    }
                } else {
                    NSLog("[Deepscape] File deleted: %@", filePath)
                    if let manager = ToolbarMenuManager.allManagers.first(where: {
                        $0.configPath == filePath && $0.window != nil
                    }) {
                        manager.window?.close()
                    }
                }
            }
        }) else { return }

        streams[key] = stream
    }

    private func createFSEventStream(path: String, handler: @escaping ([String]) -> Void) -> FSEventStreamRef? {
        let watchHandler = FSWatchHandler(handler)
        watchHandlers.append(watchHandler)

        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(watchHandler).toOpaque()

        let cfPaths = [path] as CFArray
        guard let stream = FSEventStreamCreate(
            nil,
            fsEventCallback,
            &context,
            cfPaths,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.0,
            UInt32(kFSEventStreamCreateFlagFileEvents)
        ) else {
            watchHandlers.removeLast()
            return nil
        }

        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        return stream
    }
}
