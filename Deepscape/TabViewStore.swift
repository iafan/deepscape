//
//  TabViewStore.swift
//  Deepscape
//

import AppKit
import WebKit

/// Owns and lazily creates persistent tab views (WKWebView / Ghostty surfaces)
/// so they survive tab switches without being destroyed and recreated.
/// One instance per window, held as @State in ContentView.
class TabViewStore {
    private var views: [UUID: NSView] = [:]
    private var coordinators: [UUID: WebView.Coordinator] = [:]
    private var terminalCommands: [UUID: String?] = [:]

    /// Navigation error callback, updated by TabContentContainerView on each SwiftUI pass.
    var onNavigationError: ((_ url: String, _ message: String) -> Void)?
    var onNavigationSuccess: (() -> Void)?

    func view(for tab: Tab, projectDir: String?) -> NSView {
        if let existing = views[tab.id] { return existing }
        let view = createView(for: tab, projectDir: projectDir)
        views[tab.id] = view
        return view
    }

    func coordinator(for tabID: UUID) -> WebView.Coordinator? {
        coordinators[tabID]
    }

    /// Make the appropriate responder (WKWebView or GhosttyTerminalContainer) first responder.
    func focusView(for tabID: UUID) {
        guard let view = views[tabID] else { return }
        DispatchQueue.main.async {
            if let terminal = view as? GhosttyTerminalContainer {
                view.window?.makeFirstResponder(terminal)
            } else if let webView = view.subviews.first(where: { $0 is WKWebView }) {
                view.window?.makeFirstResponder(webView)
            }
        }
    }

    func removeView(for tabID: UUID) {
        if let view = views[tabID] {
            if let container = view as? GhosttyTerminalContainer {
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
        terminalCommands.removeValue(forKey: tabID)
    }

    func removeAll(except validIDs: Set<UUID>) {
        for id in views.keys where !validIDs.contains(id) {
            removeView(for: id)
        }
    }

    /// Update an existing cached view in-place when its URL or command changes.
    /// No-op for tabs without cached views or when nothing changed.
    func updateView(for tab: Tab, projectDir: String?) {
        guard views[tab.id] != nil else { return }

        switch tab.app {
        case .browser:
            guard let coordinator = coordinators[tab.id],
                  let webView = coordinator.wkWebView else { return }
            if coordinator.currentURL != tab.url, let newURL = tab.url {
                debugLog("TabViewStore: updating webview URL for \(tab.title): \(newURL.absoluteString)")
                coordinator.currentURL = newURL
                WebView.load(newURL, in: webView)
                focusView(for: tab.id)
            }

        case .libghostty:
            let oldCommand = terminalCommands[tab.id] ?? nil
            if oldCommand != tab.command,
               let container = views[tab.id] as? GhosttyTerminalContainer {
                debugLog("TabViewStore: recreating terminal surface for \(tab.title)")
                container.destroySurface()
                container.createSurface(
                    workingDirectory: projectDir,
                    command: tab.command,
                    envVars: Self.terminalEnvVars(projectDir: projectDir)
                )
                terminalCommands[tab.id] = tab.command
                focusView(for: tab.id)
            }
        }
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
            coordinator.onNavigationError = onNavigationError
            coordinator.onNavigationSuccess = onNavigationSuccess
            coordinators[tab.id] = coordinator
            debugLog("TabViewStore: created webview for \(tab.title)")
            return container

        case .libghostty:
            let envVars = Self.terminalEnvVars(projectDir: projectDir)
            let container = GhosttyTerminalContainer(frame: .zero)
            container.onSurfaceClosed = { [weak container] in
                guard let container else { return }
                debugLog("TabViewStore: terminal exited, restarting surface")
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
            terminalCommands[tab.id] = tab.command
            debugLog("TabViewStore: created terminal for \(tab.title)")
            return container
        }
    }
}
