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

    /// Navigation error callback, updated by TabContentContainerView on each SwiftUI pass.
    var onNavigationError: ((_ tabID: UUID, _ url: String, _ message: String) -> Void)?
    var onNavigationSuccess: ((_ tabID: UUID) -> Void)?
    var onTabNotification: ((_ tabID: UUID, _ title: String, _ body: String, _ transient: Bool) -> Void)?

    func view(for tab: Tab, projectDir: String?) -> NSView {
        // If the app type changed, destroy the stale view so we recreate below.
        if let cached = cachedTabs[tab.id], cached.app != tab.app {
            debugLog("TabViewStore: app changed for \(tab.title) from \(cached.app) to \(tab.app), recreating view")
            removeView(for: tab.id)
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
        case .browser:
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView else { return }
            webView.reload()
            debugLog("TabViewStore: reloaded browser tab \(tab.title)")

        case .terminal:
            guard let container = views[tab.id] as? TerminalContainer else { return }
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
            default: return
            }
        }

        // App type changed — remove stale view; view(for:) will recreate when displayed.
        if oldTab.app != tab.app {
            removeView(for: tab.id)
            return
        }

        // Same app type, config changed — update in-place.
        switch tab.app {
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
        guard let projectDir else { return [] }
        let info = FolderRegistry.shared.register(projectDir)
        return [
            (key: "DS_FOLDER_ID", value: info.id),
            (key: "DS_PORT_BASE", value: String(info.portBase)),
            (key: "DS_PATH", value: projectDir),
        ]
    }

    private func createView(for tab: Tab, projectDir: String?) -> NSView {
        switch tab.app {
        case .browser:
            guard let url = tab.url else {
                debugLog("TabViewStore: browser tab has no URL")
                return NSView()
            }
            let (container, _, coordinator) = WebView.createWebView(
                url: url, injectScripts: tab.injectScripts
            )
            let tabID = tab.id
            coordinator.onNavigationError = { [weak self] url, message in
                self?.onNavigationError?(tabID, url, message)
            }
            coordinator.onNavigationSuccess = { [weak self] in
                self?.onNavigationSuccess?(tabID)
            }
            coordinators[tab.id] = coordinator
            debugLog("TabViewStore: created webview for \(tab.title)")
            return container

        case .terminal:
            let envVars = Self.terminalEnvVars(projectDir: projectDir)
            let container = TerminalContainer(frame: .zero)
            container.onSurfaceClosed = { [weak container] in
                guard let container else { return }
                container.destroySurface()
                container.createSurface(
                    workingDirectory: projectDir,
                    command: tab.command,
                    envVars: envVars
                )
            }
            DispatchQueue.main.async {
                container.createSurface(
                    workingDirectory: projectDir,
                    command: tab.command,
                    envVars: envVars
                )
            }
            container.onNotification = { [weak self] title, body in
                self?.onTabNotification?(tab.id, title, body, true)
            }
            debugLog("TabViewStore: created terminal for \(tab.title)")
            return container

        case .plugin(let name):
            // Create WebView with deepscape:// scheme handler for nestable apps
            let schemeHandler = DeepscapeSchemeHandler()
            schemeHandler.projectDir = projectDir
            schemeHandler.appOverrides = appOverrides

            let (container, _, coordinator) = WebView.createWebView(schemeHandler: schemeHandler)
            let tabID = tab.id
            coordinator.onNavigationError = { [weak self] url, message in
                self?.onNavigationError?(tabID, url, message)
            }
            coordinator.onNavigationSuccess = { [weak self] in
                self?.onNavigationSuccess?(tabID)
            }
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
                    self.onNavigationError?(tabID, title, error.localizedDescription)
                }
            }

            debugLog("TabViewStore: created plugin webview for \(tab.title) (app: \(name))")
            return container
        }
    }
}
