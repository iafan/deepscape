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
    /// Tracks file modification times per directory: directory → (relative filename → mtime)
    private var configMtimes: [String: [String: Date]] = [:]

    // MARK: - URL Handling

    func handleOpen(_ url: URL) {
        debugLog("ConfigSyncManager: handleOpen received \(url.absoluteString)")
        guard let target = URLResolver.shared.resolve(url) else { return }

        var configs = target.directory != nil
            ? enumerateConfigs(in: target.directory!)
            : loadConfigs(paths: target.configPaths)

        debugLog("ConfigSyncManager: loaded \(configs.count) config(s)")

        // When a specific config was requested but the JSON doesn't exist yet,
        // still create/reuse a window for that configPath (with an empty config)
        // so it's ready when the file appears.
        if configs.isEmpty, target.directory == nil, let path = target.configPaths.first {
            debugLog("ConfigSyncManager: config file missing, creating window for \(path)")
            var emptyConfig = WindowConfig(tabs: [])
            applyDefaultWindowFrame(to: &emptyConfig)
            configs = [(config: emptyConfig, configPath: path)]
        }

        syncWindows(directory: target.directory, configs: configs)

        // Populate mtime cache for directory watches
        if let directory = target.directory {
            populateMtimes(directory: directory)
        }

        if configs.isEmpty {
            if let existing = WindowController.allControllers.first(where: { $0.window != nil }) {
                debugLog("ConfigSyncManager: no configs loaded, activating existing window (configPath=\(existing.configPath ?? "nil"))")
                existing.window?.makeKeyAndOrderFront(nil)
            } else {
                debugLog("ConfigSyncManager: no configs loaded, no existing windows, creating blank window")
                WindowManager.shared.createWindow()
            }
        } else {
            // Bring all workspace windows to front
            let configPaths = Set(configs.map(\.configPath))
            let workspaceWindows = WindowController.allControllers.compactMap { controller -> NSWindow? in
                guard let window = controller.window,
                      let path = controller.configPath,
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
        if let directory = target.directory {
            startDirectoryWatch(directory: directory)
        } else {
            for path in target.configPaths {
                startFileWatch(filePath: path)
            }
        }
    }

    func handleClose(_ url: URL) {
        debugLog("ConfigSyncManager: handleClose received \(url.absoluteString)")
        guard let target = URLResolver.shared.resolve(url) else { return }

        let pathSet = Set(target.configPaths)
        debugLog("ConfigSyncManager: closing \(pathSet.count) window(s)")

        for controller in WindowController.allControllers {
            guard let path = controller.configPath, let window = controller.window else { continue }
            if pathSet.contains(path) {
                debugLog("ConfigSyncManager: closing window for \(path)")
                window.close()
            }
        }

        // Stop watchers so the state matches what it was before the open
        if let directory = target.directory {
            stopStream(forKey: "dir:\(directory)")
            for key in streams.keys where key.hasPrefix("file:") {
                let filePath = String(key.dropFirst(5))
                if (filePath as NSString).deletingLastPathComponent == directory {
                    stopStream(forKey: key)
                }
            }
        } else {
            for path in target.configPaths {
                stopStream(forKey: "file:\(path)")
            }
            // If a directory watcher covers these paths and no windows remain
            // from that directory, stop it too
            let directories = Set(target.configPaths.map {
                ($0 as NSString).deletingLastPathComponent
            })
            for directory in directories {
                let dirKey = "dir:\(directory)"
                guard streams[dirKey] != nil else { continue }
                let hasRemainingWindows = WindowController.allControllers.contains {
                    guard let p = $0.configPath, $0.window != nil else { return false }
                    return (p as NSString).deletingLastPathComponent == directory
                }
                if !hasRemainingWindows {
                    stopStream(forKey: dirKey)
                }
            }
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

    // MARK: - Diff-based Sync

    private func populateMtimes(directory: String) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: directory) else { return }
        var mtimes: [String: Date] = [:]
        for entry in entries where entry.hasSuffix(".json") {
            let fullPath = (directory as NSString).appendingPathComponent(entry)
            if let attrs = try? fm.attributesOfItem(atPath: fullPath),
               let mtime = attrs[.modificationDate] as? Date {
                mtimes[entry] = mtime
            }
        }
        configMtimes[directory] = mtimes
    }

    private func syncDirectoryDiff(directory: String) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: directory) else { return }
        let jsonFiles = Set(entries.filter { $0.hasSuffix(".json") })
        let oldMtimes = configMtimes[directory] ?? [:]
        var newMtimes: [String: Date] = [:]

        var changedPaths: [(config: WindowConfig, configPath: String)] = []
        var newPaths: [(config: WindowConfig, configPath: String)] = []

        for filename in jsonFiles.sorted() {
            let fullPath = (directory as NSString).appendingPathComponent(filename)
            guard let attrs = try? fm.attributesOfItem(atPath: fullPath),
                  let mtime = attrs[.modificationDate] as? Date else { continue }
            newMtimes[filename] = mtime

            if let oldMtime = oldMtimes[filename] {
                if mtime != oldMtime {
                    // Changed file
                    if var config = loadConfig(at: fullPath) {
                        applyDefaultWindowFrame(to: &config)
                        changedPaths.append((config: config, configPath: fullPath))
                    }
                }
                // else: unchanged, skip
            } else {
                // New file
                if var config = loadConfig(at: fullPath) {
                    applyDefaultWindowFrame(to: &config)
                    newPaths.append((config: config, configPath: fullPath))
                }
            }
        }

        // Deleted files: in old mtimes but not on disk
        let deletedFiles = Set(oldMtimes.keys).subtracting(jsonFiles)
        for filename in deletedFiles {
            let fullPath = (directory as NSString).appendingPathComponent(filename)
            if let controller = WindowController.allControllers.first(where: {
                $0.configPath == fullPath && $0.window != nil
            }) {
                debugLog("ConfigSyncManager: file deleted, closing window for \(fullPath)")
                controller.window?.close()
            }
        }

        // Apply changes to existing windows
        for entry in changedPaths {
            if let controller = WindowController.allControllers.first(where: {
                $0.configPath == entry.configPath && $0.window != nil
            }) {
                debugLog("ConfigSyncManager: file changed, updating window for \(entry.configPath)")
                controller.apply(entry.config)
            }
        }

        // Create windows for new files
        for entry in newPaths {
            debugLog("ConfigSyncManager: new file, creating window for \(entry.configPath)")
            WindowManager.shared.createWindow(config: entry.config, configPath: entry.configPath)
        }

        configMtimes[directory] = newMtimes

        if changedPaths.isEmpty && newPaths.isEmpty && deletedFiles.isEmpty {
            debugLog("ConfigSyncManager: directory sync — no changes detected")
        }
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
        let allWindows = WindowController.allControllers.filter { $0.window != nil }
        debugLog("ConfigSyncManager: \(configs.count) config(s), \(allWindows.count) existing window(s)")
        for (i, m) in allWindows.enumerated() {
            debugLog("  window[\(i)]: configPath=\(m.configPath ?? "nil"), tabs=\(m.tabs.count)")
        }

        var unmatched: [(config: WindowConfig, configPath: String)] = []

        // 1. Update: matching windows by configPath
        for entry in configs {
            if let controller = WindowController.allControllers.first(where: {
                $0.window != nil && $0.configPath == entry.configPath
            }) {
                debugLog("ConfigSyncManager: switching to existing window for \(entry.configPath)")
                controller.apply(entry.config)
            } else {
                unmatched.append(entry)
            }
        }

        // 2. Close: windows from this directory not in config list
        if let directory {
            let validPaths = Set(configs.map(\.configPath))
            for controller in WindowController.allControllers {
                guard let path = controller.configPath, let window = controller.window else { continue }
                if (path as NSString).deletingLastPathComponent == directory && !validPaths.contains(path) {
                    window.close()
                }
            }
        }

        // 3. Reuse: blank windows for unmatched configs
        var remaining: [(config: WindowConfig, configPath: String)] = []
        for entry in unmatched {
            if let blank = WindowController.allControllers.first(where: {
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

    private func stopStream(forKey key: String) {
        guard let stream = streams.removeValue(forKey: key) else { return }
        debugLog("ConfigSyncManager: stopping watcher \(key)")
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    private func startDirectoryWatch(directory: String) {
        let key = "dir:\(directory)"
        guard streams[key] == nil else { return }

        // Remove file watches subsumed by this directory
        for k in streams.keys where k.hasPrefix("file:") {
            let filePath = String(k.dropFirst(5))
            if (filePath as NSString).deletingLastPathComponent == directory {
                debugLog("ConfigSyncManager: removing subsumed file watch for \(filePath)")
                stopStream(forKey: k)
            }
        }

        debugLog("ConfigSyncManager: starting directory watch on \(directory)")
        guard let stream = createFSEventStream(path: directory, handler: { [weak self] changedPaths in
            guard let self else { return }
            guard changedPaths.contains(where: { ($0 as NSString).pathExtension == "json" }) else { return }
            self.debouncer.debounce(path: directory) {
                debugLog("ConfigSyncManager: directory change detected, diffing \(directory)")
                self.syncDirectoryDiff(directory: directory)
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
                       let controller = WindowController.allControllers.first(where: {
                           $0.configPath == filePath && $0.window != nil
                       }) {
                        controller.apply(config)
                    }
                } else {
                    debugLog("ConfigSyncManager: file deleted: \(filePath)")
                    if let controller = WindowController.allControllers.first(where: {
                        $0.configPath == filePath && $0.window != nil
                    }) {
                        controller.window?.close()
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
