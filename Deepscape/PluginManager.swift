//
//  PluginManager.swift
//  Deepscape
//

import Combine
import Foundation

class PluginManager {
    static let shared = PluginManager()

    private init() {
        hostEventSubscription = EventBus.shared.published
            .sink { [weak self] event in self?.forwardHostEvent(event) }
    }

    // MARK: - Types

    struct AppManifest: Codable {
        var name: String
        var command: String
        /// User-editable arguments surfaced in the tab Edit dialog.
        var properties: [AppProperty]?
        /// Whether the running app refines `properties` at runtime (`fetchProperties`).
        var dynamicProperties: Bool?
        /// Whether the app can run as a window's toolbar wallpaper (Personalize → Wallpaper):
        /// its page fills any strip size, including none, and needs no input.
        var wallpaperMode: Bool?
        /// Lets the app's page own browser panes and script them (see `OwnedPanes`).
        var surfaces: AppSurfaces?
        /// The `EventBus` event types the app receives as the stdin `host` event; `*` for all.
        var events: [String]?
    }

    struct AppRegistration {
        var name: String
        var commandPath: String
        var appDir: String
        var properties: [AppProperty] = []
        var dynamicProperties = false
        var wallpaperMode = false
        var surfaces: AppSurfaces?
        var events: [String] = []

        /// Whether the app subscribed to events of `type` (see `AppManifest.events`).
        func receives(_ type: String) -> Bool {
            events.contains("*") || events.contains(type)
        }
    }

    enum PluginError: Error, LocalizedError {
        case appNotFound(String)
        case launchFailed(String)
        case notReady(String)

        nonisolated var errorDescription: String? {
            switch self {
            case .appNotFound(let name): "Plugin app not found: \(name)"
            case .launchFailed(let msg): "Plugin launch failed: \(msg)"
            case .notReady(let msg): "Plugin not ready: \(msg)"
            }
        }
    }

    private enum InstanceStatus {
        case starting
        case ready
        case error(String)
    }

    private struct ManagedInstance {
        var process: Process
        var port: Int
        var token: String
        var status: InstanceStatus
        var registration: AppRegistration
        var projectDir: String?
    }

    // MARK: - State

    /// Running managed instances, keyed by resolved command path
    private var instances: [String: ManagedInstance] = [:]

    /// Feeds `EventBus` events to the apps that subscribed to them (`forwardHostEvent`).
    private var hostEventSubscription: AnyCancellable?

    /// Resolution cache: avoids re-reading manifests from disk on resolveBaseURL.
    /// Maps "(appName):(projectDir)" → resolved command path (instance key).
    private var resolvedKeys: [String: String] = [:]

    /// Port pool
    private var nextPort = AppEnvironment.pluginBasePort
    private var recycledPorts: [Int] = []

    /// Continuations waiting for a specific instance to become ready
    private var readyContinuations: [String: [CheckedContinuation<Void, any Error>]] = [:]

    /// Grace period timers for delayed termination
    private var terminationTimers: [String: DispatchWorkItem] = [:]

    /// Binary hot-reload watchers, keyed by command path
    private var binaryWatchers: [String: FSEventWatcher] = [:]
    private let binaryDebouncer = Debouncer(delay: 0.5)

    // MARK: - Public API

    /// Ensure a plugin app is running and return its base URL (including token path segment).
    /// For external apps (from overrides), returns the override URL directly.
    /// For managed apps, spawns or reuses a process, waits for ready.
    func acquireInstance(
        appName: String,
        projectDir: String?,
        appOverrides: [String: AppOverride]?
    ) async throws -> URL {
        // External mode: use override URL
        if let override = appOverrides?[appName], let url = URL(string: override.url) {
            sessionLog("PluginManager: using external override for \(appName): \(override.url)")
            return url
        }

        // Resolve app from registry
        guard let registration = resolveApp(name: appName, projectDir: projectDir) else {
            throw PluginError.appNotFound(appName)
        }

        let key = registration.commandPath
        resolvedKeys[cacheKey(appName: appName, projectDir: projectDir)] = key

        // Cancel any pending idle termination
        terminationTimers[key]?.cancel()
        terminationTimers.removeValue(forKey: key)

        // Reuse existing instance
        if let instance = instances[key] {
            switch instance.status {
            case .ready:
                sessionLog("PluginManager: reusing ready instance for \(appName) (port=\(instance.port))")
                return baseURL(port: instance.port, token: instance.token)
            case .starting:
                sessionLog("PluginManager: waiting for existing instance of \(appName) to be ready")
                try await waitForReady(key: key)
                guard let inst = instances[key] else { throw PluginError.notReady("Instance disappeared") }
                return baseURL(port: inst.port, token: inst.token)
            case .error(let msg):
                throw PluginError.notReady(msg)
            }
        }

        // Launch new instance
        let port = allocatePort()
        let token = generateToken()

        sessionLog("PluginManager: launching \(appName) on port \(port) with token \(token)")
        let process = try launchProcess(registration: registration, port: port, token: token, projectDir: projectDir)

        instances[key] = ManagedInstance(
            process: process,
            port: port,
            token: token,
            status: .starting,
            registration: registration,
            projectDir: projectDir
        )

        // Read stdout for lifecycle events
        readStdout(process: process, key: key)

        // Monitor termination (process-aware: ignore stale terminations after restart)
        process.terminationHandler = { [weak self] proc in
            Task { @MainActor [weak self] in
                guard let self, self.instances[key]?.process === proc else { return }
                sessionLog("PluginManager: process terminated for \(key) (exit code \(proc.terminationStatus))")
                self.handleTermination(key: key)
            }
        }

        // Watched from launch rather than once this caller sees it ready: a caller
        // cancelled while waiting (its page reloading) never gets there, yet the
        // instance comes up and serves other callers — and would never reload on a
        // rebuild. A change while it's still starting is ignored (`restartInstance`).
        startWatchingBinary(key: key)
        try await waitForReady(key: key)
        return baseURL(port: port, token: token)
    }

    /// Resolve a running plugin's base URL (port + token). Used by the deepscape:// scheme handler.
    /// Returns nil if the app isn't running/ready and no external override exists.
    func resolveBaseURL(
        appName: String,
        projectDir: String?,
        appOverrides: [String: AppOverride]?
    ) -> URL? {
        // External mode
        if let override = appOverrides?[appName], let url = URL(string: override.url) {
            return url
        }

        // Check running instances
        guard let key = resolvedKeys[cacheKey(appName: appName, projectDir: projectDir)] else { return nil }
        guard let instance = instances[key], case .ready = instance.status else { return nil }
        return baseURL(port: instance.port, token: instance.token)
    }

    // MARK: - URL Construction

    /// Construct the full tab URL from a base URL, tab ID, and args.
    /// Build the per-view plugin URL. The path carries the **surface id** — the stable
    /// identity the plugin echoes back in messages (see `postPluginMessage`) — so it
    /// survives the surface moving between tabs/windows.
    static func constructTabURL(base: URL, surfaceID: UUID, args: [String: String]) -> URL {
        var urlString = base.absoluteString
        if !urlString.hasSuffix("/") { urlString += "/" }
        urlString += surfaceID.uuidString.lowercased() + "/"

        if !args.isEmpty {
            guard var components = URLComponents(string: urlString) else { return URL(string: urlString)! }
            components.queryItems = args.sorted(by: { $0.key < $1.key }).map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
            return components.url ?? URL(string: urlString)!
        }

        return URL(string: urlString)!
    }

    /// The app's arg keys that hold filesystem paths — its `path`-typed properties — which a
    /// config resolves relative to its own directory (see `WindowConfig.resolveForConfigFile`).
    func pathKeys(appName: String, projectDir: String?) -> [String] {
        guard let reg = resolveApp(name: appName, projectDir: projectDir) else { return [] }
        return reg.properties.filter { $0.type.isPath }.map(\.key)
    }

    /// The user-editable arguments an app declares, driving the tab Edit dialog. Empty for an
    /// app with no `properties` (its tabs then edit the title only).
    func properties(appName: String, projectDir: String?) -> [AppProperty] {
        resolveApp(name: appName, projectDir: projectDir)?.properties ?? []
    }

    /// The app's runtime properties (`AppProperty.Patch`), asked of it at
    /// `<base>/properties?<args>` — the args being the dialog's current values, so one
    /// field's choices can follow another's. Launches the app if needed. nil, without
    /// launching it, for an app whose manifest doesn't declare `dynamicProperties`; nil too
    /// when it can't be reached or doesn't answer with a list.
    func fetchProperties(appName: String, args: [String: String], projectDir: String?,
                         appOverrides: [String: AppOverride]?) async -> [AppProperty.Patch]? {
        guard resolveApp(name: appName, projectDir: projectDir)?.dynamicProperties == true else { return nil }
        do {
            let base = try await acquireInstance(appName: appName, projectDir: projectDir,
                                                 appOverrides: appOverrides)
            var components = URLComponents(url: base.appendingPathComponent("properties"),
                                           resolvingAgainstBaseURL: false)
            components?.queryItems = args.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            guard let url = components?.url else { return nil }
            let (data, _) = try await URLSession.shared.data(from: url)
            return try JSONDecoder().decode([AppProperty.Patch].self, from: data)
        } catch {
            sessionLog("PluginManager: properties for \(appName) failed: \(error)")
            return nil
        }
    }

    /// The names of the installed apps that can run, for the tab type selector's app search.
    func installedApps(projectDir: String?) -> [String] {
        registrations(projectDir: projectDir).map(\.name)
    }

    /// The apps that can run as a toolbar wallpaper (their manifest's `wallpaperMode`), for
    /// the Personalize dialog.
    func wallpaperApps(projectDir: String?) -> [String] {
        registrations(projectDir: projectDir).filter(\.wallpaperMode).map(\.name)
    }

    /// Every installed app, global and project-local, each name resolved as `resolveApp`
    /// resolves it (a project app shadows a global one), sorted by name.
    private func registrations(projectDir: String?) -> [AppRegistration] {
        var dirs = [AppEnvironment.supportDir.appendingPathComponent("apps").path]
        if let projectDir {
            dirs.append(((projectDir as NSString).appendingPathComponent(".deepscape") as NSString)
                .appendingPathComponent("apps"))
        }
        let names = Set(dirs.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] })
            .filter { !$0.hasPrefix(".") }
        return names.sorted().compactMap { resolveApp(name: $0, projectDir: projectDir) }
    }

    /// The app's `surfaces` declaration, with its directory, which tells a project app from a
    /// global one of the same name (see `OwnedSurfaceApproval`). nil for an app that declares
    /// none, which can't own panes.
    func surfaces(appName: String, projectDir: String?) -> (surfaces: AppSurfaces, appDir: String)? {
        guard let reg = resolveApp(name: appName, projectDir: projectDir), let surfaces = reg.surfaces else { return nil }
        return (surfaces, reg.appDir)
    }

    // MARK: - App Registry

    private func cacheKey(appName: String, projectDir: String?) -> String {
        "\(appName):\(projectDir ?? "")"
    }

    private func resolveApp(name: String, projectDir: String?) -> AppRegistration? {
        // Check project-local apps first
        if let projectDir {
            let localManifestPath = ((projectDir as NSString)
                .appendingPathComponent(".deepscape") as NSString)
                .appendingPathComponent("apps/\(name)/manifest.json")
            if let reg = loadRegistration(manifestPath: localManifestPath, appName: name) {
                return reg
            }
        }

        // Check global apps
        let globalManifestPath = AppEnvironment.supportDir
            .appendingPathComponent("apps/\(name)/manifest.json").path
        return loadRegistration(manifestPath: globalManifestPath, appName: name)
    }

    private func loadRegistration(manifestPath: String, appName: String) -> AppRegistration? {
        guard let data = FileManager.default.contents(atPath: manifestPath) else { return nil }
        guard let manifest = try? JSONDecoder().decode(AppManifest.self, from: data) else {
            sessionLog("PluginManager: failed to parse manifest at \(manifestPath)")
            return nil
        }
        let appDir = (manifestPath as NSString).deletingLastPathComponent
        let commandPath = ((appDir as NSString).appendingPathComponent(manifest.command) as NSString).standardizingPath
        guard FileManager.default.isExecutableFile(atPath: commandPath) else {
            sessionLog("PluginManager: command not executable: \(commandPath)")
            return nil
        }
        return AppRegistration(name: appName, commandPath: commandPath, appDir: appDir,
                               properties: manifest.properties ?? [],
                               dynamicProperties: manifest.dynamicProperties ?? false,
                               wallpaperMode: manifest.wallpaperMode ?? false,
                               surfaces: manifest.surfaces,
                               events: manifest.events ?? [])
    }

    // MARK: - Process Management

    private func launchProcess(
        registration: AppRegistration,
        port: Int,
        token: String,
        projectDir: String?
    ) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: registration.commandPath)
        process.arguments = ["--port", String(port), "--token", token]
        process.standardInput = Pipe()
        process.standardOutput = Pipe()
        process.standardError = FileHandle.nullDevice

        // Set environment
        var env = ProcessInfo.processInfo.environment
        if let projectDir {
            let info = FolderRegistry.shared.register(projectDir)
            env["DS_PATH"] = projectDir
            env["DS_FOLDER_ID"] = info.id
        }
        process.environment = env

        do {
            try process.run()
        } catch {
            throw PluginError.launchFailed(error.localizedDescription)
        }

        return process
    }

    private func readStdout(process: Process, key: String) {
        guard let pipe = process.standardOutput as? Pipe else { return }
        let handle = pipe.fileHandleForReading
        var buffer = Data()

        handle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            buffer.append(data)

            while let newlineIndex = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let lineData = buffer[buffer.startIndex..<newlineIndex]
                buffer.removeSubrange(buffer.startIndex...newlineIndex)

                if let line = String(data: lineData, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespaces), !line.isEmpty {
                    let capturedLine = line
                    DispatchQueue.main.async {
                        self?.processStdoutLine(capturedLine, key: key)
                    }
                }
            }
        }
    }

    private func processStdoutLine(_ line: String, key: String) {
        sessionLog("PluginManager: stdout from \(key): \(line)")

        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }

        // Surface-targeted message: forward payload to the WebView via postMessage. The
        // "tab" field is the surface id we baked into the plugin URL (constructTabURL).
        if let message = json["message"], let tab = json["tab"] as? String,
           let surfaceUUID = UUID(uuidString: tab) {
            if let payload = try? JSONSerialization.data(withJSONObject: message),
               let jsonStr = String(data: payload, encoding: .utf8) {
                SurfaceRegistry.shared.postPluginMessage(surfaceID: surfaceUUID, json: jsonStr)
            }
            return
        }

        // Args the app asks to save for one of its surfaces (e.g. settings picked in the page).
        // Carries the sending app's name so it can only write its own tabs' args.
        if let args = json["args"] as? [String: String], let tab = json["tab"] as? String,
           let surfaceUUID = UUID(uuidString: tab) {
            if let appName = instances[key]?.registration.name {
                SurfaceRegistry.shared.savePluginArgs(surfaceID: surfaceUUID, appName: appName, args: args)
            }
            return
        }

        guard let status = json["status"] as? String else {
            return
        }

        switch status {
        case "ready":
            sessionLog("PluginManager: instance ready for \(key)")
            instances[key]?.status = .ready
            if let continuations = readyContinuations.removeValue(forKey: key) {
                for continuation in continuations {
                    continuation.resume()
                }
            }

        case "idle":
            sessionLog("PluginManager: instance idle for \(key), scheduling termination")
            let workItem = DispatchWorkItem { [weak self] in
                guard let self, let inst = self.instances[key] else { return }
                sessionLog("PluginManager: terminating idle instance for \(key)")
                inst.process.terminate()
                self.instances.removeValue(forKey: key)
                self.recyclePort(inst.port)
            }
            terminationTimers[key] = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: workItem)

        case "properties-changed":
            // The app's runtime properties went stale; open property fields re-ask.
            if let name = instances[key]?.registration.name {
                NotificationCenter.default.post(name: .appPropertiesChanged, object: name)
            }

        case "error":
            let message = json["message"] as? String ?? "unknown error"
            let tab = json["tab"] as? String
            if tab == nil {
                sessionLog("PluginManager: fatal error from \(key): \(message)")
                instances[key]?.status = .error(message)
                if let continuations = readyContinuations.removeValue(forKey: key) {
                    for continuation in continuations {
                        continuation.resume(throwing: PluginError.launchFailed(message))
                    }
                }
            } else {
                sessionLog("PluginManager: tab error from \(key): tab=\(tab!), message=\(message)")
            }

        default:
            sessionLog("PluginManager: unknown status '\(status)' from \(key)")
        }
    }

    private func handleTermination(key: String) {
        guard let instance = instances.removeValue(forKey: key) else { return }
        recyclePort(instance.port)

        // Cancel any pending grace-period timer
        terminationTimers.removeValue(forKey: key)?.cancel()

        // Stop binary watcher for this instance
        stopWatchingBinary(key: key)

        // Fail any waiting continuations
        if let continuations = readyContinuations.removeValue(forKey: key) {
            for continuation in continuations {
                continuation.resume(throwing: PluginError.launchFailed("Process terminated unexpectedly"))
            }
        }
    }

    // MARK: - Binary Hot Reload

    private func startWatchingBinary(key: String) {
        guard binaryWatchers[key] == nil else { return }
        let binaryPath = key
        let directory = (binaryPath as NSString).deletingLastPathComponent
        let fileName = (binaryPath as NSString).lastPathComponent

        sessionLog("PluginManager: watching binary \(binaryPath)")
        let watcher = FSEventWatcher()
        watcher.start(path: directory) { [weak self] changedPaths in
            guard let self else { return }
            guard changedPaths.contains(where: { ($0 as NSString).lastPathComponent == fileName }) else { return }
            self.binaryDebouncer.debounce(key: binaryPath) {
                sessionLog("PluginManager: binary change detected for \(key)")
                self.restartInstance(key: key)
            }
        }
        binaryWatchers[key] = watcher
    }

    private func stopWatchingBinary(key: String) {
        guard let watcher = binaryWatchers.removeValue(forKey: key) else { return }
        sessionLog("PluginManager: stopped watching binary \(key)")
        watcher.stop()
    }

    private func restartInstance(key: String) {
        guard let instance = instances[key] else { return }
        // Skip if already restarting
        if case .starting = instance.status { return }

        let registration = instance.registration
        let projectDir = instance.projectDir
        let appName = registration.name

        sessionLog("PluginManager: restarting \(appName) (binary changed)")

        // Tear down old instance
        let oldProcess = instance.process
        let oldPort = instance.port
        instances.removeValue(forKey: key)
        terminationTimers.removeValue(forKey: key)?.cancel()
        stopWatchingBinary(key: key)

        // Terminate old process; recycle its port only after it actually exits
        if oldProcess.isRunning {
            oldProcess.terminationHandler = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.recyclePort(oldPort)
                }
            }
            oldProcess.terminate()
        } else {
            recyclePort(oldPort)
        }

        // Launch replacement
        Task {
            do {
                let port = self.allocatePort()
                let token = self.generateToken()

                sessionLog("PluginManager: relaunching \(appName) on port \(port) with token \(token)")
                let process = try self.launchProcess(registration: registration, port: port, token: token, projectDir: projectDir)

                self.instances[key] = ManagedInstance(
                    process: process,
                    port: port,
                    token: token,
                    status: .starting,
                    registration: registration,
                    projectDir: projectDir
                )

                self.readStdout(process: process, key: key)
                process.terminationHandler = { [weak self] proc in
                    Task { @MainActor [weak self] in
                        guard let self, self.instances[key]?.process === proc else { return }
                        sessionLog("PluginManager: process terminated for \(key) (exit code \(proc.terminationStatus))")
                        self.handleTermination(key: key)
                    }
                }

                try await self.waitForReady(key: key)
                sessionLog("PluginManager: restart complete for \(appName)")
                self.startWatchingBinary(key: key)
                self.notifyTabsOfRestart(appName: appName)
            } catch {
                sessionLog("PluginManager: restart failed for \(appName): \(error)")
                self.startWatchingBinary(key: key)
            }
        }
    }

    private func notifyTabsOfRestart(appName: String) {
        for controller in WindowController.allControllers {
            let hasPluginTab = controller.allTabs.contains { tab in
                if case .plugin(let name) = tab.surface?.app, name == appName { return true }
                return false
            }
            // A toolbar wallpaper is an instance of the app too (see `PluginWallpaperView`).
            var hasWallpaper = false
            if case .wallpaper(let wallpaper)? = controller.personalization?.background {
                hasWallpaper = wallpaper.app == appName
            }
            if hasPluginTab || hasWallpaper {
                sessionLog("PluginManager: notifying window \(controller.windowID) of \(appName) restart")
                controller.pluginReloadToken = UUID()
            }
        }
    }

    // MARK: - Tab Close

    /// Notify all running plugin instances that a surface (the plugin's "tab") was closed.
    /// The surface id is the identity baked into the plugin's tab URL (see
    /// `constructTabURL`), so it is what the plugin knows the view by.
    func closeTab(surfaceID: UUID) {
        let uuidStr = surfaceID.uuidString.lowercased()
        for (_, key) in resolvedKeys {
            if instances[key] != nil {
                writeStdin(["event": "close", "tab": uuidStr], key: key)
            }
        }
    }

    /// Send a tab's changed args to its app (the stdin `args` event). Every app handles it: the
    /// tab isn't reloaded, so the app updates the open page, which rewrites its own URL.
    func sendArgs(surfaceID: UUID, appName: String, projectDir: String?, args: [String: String]) {
        guard let key = resolvedKeys[cacheKey(appName: appName, projectDir: projectDir)],
              instances[key] != nil else { return }
        writeStdin(["event": "args", "tab": surfaceID.uuidString.lowercased(), "args": args], key: key)
    }

    // MARK: - Host Events

    /// Send an `EventBus` event to every running app subscribed to its type (the stdin `host`
    /// event). An app that isn't running misses it: apps run only while a tab of theirs is open.
    private func forwardHostEvent(_ event: Event) {
        var message: [String: Any] = [
            "event": "host",
            "type": event.type,
            "payload": event.payload,
            "time": Self.hostEventTimeFormatter.string(from: event.timestamp),
        ]
        if let tab = event.sourceTabID {
            message["sourceTab"] = tab.uuidString.lowercased()
        }
        for (key, instance) in instances where instance.registration.receives(event.type) {
            guard case .ready = instance.status else { continue }
            // `EventBus.post` already logs the event.
            writeStdin(message, key: key, log: false)
        }
    }

    private static let hostEventTimeFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private func writeStdin(_ message: [String: Any], key: String, log: Bool = true) {
        guard let instance = instances[key],
              let pipe = instance.process.standardInput as? Pipe else { return }
        if let data = try? JSONSerialization.data(withJSONObject: message),
           let line = String(data: data, encoding: .utf8) {
            if log { sessionLog("PluginManager: stdin to \(key): \(line)") }
            pipe.fileHandleForWriting.write(Data((line + "\n").utf8))
        }
    }

    // MARK: - Port & Token

    private func allocatePort() -> Int {
        if let port = recycledPorts.popLast() { return port }
        let port = nextPort
        nextPort += 1
        return port
    }

    private func recyclePort(_ port: Int) {
        recycledPorts.append(port)
    }

    private func generateToken() -> String {
        let chars = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        return String((0..<8).map { _ in chars.randomElement()! })
    }

    private func baseURL(port: Int, token: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)/\(token)")!
    }

    // MARK: - Async Helpers

    private func waitForReady(key: String) async throws {
        // Check if already resolved
        if let instance = instances[key] {
            switch instance.status {
            case .ready: return
            case .error(let msg): throw PluginError.notReady(msg)
            case .starting: break
            }
        } else {
            throw PluginError.notReady("Instance not found")
        }

        // Wait for status change via continuation, with timeout
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { continuation in
                    self.readyContinuations[key, default: []].append(continuation)
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 15_000_000_000)
                throw PluginError.notReady("Timed out waiting for app to become ready")
            }
            // First to finish wins; cancel the other
            try await group.next()
            group.cancelAll()
        }
    }
}
