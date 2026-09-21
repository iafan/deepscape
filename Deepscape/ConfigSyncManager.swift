//
//  ConfigSyncManager.swift
//  Deepscape
//

import AppKit

class ConfigSyncManager {
    static let shared = ConfigSyncManager()

    private let debouncer = FSEventDebouncer()
    private var watchers: [String: FSEventWatcher] = [:]
    /// Tracks file modification times per directory: directory → (relative filename → mtime)
    private var configMtimes: [String: [String: Date]] = [:]

    // MARK: - URL Handling

    func handleOpen(_ url: URL) {
        sessionLog("ConfigSyncManager: handleOpen received \(url.absoluteString)")
        guard let target = URLResolver.shared.resolve(url) else { return }

        var configs = target.directory != nil
            ? enumerateConfigs(in: target.directory!)
            : loadConfigs(paths: target.configPaths)

        sessionLog("ConfigSyncManager: loaded \(configs.count) config(s)")

        // When a specific config was requested but the JSON doesn't exist yet,
        // still create/reuse a window for that configPath (with an empty config)
        // so it's ready when the file appears.
        if configs.isEmpty, target.directory == nil, let path = target.configPaths.first {
            sessionLog("ConfigSyncManager: config file missing, creating window for \(path)")
            var emptyConfig = WindowConfig(scene: .group(PaneConfig.GroupConfig(children: [])))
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
                sessionLog("ConfigSyncManager: no configs loaded, activating existing window (configPath=\(existing.configPath ?? "nil"))")
                existing.window?.makeKeyAndOrderFront(nil)
            } else {
                sessionLog("ConfigSyncManager: no configs loaded, no existing windows, creating blank window")
                WindowManager.shared.createWindow()
            }
        } else {
            // Bring all workspace windows to front
            let focusedPaths = Set(configs.filter { $0.config.focused == true }.map(\.configPath))
            let workspaceControllers = WindowController.allControllers.filter { controller in
                guard let window = controller.window,
                      let path = controller.configPath else { return false }
                return configs.contains(where: { $0.configPath == path })
            }
            // Order non-focused windows first, then focused window last so it ends up on top
            let sorted = workspaceControllers.sorted { a, b in
                let aFocused = focusedPaths.contains(a.configPath ?? "")
                let bFocused = focusedPaths.contains(b.configPath ?? "")
                if aFocused != bFocused { return !aFocused }
                return false
            }
            sessionLog("ConfigSyncManager: bringing \(sorted.count) workspace window(s) to front (focused: \(focusedPaths.count))")
            for controller in sorted {
                guard let window = controller.window else { continue }
                if focusedPaths.contains(controller.configPath ?? "") {
                    window.makeKeyAndOrderFront(nil)
                } else {
                    window.orderFront(nil)
                }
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

    /// Reopen a config-backed window from its `.deepscape/*.json` path during session
    /// restore, re-establishing its live-reload watch (as if opened via `ds`). A missing
    /// file is skipped and logged; returns whether a window was opened.
    @discardableResult
    func restoreConfigWindow(path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else {
            sessionLog("ConfigSyncManager: session restore skipped, config file missing: \(path)")
            return false
        }
        guard var config = loadConfig(at: path) else {
            sessionLog("ConfigSyncManager: session restore skipped, config unreadable: \(path)")
            return false
        }
        applyDefaultWindowFrame(to: &config)
        WindowManager.shared.createWindow(config: config, configPath: path)
        startFileWatch(filePath: path)
        return true
    }

    func handleClose(_ url: URL) {
        sessionLog("ConfigSyncManager: handleClose received \(url.absoluteString)")
        guard let target = URLResolver.shared.resolve(url) else { return }

        let pathSet = Set(target.configPaths)
        sessionLog("ConfigSyncManager: closing \(pathSet.count) window(s)")

        for controller in WindowController.allControllers {
            guard let path = controller.configPath, let window = controller.window else { continue }
            if pathSet.contains(path) {
                sessionLog("ConfigSyncManager: closing window for \(path)")
                window.close()
            }
        }

        // Stop watchers so the state matches what it was before the open
        if let directory = target.directory {
            stopWatcher(forKey: "dir:\(directory)")
            for key in watchers.keys where key.hasPrefix("file:") {
                let filePath = String(key.dropFirst(5))
                if (filePath as NSString).deletingLastPathComponent == directory {
                    stopWatcher(forKey: key)
                }
            }
        } else {
            for path in target.configPaths {
                stopWatcher(forKey: "file:\(path)")
            }
            // If a directory watcher covers these paths and no windows remain
            // from that directory, stop it too
            let directories = Set(target.configPaths.map {
                ($0 as NSString).deletingLastPathComponent
            })
            for directory in directories {
                let dirKey = "dir:\(directory)"
                guard watchers[dirKey] != nil else { continue }
                let hasRemainingWindows = WindowController.allControllers.contains {
                    guard let p = $0.configPath, $0.window != nil else { return false }
                    return (p as NSString).deletingLastPathComponent == directory
                }
                if !hasRemainingWindows {
                    stopWatcher(forKey: dirKey)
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
                sessionLog("ConfigSyncManager: file deleted, closing window for \(fullPath)")
                controller.window?.close()
            }
        }

        // Apply changes to existing windows
        for entry in changedPaths {
            if let controller = WindowController.allControllers.first(where: {
                $0.configPath == entry.configPath && $0.window != nil
            }) {
                sessionLog("ConfigSyncManager: file changed, updating window for \(entry.configPath)")
                controller.apply(entry.config)
            }
        }

        // Create windows for new files
        for entry in newPaths {
            sessionLog("ConfigSyncManager: new file, creating window for \(entry.configPath)")
            WindowManager.shared.createWindow(config: entry.config, configPath: entry.configPath)
        }

        configMtimes[directory] = newMtimes

        if changedPaths.isEmpty && newPaths.isEmpty && deletedFiles.isEmpty {
            sessionLog("ConfigSyncManager: directory sync — no changes detected")
        }
    }

    // MARK: - Config Loading

    private func loadConfig(at path: String) -> WindowConfig? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        do {
            var config = try JSONDecoder().decode(WindowConfig.self, from: data)
            config.resolveRelativePaths(configPath: path, resolvePathsForApp: PluginManager.shared.resolvePathsFor)
            return config
        } catch {
            sessionLog("ConfigSyncManager: failed to parse config at \(path): \(error)")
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
        sessionLog("ConfigSyncManager: \(configs.count) config(s), \(allWindows.count) existing window(s)")
        for (i, m) in allWindows.enumerated() {
            sessionLog("  window[\(i)]: configPath=\(m.configPath ?? "nil"), tabs=\(m.tabs.count)")
        }

        var unmatched: [(config: WindowConfig, configPath: String)] = []

        // 1. Update: matching windows by configPath
        for entry in configs {
            if let controller = WindowController.allControllers.first(where: {
                $0.window != nil && $0.configPath == entry.configPath
            }) {
                sessionLog("ConfigSyncManager: switching to existing window for \(entry.configPath)")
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
                sessionLog("ConfigSyncManager: reusing blank window for \(entry.configPath)")
                blank.configPath = entry.configPath
                blank.apply(entry.config)
            } else {
                remaining.append(entry)
            }
        }

        // 4. Create: remaining configs via WindowManager
        for entry in remaining {
            sessionLog("ConfigSyncManager: creating new window for \(entry.configPath)")
            WindowManager.shared.createWindow(config: entry.config, configPath: entry.configPath)
        }
    }

    // MARK: - Watching

    private func stopWatcher(forKey key: String) {
        guard let watcher = watchers.removeValue(forKey: key) else { return }
        sessionLog("ConfigSyncManager: stopping watcher \(key)")
        watcher.stop()
    }

    private func startDirectoryWatch(directory: String) {
        let key = "dir:\(directory)"
        guard watchers[key] == nil else { return }

        // Remove file watches subsumed by this directory
        for k in watchers.keys where k.hasPrefix("file:") {
            let filePath = String(k.dropFirst(5))
            if (filePath as NSString).deletingLastPathComponent == directory {
                sessionLog("ConfigSyncManager: removing subsumed file watch for \(filePath)")
                stopWatcher(forKey: k)
            }
        }

        sessionLog("ConfigSyncManager: starting directory watch on \(directory)")
        let watcher = FSEventWatcher()
        watcher.start(path: directory) { [weak self] changedPaths in
            guard let self else { return }
            guard changedPaths.contains(where: { ($0 as NSString).pathExtension == "json" }) else { return }
            self.debouncer.debounce(path: directory) {
                sessionLog("ConfigSyncManager: directory change detected, diffing \(directory)")
                self.syncDirectoryDiff(directory: directory)
            }
        }
        watchers[key] = watcher
    }

    private func startFileWatch(filePath: String) {
        let directory = (filePath as NSString).deletingLastPathComponent

        // If directory is already watched, skip
        if watchers["dir:\(directory)"] != nil { return }

        let key = "file:\(filePath)"
        guard watchers[key] == nil else { return }

        let fileName = (filePath as NSString).lastPathComponent
        sessionLog("ConfigSyncManager: starting file watch on \(filePath)")
        let watcher = FSEventWatcher()
        watcher.start(path: directory) { [weak self] changedPaths in
            guard let self else { return }
            guard changedPaths.contains(where: { ($0 as NSString).lastPathComponent == fileName }) else { return }
            self.debouncer.debounce(path: filePath) {
                if FileManager.default.fileExists(atPath: filePath) {
                    sessionLog("ConfigSyncManager: file changed: \(filePath)")
                    if let config = self.loadConfig(at: filePath),
                       let controller = WindowController.allControllers.first(where: {
                           $0.configPath == filePath && $0.window != nil
                       }) {
                        controller.apply(config)
                    }
                } else {
                    sessionLog("ConfigSyncManager: file deleted: \(filePath)")
                    if let controller = WindowController.allControllers.first(where: {
                        $0.configPath == filePath && $0.window != nil
                    }) {
                        controller.window?.close()
                    }
                }
            }
        }
        watchers[key] = watcher
    }
}
