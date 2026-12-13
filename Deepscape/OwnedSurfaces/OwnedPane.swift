//
//  OwnedPane.swift
//  Deepscape
//
//  One browser pane an app's page owns and scripts (see `OwnedPanes`): a full browser surface —
//  ad blocking, the owner tab's profile and its sign-ins — built like a tab's
//  (`TabViewStore.makeBrowserView`) and registered live in `SurfaceRegistry`. The app's scripts
//  run in its pages in the app's isolated world (`OwnedSurfaceScripts`); the owning page runs
//  their handlers with `call`, and they send it events with `post`.
//
//  A pane is hidden or shown, and switching never reloads it. Hidden, it's in no window's tab
//  tree, and its view waits out of sight in its owner's window (`OwnedPaneParking`), where
//  WebKit still runs it as a visible page. Shown, it's a tab in some window's tree, placed
//  beside its owner as named targets are (`WindowController.placeNewTab`). However its tab
//  leaves the trees — `hide`, the user closing the tab or its window — the pane is hidden again
//  rather than closed: the registry keeps it alive with its owner (`SurfaceRegistry.keepAlive`),
//  which also quiets its media with the owner's.
//

import WebKit

final class OwnedPane {
    let surfaceID = UUID()
    let key: String
    private let ownerID: UUID
    private weak var owner: OwnedPanes?
    private let world: WKContentWorld
    /// Cleared when the owner's page loads anew, and set again when that page reclaims the pane
    /// (see `OwnedPanes.pageAttached`).
    var claimed = true
    /// Whether the owner was last told the pane is shown, so `syncShown` reports only changes.
    private var reportedShown = false

    /// Builds the pane's page, hidden, loading `url`.
    init(owner: OwnedPanes, ownerID: UUID, key: String, url: URL, store: TabViewStore,
         scripts: OwnedSurfaceScripts.AppScripts) {
        self.key = key
        self.ownerID = ownerID
        self.owner = owner
        self.world = scripts.world
        let reg = SurfaceRegistry.shared
        let profileKind = reg.cachedSurface(for: ownerID)?.profileKind ?? .default
        let (container, webView, _) = store.makeBrowserView(
            surfaceID: surfaceID, url: url, injectScripts: [],
            profile: ProfileManager.shared.profile(for: profileKind), extraUserScripts: scripts.userScripts)
        // Added before this turn ends, so before the page's first script can post.
        webView.configuration.userContentController.add(MessageHandler(pane: self), contentWorld: world,
                                                        name: OwnedSurfaceScripts.handlerName)
        // Registered live, so the surface can be adopted into a tab without a reload.
        reg.registerLiveBrowserSurface(Surface(id: surfaceID, content: .browser(.init(currentUrl: url)),
                                               profileKind: profileKind), page: container)
        reg.keepAlive(surfaceID, with: ownerID)
        parkView()
    }

    /// The pane's page; registered in `SurfaceRegistry` like any browser surface's.
    var webView: WKWebView? { SurfaceRegistry.shared.coordinator(for: surfaceID)?.wkWebView }
    var url: URL? { webView?.url }
    /// Whether a window's tree holds the pane.
    var isShown: Bool { SurfaceRegistry.shared.hostController(forSurface: surfaceID) != nil }

    // MARK: - Driving the pane

    /// Runs the pane script's handler `name` with `argsJSON`; returns its result as JSON.
    func call(_ name: String, argsJSON: String) async throws -> String {
        guard let webView else { throw OwnedSurfaceError.unknownKey(key) }
        do {
            let result = try await webView.callAsyncJavaScript(
                """
                if (typeof deepscape === 'undefined') throw new Error('The surface\\'s page is loading');
                return await deepscape._dispatch(name, args);
                """,
                arguments: ["name": name, "args": argsJSON], in: nil, contentWorld: world)
            return result as? String ?? "null"
        } catch {
            let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
            throw OwnedSurfaceError.script(message ?? error.localizedDescription)
        }
    }

    /// Shows a hidden pane per `placement`, beside its owner's tab. A shown pane stays where it
    /// is; `focus` brings it into view either way.
    func show(_ placement: TargetFeatures.Placement, focus: Bool) throws {
        let reg = SurfaceRegistry.shared
        if isShown {
            if focus { reg.revealSurface(surfaceID: surfaceID) }
            return
        }
        guard let host = reg.hostController(forSurface: ownerID) else { throw OwnedSurfaceError.notInTab }
        guard let surface = reg.cachedSurface(for: surfaceID) else { throw OwnedSurfaceError.unknownKey(key) }
        sessionLog("OwnedPane: showing \(key) (\(surfaceID.uuidString.prefix(4))) as \(placement)")
        // The page loaded while hidden, so no title change is coming to label the tab; it
        // starts with the page's title, and stays auto-titled for the pages that follow.
        let title = webView?.title.flatMap { $0.isEmpty ? nil : $0 } ?? url?.host ?? ""
        host.placeNewTab(Tab(title: title, surface: surface), placement: placement, focus: focus,
                         beside: ownerID, profileKind: surface.profileKind)
    }

    /// Brings a shown pane to the front: selects its tab, makes its window key and activates
    /// the app. Throws for a hidden pane, which has nowhere to come forward to.
    func focus() throws {
        guard isShown else { throw OwnedSurfaceError.hidden(key) }
        SurfaceRegistry.shared.revealSurface(surfaceID: surfaceID)
    }

    /// Hides a shown pane, wherever it is now; it keeps running.
    func hide() {
        guard isShown else { return }
        sessionLog("OwnedPane: hiding \(key) (\(surfaceID.uuidString.prefix(4)))")
        removeTab()
    }

    func navigate(to url: URL) throws {
        guard LinkRouter.isWebScheme(url) else { throw OwnedSurfaceError.unsupportedURL }
        guard let webView else { return }
        WebView.load(url, in: webView)
    }

    func reload() {
        SurfaceRegistry.shared.coordinator(for: surfaceID)?.reload()
    }

    /// Closes the pane for good, taking it out of the window showing it first. Its keep-alive
    /// ends before that, so `closeView` treats it as any closing tab.
    func close(notifyOwner: Bool = true) {
        let reg = SurfaceRegistry.shared
        owner?.remove(self)
        reg.endKeepAlive(surfaceID)
        removeTab()
        if let view = reg.view(for: surfaceID) { OwnedPaneParking.unpark(view) }
        webView?.configuration.userContentController
            .removeScriptMessageHandler(forName: OwnedSurfaceScripts.handlerName, contentWorld: world)
        reg.removeView(for: surfaceID)
        if notifyOwner { owner?.deliver(self, type: "closed") }
    }

    /// Takes the pane's tab out of the window holding it. A pane alone in its group leaves no
    /// New Tab behind: the group collapses, or the window closes.
    private func removeTab() {
        guard let host = SurfaceRegistry.shared.hostController(forSurface: surfaceID),
              let (group, index) = host.tabLocation(forSurface: surfaceID) else { return }
        host.closeTab(id: group.tabs[index].id, in: group, replacingLastTab: false)
    }

    // MARK: - Events to the owner

    /// Parks a pane no tab shows (see `OwnedPaneParking`) and tells the owner the pane was
    /// shown or hidden, if that's news to it.
    func syncShown(_ shown: Bool) {
        if !shown { parkView() }
        guard shown != reportedShown else { return }
        reportedShown = shown
        owner?.deliver(self, type: shown ? "shown" : "hidden")
    }

    /// Parks the pane's view in its owner's window, out of the tab that held it, if any — and
    /// follows the owner's tab when it moves to another window.
    private func parkView() {
        let reg = SurfaceRegistry.shared
        guard let view = reg.view(for: surfaceID), let window = reg.hostController(forSurface: ownerID)?.window,
              OwnedPaneParking.park(view, in: window) else { return }
        sessionLog("OwnedPane: parked \(key) (\(surfaceID.uuidString.prefix(4)))")
    }

    /// A message from the runtime in the pane's page: a page load, or the app script's `post`.
    fileprivate func received(_ body: [String: Any]) {
        guard let type = body["type"] as? String else { return }
        switch type {
        case "message":
            guard let data = body["data"] as? String else { return }
            owner?.deliver(self, type: "message", data: data)
        case "load":
            guard let url = body["url"] as? String else { return }
            owner?.deliver(self, type: "load", data: ["url": url])
        default:
            break
        }
    }
}

/// Receives the pane runtime's posts, registered only in the app's world, so the pane's page
/// itself can't post here.
private final class MessageHandler: NSObject, WKScriptMessageHandler {
    weak var pane: OwnedPane?

    init(pane: OwnedPane) {
        self.pane = pane
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
        pane?.received(body)
    }
}
