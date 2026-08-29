//
//  TabViewStore.swift
//  Deepscape
//

import AppKit
import WebKit

/// Owns and lazily creates persistent tab views (WKWebView / terminal surfaces)
/// so they survive tab switches without being destroyed and recreated.
/// One instance per window, held as @State in ContentView.
class TabViewStore {
    private var views: [UUID: NSView] = [:]
    private var coordinators: [UUID: WebView.Coordinator] = [:]
    /// Snapshot of the Tab config used to create/update each view.
    private var cachedTabs: [UUID: Tab] = [:]
    /// Tabs closed for good (via `closeView`). `view(for:)` refuses to recreate their
    /// surface, so a pane that renders one last time while being torn down (e.g. when a
    /// split collapses) can't resurrect the terminal/webview we just destroyed. Tab ids
    /// are unique and a closed tab never returns, so this only ever grows by closes.
    private var closedTabIDs: Set<UUID> = []

    // MARK: - Static Plugin WebView Registry

    private static var pluginCoordinators: [UUID: WebView.Coordinator] = [:]

    static func postPluginMessage(tabID: UUID, json: String) {
        guard let coordinator = pluginCoordinators[tabID],
              let webView = coordinator.wkWebView else { return }
        webView.evaluateJavaScript("window.postMessage(\(json),'*')")
    }

    /// Window-level state, kept in sync by ContentView.
    var projectDir: String?
    var appOverrides: [String: AppOverride]?

    var onTabNotification: ((_ tabID: UUID, _ title: String, _ body: String, _ transient: Bool) -> Void)?

    func view(for tab: Tab, projectDir: String?) -> NSView {
        // A closed tab must not be resurrected by a stale render of a pane being torn
        // down. Return a throwaway blank view without creating/caching a real surface.
        if closedTabIDs.contains(tab.id) { return NSView() }
        if let cached = cachedTabs[tab.id] {
            // App type changed — destroy the stale view so we recreate below.
            if cached.app != tab.app {
                debugLog("TabViewStore: app changed for \(tab.title) from \(cached.app) to \(tab.app), recreating view")
                removeView(for: tab.id)
            }
            // Browser gained a URL (BrowserStartPane submitted) — replace the bare NSView with a WKWebView.
            else if tab.app == .browser, cached.url == nil, tab.url != nil {
                debugLog("TabViewStore: browser tab \(tab.title) gained URL, recreating view")
                removeView(for: tab.id)
            }
        }
        if let existing = views[tab.id] { return existing }
        let view = createView(for: tab, projectDir: projectDir)
        views[tab.id] = view
        cachedTabs[tab.id] = tab
        return view
    }

    func coordinator(for tabID: UUID) -> WebView.Coordinator? {
        coordinators[tabID]
    }

    /// Make the appropriate responder (WKWebView or TerminalContainer) first responder.
    func focusView(for tabID: UUID) {
        guard let view = views[tabID] else { return }
        DispatchQueue.main.async {
            if let terminal = view as? TerminalContainer {
                view.window?.makeFirstResponder(terminal)
            } else if let webView = view.subviews.first(where: { $0 is WKWebView }) {
                view.window?.makeFirstResponder(webView)
            }
        }
    }

    func reloadView(for tab: Tab, projectDir: String?) {
        guard views[tab.id] != nil else { return }
        switch tab.app {
        case .new:
            break

        case .browser:
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView else { return }
            webView.reload()
            debugLog("TabViewStore: reloaded browser tab \(tab.title)")

        case .terminal:
            guard let container = views[tab.id] as? TerminalContainer else { return }
            TerminalApp.shared.reloadConfig()
            container.reloadSurface()
            debugLog("TabViewStore: reloaded terminal tab \(tab.title)")

        case .plugin:
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView else { return }
            webView.reload()
            debugLog("TabViewStore: reloaded plugin tab \(tab.title)")
        }
    }

    func removeView(for tabID: UUID) {
        if let view = views[tabID] {
            if let container = view as? TerminalContainer {
                container.destroySurface()
                debugLog("TabViewStore: destroyed terminal surface for \(tabID)")
            } else if let coordinator = coordinators[tabID],
                      let webView = coordinator.wkWebView {
                webView.stopLoading()
                webView.loadHTMLString("", baseURL: nil)
                webView.removeFromSuperview()
                coordinator.wkWebView = nil
                debugLog("TabViewStore: destroyed webview for \(tabID)")
            }
        }
        views.removeValue(forKey: tabID)
        coordinators.removeValue(forKey: tabID)
        if Self.pluginCoordinators.removeValue(forKey: tabID) != nil {
            PluginManager.shared.closeTab(tabID: tabID)
        }
        cachedTabs.removeValue(forKey: tabID)
        searchStates.removeValue(forKey: tabID)
    }

    /// Permanently close a tab's surface: destroy it and remember the id so a stale
    /// render can't recreate it. Use this (not `removeView`) when a pane is closed for
    /// good; `removeView` is for transient teardown that may recreate (e.g. app-type
    /// change), so it must not tombstone.
    func closeView(for tabID: UUID) {
        closedTabIDs.insert(tabID)
        removeView(for: tabID)
    }

    func removeAll(except validIDs: Set<UUID>) {
        for id in views.keys where !validIDs.contains(id) {
            removeView(for: id)
        }
    }

    /// Update an existing cached view in-place when its config changes.
    /// No-op for tabs without cached views or when nothing changed.
    func updateView(for tab: Tab, projectDir: String?) {
        guard views[tab.id] != nil,
              let oldTab = cachedTabs[tab.id] else { return }

        // Nothing changed — skip.
        // Plugin tabs are an exception: their URL includes a port and auth token
        // assigned at runtime by PluginManager, which change on every binary restart.
        // The Tab struct doesn't capture these, so two equal Tab values can map to
        // different URLs. Let the .plugin case below resolve the current URL and
        // reload only if it actually differs.
        if oldTab == tab {
            switch tab.app {
            case .plugin: break
            case .new, .browser, .terminal: return
            }
        }

        // App type changed — remove stale view; view(for:) will recreate when displayed.
        if oldTab.app != tab.app {
            removeView(for: tab.id)
            return
        }

        // Same app type, config changed — update in-place.
        switch tab.app {
        case .new:
            break

        case .browser:
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView else { return }
            if oldTab.url != tab.url, let newURL = tab.url {
                debugLog("TabViewStore: updating webview URL for \(tab.title): \(newURL.absoluteString)")
                coordinator.currentURL = newURL
                WebView.load(newURL, in: webView)
                focusView(for: tab.id)
            }

        case .terminal:
            if oldTab.command != tab.command,
               let container = views[tab.id] as? TerminalContainer {
                debugLog("TabViewStore: recreating terminal surface for \(tab.title)")
                container.destroySurface()
                container.createSurface(
                    workingDirectory: projectDir,
                    command: tab.command,
                    envVars: Self.terminalEnvVars(projectDir: projectDir)
                )
                focusView(for: tab.id)
            }

        case .plugin(let name):
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView,
                  let baseURL = PluginManager.shared.resolveBaseURL(
                      appName: name, projectDir: projectDir, appOverrides: appOverrides
                  ) else { return }
            let newURL = PluginManager.constructTabURL(base: baseURL, tabID: tab.id, args: tab.args)
            if coordinator.currentURL != newURL {
                debugLog("TabViewStore: updating plugin URL for \(tab.title): \(newURL.absoluteString)")
                coordinator.currentURL = newURL
                WebView.load(newURL, in: webView)
            }
        }

        cachedTabs[tab.id] = tab
    }

    private static func terminalEnvVars(projectDir: String?) -> [(key: String, value: String)] {
        var vars: [(key: String, value: String)] = [
            (key: "TERM_HOST", value: "Deepscape"),
        ]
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
        switch tab.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView else { return }
            webView.pageZoom = min(webView.pageZoom + 0.1, 5.0)
        case .terminal:
            guard let container = views[tab.id] as? TerminalContainer else { return }
            container.sendBindingAction("increase_font_size:1")
        }
    }

    func zoomOut(for tab: Tab) {
        switch tab.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView else { return }
            webView.pageZoom = max(webView.pageZoom - 0.1, 0.3)
        case .terminal:
            guard let container = views[tab.id] as? TerminalContainer else { return }
            container.sendBindingAction("decrease_font_size:1")
        }
    }

    func resetZoom(for tab: Tab) {
        switch tab.app {
        case .new:
            break
        case .browser, .plugin:
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView else { return }
            webView.pageZoom = 1.0
        case .terminal:
            guard let container = views[tab.id] as? TerminalContainer else { return }
            container.sendBindingAction("reset_font_size")
        }
    }

    // MARK: - Find / Search

    private struct SearchState {
        var total: Int?
        var selected: Int?
    }
    private var searchStates: [UUID: SearchState] = [:]

    /// Called whenever match info changes for a tab. Set by ContentView.
    var onSearchMatchInfo: ((_ tabID: UUID, _ matchInfo: String?) -> Void)?

    func startSearch(for tab: Tab) {
        let tabID = tab.id
        searchStates[tabID] = SearchState()

        if tab.app == .terminal {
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
        let tabID = tab.id
        searchStates[tabID] = SearchState()

        guard !query.isEmpty else {
            emitMatchInfo(for: tabID)
            return
        }

        switch tab.app {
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
        guard !query.isEmpty else { return }
        let tabID = tab.id
        switch tab.app {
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
        guard !query.isEmpty else { return }
        let tabID = tab.id
        switch tab.app {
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
        let tabID = tab.id
        searchStates.removeValue(forKey: tabID)

        switch tab.app {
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
        switch tab.app {
        case .new:
            completion(nil)
        case .browser, .plugin:
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView else {
                completion(nil)
                return
            }
            webView.evaluateJavaScript("window.getSelection().toString()") { result, _ in
                completion(result as? String)
            }
        case .terminal:
            guard let container = views[tab.id] as? TerminalContainer else {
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

    private func emitMatchInfo(for tabID: UUID) {
        guard let state = searchStates[tabID] else {
            onSearchMatchInfo?(tabID, nil)
            return
        }
        guard let total = state.total else {
            onSearchMatchInfo?(tabID, nil)
            return
        }
        if total == 0 {
            onSearchMatchInfo?(tabID, "Not found")
        } else if let selected = state.selected {
            let isTerminal = cachedTabs[tabID]?.app == .terminal
            let display = isTerminal ? total - selected : selected + 1
            onSearchMatchInfo?(tabID, "\(display) of \(total)")
        } else {
            onSearchMatchInfo?(tabID, "\(total) found")
        }
    }

    private func createView(for tab: Tab, projectDir: String?) -> NSView {
        switch tab.app {
        case .new:
            return NSView()

        case .browser:
            guard let url = tab.url else {
                debugLog("TabViewStore: browser tab has no URL")
                return NSView()
            }
            let schemeHandler = DeepscapeSchemeHandler()
            schemeHandler.projectDir = projectDir
            schemeHandler.appOverrides = appOverrides
            let (container, _, coordinator) = WebView.createWebView(
                url: url, injectScripts: tab.injectScripts, schemeHandler: schemeHandler
            )
            coordinators[tab.id] = coordinator
            debugLog("TabViewStore: created webview for \(tab.title)")
            return container

        case .terminal:
            let envVars = Self.terminalEnvVars(projectDir: projectDir)
            let sendSequence = tab.sendSequence
            let container = TerminalContainer(frame: .zero)
            let startSurface: (TerminalContainer) -> Void = { container in
                container.createSurface(
                    workingDirectory: projectDir,
                    command: tab.command,
                    envVars: envVars
                )
                if let sendSequence {
                    container.executeSendSequence(sendSequence)
                }
            }
            container.onSurfaceClosed = { [weak container] in
                guard let container else { return }
                container.destroySurface()
                startSurface(container)
            }
            DispatchQueue.main.async {
                startSurface(container)
            }
            container.onNotification = { [weak self] title, body in
                self?.onTabNotification?(tab.id, title, body, true)
            }
            debugLog("TabViewStore: created terminal for \(tab.title)")
            return container

        case .plugin(let name):
            // Create WebView with deepscape://app/… scheme handler for nestable apps
            let schemeHandler = DeepscapeSchemeHandler()
            schemeHandler.projectDir = projectDir
            schemeHandler.appOverrides = appOverrides

            let (container, _, coordinator) = WebView.createWebView(schemeHandler: schemeHandler)
            let tabID = tab.id
            coordinators[tab.id] = coordinator
            Self.pluginCoordinators[tab.id] = coordinator

            // Launch plugin asynchronously and navigate once ready
            let args = tab.args
            let title = tab.title
            Task {
                do {
                    let baseURL = try await PluginManager.shared.acquireInstance(
                        appName: name,
                        projectDir: self.projectDir,
                        appOverrides: self.appOverrides
                    )
                    let tabURL = PluginManager.constructTabURL(base: baseURL, tabID: tabID, args: args)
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

            debugLog("TabViewStore: created plugin webview for \(tab.title) (app: \(name))")
            return container
        }
    }
}
