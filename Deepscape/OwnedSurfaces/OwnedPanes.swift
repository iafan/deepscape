//
//  OwnedPanes.swift
//  Deepscape
//
//  The browser panes one plugin app page owns and scripts, by key. Held by its `AppPage`, so
//  the panes belong to the page's session (its tab's surface id) rather than one page load: a
//  page that loads anew gets its panes back by key (`open`, `get` or `list`), and those nobody
//  reclaims within `reclaimInterval` close. They all close with the session (`AppPage.close`).
//  Built only for a tab's page of an app whose manifest declares `surfaces`, so no other page
//  gets the API; the page reaches it through `OwnedSurfacesBridge`.
//
//  See docs/internal/owned-surfaces-plan.md.
//

import WebKit

final class OwnedPanes {
    /// How long a page's panes wait to be reclaimed after it loads anew — long enough for a
    /// reloaded page to start and ask for them again.
    private static let reclaimInterval: TimeInterval = 10

    private(set) weak var page: AppPage?
    private var byKey: [String: OwnedPane] = [:]
    /// The pending close of the panes the current page hasn't reclaimed.
    private var reclaimDeadline: DispatchWorkItem?
    /// Set once the session ends, so an `open` still awaiting the user or the app's scripts
    /// builds nothing.
    private var isClosed = false

    /// Every page's panes follow the windows' trees, which is where a pane is shown or hidden.
    private static let observeWindows: Void = SurfaceRegistry.shared.observeWindowReferences { referenced in
        for page in SurfaceRegistry.shared.appPages.values {
            page.panes?.syncShown(referencedByWindows: referenced)
        }
    }

    /// Gives `page` the `window.deepscape.surfaces` API. Called before the page first loads, so
    /// the API's user script is in place for it.
    init(page: AppPage) {
        self.page = page
        _ = Self.observeWindows
        let controller = page.coordinator.contentController
        controller?.addUserScript(OwnedSurfacesBridge.userScript)
        controller?.addScriptMessageHandler(OwnedSurfacesBridge(panes: self), contentWorld: .page,
                                            name: OwnedSurfacesBridge.handlerName)
    }

    // MARK: - Finding panes

    /// The pane `key`, reclaimed; nil when there's none by that name.
    func reclaim(_ key: String) -> OwnedPane? {
        let pane = byKey[key]
        pane?.claimed = true
        return pane
    }

    /// All the panes, reclaimed, ordered by key.
    func reclaimAll() -> [OwnedPane] {
        let panes = byKey.values.sorted { $0.key < $1.key }
        for pane in panes { pane.claimed = true }
        return panes
    }

    /// Opens the pane `key` on `url`, hidden, or reclaims the existing one as it is. The app's
    /// first pane asks the user's approval (`OwnedSurfaceApproval`).
    func open(key: String, url: URL?) async throws -> OwnedPane {
        if let pane = reclaim(key) { return pane }
        // Without a URL, `open` only reclaims.
        guard let url else { throw OwnedSurfaceError.unknownKey(key) }
        guard LinkRouter.isWebScheme(url) else { throw OwnedSurfaceError.unsupportedURL }
        guard let page else { throw OwnedSurfaceError.notLoaded }
        // Read afresh rather than at init: a rebuilt app may have changed its declaration.
        guard let declared = PluginManager.shared.surfaces(appName: page.app, projectDir: page.projectDir) else {
            throw OwnedSurfaceError.notDeclared
        }
        // The owner's window asks the approval and builds the pane, with its project context.
        guard let host = SurfaceRegistry.shared.hostController(forSurface: page.surfaceID),
              host.tabViewStore != nil else { throw OwnedSurfaceError.notInTab }
        let granted = await withCheckedContinuation { continuation in
            OwnedSurfaceApproval.resolve(app: page.app, appDir: declared.appDir, hosts: declared.surfaces.hosts,
                                         window: host.window) { continuation.resume(returning: $0) }
        }
        guard granted else { throw OwnedSurfaceError.denied }
        guard let base = page.baseURL else { throw OwnedSurfaceError.notLoaded }
        let scripts = try await OwnedSurfaceScripts.load(appDir: declared.appDir,
                                                        surfaces: declared.surfaces, base: base)
        // While this awaited, another open of the key may have made the pane, or the session
        // may have ended.
        if let pane = reclaim(key) { return pane }
        guard !isClosed,
              let store = SurfaceRegistry.shared.hostController(forSurface: page.surfaceID)?.tabViewStore else {
            throw OwnedSurfaceError.notInTab
        }
        let pane = OwnedPane(owner: self, ownerID: page.surfaceID, key: key, url: url, store: store,
                             scripts: scripts)
        byKey[key] = pane
        sessionLog("OwnedPanes: \(page.app) opened \(key) (\(pane.surfaceID.uuidString.prefix(4)))")
        return pane
    }

    // MARK: - Lifecycle

    /// The page loaded anew: its panes wait `reclaimInterval` for it to reclaim them. A later
    /// load restarts the wait.
    func pageAttached() {
        guard !byKey.isEmpty else { return }
        for pane in byKey.values { pane.claimed = false }
        reclaimDeadline?.cancel()
        let deadline = DispatchWorkItem { [weak self] in self?.closeUnclaimed() }
        reclaimDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.reclaimInterval, execute: deadline)
    }

    /// Closes every pane as the session ends.
    func closeAll() {
        isClosed = true
        reclaimDeadline?.cancel()
        for pane in byKey.values { pane.close(notifyOwner: false) }
    }

    private func closeUnclaimed() {
        reclaimDeadline = nil
        for pane in byKey.values where !pane.claimed {
            sessionLog("OwnedPanes: closing unclaimed \(pane.key) (\(pane.surfaceID.uuidString.prefix(4)))")
            pane.close(notifyOwner: false)
        }
    }

    private func syncShown(referencedByWindows referenced: Set<UUID>) {
        for pane in byKey.values { pane.syncShown(referenced.contains(pane.surfaceID)) }
    }

    /// Forgets a pane that closed (see `OwnedPane.close`).
    func remove(_ pane: OwnedPane) {
        if byKey[pane.key] === pane { byKey.removeValue(forKey: pane.key) }
    }

    // MARK: - Events to the page

    /// Sends the page one of `pane`'s events: `message` with the JSON text the app's script
    /// posted, or a lifecycle event (`load`, `shown`, `hidden`, `closed`) with its details.
    func deliver(_ pane: OwnedPane, type: String, data: Any = [String: Any]()) {
        guard let webView = page?.coordinator.wkWebView else { return }
        webView.callAsyncJavaScript(
            "window.deepscape?.surfaces?._dispatch(key, type, data);",
            arguments: ["key": pane.key, "type": type, "data": data],
            in: nil, in: .page, completionHandler: nil)
    }
}
