//
//  TabContentContainerView.swift
//  Deepscape
//

import SwiftUI
import WebKit

/// NSViewRepresentable that hosts a single child NSView from TabViewStore.
/// On each SwiftUI update it swaps the visible child to match the selected tab.
struct TabContentContainerView: NSViewRepresentable {
    var store: TabViewStore
    var selectedTab: Tab?
    var projectDir: String?
    var style: String
    /// Whether this pane is the window's active pane. Only the active pane grabs
    /// keyboard focus on a tab switch, so a background pane (e.g. the source pane of a
    /// just-created split) can't steal focus back from the newly-focused pane.
    var isActive: Bool = true

    func makeNSView(context: Context) -> TabContentContainer {
        TabContentContainer()
    }

    func updateNSView(_ container: TabContentContainer, context: Context) {
        // Remember what this container should host so it can re-assert ownership after
        // the SwiftUI transaction settles (see TabContentContainer.reassertSurface).
        container.store = store
        container.projectDir = projectDir
        container.hostedTab = selectedTab

        guard let tab = selectedTab else {
            container.subviews.forEach { $0.removeFromSuperview() }
            return
        }
        let child = store.view(for: tab, projectDir: projectDir)

        // Don't (re)claim the shared surface for a tab this window no longer owns. During a
        // cross-window move the *source* window's container gets one last teardown render
        // (its tab already removed, its window closing) and would otherwise grab the surface
        // back — orphaning it in the dying window until a later render re-homes it (blank
        // terminal until nudged). Ownership is decided from the live tab tree, not by racing
        // deferred reasserts.
        guard container.isLegitimateHost(for: tab) else {
            return
        }

        // Ensure the appearance matches the current theme before the view
        // becomes visible, to avoid a flash of the previous theme color.
        // Set on the container (for NSHostingView error overlays) and
        // on the WKWebView directly (for prefers-color-scheme).
        let desired = (style == "light" ? ColorScheme.light : .dark).nsAppearance
        if child.appearance?.name != desired?.name {
            child.appearance = desired
        }
        if let webView = child.subviews.first(where: { $0 is WKWebView }),
           webView.appearance?.name != desired?.name {
            webView.appearance = desired
        }
        // The terminal ignores NSAppearance — its colors come from a per-surface Ghostty
        // config, so push the matching variant down explicitly.
        if let terminal = child as? TerminalContainer {
            terminal.applyTheme(style)
        }

        if container.subviews.first !== child {
            container.host(child)
            // Reset so focus logic re-triggers (e.g. app type changed from .new to .terminal)
            container.currentTabID = nil
            // Re-assert ownership after the transaction settles. A move (esp. group→group in
            // the *same* window, where no container newly enters a window to trigger the
            // viewDidMoveToWindow reassert) can leave the surface in a container that is then
            // torn down — orphaning it until an unrelated re-render re-homes it. The deferred
            // reassert reads the *settled* hostedTab, so whichever container legitimately hosts
            // the tab reclaims its surface, resolving the reparent tug-of-war deterministically.
            container.scheduleReassert()
        }

        // Focus the child view on tab switch (not on every SwiftUI redraw), but only
        // for the active pane — a background pane must not pull focus away from the
        // active one (e.g. right after a split, when this pane inherits the surface).
        if container.currentTabID != tab.id {
            container.currentTabID = tab.id
            if isActive {
                if container.window != nil {
                    store.focusView(for: tab.surfaceID)
                } else {
                    // View not in window yet (new window) — defer until added
                    let surfaceID = tab.surfaceID
                    container.pendingFocus = { store.focusView(for: surfaceID) }
                }
            }
        }
    }
}

/// Container NSView that breaks the SwiftUI reentrant layout cycle,
/// identical in purpose to WebViewContainer.
class TabContentContainer: NSView {
    var currentTabID: UUID?
    var pendingFocus: (() -> Void)?

    /// The store + tab this container is supposed to host, kept current by
    /// `updateNSView`, used to re-assert ownership of the shared surface after a
    /// restructure (see `reassertSurface`).
    weak var store: TabViewStore?
    var hostedTab: Tab?
    var projectDir: String?

    /// The `WindowController` whose per-window store this container belongs to, if any.
    private var owningController: WindowController? {
        guard let store else { return nil }
        return WindowController.allControllers.first { $0.tabViewStore === store }
    }

    /// Whether this container is still a legitimate host for `tab`: its owning window's
    /// tab tree still references the tab. False for a source window's container after the
    /// tab has been moved out (or the window is closing), which is what prevents it from
    /// re-grabbing the shared surface on a teardown render. Fails open when the owning
    /// controller isn't resolvable yet (e.g. a brand-new window still wiring up its store),
    /// so initial rendering isn't blocked.
    func isLegitimateHost(for tab: Tab) -> Bool {
        guard let controller = owningController else { return true }
        return controller.allTabs.contains { $0.id == tab.id }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, let focus = pendingFocus {
            pendingFocus = nil
            DispatchQueue.main.async { focus() }
        }
        // A tab's surface (WKWebView / terminal) is a single shared NSView owned by the
        // store and moved between containers as the pane tree changes. When a split
        // collapses, the survivor's *old* (about-to-be-dismantled) container can re-grab
        // the surface in the same update pass, after this new container already took it —
        // then the old container is torn down with the surface still inside it, so it
        // vanishes. Once this (surviving) container is actually in a window, re-claim the
        // surface on the next runloop tick, after all synchronous attaches and dismantles
        // for the transaction have run. The doomed container never reaches this (it moves
        // to window == nil), so ownership deterministically ends up here.
        if window != nil {
            scheduleReassert()
        }
    }

    /// Re-claim ownership of the hosted tab's surface on the next runloop tick, after all
    /// synchronous attaches/dismantles for the current transaction have run. Deferring means
    /// it reads the *settled* `hostedTab`, so the tug-of-war over a moved surface resolves to
    /// whichever container legitimately hosts the tab. Called both when this container enters
    /// a window (split collapse) and right after it attaches a surface (a same-window move,
    /// where no container newly enters a window).
    func scheduleReassert() {
        DispatchQueue.main.async { [weak self] in self?.reassertSurface() }
    }

    /// Ensure the surface for `hostedTab` is our subview (and only ours). No-op when it
    /// already is, so ordinary tab switches and redraws pay nothing.
    private func reassertSurface() {
        guard window != nil, let store, let tab = hostedTab else { return }
        // Same ownership rule as updateNSView: never reassert a surface for a tab this
        // window no longer owns (e.g. a closing source window after a cross-window move).
        guard isLegitimateHost(for: tab) else { return }
        let surface = store.view(for: tab, projectDir: projectDir)
        guard surface.superview !== self else { return }
        host(surface)
    }

    /// Makes `surface` this container's only child, filling it. While the container has no
    /// size yet — a pane SwiftUI just created, before its first layout — the surface keeps its
    /// current size and is fitted once the container gets one: shrinking a live page to 0×0
    /// would have it lay out for nothing, then again at the real size (a detached tab's page
    /// went old → 0×0 → old).
    func host(_ surface: NSView) {
        subviews.filter { $0 !== surface }.forEach { $0.removeFromSuperview() }
        if surface.superview !== self {
            surface.removeFromSuperview()
            addSubview(surface)
        }
        fitSurface()
    }

    private func fitSurface() {
        guard !bounds.isEmpty, let surface = subviews.first, surface.frame != bounds else { return }
        surface.frame = bounds
    }

    /// Sizes the surface on every resize, in place of autoresizing — which, from a surface
    /// kept at its size in a 0×0 container, would stretch it by the container's whole growth.
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        fitSurface()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        fitSurface()
    }
}
