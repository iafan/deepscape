//
//  ContentView.swift
//  Deepscape
//
//  Created by Igor Afanasyev on 2/12/26.
//

import SwiftUI

struct ContentView: View, ThemeResolvingHost {
    @ObservedObject var windowController: WindowController
    @State private var tabViewStore = TabViewStore()
    @State private var find = FindCoordinator()
    @State private var escapeMonitor: Any?
    @State private var mouseFocusMonitor: Any?

    private var selectedTab: Tab? {
        windowController.tabs.first { $0.id == windowController.selectedTabID }
    }

    /// The window-level style override, seeded as the top of the inheritance chain
    /// (config → window → tab → nested tab). Nil defers to the global style.
    private var windowScheme: ColorScheme? {
        AppSettings.shared.schemeOverride(windowController.styleOverride)
    }

    // ThemeResolvingHost: the window resolves against its selected tab and its own override.
    var themeSelectedTab: Tab? { selectedTab }
    var themeInheritedScheme: ColorScheme? { windowScheme }

    private var projectDir: String? {
        guard let configPath = windowController.configPath else { return nil }
        let configDir = (configPath as NSString).deletingLastPathComponent
        return (configDir as NSString).deletingLastPathComponent
    }

    var body: some View {
        windowContent
            .onChange(of: windowController.selectedTabID) { _, newID in
                if let newID {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        Self.clearTabAttention(newID)
                    }
                    windowController.isFindBarVisible = find.isVisible(newID)
                } else {
                    windowController.isFindBarVisible = false
                }
            }
            .onChange(of: windowController.isWindowFocused) { _, focused in
                if focused, let id = windowController.selectedTabID {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        Self.clearTabAttention(id)
                    }
                }
            }
            .onChange(of: windowController.reloadToken) { _, _ in
                if let tab = selectedTab {
                    tabViewStore.reloadView(for: tab, projectDir: projectDir)
                }
            }
            .onChange(of: windowController.pluginReloadToken) { _, _ in
                for tab in windowController.allTabs {
                    tabViewStore.updateView(for: tab, projectDir: projectDir)
                }
            }
            .onChange(of: windowController.tabs) { _, _ in syncStore() }
            .onChange(of: windowController.rootPaneToken) { _, _ in syncStore() }
            .onChange(of: windowController.findCommand) { _, command in
                guard let command, let tab = selectedTab else { return }
                find.handle(command, selectedTab: tab)
            }
            .onChange(of: windowController.zoomCommand) { _, command in
                guard let command, let tab = selectedTab else { return }
                switch command.kind {
                case .zoomIn: tabViewStore.zoomIn(for: tab)
                case .zoomOut: tabViewStore.zoomOut(for: tab)
                case .reset: tabViewStore.resetZoom(for: tab)
                }
            }
            .onChange(of: find.states[selectedTab?.id ?? UUID()]?.query) { _, _ in
                guard let tab = selectedTab else { return }
                find.queryChanged(for: tab)
            }
            .onAppear {
                find.configure(windowController: windowController, store: tabViewStore)
                installMonitors()
                configureStoreCallbacks()
                syncStore()
            }
            .onDisappear { removeMonitors() }
    }


    // MARK: - Event monitors

    private func installMonitors() {
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak windowController] event in
            guard event.keyCode == 53,
                  let wc = windowController,
                  wc.isFindBarVisible,
                  event.window === wc.window else { return event }
            wc.findCommand = FindCommand(kind: .dismiss)
            return nil
        }
        // Focus-follows-click: clicking anywhere in a pane makes it the active pane,
        // so panes behave like independent windows. `locationInWindow` and each
        // pane's `frameInWindow` share the window's base coordinate system.
        mouseFocusMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak windowController] event in
            guard let wc = windowController, event.window === wc.window else { return event }
            let point = event.locationInWindow
            // Prefer the deepest visible leaf pane containing the point (their frames are
            // current); `last` picks the deepest, so a click inside an in-tab split
            // activates the actual sub-pane, not the outer container. If no leaf matches,
            // the click is a container's own chrome (its tab bar/sidebar) *only* when it
            // falls outside that container's content region — the content area belongs to
            // descendant leaves, so a click there must never activate the ancestor, even
            // when a descendant leaf's frame hasn't been measured yet (a nested single-tab
            // group can report a zero frame). Guarding on the content region keeps a click
            // on a leaf's own strip from being misattributed to its parent container.
            let leaf = wc.visibleLeafGroups.last(where: { $0.frameInWindow.contains(point) })
            let target = leaf
                ?? wc.visibleContainerGroups.last(where: {
                    $0.frameInWindow.contains(point) && !$0.contentFrameInWindow.contains(point)
                })
            if let target, target.id != wc.activeGroupID {
                // Activate *and* move keyboard focus into the clicked pane, so a click on
                // a pane's tab bar (not its content) still takes focus off the previously
                // focused pane's surface.
                wc.activatePane(target)
            }
            return event
        }
    }

    private func removeMonitors() {
        for monitor in [escapeMonitor, mouseFocusMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        escapeMonitor = nil
        mouseFocusMonitor = nil
    }

    @ViewBuilder private var findBarOverlay: some View {
        if let tabID = selectedTab?.id, find.states[tabID]?.visible == true {
            FindBar(
                query: Binding(
                    get: { find.states[tabID]?.query ?? "" },
                    set: { find.states[tabID]?.query = $0 }
                ),
                matchInfo: find.states[tabID]?.matchInfo,
                reverseControls: selectedTab?.surface?.app == .terminal,
                focusToken: find.states[tabID]?.focusToken,
                onCommit: { backwards in
                    guard let tab = selectedTab else { return }
                    let query = find.states[tabID]?.query ?? ""
                    if backwards {
                        tabViewStore.findPrevious(for: tab, query: query)
                    } else {
                        tabViewStore.findNext(for: tab, query: query)
                    }
                },
                onDismiss: {
                    find.dismiss(for: tabID)
                }
            )
        }
    }

    /// Keep the shared TabViewStore in sync with the current tabs across all panes:
    /// prune surfaces for removed tabs, push config changes into existing ones, and
    /// drop find state for tabs that no longer exist. Used by both layouts.
    private func syncStore() {
        windowController.tabViewStore = tabViewStore
        tabViewStore.projectDir = projectDir
        tabViewStore.appOverrides = windowController.apps
        tabViewStore.session = windowController.session
        // Find state is keyed by tab id (per-window). Surface GC is global: the shared
        // registry reaps only surfaces no window references (union across all windows),
        // so this window's sync never tears down another window's surfaces. GC is
        // coalesced and only does work when the referenced union actually changed, so
        // firing it from every tab-tree sync (incl. pane switches) is cheap.
        find.prune(validIDs: Set(windowController.allTabs.map(\.id)))
        SurfaceRegistry.shared.setNeedsGC()
        for tab in windowController.allTabs {
            tabViewStore.updateView(for: tab, projectDir: projectDir)
        }
    }

    /// Clear both tab-attention event types (`EventBus.tabAttentionTypes`) for a tab that just
    /// came into view.
    static func clearTabAttention(_ tabID: UUID) {
        for type in EventBus.tabAttentionTypes {
            EventBus.shared.clear(sourceTabID: tabID, type: type)
        }
    }

    /// Store callbacks (search match info, tab notifications). Set once per layout.
    private func configureStoreCallbacks() {
        tabViewStore.onTabNotification = { [weak windowController] surfaceID, title, body, transient, web in
            // The store identifies the source by surface id; map it back to the owning tab.
            let sourceTabID = windowController?.tabID(forSurface: surfaceID)
            // surfaceID lets the system-notification forwarder focus the tab (and, for web,
            // fire onclick) when its banner is clicked; the web fields drive the banner and
            // onclick routing.
            var payload = ["title": title, "body": body, "surfaceID": surfaceID.uuidString]
            if let web {
                payload["notificationId"] = web.jsId
                if let icon = web.icon { payload["icon"] = icon }
                if let tag = web.tag { payload["tag"] = tag }
                if web.silent { payload["silent"] = "true" }
            }

            let onActiveTab = windowController?.selectedSurfaceID == surfaceID
                && windowController?.isWindowFocused == true
            if transient, onActiveTab {
                // You're already looking at the tab, so it never needs a highlight ring. Whether
                // a system banner still fires is the user's choice: "Allow system notifications
                // even when the tab is active" (requires system notifications to be on).
                let useSystem = SettingsStore.shared.bool(forKey: "notifications.useSystem")
                let allowWhenActive = SettingsStore.shared.bool(forKey: "notifications.allowWhenActive")
                guard useSystem, allowWhenActive else {
                    debugLog("ContentView: suppressed notification from active tab \(surfaceID) — title: \(title), body: \(body)")
                    return
                }
                // Fire the banner (the forwarder listens to `published`) but leave no ring:
                // post non-persisted so `EventBus.has` never reports it for the tab strip.
                payload["fromActiveTab"] = "true"
                debugLog("ContentView: active-tab notification \(surfaceID) → banner only, no ring")
                EventBus.shared.post(
                    type: "notification",
                    sourceTabID: sourceTabID,
                    configPath: windowController?.configPath,
                    payload: payload,
                    persist: false
                )
                return
            }
            EventBus.shared.post(
                type: "notification",
                sourceTabID: sourceTabID,
                configPath: windowController?.configPath,
                payload: payload
            )
        }
        tabViewStore.onTabDialog = { [weak windowController] surfaceID in
            // Ring the owning tab only when it isn't the one in view: an active, focused tab shows
            // the dialog inline (and takes keyboard focus), so it needs no cue. Posted as a
            // distinct "dialog" event — the tab strip rings on it just like a notification, but
            // SystemNotificationForwarder ignores it, so an un-consented alert()/confirm()/prompt()
            // never becomes a system banner. The ring clears when you select/focus the tab (below),
            // by which point the deferred overlay has appeared.
            let onActiveTab = windowController?.selectedSurfaceID == surfaceID
                && windowController?.isWindowFocused == true
            guard !onActiveTab else { return }
            EventBus.shared.post(
                type: "dialog",
                sourceTabID: windowController?.tabID(forSurface: surfaceID),
                configPath: windowController?.configPath
            )
        }
        tabViewStore.onOpenNewTab = { [weak windowController] sourceSurfaceID, url, background in
            windowController?.openURLInNewTab(url, fromSurface: sourceSurfaceID, background: background)
        }
        tabViewStore.onAutoTitle = { [weak windowController] surfaceID, title in
            windowController?.applyAutoTitle(title, forSurface: surfaceID)
        }
        tabViewStore.onLiveURL = { [weak windowController] surfaceID, url in
            windowController?.revealURLBarIfNavigatedAway(forSurface: surfaceID, liveURL: url)
        }
    }

    // MARK: - Window content

    /// The whole window content is a pane tree: a non-split window is just a tree with a
    /// single `.group`, rendered by the same `PaneView` (in-content tab bar) as any split
    /// pane. One render path — no separate single-window layout.
    private var windowContent: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                PaneTreeView(
                    node: windowController.rootPane,
                    store: tabViewStore,
                    projectDir: projectDir,
                    windowController: windowController,
                    inheritedScheme: windowScheme
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // The top-edge window-drag band, with the visible tab pills punched out (see
                // ContentView+WindowDrag.swift). Applied to the pane tree so it sits below the
                // find bar and shares the pane tree's coordinate space with the strips.
                .windowDragStrip(menu: windowController.menu)

                // Anchor the find bar to the active pane's top-right corner.
                findBarOverlay
                    .padding(.top, activePaneInset(in: geo.size).top)
                    .padding(.trailing, activePaneInset(in: geo.size).trailing)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(toolbarTheme.bg)
        // In full screen, round the whole window surface with black corners (regardless of
        // theme). macOS otherwise fills the display edge-to-edge with square corners.
        .modifier(FullScreenRoundedClip(
            enabled: windowController.isFullScreen && AppSettings.shared.roundedPaneCorners.boolValue,
            cornerRadius: PaneView.paneCornerRadius
        ))
        .preferredColorScheme(toolbarColorScheme)
        // Let top-of-window controls (URL bar, tab bar) inset themselves clear of the
        // traffic lights via ObstructionReader.
        .environment(\.windowObstructions, windowController.obstructions)
    }

    /// Top/trailing insets that place a top-trailing overlay at the active pane's
    /// top-right corner. `frameInWindow` is window base coords (y-up); the content
    /// fills the window, so `size` matches. Falls back to the window corner.
    private func activePaneInset(in size: CGSize) -> (top: CGFloat, trailing: CGFloat) {
        let f = windowController.activeGroup.frameInWindow
        guard f != .zero, size != .zero else { return (8, 8) }
        return (max(size.height - f.maxY, 0) + 8, max(size.width - f.maxX, 0) + 8)
    }

}

/// Rounds the whole window surface and fills the exposed corners with black (theme
/// independent) when enabled; a pass-through otherwise. Used for full-screen mode.
private struct FullScreenRoundedClip: ViewModifier {
    let enabled: Bool
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if enabled {
            content
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                // Drawn behind the clipped content at its full (square) bounds, so the
                // corners the rounding cuts away read as black.
                .background(Color.black)
        } else {
            content
        }
    }
}

#Preview {
    ContentView(windowController: WindowController())
}
