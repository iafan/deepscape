//
//  ConfigSyncManager.swift
//  Deepscape
//

import CoreServices
import AppKit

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

    private let debouncer = FSEventDebouncer()
    private var streams: [String: FSEventStreamRef] = [:]
    private var watchHandlers: [FSWatchHandler] = []

    // MARK: - URL Handling

    func handleURL(_ url: URL) {
        debugLog("ConfigSyncManager: handleURL received \(url.absoluteString)")

        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.host == "open" else {
            debugLog("ConfigSyncManager: ignoring URL (not deepscape://open)")
            return
        }

        let queryItems = components.queryItems ?? []
        let cwd = queryItems.first(where: { $0.name == "cwd" })?.value
        let name = queryItems.first(where: { $0.name == "name" })?.value
        let explicitConfig = queryItems.first(where: { $0.name == "config" })?.value

        var directory: String?
        var configs: [(config: WindowConfig, configPath: String)] = []
        var resolvedPath: String?

        if let explicitConfig {
            resolvedPath = explicitConfig
            debugLog("ConfigSyncManager: explicit config path: \(explicitConfig)")
            let exists = FileManager.default.fileExists(atPath: explicitConfig)
            debugLog("ConfigSyncManager: JSON exists: \(exists)")
            configs = loadConfigs(paths: [explicitConfig])
        } else if let name, let cwd {
            let path = (cwd as NSString).appendingPathComponent(".deepscape/\(name).json")
            resolvedPath = path
            debugLog("ConfigSyncManager: name '\(name)' resolved to: \(path)")
            let exists = FileManager.default.fileExists(atPath: path)
            debugLog("ConfigSyncManager: JSON exists: \(exists)")
            configs = loadConfigs(paths: [path])
        } else if let cwd {
            let dir = (cwd as NSString).appendingPathComponent(".deepscape")
            directory = dir
            debugLog("ConfigSyncManager: directory mode, scanning: \(dir)")
            configs = enumerateConfigs(in: dir)
        }

        debugLog("ConfigSyncManager: loaded \(configs.count) config(s)")

        // When a specific config was requested but the JSON doesn't exist yet,
        // still create/reuse a window for that configPath (with an empty config)
        // so it's ready when the file appears.
        if configs.isEmpty, let resolvedPath {
            debugLog("ConfigSyncManager: config file missing, creating window for \(resolvedPath)")
            var emptyConfig = WindowConfig(tabs: [])
            applyDefaultWindowFrame(to: &emptyConfig)
            configs = [(config: emptyConfig, configPath: resolvedPath)]
        }

        syncWindows(directory: directory, configs: configs)

        if configs.isEmpty {
            if let existing = ToolbarMenuManager.allManagers.first(where: { $0.window != nil }) {
                debugLog("ConfigSyncManager: no configs loaded, activating existing window (configPath=\(existing.configPath ?? "nil"))")
                existing.window?.makeKeyAndOrderFront(nil)
            } else {
                debugLog("ConfigSyncManager: no configs loaded, no existing windows, creating blank window")
                WindowManager.shared.createWindow()
            }
        } else {
            // Bring all workspace windows to front
            let configPaths = Set(configs.map(\.configPath))
            let workspaceWindows = ToolbarMenuManager.allManagers.compactMap { manager -> NSWindow? in
                guard let window = manager.window,
                      let path = manager.configPath,
                      configPaths.contains(path) else { return nil }
                return window
            }
            debugLog("ConfigSyncManager: bringing \(workspaceWindows.count) workspace window(s) to front")
            for window in workspaceWindows {
                window.orderFront(nil)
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
        let s = AppSettings.shared
        return WindowConfig.WindowFrame(
            x: .percent(Double(s.defaultWindowX.intValue)),
            y: .percent(Double(s.defaultWindowY.intValue)),
            width: .percent(Double(s.defaultWindowWidth.intValue)),
            height: .percent(Double(s.defaultWindowHeight.intValue))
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

    // MARK: - Config Loading

    private func loadConfig(at path: String) -> WindowConfig? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        do {
            var config = try JSONDecoder().decode(WindowConfig.self, from: data)
            config.resolveTabURLs(configPath: path)
            return config
        } catch {
            debugLog("ConfigSyncManager: failed to parse config at \(path): \(error)")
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
        configs: [(config: WindowConfig, configPath: String)]
    ) {
        let allWindows = ToolbarMenuManager.allManagers.filter { $0.window != nil }
        debugLog("ConfigSyncManager: \(configs.count) config(s), \(allWindows.count) existing window(s)")
        for (i, m) in allWindows.enumerated() {
            debugLog("  window[\(i)]: configPath=\(m.configPath ?? "nil"), tabs=\(m.tabs.count)")
        }

        var unmatched: [(config: WindowConfig, configPath: String)] = []

        // 1. Update: matching windows by configPath
        for entry in configs {
            if let manager = ToolbarMenuManager.allManagers.first(where: {
                $0.window != nil && $0.configPath == entry.configPath
            }) {
                debugLog("ConfigSyncManager: switching to existing window for \(entry.configPath)")
                manager.apply(entry.config)
            } else {
                unmatched.append(entry)
            }
        }

        // 2. Close: windows from this directory not in config list
        if let directory {
            let validPaths = Set(configs.map(\.configPath))
            for manager in ToolbarMenuManager.allManagers {
                guard let path = manager.configPath, let window = manager.window else { continue }
                if (path as NSString).deletingLastPathComponent == directory && !validPaths.contains(path) {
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
                debugLog("ConfigSyncManager: reusing blank window for \(entry.configPath)")
                blank.configPath = entry.configPath
                blank.apply(entry.config)
            } else {
                remaining.append(entry)
            }
        }

        // 4. Create: remaining configs via WindowManager
        for entry in remaining {
            debugLog("ConfigSyncManager: creating new window for \(entry.configPath)")
            WindowManager.shared.createWindow(config: entry.config, configPath: entry.configPath)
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
                debugLog("ConfigSyncManager: removing subsumed file watch for \(filePath)")
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                streams.removeValue(forKey: k)
            }
        }

        debugLog("ConfigSyncManager: starting directory watch on \(directory)")
        guard let stream = createFSEventStream(path: directory, handler: { [weak self] changedPaths in
            guard let self else { return }
            guard changedPaths.contains(where: { ($0 as NSString).pathExtension == "json" }) else { return }
            self.debouncer.debounce(path: directory) {
                debugLog("ConfigSyncManager: directory change detected, re-syncing \(directory)")
                let configs = self.enumerateConfigs(in: directory)
                self.syncWindows(directory: directory, configs: configs)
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
        debugLog("ConfigSyncManager: starting file watch on \(filePath)")
        guard let stream = createFSEventStream(path: directory, handler: { [weak self] changedPaths in
            guard let self else { return }
            guard changedPaths.contains(where: { ($0 as NSString).lastPathComponent == fileName }) else { return }
            self.debouncer.debounce(path: filePath) {
                if FileManager.default.fileExists(atPath: filePath) {
                    debugLog("ConfigSyncManager: file changed: \(filePath)")
                    if let config = self.loadConfig(at: filePath),
                       let manager = ToolbarMenuManager.allManagers.first(where: {
                           $0.configPath == filePath && $0.window != nil
                       }) {
                        manager.apply(config)
                    }
                } else {
                    debugLog("ConfigSyncManager: file deleted: \(filePath)")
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
