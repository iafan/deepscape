//
//  AppPage.swift
//  Deepscape
//
//  One loaded page of a plugin app — a tab's content, or a toolbar wallpaper: its web view,
//  the surface id that names its session with the app, and the args it shows. It owns the
//  page's life against the app's running instance: launching the app and loading the page,
//  piping changed args to the app (the stdin `args` event; the page rewrites its own URL),
//  following the app to a restarted instance, and ending the session. Hosts add only what's
//  theirs — `TabViewStore` a tab's error card, media tracking and owned browser panes
//  (`enableOwnedPanes`), `PluginWallpaperView` click-through and its page script. Registered in its
//  `SurfaceRegistry` entry while open, so tab messages reach it.
//

import WebKit

final class AppPage {
    let app: String
    let surfaceID: UUID
    let container: WebViewContainer
    let coordinator: WebView.Coordinator
    private(set) var args: [String: String]
    /// Called when the app can't be launched.
    var onLaunchFailure: ((Error) -> Void)?

    let projectDir: String?
    private let appOverrides: [String: AppOverride]?
    /// The instance the page is loaded from; nil while the app launches (or failed to).
    private(set) var baseURL: URL?
    private var launchTask: Task<Void, Never>?
    /// The browser panes the page owns; nil, with no `window.deepscape.surfaces` on the page,
    /// until `enableOwnedPanes` gives it them.
    private(set) var panes: OwnedPanes?

    init(app: String, surfaceID: UUID, args: [String: String], projectDir: String?,
         appOverrides: [String: AppOverride]?, extraUserScripts: [WKUserScript] = []) {
        self.app = app
        self.surfaceID = surfaceID
        self.args = args
        self.projectDir = projectDir
        self.appOverrides = appOverrides
        // The scheme handler serves `deepscape://app/…` for apps nested in the page.
        let schemeHandler = DeepscapeSchemeHandler()
        schemeHandler.projectDir = projectDir
        schemeHandler.appOverrides = appOverrides
        (container, _, coordinator) = WebView.createWebView(schemeHandler: schemeHandler,
                                                            extraUserScripts: extraUserScripts,
                                                            appPage: true)
        coordinator.fileSystemBridge.appPage = self
        SurfaceRegistry.shared.update(surfaceID) { $0.appPage = self }
    }

    /// Whether `frame` is this view's main frame, showing a page of the app's current instance —
    /// what a bridge checks before giving a message's sender more than a website gets.
    func isMainFrame(_ frame: WKFrameInfo) -> Bool {
        guard frame.isMainFrame, let base = baseURL, let url = frame.request.url else { return false }
        let root = base.absoluteString.hasSuffix("/") ? base.absoluteString : base.absoluteString + "/"
        return url.absoluteString.hasPrefix(root)
    }

    /// Gives the page the browser panes its app may own (`OwnedPanes`), if the app declares
    /// `surfaces`. Only a tab's host calls it — a pane is placed beside its owner's tab — and
    /// before `start`, so the API is in place for the page's first load.
    func enableOwnedPanes() {
        guard panes == nil, PluginManager.shared.surfaces(appName: app, projectDir: projectDir) != nil else { return }
        panes = OwnedPanes(page: self)
    }

    /// Launches the app (or reuses its running instance) and loads the page, with the args as
    /// of then — so a change made while the app starts isn't lost.
    func start() {
        launchTask = Task { [weak self, app, projectDir, appOverrides] in
            do {
                let base = try await PluginManager.shared.acquireInstance(
                    appName: app, projectDir: projectDir, appOverrides: appOverrides)
                guard let self, !Task.isCancelled else { return }
                self.load(from: base)
            } catch {
                sessionLog("AppPage: \(app) failed to launch: \(error)")
                self?.onLaunchFailure?(error)
            }
        }
    }

    /// Shows new args: the app gets them as the stdin `args` event and updates the page in
    /// place. While the app launches there's no page yet, and the launch loads with them.
    func setArgs(_ newArgs: [String: String]) {
        guard newArgs != args else { return }
        args = newArgs
        guard baseURL != nil else { return }
        sessionLog("AppPage: sending args to \(app) \(surfaceID.uuidString.prefix(4)): \(args)")
        PluginManager.shared.sendArgs(surfaceID: surfaceID, appName: app, projectDir: projectDir, args: args)
    }

    /// Follows the app to its current instance: a restarted binary has a new port and token,
    /// so the page reloads from it. A cheap check, fine to call on every update; nothing
    /// happens while the app launches, or while it isn't ready (a restart notice comes then).
    func followInstance() {
        guard let loaded = baseURL,
              let current = PluginManager.shared.resolveBaseURL(
                  appName: app, projectDir: projectDir, appOverrides: appOverrides),
              current != loaded else { return }
        load(from: current)
    }

    /// Ends the session — no more tab messages, the app drops it (and may go idle), and the
    /// panes the page owns close — and tears the web view down.
    func close() {
        launchTask?.cancel()
        SurfaceRegistry.shared.update(surfaceID) { $0.appPage = nil }
        panes?.closeAll()
        PluginManager.shared.closeTab(surfaceID: surfaceID)
        if let webView = coordinator.wkWebView {
            WebView.destroy(webView)
            coordinator.wkWebView = nil
        }
    }

    private func load(from base: URL) {
        guard let webView = coordinator.wkWebView else { return }
        baseURL = base
        let url = PluginManager.constructTabURL(base: base, surfaceID: surfaceID, args: args)
        sessionLog("AppPage: loading \(app) \(surfaceID.uuidString.prefix(4))")
        coordinator.currentURL = url
        WebView.load(url, in: webView)
    }
}
