//
//  TabViewStore.swift
//  Deepscape
//

import AppKit
import WebKit

/// Owns and lazily creates persistent tab views (WKWebView / terminal surfaces)
/// so they survive tab switches without being destroyed and recreated.
/// One instance per window, held as @State in ContentView.
///
/// The store operates on *surface* tabs — a `Tab` whose `pane` is `.surface`.
/// A subdivided tab (`.split`) has no surface of its own; its descendant leaf
/// tabs each own one. Every dictionary here is keyed by the **surface's stable id**
/// (`Surface.id`), not the owning tab's id: a surface keeps its id as it moves
/// between tabs (split/collapse, and later cross-window moves), so its live view is
/// never recreated by the move. See docs/internal/surface-registry-plan.md.
class TabViewStore {
    private var views: [UUID: NSView] = [:]
    private var coordinators: [UUID: WebView.Coordinator] = [:]
    /// Snapshot of the Surface used to create/update each view.
    private var cachedSurfaces: [UUID: Surface] = [:]
    /// Surfaces closed for good (via `closeView`). `view(for:)` refuses to recreate
    /// their view, so a pane that renders one last time while being torn down (e.g. when
    /// a split collapses) can't resurrect the terminal/webview we just destroyed. Surface
    /// ids are unique and a closed surface never returns, so this only grows by closes.
    private var closedSurfaceIDs: Set<UUID> = []

    // MARK: - Static Plugin WebView Registry

    /// Keyed by surface id, like the per-window dictionaries. Static because a plugin's
    /// backing instance is shared app-wide, so its coordinator must be reachable
    /// regardless of which window currently hosts the surface.
    private static var pluginCoordinators: [UUID: WebView.Coordinator] = [:]

    static func postPluginMessage(surfaceID: UUID, json: String) {
        guard let coordinator = pluginCoordinators[surfaceID],
              let webView = coordinator.wkWebView else { return }
        webView.evaluateJavaScript("window.postMessage(\(json),'*')")
    }

    /// Window-level state, kept in sync by ContentView.
    var projectDir: String?
    var appOverrides: [String: AppOverride]?

    var onTabNotification: ((_ surfaceID: UUID, _ title: String, _ body: String, _ transient: Bool) -> Void)?

    func view(for tab: Tab, projectDir: String?) -> NSView {
        // Only surface tabs have a view; a subdivided tab renders its sub-panes.
        guard case .surface(let surface) = tab.pane else { return NSView() }
        let key = surface.id
        // A closed surface must not be resurrected by a stale render of a pane being torn
        // down. Return a throwaway blank view without creating/caching a real surface.
        if closedSurfaceIDs.contains(key) { return NSView() }
        if let cached = cachedSurfaces[key] {
            // App type changed — destroy the stale view so we recreate below.
            if cached.app != surface.app {
                debugLog("TabViewStore: app changed for \(tab.title) from \(cached.app) to \(surface.app), recreating view")
                removeView(for: key)
            }
            // Browser gained a URL (BrowserStartPane submitted) — replace the bare NSView with a WKWebView.
            else if surface.app == .browser, cached.url == nil, surface.url != nil {
                debugLog("TabViewStore: browser tab \(tab.title) gained URL, recreating view")
                removeView(for: key)
            }
        }
        if let existing = views[key] { return existing }
        let view = createView(surfaceID: key, title: tab.title, surface: surface, projectDir: projectDir)
        views[key] = view
        cachedSurfaces[key] = surface
        debugLog("TabViewStore: view(for:) CREATE \(key.uuidString.prefix(4)) [\(tab.title)] app=\(surface.app) \(type(of: view)) — live count \(views.count)")
        return view
    }

    func coordinator(for surfaceID: UUID?) -> WebView.Coordinator? {
        guard let surfaceID else { return nil }
        return coordinators[surfaceID]
    }

    /// The live terminal view for a surface, if it currently hosts one. Lets layout
    /// serialization read the shell's current working directory.
    func terminalContainer(for surfaceID: UUID?) -> TerminalContainer? {
        guard let surfaceID else { return nil }
        return views[surfaceID] as? TerminalContainer
    }

    /// Start a manual terminal's command on demand (from the run card). No-op if the
    /// surface isn't a terminal or is already running.
    func startTerminal(for surfaceID: UUID?) {
        guard let surfaceID, let container = views[surfaceID] as? TerminalContainer,
              !container.hasSurface else { return }
        container.start()
    }

    /// Make the appropriate responder (WKWebView or TerminalContainer) first responder.
    func focusView(for surfaceID: UUID?) {
        guard let surfaceID, let view = views[surfaceID] else { return }
        DispatchQueue.main.async {
            if let terminal = view as? TerminalContainer {
                view.window?.makeFirstResponder(terminal)
            } else if let webView = view.subviews.first(where: { $0 is WKWebView }) {
                view.window?.makeFirstResponder(webView)
            }
        }
    }

    func reloadView(for tab: Tab, projectDir: String?) {
        guard case .surface(let surface) = tab.pane, views[surface.id] != nil else { return }
        switch surface.app {
        case .new:
            break

        case .browser:
            guard let coordinator = coordinators[surface.id],
                  coordinator.wkWebView != nil else { return }
            coordinator.reload()
            debugLog("TabViewStore: reloaded browser tab \(tab.title)")

        case .terminal:
            guard let container = views[surface.id] as? TerminalContainer else { return }
            TerminalApp.shared.reloadConfig()
            container.reloadSurface()
            debugLog("TabViewStore: reloaded terminal tab \(tab.title)")

        case .plugin:
            guard let coordinator = coordinators[surface.id],
                  coordinator.wkWebView != nil else { return }
            coordinator.reload()
            debugLog("TabViewStore: reloaded plugin tab \(tab.title)")
        }
    }

    func removeView(for surfaceID: UUID) {
        if let view = views[surfaceID] {
            debugLog("TabViewStore: removeView \(surfaceID.uuidString.prefix(4)) \(type(of: view)) superview=\(view.superview != nil) window=\(view.window != nil)")
            if let container = view as? TerminalContainer {
                container.destroySurface()
                debugLog("TabViewStore: destroyed terminal surface for \(surfaceID)")
            } else if let coordinator = coordinators[surfaceID],
                      let webView = coordinator.wkWebView {
                webView.stopLoading()
                webView.loadHTMLString("", baseURL: nil)
                webView.removeFromSuperview()
                coordinator.wkWebView = nil
                debugLog("TabViewStore: destroyed webview for \(surfaceID)")
            }
        }
        views.removeValue(forKey: surfaceID)
        coordinators.removeValue(forKey: surfaceID)
        if Self.pluginCoordinators.removeValue(forKey: surfaceID) != nil {
            PluginManager.shared.closeTab(surfaceID: surfaceID)
        }
        cachedSurfaces.removeValue(forKey: surfaceID)
        searchStates.removeValue(forKey: surfaceID)
    }

    /// Permanently close a surface: destroy it and remember the id so a stale render
    /// can't recreate it. Use this (not `removeView`) when a pane is closed for good;
    /// `removeView` is for transient teardown that may recreate (e.g. app-type change),
    /// so it must not tombstone.
    func closeView(for surfaceID: UUID?) {
        guard let surfaceID else { return }
        debugLog("TabViewStore: closeView TOMBSTONE \(surfaceID.uuidString.prefix(4))")
        closedSurfaceIDs.insert(surfaceID)
        removeView(for: surfaceID)
    }

    /// Garbage-collect surfaces no longer referenced by any tab. `validSurfaceIDs` MUST
    /// be surface ids (see `Tab.surfaceID`) — every dictionary here is keyed by surface
    /// id, so passing tab ids here would tear down every live view.
    func removeAll(except validSurfaceIDs: Set<UUID>) {
        let doomed = views.keys.filter { !validSurfaceIDs.contains($0) }
        if !doomed.isEmpty {
            debugLog("TabViewStore: GC removing \(doomed.count) surface(s): \(doomed.map { $0.uuidString.prefix(4) }) — kept \(views.count - doomed.count)")
        }
        for id in doomed {
            removeView(for: id)
        }
    }

    /// Update an existing cached view in-place when its config changes.
    /// No-op for tabs without cached views or when nothing changed.
    func updateView(for tab: Tab, projectDir: String?) {
        guard case .surface(let surface) = tab.pane,
              views[surface.id] != nil,
              let oldSurface = cachedSurfaces[surface.id] else { return }
        let key = surface.id

        // Nothing changed — skip.
        // Plugin tabs are an exception: their URL includes a port and auth token
        // assigned at runtime by PluginManager, which change on every binary restart.
        // The Surface doesn't capture these, so two equal Surface values can map to
        // different URLs. Let the .plugin case below resolve the current URL and
        // reload only if it actually differs.
        if oldSurface == surface {
            switch surface.app {
            case .plugin: break
            case .new, .browser, .terminal: return
            }
        }

        // App type changed — remove stale view; view(for:) will recreate when displayed.
        if oldSurface.app != surface.app {
            removeView(for: key)
            return
        }

        // Same app type, config changed — update in-place.
        switch surface.app {
        case .new:
            break

        case .browser:
            guard let coordinator = coordinators[key],
                  let webView = coordinator.wkWebView else { return }
            if oldSurface.url != surface.url, let newURL = surface.url {
                debugLog("TabViewStore: updating webview URL for \(tab.title): \(newURL.absoluteString)")
                coordinator.currentURL = newURL
                WebView.load(newURL, in: webView)
                focusView(for: key)
            }

        case .terminal:
            // A command/autorun change relaunches (a running shell is torn down and
            // restarted). An initial-directory change affects only new sessions, so it
            // re-arms the spec when the terminal is still idle (a manual command's run
            // card, not yet started) and otherwise leaves a running shell untouched.
            if let container = views[key] as? TerminalContainer {
                let relaunch = oldSurface.command != surface.command
                    || oldSurface.autorun != surface.autorun
                let rearmIdle = oldSurface.initialWorkingDirectory != surface.initialWorkingDirectory
                    && !container.hasSurface
                guard relaunch || rearmIdle else { break }
                debugLog("TabViewStore: relaunching terminal surface for \(tab.title)")
                container.destroySurface()
                // Re-arm exit handling for the new command/autorun (manual ⇒ no restart).
                let manual = surface.command != nil && !surface.autorun
                container.onSurfaceClosed = { [weak container] in
                    guard let container else { return }
                    container.destroySurface()
                    if !manual { container.start() }
                }
                // launch() runs it now for interactive/autorun, or stays idle for a manual
                // command (TerminalPane shows its card and starts it on click).
                container.launch(TerminalLaunchSpec(
                    workingDirectory: Self.resolveWorkingDirectory(surface, projectDir: projectDir),
                    command: surface.command,
                    autorun: surface.autorun,
                    envVars: Self.terminalEnvVars(projectDir: projectDir),
                    sendSequence: surface.sendSequence
                ))
                // Only steal focus for a real relaunch; re-arming an idle run card
                // shouldn't pull focus to the card.
                if relaunch { focusView(for: key) }
            }

        case .plugin(let name):
            guard let coordinator = coordinators[key],
                  let webView = coordinator.wkWebView,
                  let baseURL = PluginManager.shared.resolveBaseURL(
                      appName: name, projectDir: projectDir, appOverrides: appOverrides
                  ) else { return }
            let newURL = PluginManager.constructTabURL(base: baseURL, surfaceID: key, args: surface.args)
            if coordinator.currentURL != newURL {
                debugLog("TabViewStore: updating plugin URL for \(tab.title): \(newURL.absoluteString)")
                coordinator.currentURL = newURL
                WebView.load(newURL, in: webView)
            }
        }

        cachedSurfaces[key] = surface
    }

    /// The directory a terminal should start in. A restored session prefers its live
    /// (persisted) `workingDirectory`; a new session uses the user's explicit
    /// `initialWorkingDirectory`. Either falls back to the project directory (then
    /// Ghostty's shell default). Guards against a saved dir that has since been removed.
    private static func resolveWorkingDirectory(_ surface: Surface, projectDir: String?) -> String? {
        guard let dir = surface.workingDirectory ?? surface.initialWorkingDirectory else { return projectDir }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue {
            return dir
        }
        debugLog("TabViewStore: saved working directory no longer exists, falling back: \(dir)")
        return projectDir
    }

    private static func terminalEnvVars(projectDir: String?) -> [(key: String, value: String)] {
        var vars: [(key: String, value: String)] = [
            (key: "TERM_HOST", value: "Deepscape"),
        ]
        // Ghostty sets TERM=xterm-ghostty; make that entry resolvable by pointing the
        // shell's terminfo search at our bundled copy first, then the system defaults
        // (trailing colon). Without this the child can't find xterm-ghostty and cursor
        // handling (e.g. backspace) breaks.
        if let terminfo = Bundle.main.resourceURL?
            .appendingPathComponent("resources/ghostty/terminfo", isDirectory: true).path {
            vars.append((key: "TERMINFO_DIRS", value: terminfo + ":"))
        }
        if let projectDir {
            let info = FolderRegistry.shared.register(projectDir)
            vars += [
                (key: "DS_FOLDER_ID", value: info.id),
                (key: "DS_PORT_BASE", value: String(info.portBase)),
                (key: "DS_PATH", value: projectDir),
            ]
        }
        return vars
    }

    // MARK: - Zoom

    func zoomIn(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        switch surface.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[surface.id],
                  let webView = coordinator.wkWebView else { return }
            webView.pageZoom = min(webView.pageZoom + 0.1, 5.0)
        case .terminal:
            guard let container = views[surface.id] as? TerminalContainer else { return }
            container.sendBindingAction("increase_font_size:1")
        }
    }

    func zoomOut(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        switch surface.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[surface.id],
                  let webView = coordinator.wkWebView else { return }
            webView.pageZoom = max(webView.pageZoom - 0.1, 0.3)
        case .terminal:
            guard let container = views[surface.id] as? TerminalContainer else { return }
            container.sendBindingAction("decrease_font_size:1")
        }
    }

    func resetZoom(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        switch surface.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[surface.id],
                  let webView = coordinator.wkWebView else { return }
            webView.pageZoom = 1.0
        case .terminal:
            guard let container = views[surface.id] as? TerminalContainer else { return }
            container.sendBindingAction("reset_font_size")
        }
    }

    // MARK: - Find / Search

    private struct SearchState {
        var total: Int?
        var selected: Int?
    }
    private var searchStates: [UUID: SearchState] = [:]

    /// Called whenever match info changes for a surface. Set by ContentView, which maps
    /// the surface id back to the owning tab for the (tab-keyed) find bar.
    var onSearchMatchInfo: ((_ surfaceID: UUID, _ matchInfo: String?) -> Void)?

    func startSearch(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        let tabID = surface.id  // the store keys everything by surface id
        searchStates[tabID] = SearchState()

        if surface.app == .terminal {
            guard let container = views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("start_search")
            container.onSearchTotal = { [weak self] total in
                guard let self else { return }
                self.searchStates[tabID]?.total = total
                self.emitMatchInfo(for: tabID)
            }
            container.onSearchSelected = { [weak self] selected in
                guard let self else { return }
                self.searchStates[tabID]?.selected = selected
                self.emitMatchInfo(for: tabID)
            }
        }
    }

    func updateSearchQuery(for tab: Tab, query: String) {
        guard case .surface(let surface) = tab.pane else { return }
        let tabID = surface.id  // the store keys everything by surface id
        searchStates[tabID] = SearchState()

        guard !query.isEmpty else {
            emitMatchInfo(for: tabID)
            return
        }

        switch surface.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[tabID],
                  let webView = coordinator.wkWebView else { return }
            let escaped = query
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
                .replacingOccurrences(of: "\n", with: "\\n")
            webView.evaluateJavaScript("window.deepscapeFindProvider.find('\(escaped)')") { [weak self] result, _ in
                guard let self else { return }
                let dict = result as? [String: Any]
                let total = dict?["total"] as? Int ?? 0
                let selected = dict?["selected"] as? Int
                self.searchStates[tabID] = SearchState(total: total, selected: total > 0 ? selected : nil)
                self.emitMatchInfo(for: tabID)
            }
        case .terminal:
            guard let container = views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("search:\(query)")
        }
    }

    func findNext(for tab: Tab, query: String) {
        guard case .surface(let surface) = tab.pane, !query.isEmpty else { return }
        let tabID = surface.id  // the store keys everything by surface id
        switch surface.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[tabID],
                  let webView = coordinator.wkWebView else { return }
            webView.evaluateJavaScript("window.deepscapeFindProvider.findNext()") { [weak self] result, _ in
                guard let self else { return }
                let dict = result as? [String: Any]
                let total = dict?["total"] as? Int ?? 0
                let selected = dict?["selected"] as? Int
                self.searchStates[tabID] = SearchState(total: total, selected: total > 0 ? selected : nil)
                self.emitMatchInfo(for: tabID)
            }
        case .terminal:
            guard let container = views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("navigate_search:next")
        }
    }

    func findPrevious(for tab: Tab, query: String) {
        guard case .surface(let surface) = tab.pane, !query.isEmpty else { return }
        let tabID = surface.id  // the store keys everything by surface id
        switch surface.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[tabID],
                  let webView = coordinator.wkWebView else { return }
            webView.evaluateJavaScript("window.deepscapeFindProvider.findPrev()") { [weak self] result, _ in
                guard let self else { return }
                let dict = result as? [String: Any]
                let total = dict?["total"] as? Int ?? 0
                let selected = dict?["selected"] as? Int
                self.searchStates[tabID] = SearchState(total: total, selected: total > 0 ? selected : nil)
                self.emitMatchInfo(for: tabID)
            }
        case .terminal:
            guard let container = views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("navigate_search:previous")
        }
    }

    func endSearch(for tab: Tab) {
        guard case .surface(let surface) = tab.pane else { return }
        let tabID = surface.id  // the store keys everything by surface id
        searchStates.removeValue(forKey: tabID)

        switch surface.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[tabID],
                  let webView = coordinator.wkWebView else { return }
            webView.evaluateJavaScript("window.deepscapeFindProvider.clear()")
        case .terminal:
            guard let container = views[tabID] as? TerminalContainer else { return }
            container.sendBindingAction("end_search")
            container.onSearchTotal = nil
            container.onSearchSelected = nil
        }
    }

    func useSelectionForFind(for tab: Tab, completion: @escaping (String?) -> Void) {
        guard case .surface(let surface) = tab.pane else {
            completion(nil)
            return
        }
        switch surface.app {
        case .new:
            completion(nil)
        case .browser, .plugin:
            guard let coordinator = coordinators[surface.id],
                  let webView = coordinator.wkWebView else {
                completion(nil)
                return
            }
            webView.evaluateJavaScript("window.getSelection().toString()") { result, _ in
                completion(result as? String)
            }
        case .terminal:
            guard let container = views[surface.id] as? TerminalContainer else {
                completion(nil)
                return
            }
            let previousCallback = container.onSearchStart
            container.onSearchStart = { needle in
                container.onSearchStart = previousCallback
                completion(needle.isEmpty ? nil : needle)
            }
            container.sendBindingAction("search_selection")
        }
    }

    private func emitMatchInfo(for surfaceID: UUID) {
        guard let state = searchStates[surfaceID] else {
            onSearchMatchInfo?(surfaceID, nil)
            return
        }
        guard let total = state.total else {
            onSearchMatchInfo?(surfaceID, nil)
            return
        }
        if total == 0 {
            onSearchMatchInfo?(surfaceID, "Not found")
        } else if let selected = state.selected {
            let isTerminal = cachedSurfaces[surfaceID]?.app == .terminal
            let display = isTerminal ? total - selected : selected + 1
            onSearchMatchInfo?(surfaceID, "\(display) of \(total)")
        } else {
            onSearchMatchInfo?(surfaceID, "\(total) found")
        }
    }

    private func createView(surfaceID: UUID, title: String, surface: Surface, projectDir: String?) -> NSView {
        switch surface.app {
        case .new:
            return NSView()

        case .browser:
            guard let url = surface.url else {
                debugLog("TabViewStore: browser tab has no URL")
                return NSView()
            }
            let schemeHandler = DeepscapeSchemeHandler()
            schemeHandler.projectDir = projectDir
            schemeHandler.appOverrides = appOverrides
            let (container, _, coordinator) = WebView.createWebView(
                url: url, injectScripts: surface.injectScripts, schemeHandler: schemeHandler
            )
            coordinators[surfaceID] = coordinator
            debugLog("TabViewStore: created webview for \(title)")
            return container

        case .terminal:
            let container = TerminalContainer(frame: .zero)
            let spec = TerminalLaunchSpec(
                workingDirectory: Self.resolveWorkingDirectory(surface, projectDir: projectDir),
                command: surface.command,
                autorun: surface.autorun,
                envVars: Self.terminalEnvVars(projectDir: projectDir),
                sendSequence: surface.sendSequence
            )
            // On process exit: an interactive shell / autorun command restarts; a manual
            // command just tears down (destroySurface fires onRunningChanged(false), so
            // TerminalPane shows its "click to run" card again).
            let manual = surface.command != nil && !surface.autorun
            container.onSurfaceClosed = { [weak container] in
                guard let container else { return }
                container.destroySurface()
                if !manual { container.start() }
            }
            DispatchQueue.main.async {
                container.launch(spec)
            }
            container.onNotification = { [weak self] notifTitle, body in
                self?.onTabNotification?(surfaceID, notifTitle, body, true)
            }
            debugLog("TabViewStore: created terminal for \(title)")
            return container

        case .plugin(let name):
            // Create WebView with deepscape://app/… scheme handler for nestable apps
            let schemeHandler = DeepscapeSchemeHandler()
            schemeHandler.projectDir = projectDir
            schemeHandler.appOverrides = appOverrides

            let (container, _, coordinator) = WebView.createWebView(schemeHandler: schemeHandler)
            coordinators[surfaceID] = coordinator
            Self.pluginCoordinators[surfaceID] = coordinator

            // Launch plugin asynchronously and navigate once ready
            let args = surface.args
            Task {
                do {
                    let baseURL = try await PluginManager.shared.acquireInstance(
                        appName: name,
                        projectDir: self.projectDir,
                        appOverrides: self.appOverrides
                    )
                    let tabURL = PluginManager.constructTabURL(base: baseURL, surfaceID: surfaceID, args: args)
                    if let webView = coordinator.wkWebView {
                        coordinator.currentURL = tabURL
                        WebView.load(tabURL, in: webView)
                    }
                    debugLog("TabViewStore: plugin \(name) ready, navigated to \(tabURL)")
                } catch {
                    debugLog("TabViewStore: plugin launch failed for \(name): \(error)")
                    container.showError(message: error.localizedDescription, detail: title)
                }
            }

            debugLog("TabViewStore: created plugin webview for \(title) (app: \(name))")
            return container
        }
    }
}
