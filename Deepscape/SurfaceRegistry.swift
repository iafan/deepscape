//
//  SurfaceRegistry.swift
//  Deepscape
//
//  The app-level heap of live surfaces, shared by every window. It owns the actual
//  view objects (WKWebView / terminal / plugin) keyed by the surface's stable id
//  (`Surface.id`), so a surface's live view survives its owning tab moving between
//  windows — the per-window `TabViewStore` facades all read and write this one store.
//
//  Responsibilities are split deliberately:
//    - SurfaceRegistry (this): storage + the *context-free* lifecycle — destroying a
//      view, tombstoning a closed surface, and garbage-collecting surfaces no window
//      references any more. None of this needs to know which window is involved.
//    - TabViewStore (per window): everything that needs per-window context — the
//      project directory, app overrides, and notification/search routing — plus the
//      create/update/search logic that reads and writes this registry's storage.
//
//  See docs/internal/surface-registry-plan.md.
//

import AppKit
import WebKit

final class SurfaceRegistry {
    static let shared = SurfaceRegistry()
    private init() {}

    // MARK: - Storage (all keyed by surface id)

    var views: [UUID: NSView] = [:]
    var coordinators: [UUID: WebView.Coordinator] = [:]
    /// Snapshot of the Surface each view was created/updated from.
    var cachedSurfaces: [UUID: Surface] = [:]
    /// Plugin webview coordinators. A plugin's backing instance is shared app-wide, so
    /// its coordinator must be reachable regardless of which window hosts the surface.
    var pluginCoordinators: [UUID: WebView.Coordinator] = [:]
    /// Surfaces closed for good (via `closeView`). `TabViewStore.view(for:)` refuses to
    /// recreate their view, so a pane that renders one last time while being torn down
    /// (e.g. a split collapse) can't resurrect the terminal/webview we just destroyed.
    var closedSurfaceIDs: Set<UUID> = []
    /// Live match-info state for an in-progress find, keyed by surface id.
    var searchStates: [UUID: SearchState] = [:]
    /// End-of-life stamp for a surface that has become unreferenced. Reserved for the
    /// deferred-GC / undo-redo work (plan decision 6): closing a tab/window will stamp
    /// its surfaces and a sweep will reap only expired ones, so an undo within the grace
    /// window revives a fully-live surface. Not yet swept — GC below is still immediate.
    var eol: [UUID: Date] = [:]

    struct SearchState {
        var total: Int?
        var selected: Int?
    }

    // MARK: - Plugin messaging

    func postPluginMessage(surfaceID: UUID, json: String) {
        guard let coordinator = pluginCoordinators[surfaceID],
              let webView = coordinator.wkWebView else { return }
        webView.evaluateJavaScript("window.postMessage(\(json),'*')")
    }

    // MARK: - Routing

    /// Deliver a surface's notification to the window that *currently* hosts it (the one
    /// whose tab tree contains the surface), rather than the window that created it — so a
    /// surface that has been moved/attached notifies the right window. Each window installs
    /// its own delivery closure on its `TabViewStore` facade (suppression + EventBus post);
    /// we invoke the host's. Dropped if no window currently references the surface.
    func deliverNotification(surfaceID: UUID, title: String, body: String, transient: Bool) {
        guard let host = WindowController.allControllers.first(where: { controller in
            controller.allTabs.contains { $0.surfaceID == surfaceID }
        }) else {
            debugLog("SurfaceRegistry: notification for \(surfaceID.uuidString.prefix(4)) dropped — no host window")
            return
        }
        host.tabViewStore?.onTabNotification?(surfaceID, title, body, transient)
    }

    // MARK: - Lifecycle (context-free)

    /// Destroy a surface's live view and drop all its bookkeeping. Transient teardown
    /// that may recreate (e.g. an app-type change); does NOT tombstone.
    func removeView(for surfaceID: UUID) {
        if let view = views[surfaceID] {
            debugLog("SurfaceRegistry: removeView \(surfaceID.uuidString.prefix(4)) \(type(of: view)) superview=\(view.superview != nil) window=\(view.window != nil)")
            if let container = view as? TerminalContainer {
                container.destroySurface()
                debugLog("SurfaceRegistry: destroyed terminal surface for \(surfaceID.uuidString.prefix(4))")
            } else if let coordinator = coordinators[surfaceID],
                      let webView = coordinator.wkWebView {
                webView.stopLoading()
                webView.loadHTMLString("", baseURL: nil)
                webView.removeFromSuperview()
                coordinator.wkWebView = nil
                debugLog("SurfaceRegistry: destroyed webview for \(surfaceID.uuidString.prefix(4))")
            }
        }
        views.removeValue(forKey: surfaceID)
        coordinators.removeValue(forKey: surfaceID)
        if pluginCoordinators.removeValue(forKey: surfaceID) != nil {
            PluginManager.shared.closeTab(surfaceID: surfaceID)
        }
        cachedSurfaces.removeValue(forKey: surfaceID)
        searchStates.removeValue(forKey: surfaceID)
        eol.removeValue(forKey: surfaceID)
    }

    /// Permanently close a surface: destroy it and remember the id so a stale render
    /// can't recreate it. Use this (not `removeView`) when a surface is closed for good.
    func closeView(for surfaceID: UUID?) {
        guard let surfaceID else { return }
        debugLog("SurfaceRegistry: closeView TOMBSTONE \(surfaceID.uuidString.prefix(4))")
        closedSurfaceIDs.insert(surfaceID)
        removeView(for: surfaceID)
    }

    /// Destroy every surface whose id is not in `validSurfaceIDs`. `validSurfaceIDs` MUST
    /// be surface ids (never tab ids) — passing tab ids would tear down every live view.
    func removeAll(except validSurfaceIDs: Set<UUID>) {
        let doomed = views.keys.filter { !validSurfaceIDs.contains($0) }
        if !doomed.isEmpty {
            debugLog("SurfaceRegistry: GC removing \(doomed.count) surface(s): \(doomed.map { $0.uuidString.prefix(4) }) — kept \(views.count - doomed.count)")
        }
        for id in doomed {
            removeView(for: id)
        }
    }

    /// Garbage-collect surfaces no longer referenced by any window's tabs — the global
    /// union across `WindowController.allControllers`, so one window's GC never reaps a
    /// surface another window still shows. `excluding` drops a window that is closing but
    /// has not yet left the controller registry, so its surfaces are reaped promptly.
    func gcUnreferenced(excluding excluded: WindowController? = nil) {
        var referenced = Set<UUID>()
        for controller in WindowController.allControllers where controller !== excluded {
            referenced.formUnion(controller.allTabs.compactMap(\.surfaceID))
        }
        removeAll(except: referenced)
    }
}
